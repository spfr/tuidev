# shellcheck shell=bash
# lib/agents/memory.sh — what holds the memory, and the guard against runaways.
#
# Owns: each process's footprint (macOS's phys_footprint, top's MEM, read
#   with footprint or top: it keeps counting the pages the compressor
#   squeezes and swap takes, while ps's RSS falls as a runaway grows), the
#   machine's memory (total, free %, pressure, swap), the
#   memory guard (`agents mem guard`: warn about, record and stop a runaway
#   in an agent tree before macOS runs out of application memory), its
#   state, its incident log, memory.tsv, and the mutes (`agents mem mute`,
#   memguard.mutes; AGENTS_MEM_IGNORE): a program whose size you know about.
# Uses: config.sh, util.sh, palette.sh (the colors), snapshot.sh
#   (agents_snapshot, _agents_cwds), classify.sh (agents_project), system.sh
#   (_agents_parse_memfree), kill.sh (_agents_kill_unattended), events.sh
#   (_agents_data_dir), notify.sh, where.sh (agents_root_of); awk/memory.awk, awk/mem_view.awk.
# Public: agents_mem, agents_mem_tick, agents_mem_machine, _agents_mem_fp,
#   _agents_mem_tsv_row, _agents_mem_mute_rows, _agents_mem_guard_state,
#   _agents_swap_high, _agents_swap_row, _agents_mem_muted.
#
# memory.tsv, in $AGENTS_DATA_DIR (private, names only, pruned with the
# history), one line per incident:
#   epoch event pid name label project session footprint_kib rss_kib free_pct swap_used_kib [why]
#   event:   warn (past the warning, or a doubling of it), grow (faster
#            than AGENTS_MEM_RATE; both only for a process in an agent
#            tree), stop (the guard stopped it), escalate
#            (the same script was stopped again under the same tool command,
#            so that command was stopped: pid and name are the command's,
#            label the script's, and why says what repeated), refused (it
#            could not), pressure (memory pressure turned critical; the
#            biggest process at the time)
#   label:   the script an interpreter runs (invoiceTotalSum.test.js), "-"
#   session: the agent tree it ran in, as kind:pid ("-" outside one)

# The LaunchAgent the monitoring pack installs on macOS to run the guard.
AGENTS_MEM_LABEL="dev.tuidev.memguard"

# _AGENTS_MEM_PROBE_WAIT — seconds the look's ps snapshot, or a footprint or
# top probe, may take. Each takes well under a second; one that hangs (a
# wedged sampler under heavy memory pressure) is cut off instead of stalling
# the guard: a snapshot cut off skips that look, a probe cut off leaves the
# guard with the readings it has (_agents_mem_fp fails with 124). All three
# are allowed for in the age at which `agents mem` calls it stalled.
_AGENTS_MEM_PROBE_WAIT=5

# _agents_mem_top ARGS... — macOS top, one sample, at most
# _AGENTS_MEM_PROBE_WAIT seconds (124 when cut off; the tests replace it).
_agents_mem_top() { _agents_timeout "$_AGENTS_MEM_PROBE_WAIT" env LC_ALL=C top -l 1 "$@" 2>/dev/null; }

# _agents_mem_parse_top < top output — "pid<TAB>kib" for each row of a
# `top -stats pid,mem` sample (MEM as 2809M, 1.2G, 512K or 0B, maybe with a
# trailing + or -).
_agents_mem_parse_top() {
    LC_ALL=C awk '
        f && $1 ~ /^[0-9]+$/ {
            v = $2; sub(/[+-]$/, "", v); u = substr(v, length(v)); x = substr(v, 1, length(v) - 1) + 0
            k = (u == "G") ? x * 1048576 : (u == "M") ? x * 1024 : (u == "K") ? x : (u == "B") ? x / 1024 : v + 0
            printf "%d\t%d\n", $1, k
        }
        $1 == "PID" { f = 1 }'
}

# _agents_mem_footprint PID... — macOS footprint's totals for those pids, at
# most _AGENTS_MEM_PROBE_WAIT seconds (124 when cut off; the tests replace it).
_agents_mem_footprint() { _agents_timeout "$_AGENTS_MEM_PROBE_WAIT" env LC_ALL=C footprint --noCategories -f bytes "$@" 2>/dev/null; }

# _agents_mem_parse_footprint < footprint output — "pid<TAB>kib" for each
# process's phys_footprint (what top's MEM shows), from `footprint
# --noCategories -f bytes`: a "NAME [PID]: 64-bit  Footprint: …" header, then
# "phys_footprint: BYTES B".
_agents_mem_parse_footprint() {
    LC_ALL=C awk '
        /\]: [0-9]+-bit / { s = $0; sub(/\]: [0-9]+-bit .*/, "", s); sub(/.*\[/, "", s); p = (s ~ /^[0-9]+$/) ? s : "" }
        p != "" && $1 == "phys_footprint:" && $2 ~ /^[0-9]+$/ { printf "%d\t%d\n", p, $2 / 1024; p = "" }'
}

# _agents_mem_fp PID... — "pid<TAB>footprint_kib" for each it can read;
# nothing off macOS (RSS is the footprint there). footprint reads your own
# processes for 20 to 90 ms of CPU each; top, for the rest (other users'),
# samples every process whatever it is asked, about half a second. Fails with
# 124 when a probe was cut off: what it printed then is dropped (a cut-off
# sample could read as a tiny footprint), and the pids it did not answer for
# have no reading this look.
_agents_mem_fp() {
    [[ "$OSTYPE" == darwin* && $# -gt 0 ]] || return 0
    local a=() p got="" raw rc=0
    if raw="$(_agents_mem_footprint "$@")"; then :; elif [[ $? -eq 124 ]]; then rc=124 raw=""; fi
    [[ -z "$raw" ]] || got="$(printf '%s\n' "$raw" | _agents_mem_parse_footprint)"
    [[ -z "$got" ]] || printf '%s\n' "$got"
    for p in "$@"; do [[ $'\n'"$got" == *$'\n'"$p"$'\t'* ]] || a+=(-pid "$p"); done
    if [[ ${#a[@]} -gt 0 ]]; then
        if raw="$(_agents_mem_top -stats pid,mem "${a[@]}")"; then :; elif [[ $? -eq 124 ]]; then rc=124 raw=""; fi
        [[ -z "$raw" ]] || printf '%s\n' "$raw" | _agents_mem_parse_top
    fi
    return "$rc"
}

# _agents_mem_measured — true where a footprint is not RSS and costs a sample
# (macOS); elsewhere every look is RSS, for free. The tests replace it.
_agents_mem_measured() { [[ "$OSTYPE" == darwin* ]]; }

# _AGENTS_MEM_RECHECK — seconds before the guard samples again a candidate it
# could never stop (an app, an agent itself, another user's process) whose RSS
# has not moved.
_AGENTS_MEM_RECHECK=300

# _agents_mem_hot PID UID ROOT — true for a process the guard could stop: in
# an agent tree, below the agent, yours.
_agents_mem_hot() { [[ "$3" != - && "$3" != "$1" && "$2" == "$AGENTS_UID" ]]; }

# _agents_mem_stale RSS — true when the caller's candidate (its ts and srss
# from _agents_mem_state_get, and now) needs a new sample: never sampled, the
# last sample older than _AGENTS_MEM_RECHECK, or its RSS moved by an eighth
# (at least 512 MB) since.
_agents_mem_stale() {
    local d=$(($1 - srss)) m=$((srss / 8))
    [[ $d -ge 0 ]] || d=$((-d))
    [[ $m -ge 524288 ]] || m=524288
    [[ $ts -eq 0 || $((now - ts)) -ge $_AGENTS_MEM_RECHECK || $d -ge $m ]]
}

# _agents_mem_total — the RAM in KiB (it never changes: cached in the run dir).
_agents_mem_total() {
    local f="$AGENTS_RUN_DIR/memtotal" t=""
    { read -r t < "$f"; } 2>/dev/null
    if [[ ! "$t" =~ ^[1-9][0-9]*$ ]]; then
        if [[ -r /proc/meminfo ]]; then
            t="$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo)"
        else
            t="$(LC_ALL=C sysctl -n hw.memsize 2>/dev/null)"
            [[ "$t" =~ ^[0-9]+$ ]] && t=$((t / 1024))
        fi
        [[ "$t" =~ ^[1-9][0-9]*$ ]] || t=0
        [[ $t -eq 0 ]] || { mkdir -p "$AGENTS_RUN_DIR" && _agents_replace "$f" "$t"; } 2>/dev/null
    fi
    echo "$t"
}

# agents_mem_machine — "total_kib free_pct level swap_used_kib swap_total_kib",
# tab-separated. level: normal, warn or critical (macOS's memory pressure;
# on Linux, MemAvailable under 15% or 5%), "-" when unknown; "-" for any
# number it can't read.
agents_mem_machine() {
    local total free="" level="" su="-" stot="-" line
    total="$(_agents_mem_total)"
    if [[ -r /proc/meminfo ]]; then
        read -r free su stot <<<"$(awk '
            /^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } /^SwapTotal:/ { st = $2 } /^SwapFree:/ { sf = $2 }
            END { printf "%s %s %s\n", (t ? int(100 * a / t) : "-"), (st == "" ? "-" : st - sf), (st == "" ? "-" : st) }' /proc/meminfo)"
        if [[ "$free" =~ ^[0-9]+$ ]]; then
            if [[ $free -lt 5 ]]; then level=critical; elif [[ $free -lt 15 ]]; then level=warn; else level=normal; fi
        fi
    else
        free="$(_agents_parse_memfree < <(LC_ALL=C memory_pressure -Q 2>/dev/null))"
        while IFS= read -r line; do
            case "$line" in
                1) level=normal ;; 2) level=warn ;; 4) level=critical ;;
                *total\ =*) _agents_swap_parse "$line" && read -r su stot <<<"$REPLY" ;;
            esac
        done < <(LC_ALL=C sysctl -n kern.memorystatus_vm_pressure_level vm.swapusage 2>/dev/null)
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "${total:--}" "${free:--}" "${level:--}" "${su:--}" "${stot:--}"
}

# _agents_swap_parse LINE — REPLY: "used_kib total_kib" from vm.swapusage's
# `total = 13312.00M  used = 11800.25M  free = ...`; false when it isn't that.
_agents_swap_parse() {
    local re='total = ([0-9]+)\.?([0-9]*)([KMG])[[:space:]]+used = ([0-9]+)\.?([0-9]*)([KMG])' t
    [[ "$1" =~ $re ]] || return 1
    _agents_swap_kib "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"; t="$REPLY"
    _agents_swap_kib "${BASH_REMATCH[4]}" "${BASH_REMATCH[5]}" "${BASH_REMATCH[6]}"
    REPLY="$REPLY $t"
}
# _agents_swap_kib WHOLE FRACTION UNIT — REPLY: that size in KiB (two decimals
# of it count: sysctl prints no more).
_agents_swap_kib() {
    local m=1024 f="${2}00"
    case "$3" in K) m=1 ;; G) m=1048576 ;; esac
    REPLY=$(( (10#$1 * 100 + 10#${f:0:2}) * m / 100 ))
}
# _agents_swap — "used_kib total_kib" of swap, nothing when unknown.
_agents_swap() {
    local k v u="" t=""
    if [[ -r /proc/meminfo ]]; then
        while read -r k v _; do
            case "$k" in SwapTotal:) t="$v" ;; SwapFree:) u="$v" ;; esac
        done < /proc/meminfo
        [[ -z "$t" || -z "$u" ]] || echo "$((t - u)) $t"
    elif _agents_swap_parse "$(LC_ALL=C sysctl -n vm.swapusage 2>/dev/null)"; then
        echo "$REPLY"
    fi
}
# _AGENTS_SWAP_HIGH — the % of swap worth a word in the summary and the menu: it
# fills up before a guard stop, and a little of it means nothing.
_AGENTS_SWAP_HIGH=80
# _agents_swap_high — true, REPLY the % and REPLY_USED, REPLY_TOTAL the KiB, when
# swap is past _AGENTS_SWAP_HIGH.
_agents_swap_high() {
    local u t
    read -r u t <<<"$(_agents_swap)"
    [[ "${t:-0}" -gt 0 ]] || return 1
    REPLY=$((u * 100 / t)) REPLY_USED="$u" REPLY_TOTAL="$t"
    [[ $REPLY -ge $_AGENTS_SWAP_HIGH ]]
}
# _agents_swap_row — agents tsv's swap row, while swap is high (a rare awk, for
# the bar): swap PCT USED_KIB TOTAL_KIB BAR.
_agents_swap_row() {
    _agents_swap_high || return 0
    local pct="$REPLY" u="$REPLY_USED" t="$REPLY_TOTAL" bar
    bar="$(_agents_awk_eval lib_fmt "BEGIN { printf \"%s\", gauge($pct, 12, -1, \"\", \"\", \"\") }")"
    printf 'swap\t%s\t%s\t%s\t%s\n' "$pct" "$u" "$t" "$bar"
}

# _agents_mem_kill_kib TOTAL_KIB — the size that gets an agent tree's process
# stopped: AGENTS_MEM_KILL GB, or half the RAM (0, the default).
_agents_mem_kill_kib() {
    if [[ "$AGENTS_MEM_KILL" -gt 0 ]]; then echo $((AGENTS_MEM_KILL * 1048576))
    elif [[ "${1:-0}" =~ ^[1-9][0-9]*$ ]]; then echo $(($1 / 2))
    else echo $((24 * 1048576)); fi
}

# _AGENTS_MEM_WARN_PCT — the warning never sits above this % of the stop
# size. With the stop at half the RAM, an 8 GB warning would be the stop
# itself on 16 GB and past it below that, so the first notice would be the
# stop. At 60 % the warning comes first everywhere, and 40 % of the stop size
# (1.6 GB on an 8 GB Mac, 3.2 GB on 16 GB) is left between them: at least
# 8 s at AGENTS_MEM_RATE, more than one poll; a lower share would warn about
# processes that are big but ordinary (2 GB on 8 GB at 50 %).
_AGENTS_MEM_WARN_PCT=60

# _agents_mem_warn_kib STOP_KIB — the guard's warning size: AGENTS_MEM_WARN GB,
# or _AGENTS_MEM_WARN_PCT % of STOP_KIB when that is smaller.
_agents_mem_warn_kib() {
    local w=$((AGENTS_MEM_WARN * 1048576)) f=$((${1:-0} * _AGENTS_MEM_WARN_PCT / 100))
    [[ $f -le 0 || $f -ge $w ]] || w="$f"
    echo "$w"
}

# _agents_mem_gb KIB — "16.6G" (one decimal), for messages.
_agents_mem_gb() { printf '%d.%dG' $(($1 / 1048576)) $(($1 * 10 / 1048576 % 10)); }

# _agents_mem_what NAME LABEL — "node (invoiceTotalSum.test.js)", or NAME.
_agents_mem_what() { if [[ "$2" == - || -z "$2" ]]; then printf '%s' "$1"; else printf '%s (%s)' "$1" "$2"; fi; }

# _agents_mem_project PID — the short name of PID's working directory, "-".
_agents_mem_project() {
    local c
    c="$(_agents_cwds "$1" 2>/dev/null | cut -f2)"
    if [[ "$c" == /* ]]; then agents_project "$c"; else echo -; fi
}

# _agents_mem_record EVENT PID NAME LABEL PROJECT SESSION FP RSS FREE SWAP —
# one incident in memory.tsv (nothing with AGENTS_HISTORY=0). Never fails.
_agents_mem_record() {
    [[ "$AGENTS_HISTORY" == 1 ]] || return 0
    local f out="" now
    _agents_now now
    for f in "$@"; do out+=$'\t'"$(_agents_tsv_field "$f")"; done
    (
        umask 077
        _agents_data_dir || exit 0
        printf '%s%s\n' "$now" "$out" >> "$AGENTS_DATA_DIR/memory.tsv"
    ) 2>/dev/null
    return 0
}

# _agents_mem_say MESSAGE PID SNAPSHOT [NOTE] — MESSAGE on stdout and as a
# notification (unless AGENTS_MEM_QUIET=1), a click going to the session PID
# runs under (when it runs under one). NOTE follows it in the notification
# only: what to type about it (_agents_mem_mute_hint). Its kind is
# "critical" (a stop, a stop that failed, critical pressure: no quiet hours
# or off switch hides those) unless the caller says _AGENTS_MEM_KIND=memory,
# as the size and growth warnings do while memory pressure is not critical
# (notify.sh: _agents_notify_muted).
_agents_mem_say() {
    local target=""
    printf '%s\n' "$1"
    [[ "${AGENTS_MEM_QUIET:-0}" != 1 ]] || return 0
    ! _agents_notify_muted "${_AGENTS_MEM_KIND:-critical}" || return 0
    target="$(agents_root_of "$2" "$3" 2>/dev/null)" || target=""
    AGENTS_NOTIFY=true _AGENTS_NOTIFY_KIND="${_AGENTS_MEM_KIND:-critical}" _agents_notify "$1${4:-}" "$target" memory
}

# _agents_mem_state_get TOKEN — set the caller's step, last, ts, grew, srss and
# said from the guard's state (_AGENTS_MEM_STATE: "TOKEN step last_kib ts grew
# srss_kib [said_kib]" lines; last and ts are the last sample's footprint and
# time, srss the RSS then; 0 for anything unknown. said is the mute ceiling
# the process was last said to be past, empty when none: the field is only
# there for a process that outgrew a mute).
_agents_mem_state_get() {
    local t s l w g r m
    step=0 last=0 ts=0 grew=0 srss=0 said=""
    while read -r t s l w g r m; do
        [[ "$t" == "$1" ]] || continue
        step="$s" last="$l" ts="$w" grew="$g"
        [[ "$r" =~ ^[0-9]+$ ]] && srss="$r"
        [[ "$m" =~ ^[1-9][0-9]*$ ]] && said="$m"
        return 0
    done <<<"${_AGENTS_MEM_STATE:-}"
}

# _agents_mem_state_keep NEWS SNAPSHOT — what the guard already said about the
# processes this look did not see (not in NEWS) that still run, by PID@START
# in SNAPSHOT, as state lines: the guard looks only at the largest few by RSS,
# and a process whose RSS falls under the screening size, or that was among
# them only while memory pressure was up, would otherwise come back as new and
# be warned about again, each time (a VM or a JVM whose footprint is mostly
# compressed). Only its step, grew and said are kept: its last footprint, that
# sample's time and RSS are zeroed, so when it comes back it is sampled at
# once and never judged by a size it held before it left. At most 32, and
# one more awk only when there is one. Any pid may be kept (self=0): the
# session that runs `agents mem check` too.
_agents_mem_state_keep() {
    local t s g m pids="" left="" alive n=0
    while read -r t s _ _ g _ m; do
        [[ "$t" =~ ^([0-9]+)@ && $'\n'"$1" != *$'\n'"$t "* ]] || continue
        [[ $((n += 1)) -le 32 ]] || break
        [[ "$s" =~ ^[0-9]+$ ]] || s=0
        [[ "$g" =~ ^[0-9]+$ ]] || g=0
        [[ "$m" =~ ^[1-9][0-9]*$ ]] || m=""
        pids+="${t%%@*} " left+="$t $s 0 0 $g 0${m:+ $m}"$'\n'
    done <<<"${_AGENTS_MEM_STATE:-}"
    [[ -n "$pids" ]] || return 0
    alive="$(printf '%s\n' "$2" | AGENTS_NAMES="$AGENTS_NAMES" \
        _agents_awk "lib_proc memory" -v self=0 -v screen=0 -v max=64 -v pids=" $pids" | cut -f1,2 | tr '\t' '@')"
    while read -r t s; do
        [[ -z "$t" || $'\n'"$alive"$'\n' != *$'\n'"$t"$'\n'* ]] || printf '%s %s\n' "$t" "$s"
    done <<<"$left"
    return 0
}

# _agents_mem_step FP WARN — 0 under WARN, 1 past it, 2 past twice it, 3 past
# four times… (a warning for each step up).
_agents_mem_step() {
    local fp="$1" t="$2" s=0
    [[ "$t" -gt 0 ]] || { echo 0; return; }
    while [[ $fp -ge $t && $s -lt 16 ]]; do s=$((s + 1)); t=$((t * 2)); done
    echo "$s"
}

# --- Mutes: a program whose size you know about -------------------------------
#
# `agents mem mute NAME|PID` says "I know this program holds that much": the
# guard's size warnings about it are held back, and nothing else is. A mute
#   - names a program, not a process, so it outlives a restart: its identity
#     is what `agents mem` shows under PROCESS, the executable's name (an
#     app's own: idea) and, for an interpreter, the script it runs
#     (node (server.js)). A pid ends with the process, and a path changes
#     with every update of the program;
#   - acknowledges a size, not the program: it records the footprint at the
#     time and holds warnings back only under that size's ceiling
#     (_agents_mem_mute_ceil). Past it the guard says so, once per process;
#   - never touches a stop or the growth warning, and holds nothing back
#     while memory pressure is critical;
#   - ends by itself: _AGENTS_MEM_MUTE_IDLE after it last applied to a
#     running process, at its deadline (--for), or never (--forever).
# A warning held back is not used up: when the mute stops applying (it ends,
# `agents mem unmute`, critical pressure) one still due is said, once.
# AGENTS_MEM_IGNORE is the same from agents.conf, by name, with no size and
# no end.
#
# memguard.mutes, in the run dir (names only, private), one mute a line,
# tab-separated:
#   IDENTITY LEVEL_KIB MUTED_EPOCH USED_EPOCH IDLE_SECS UNTIL_EPOCH
#   USED:  when it last applied (the guard refreshes it once a day while it does)
#   IDLE:  it ends this long after USED (0: not by idleness)
#   UNTIL: it ends then (0: no deadline)
# Written whole (_agents_replace) under memguard.mutes.lock, by `agents mem
# mute|unmute` and by the guard, which drops the lines that ended or are not
# a mute. The guard reads it once a look and starts no process for it.

# _AGENTS_MEM_MUTE_GROW — the one factor: a muted program is spoken about
# again past this % of the size it was muted at (150: half as much again).
# _AGENTS_MEM_MUTE_ROOM — or past that size and this many KiB (2 GB), when
# that is more: a small program's ordinary swings do not outgrow its mute.
_AGENTS_MEM_MUTE_GROW=150
_AGENTS_MEM_MUTE_ROOM=2097152
# _AGENTS_MEM_MUTE_IDLE — seconds a mute lives after it last applied (30
# days): one for a tool you stopped using goes by itself.
# _AGENTS_MEM_MUTE_TOUCH — seconds between the guard's refreshes of USED
# while a mute applies (a day: the file is not rewritten at every look).
# _AGENTS_MEM_MUTE_MAX — mutes read from the file, and kept in it.
_AGENTS_MEM_MUTE_IDLE=2592000
_AGENTS_MEM_MUTE_TOUCH=86400
_AGENTS_MEM_MUTE_MAX=64

# _agents_mem_mute_ceil LEVEL_KIB — REPLY: the size past which a program
# muted at LEVEL_KIB is spoken about again: max(LEVEL x _AGENTS_MEM_MUTE_GROW
# %, LEVEL + _AGENTS_MEM_MUTE_ROOM).
_agents_mem_mute_ceil() {
    REPLY=$(($1 * _AGENTS_MEM_MUTE_GROW / 100))
    [[ $REPLY -ge $(($1 + _AGENTS_MEM_MUTE_ROOM)) ]] || REPLY=$(($1 + _AGENTS_MEM_MUTE_ROOM))
}

# _agents_mem_mutes_read NOW — _AGENTS_MEM_MUTES: the mutes that hold at NOW,
# as the file's lines; _AGENTS_MEM_MUTES_STALE: 1 when the file has a line to
# drop (it ended, or it is not a mute: a damaged file mutes nothing, and is
# rewritten without what can't be read). No file is no mutes. No process is
# started.
_agents_mem_mutes_read() {
    local f="$AGENTS_RUN_DIR/memguard.mutes" id lv at used idle til rest n=0 num='^(0|[1-9][0-9]{0,10})$'
    _AGENTS_MEM_MUTES="" _AGENTS_MEM_MUTES_STALE=0
    [[ -f "$f" && -r "$f" ]] || return 0
    {
        while IFS=$'\t' read -r id lv at used idle til rest || [[ -n "$id" ]]; do
            if [[ -n "$id" && -z "$rest" && $((n += 1)) -le $_AGENTS_MEM_MUTE_MAX ]] \
                && [[ "$lv" =~ $num && $lv -gt 0 && "$at" =~ $num && "$used" =~ $num && "$idle" =~ $num && "$til" =~ $num ]] \
                && [[ $til -eq 0 || $1 -lt $til ]] && [[ $idle -eq 0 || $(($1 - used)) -lt $idle ]]; then
                _AGENTS_MEM_MUTES+="$id"$'\t'"$lv"$'\t'"$at"$'\t'"$used"$'\t'"$idle"$'\t'"$til"$'\n'
            else
                _AGENTS_MEM_MUTES_STALE=1
            fi
        done < "$f"
    } 2>/dev/null
    # Bytes read cannot tell of (a NUL first: bash 3.2 reads nothing) are a
    # damaged file all the same.
    [[ -n "$_AGENTS_MEM_MUTES" || ! -s "$f" ]] || _AGENTS_MEM_MUTES_STALE=1
    return 0
}

# _agents_mem_muted NAME WHAT — true when size warnings about the program
# WHAT (its identity; NAME is the program alone) are held back: by
# AGENTS_MEM_IGNORE (a comma-separated list of identities or bare names),
# REPLY_CEIL 0 and REPLY ""; or by a mute of exactly WHAT, REPLY its
# identity, REPLY_LEVEL the size it was muted at and REPLY_CEIL the size past
# which it is spoken about again. From _AGENTS_MEM_MUTES
# (_agents_mem_mutes_read); no process is started.
_agents_mem_muted() {
    local id lv list="${AGENTS_MEM_IGNORE:-}" e
    REPLY="" REPLY_CEIL=0 REPLY_LEVEL=0
    [[ -n "${_AGENTS_MEM_MUTES:-}$list" ]] || return 1
    while [[ -n "$list" ]]; do
        e="${list%%,*}"
        if [[ "$list" == *,* ]]; then list="${list#*,}"; else list=""; fi
        e="${e#"${e%%[![:space:]]*}"}"; e="${e%"${e##*[![:space:]]}"}"
        [[ -z "$e" ]] || [[ "$e" != "$1" && "$e" != "$2" ]] || return 0
    done
    while IFS=$'\t' read -r id lv _; do
        [[ -n "$id" && "$id" == "$2" ]] || continue
        _agents_mem_mute_ceil "$lv"
        REPLY_CEIL="$REPLY" REPLY_LEVEL="$lv" REPLY="$id"
        return 0
    done <<<"${_AGENTS_MEM_MUTES:-}"
    return 1
}

# _agents_mem_mute_word WHAT — REPLY: the identity WHAT as one shell word to
# type after `agents mem mute` (quoted only when the shell needs it).
_agents_mem_mute_word() {
    REPLY="$1"
    [[ "$1" =~ ^[A-Za-z0-9._+-]+$ ]] || REPLY="$(_agents_quote "$1")"
}

# _agents_mem_mute_hint WHAT — REPLY: what a size warning's notification
# ends with, the command that mutes that program.
_agents_mem_mute_hint() {
    _agents_mem_mute_word "$1"
    REPLY=". To mute it: agents mem mute $REPLY"
}

_agents_mem_mutes_lock() {
    mkdir -p "$AGENTS_RUN_DIR" 2>/dev/null
    _agents_lock "$AGENTS_RUN_DIR/memguard.mutes.lock" "${1:-20}" 0.05
}
_agents_mem_mutes_unlock() { _agents_unlock "$AGENTS_RUN_DIR/memguard.mutes.lock"; }
# _agents_mem_mutes_nolock — why `agents mem mute|unmute` could not take the
# lock, on stderr: another run holds it, or the run dir can't be written
# (inside an agent's sandbox).
_agents_mem_mutes_nolock() {
    if [[ -d "$AGENTS_RUN_DIR/memguard.mutes.lock" ]]; then echo "agents: another agents is writing the mutes; try again" >&2
    else echo "agents: cannot write in $AGENTS_RUN_DIR (inside a sandbox? run it in your own terminal)" >&2; fi
}

# _agents_mem_mutes_write LINES — memguard.mutes now holds LINES (no file
# when there are none), private. Under the lock. False when it can't be
# written.
_agents_mem_mutes_write() {
    local f="$AGENTS_RUN_DIR/memguard.mutes"
    if [[ -z "${1//$'\n'/}" ]]; then
        rm -f "$f" 2>/dev/null
        [[ ! -e "$f" ]]
        return
    fi
    ( umask 077; mkdir -p "$AGENTS_RUN_DIR" && _agents_replace "$f" "${1%$'\n'}" ) 2>/dev/null
}

# _agents_mem_mutes_tend HITS NOW — the guard's upkeep after a look. HITS:
# the identities, one a line, of the mutes that applied to a running process
# in it. The file is rewritten, under its lock and from what it holds then
# (a mute made meanwhile is kept), only when it has a line to drop or a
# hit's USED is _AGENTS_MEM_MUTE_TOUCH old; otherwise nothing is written and
# no process started. Tried once a minute at most (a run dir that can't be
# written, a lock that is held).
_agents_mem_mutes_tend() {
    local hits=$'\n'"$1" now="$2" id lv at used idle til due="${_AGENTS_MEM_MUTES_STALE:-0}" out="" d
    if [[ $due == 0 && -n "$1" ]]; then
        while IFS=$'\t' read -r id _ _ used _; do
            [[ -n "$id" && "$hits" == *$'\n'"$id"$'\n'* && $((now - used)) -ge $_AGENTS_MEM_MUTE_TOUCH ]] || continue
            due=1; break
        done <<<"${_AGENTS_MEM_MUTES:-}"
    fi
    [[ $due == 1 ]] || return 0
    d=$((now - ${_AGENTS_MEM_MUTES_TENDED:-0}))
    [[ $d -ge 60 || $d -lt 0 ]] || return 0
    _AGENTS_MEM_MUTES_TENDED="$now"
    _agents_mem_mutes_lock 1 || return 0
    _agents_mem_mutes_read "$now"
    while IFS=$'\t' read -r id lv at used idle til; do
        [[ -n "$id" ]] || continue
        [[ "$hits" != *$'\n'"$id"$'\n'* || $((now - used)) -lt $_AGENTS_MEM_MUTE_TOUCH ]] || used="$now"
        out+="$id"$'\t'"$lv"$'\t'"$at"$'\t'"$used"$'\t'"$idle"$'\t'"$til"$'\n'
    done <<<"$_AGENTS_MEM_MUTES"
    _agents_mem_mutes_write "$out" || true
    _agents_mem_mutes_unlock
    return 0
}

# agents_mem_tick — one look by the memory guard (AGENTS_MEM_GUARD; `agents
# mem check` runs one and prints what it decided). One ps; a footprint sample
# (_agents_mem_fp) only for the few processes past half the warning (or the
# largest few while memory pressure is up), never for the rest, and of those
# only: each one the guard could stop, every look; any other once, then again
# when its RSS moves (_agents_mem_stale) or after _AGENTS_MEM_RECHECK seconds;
# all of them while memory pressure is warn or critical, or free memory falls
# faster than AGENTS_MEM_RATE. One not sampled keeps its last footprint (or
# its RSS, when larger). Per process, by footprint (or RSS when larger): in
# an agent tree, below its agent, yours, past the stop size (or the largest
# such past the warning while pressure is critical), it is stopped, tree and
# all, the usual way (SIGTERM, then SIGKILL after
# AGENTS_GRACE); past the warning, or a doubling of it, a warning; growing
# faster than AGENTS_MEM_RATE MB/s, one warning. An agent itself is never
# stopped, only warned about. Each is recorded (memory.tsv, a stop in
# events.tsv too) and notified, a click going to its session. One outside
# every agent tree (an app, a browser, a system service, another user's
# process) is nobody's alarm: past the warning or growing fast it gets its
# line on stdout, once, and no record and no notification. The size warning
# about a muted program (`agents mem mute`, AGENTS_MEM_IGNORE) is held back
# under the mute's ceiling: nothing said, recorded or notified; the mutes
# file is read once a look. A pressure
# level turning critical is recorded with the biggest process, whichever
# it is. With AGENTS_DRY_RUN=true it only says what it would stop.
agents_mem_tick() {
    local total free level su stot warn stopkib screen floor snap cands fps="" now
    local pid start rss uid name label root rkind fp f v tok step last ts grew srss rate news="" prev="" first=""
    local what proj session msg stopped="" dry="${AGENTS_DRY_RUN:-false}" meas=0 busy=0 want=" " pf pts seen
    local fall=0 hot=0 late=0 tool tstart tname esc gone=" " why kept read said quiet mceil mlev mhit="" hint
    [[ "$AGENTS_MEM_GUARD" != off ]] || { echo "the memory guard is off (AGENTS_MEM_GUARD=off)"; return 0; }
    _agents_now now
    _agents_mem_mutes_read "$now"
    IFS=$'\t' read -r total free level su stot <<<"$(agents_mem_machine)"
    [[ "$total" =~ ^[0-9]+$ ]] || total=0
    stopkib="$(_agents_mem_kill_kib "$total")"; warn="$(_agents_mem_warn_kib "$stopkib")"
    screen=$((warn / 2)); floor=0
    [[ "$level" == warn || "$level" == critical ]] && floor=524288
    # A size or growth warning can be silenced (notify.sh: quiet hours, the
    # "memory" kind), but not while memory pressure is critical.
    local mkind=memory
    [[ "$level" != critical ]] || mkind=critical
    # A snapshot cut off is no reading: no process is gone, none is stopped;
    # the next look tries again.
    snap="$(_agents_timeout "$_AGENTS_MEM_PROBE_WAIT" agents_snapshot)" || [[ $? -ne 124 ]] || return 0
    cands="$(printf '%s\n' "$snap" | AGENTS_NAMES="$AGENTS_NAMES" \
        _agents_awk "lib_proc memory" -v self="$AGENTS_SELF" -v screen="$screen" -v floor="$floor" -v max=8)"
    [[ -n "${_AGENTS_MEM_STATE+set}" ]] || _agents_mem_state_load
    prev="${_AGENTS_MEM_LEVEL:--}"
    # How fast free memory fell since the last look, in KiB/s.
    read -r pf pts _ <<<"${_AGENTS_MEM_FREE:-}"
    if [[ "$free" =~ ^[0-9]+$ && "$pf" =~ ^[0-9]+$ && "$pts" =~ ^[0-9]+$ && $now -gt $pts && $pf -gt $free ]]; then
        fall=$(((pf - free) * total / 100 / (now - pts)))
    fi
    # Which candidates get a footprint sample this look (want: " PID PID ").
    if [[ -n "$cands" ]] && _agents_mem_measured; then
        meas=1
        [[ "$level" == warn || "$level" == critical ]] && busy=1
        [[ $fall -ge $((AGENTS_MEM_RATE * 1024)) ]] && busy=1
        while IFS=$'\t' read -r pid start rss uid _ _ root _; do
            [[ "$pid" =~ ^[0-9]+$ ]] || continue
            _agents_mem_state_get "$pid@$start"
            if [[ $busy == 1 ]] || _agents_mem_hot "$pid" "$uid" "$root" || _agents_mem_stale "$rss"; then want+="$pid "; fi
        done <<<"$cands"
        # A probe cut off (124) is no reading for the pids it did not answer
        # for: never a footprint of zero, never a reason to stop anything.
        # shellcheck disable=SC2086  # one pid per word
        if [[ "$want" != " " ]] && ! fps="$(_agents_mem_fp $want)"; then late=1; fi
    fi
    while IFS=$'\t' read -r pid start rss uid name label root rkind tool tstart tname; do
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        # Its tool command was stopped this look, with it in its tree.
        [[ "$gone" != *" ${tool:--} "* ]] || continue
        tok="$pid@$start"; what="$(_agents_mem_what "$name" "$label")"
        session=-; [[ "$root" == - ]] || session="$rkind:$root"
        _agents_mem_state_get "$tok"
        fp="$rss"
        if [[ $meas == 0 ]] || { [[ "$want" == *" $pid "* ]] && { [[ $late == 0 ]] || [[ $'\n'"$fps" == *$'\n'"$pid"$'\t'* ]]; }; }; then
            while IFS=$'\t' read -r f v; do [[ "$f" == "$pid" && "$v" -gt "$fp" ]] && fp="$v"; done <<<"$fps"
            seen="$fp $now" srss="$rss" read=1
        else
            read=0
            # Not sampled: its last footprint stands (RSS falls while a
            # footprint grows), and so does the last sample, for the growth rate.
            [[ "$last" -gt "$fp" ]] && fp="$last"
            seen="$last $ts"
        fi
        [[ $fp -lt $screen ]] || hot=1
        # The biggest one, for a pressure incident.
        [[ -n "$first" ]] || first="$pid"$'\t'"$name"$'\t'"$label"$'\t'"$session"$'\t'"$fp"$'\t'"$rss"
        if [[ "$AGENTS_MEM_GUARD" == kill ]] && _agents_mem_hot "$pid" "$uid" "$root" \
            && { [[ $fp -ge $stopkib ]] || { [[ "$level" == critical && $fp -ge $warn && -z "${stopped:-}" ]]; }; }; then
            proj="$(_agents_mem_project "$pid")"
            if [[ $fp -ge $stopkib ]]; then msg="past the $(_agents_mem_gb "$stopkib") limit"; else msg="while memory pressure is critical"; fi
            # Stopped before under the same tool command: its runner started
            # it again, so the runner goes (the command the agent started,
            # never the agent: memory.awk's TOOL is below it).
            esc=""
            if [[ "$tool" =~ ^[0-9]+$ && "$tool" != "$pid" && "$tool" != "$root" ]] \
                && _agents_mem_respawned "$tool@$tstart" "$what" "$now"; then
                esc="$REPLY"
                why="$what stopped again $((now - ${esc%% *}))s after the guard stopped pid ${esc#* } under the same command"
            fi
            if [[ "$dry" == true ]]; then
                if [[ -n "$esc" ]]; then echo "would stop $tname (pid $tool), the command running $what in $proj ($session): $why"
                else echo "would stop $what in $proj ($session): $(_agents_mem_gb "$fp") $msg"; fi
                continue
            fi
            if [[ -n "$esc" ]] && _AGENTS_EV_KIND=guard _AGENTS_EV_REASONS="$tool"$'\t'memory$'\t'"$session" \
                _agents_kill_unattended "$tool@$tstart" >/dev/null 2>&1; then
                _agents_mem_record escalate "$tool" "$tname" "$label" "$proj" "$session" "$fp" "$rss" "$free" "$su" "$why"
                _agents_mem_say "Stopped $tname in $proj, the command that keeps starting $what: it held $(_agents_mem_gb "$fp") $msg again $((now - ${esc%% *}))s after the last stop ($session)" "$pid" "$snap"
                stopped=1 gone+="$tool "
                continue
            fi
            # Refused for the command (it hosts a session, say), or the first
            # time: PID's own tree, as ever.
            if _AGENTS_EV_KIND=guard _AGENTS_EV_REASONS="$pid"$'\t'memory$'\t'"$session" _agents_kill_unattended "$tok" >/dev/null 2>&1; then
                _agents_mem_record stop "$pid" "$name" "$label" "$proj" "$session" "$fp" "$rss" "$free" "$su"
                _agents_mem_say "Stopped $what in $proj: it held $(_agents_mem_gb "$fp") $msg ($session)" "$pid" "$snap"
                stopped=1
                [[ ! "$tool" =~ ^[0-9]+$ ]] || _AGENTS_MEM_STOPS+="$now"$'\t'"$tool@$tstart"$'\t'"$what"$'\t'"$pid"$'\n'
            else
                _agents_mem_record refused "$pid" "$name" "$label" "$proj" "$session" "$fp" "$rss" "$free" "$su"
                _agents_mem_say "Could not stop $what in $proj ($(_agents_mem_gb "$fp")): agents kill $tok" "$pid" "$snap"
                news+="$tok $step $seen $grew $srss${said:+ $said}"$'\n'
            fi
            continue
        fi
        v="$(_agents_mem_step "$fp" "$warn")"
        # A muted program (`agents mem mute`, AGENTS_MEM_IGNORE): its size
        # warning is held back (quiet 1) under the mute's ceiling, and said
        # with what it outgrew past it (quiet 2), once per process and
        # ceiling (said). Held back, not used up: the step stays, so the
        # warning is said when the mute no longer applies. Never while memory
        # pressure is critical; the stop above and the growth warning below
        # never ask.
        quiet=0 mceil=0 mlev=0
        if [[ $fp -ge $warn && "$level" != critical ]] && _agents_mem_muted "$name" "$what"; then
            quiet=1 mceil="$REPLY_CEIL" mlev="$REPLY_LEVEL"
            [[ -z "$REPLY" ]] || mhit+="$REPLY"$'\n'
            [[ $mceil -eq 0 || $fp -lt $mceil ]] || quiet=2
        fi
        if [[ $quiet == 1 ]]; then
            :
        elif [[ $v -gt $step ]] || [[ $quiet == 2 && $mceil -ne ${said:-0} ]]; then
            proj="$(_agents_mem_project "$pid")"
            msg="$what in $proj holds $(_agents_mem_gb "$fp")"
            if [[ $quiet == 2 ]]; then
                msg+=": it grew past what you muted ($(_agents_mem_gb "$mlev"), quiet up to $(_agents_mem_gb "$mceil"))"
                said="$mceil"
            fi
            if [[ "$root" == - || "$root" == "$pid" || "$AGENTS_MEM_GUARD" != kill ]]; then msg+=" (not stopped by the guard)"
            else msg+="; stopped at $(_agents_mem_gb "$stopkib")"; fi
            # Outside every agent tree (an app, a browser, a system service):
            # said here, for `agents mem check`, and nothing else.
            if [[ "$root" == - ]]; then printf '%s\n' "$msg"
            elif [[ "$dry" == true ]]; then echo "would warn: $msg"
            else
                _agents_mem_record warn "$pid" "$name" "$label" "$proj" "$session" "$fp" "$rss" "$free" "$su"
                _agents_mem_mute_hint "$what"; hint="$REPLY"
                _AGENTS_MEM_KIND="$mkind" _agents_mem_say "$msg" "$pid" "$snap" "$hint"
            fi
            [[ $v -le $step ]] || step="$v"
        elif [[ $v -lt $step && $read == 1 ]]; then
            # Down a step only on a reading of this look (one not sampled may
            # show its RSS alone), and only an eighth under that step's size:
            # one that sits at the line is not warned about at every crossing.
            v="$(_agents_mem_step $((fp + fp / 7)) "$warn")"
            [[ $v -ge $step ]] || step="$v"
        fi
        # Growth since the last look, in KiB/s: one warning per process.
        if [[ "$grew" == 0 && $ts -gt 0 && $now -gt $ts && $fp -ge 1048576 ]]; then
            rate=$(( (fp - last) / (now - ts) ))
            if [[ $rate -ge $((AGENTS_MEM_RATE * 1024)) ]]; then
                proj="$(_agents_mem_project "$pid")"
                msg="$what in $proj is growing $((rate / 1024)) MB/s ($(_agents_mem_gb "$fp") now)"
                if [[ "$root" == - ]]; then printf '%s\n' "$msg"; grew=1
                elif [[ "$dry" == true ]]; then echo "would warn: $msg"
                else
                    _agents_mem_record grow "$pid" "$name" "$label" "$proj" "$session" "$fp" "$rss" "$free" "$su"
                    _AGENTS_MEM_KIND="$mkind" _agents_mem_say "$msg" "$pid" "$snap"; grew=1
                fi
            fi
        fi
        news+="$tok $step $seen $grew $srss${said:+ $said}"$'\n'
    done <<<"${cands:-}"
    if [[ "$level" == critical && "$prev" != critical && -n "$first" && "$dry" != true ]]; then
        IFS=$'\t' read -r pid name label session fp rss <<<"$first"
        proj="$(_agents_mem_project "$pid")"
        _agents_mem_record pressure "$pid" "$name" "$label" "$proj" "$session" "$fp" "$rss" "$free" "$su"
        _agents_mem_say "Memory pressure is critical: $(_agents_mem_what "$name" "$label") in $proj holds the most, $(_agents_mem_gb "$fp")" "$pid" "$snap"
    fi
    _agents_mem_next "$level" "$fall" "$hot" "$stopkib" "$screen" "$cands" "$snap"
    [[ "$dry" == true ]] && return 0
    kept="$(_agents_mem_state_keep "$news" "$snap")"
    [[ -z "$kept" ]] || news+="$kept"$'\n'
    _AGENTS_MEM_STATE="$news" _AGENTS_MEM_LEVEL="$level" _AGENTS_MEM_FREE="$free $now"
    _agents_mem_state_save
    _agents_mem_mutes_tend "$mhit" "$now"
}

# _agents_mem_next LEVEL FALL_KIBS HOT STOP_KIB SCREEN_KIB CANDS SNAP — when
# the guard looks next, in _AGENTS_MEM_NEXT (seconds): we want it running when
# it is needed, not all the time. AGENTS_MEM_POLL while anything needs
# watching (a candidate at or past the screening size, memory pressure warn
# or critical, free memory falling at half AGENTS_MEM_RATE or faster);
# otherwise AGENTS_MEM_IDLE; and a minute (never less than the idle one) when
# no agent session runs at all, since nothing is then stoppable, within the
# same safety bound.
#
# Safety bound: the idle interval is clamped to the time a runaway growing at
# four times AGENTS_MEM_RATE needs to get from the screening size to the stop
# size, the distance the guard must still see it cross. A runaway that starts
# just after a look is then seen at the screening size on the next one, and
# from then on the guard looks every AGENTS_MEM_POLL, before the stop size,
# whatever AGENTS_MEM_IDLE says. The bound is never below AGENTS_MEM_POLL:
# that is the guard's best.
_agents_mem_next() {
    local level="$1" fall="$2" hot="$3" stopkib="$4" screen="$5" cands="$6" snap="$7" idle bound=""
    _AGENTS_MEM_NEXT="$AGENTS_MEM_POLL"
    [[ "$level" != warn && "$level" != critical && $hot == 0 && -z "$cands" ]] || return 0
    [[ $fall -lt $((AGENTS_MEM_RATE * 512)) ]] || return 0
    idle="$AGENTS_MEM_IDLE"
    [[ $idle -ge $AGENTS_MEM_POLL ]] || idle="$AGENTS_MEM_POLL"
    if [[ $stopkib -gt $screen ]]; then
        bound=$(((stopkib - screen) / (AGENTS_MEM_RATE * 4096)))
        [[ $bound -ge $AGENTS_MEM_POLL ]] || bound="$AGENTS_MEM_POLL"
        [[ $idle -le $bound ]] || idle="$bound"
    fi
    _AGENTS_MEM_NEXT="$idle"
    if ! printf '%s\n' "$snap" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v probe=1 | grep -q 1; then
        [[ $idle -ge 60 ]] || idle=60
        [[ -z "$bound" || $idle -le $bound ]] || idle="$bound"
        _AGENTS_MEM_NEXT="$idle"
    fi
    return 0
}

# _AGENTS_MEM_RESPAWN — seconds after a stop in which the same script
# stopped again under the same tool command (pid and start) means its runner
# started it again (a test runner respawns a crashed worker within seconds),
# so the guard stops that command instead. Two minutes covers a respawned
# worker regrowing to the stop size of a 48 GB Mac (24 GB) at about the
# 200 MB/s of AGENTS_MEM_RATE; an agent running the command again starts a
# new one (another pid), which is never matched, however soon.
_AGENTS_MEM_RESPAWN=120

# _agents_mem_respawned TOOL_TOKEN WHAT NOW — true, REPLY "EPOCH PID" (the
# earlier stop), when the guard stopped WHAT under TOOL_TOKEN within
# _AGENTS_MEM_RESPAWN seconds of NOW (_AGENTS_MEM_STOPS: "epoch<TAB>tool
# token<TAB>what<TAB>pid" lines, the latest last).
_agents_mem_respawned() {
    local e t w p hit=""
    while IFS=$'\t' read -r e t w p; do
        [[ "$e" =~ ^[0-9]+$ && "$t" == "$1" && "$w" == "$2" ]] || continue
        [[ $e -lt $3 && $(($3 - e)) -le $_AGENTS_MEM_RESPAWN ]] && hit="$e $p"
    done <<<"${_AGENTS_MEM_STOPS:-}"
    [[ -n "$hit" ]] && REPLY="$hit"
}

# The guard's state, kept across its looks and restarts in the run dir:
# "level LEVEL", "free FREE_PCT EPOCH" (the last look's), one "stop<TAB>EPOCH
# <TAB>TOOL_TOKEN<TAB>WHAT<TAB>PID" line per stop of the last
# _AGENTS_MEM_RESPAWN seconds, then one "TOKEN step last_kib ts grew srss_kib"
# line per candidate of the last look, and per process it said something
# about that still runs (_agents_mem_state_keep: step and grew only).
_agents_mem_state_load() {
    local line
    _AGENTS_MEM_STATE="" _AGENTS_MEM_LEVEL=- _AGENTS_MEM_FREE="" _AGENTS_MEM_STOPS=""
    while IFS= read -r line; do
        case "$line" in
            "level "*) _AGENTS_MEM_LEVEL="${line#level }" ;;
            "free "*) _AGENTS_MEM_FREE="${line#free }" ;;
            stop$'\t'*) _AGENTS_MEM_STOPS+="${line#stop$'\t'}"$'\n' ;;
            *@*) _AGENTS_MEM_STATE+="$line"$'\n' ;;
        esac
    done < <(cat "$AGENTS_RUN_DIR/memguard.state" 2>/dev/null)
}
_agents_mem_state_save() {
    local line e now keep="" out=""
    _agents_now now
    # Only the stops still inside the window, in the file and in the loop's memory.
    while IFS= read -r line; do
        e="${line%%$'\t'*}"
        [[ "$e" =~ ^[0-9]+$ && $((now - e)) -le $_AGENTS_MEM_RESPAWN ]] || continue
        keep+="$line"$'\n' out+="stop"$'\t'"$line"$'\n'
    done <<<"${_AGENTS_MEM_STOPS:-}"
    _AGENTS_MEM_STOPS="$keep"
    { mkdir -p "$AGENTS_RUN_DIR" && _agents_replace "$AGENTS_RUN_DIR/memguard.state" \
        "level $_AGENTS_MEM_LEVEL"$'\n'"free ${_AGENTS_MEM_FREE:--}"$'\n'"$out${_AGENTS_MEM_STATE%$'\n'}"; } 2>/dev/null
    return 0
}

# _agents_mem_beat — the guard's heartbeat, memguard.beat: "EPOCH NEXT_SECS",
# written by its loop at the start and after every look, so `agents mem` can
# tell a guard that looks from one stuck in a look while its pid lives on.
_agents_mem_beat() {
    local now
    _agents_now now
    { mkdir -p "$AGENTS_RUN_DIR" && _agents_replace "$AGENTS_RUN_DIR/memguard.beat" "$now ${_AGENTS_MEM_NEXT:-$AGENTS_MEM_POLL}"; } 2>/dev/null
    return 0
}

# _agents_mem_ps_ok — true when this shell can read the process table (ps
# shows pid 1); false inside a sandbox that hides other processes or forbids
# ps (the tests replace it).
_agents_mem_ps_ok() { [[ -n "$(LC_ALL=C ps -o pid= -p 1 2>/dev/null)" ]]; }

# _agents_mem_woke — REPLY: when this Mac last woke from sleep (epoch
# seconds), "" when unknown (not macOS, never slept, or sysctl refused).
_agents_mem_woke() {
    REPLY=""
    [[ "$OSTYPE" == darwin* ]] || return 0
    local w
    w="$(LC_ALL=C sysctl -n kern.waketime 2>/dev/null)" || w=""
    [[ "$w" =~ sec\ =\ ([0-9]+) ]] && REPLY="${BASH_REMATCH[1]}"
    return 0
}

# _agents_mem_guard_state — "on PID" (a guard runs and looks), "stalled PID
# AGE" (its pid lives, but its heartbeat is AGE seconds old: more than three
# of its polls, counted from the Mac's last wake when that came after it:
# the guard's sleep between looks does not count while the Mac sleeps, so
# its first look after waking can come a poll later), unknown (the process table can't be read: inside a
# sandbox), stopped (the LaunchAgent is installed but no guard runs), off
# (AGENTS_MEM_GUARD=off) or none (nothing runs one: Linux, or no monitoring
# pack).
_agents_mem_guard_state() {
    local h="" pid start b="" at next now lim rc=1
    [[ "$AGENTS_MEM_GUARD" != off ]] || { echo off; return; }
    { read -r h < "$AGENTS_RUN_DIR/memguard.lock/holder"; } 2>/dev/null
    read -r pid start _ <<<"$h"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then _agents_holder_check "" "" "$pid" "${start:--}"; rc=$?; fi
    if [[ $rc -eq 0 ]]; then
        # No heartbeat is a guard from before it had one: on.
        { read -r b < "$AGENTS_RUN_DIR/memguard.beat"; } 2>/dev/null
        read -r at next _ <<<"$b"
        [[ "$next" =~ ^[0-9]+$ && $next -ge $AGENTS_MEM_POLL ]] || next="$AGENTS_MEM_POLL"
        _agents_now now
        lim=$((3 * next + 3 * _AGENTS_MEM_PROBE_WAIT + ${AGENTS_GRACE:-3}))
        # Only an old heartbeat asks sysctl when the Mac woke.
        if [[ "$at" =~ ^[0-9]+$ && $((now - at)) -gt $lim ]]; then
            _agents_mem_woke
            [[ "$REPLY" =~ ^[0-9]+$ && $REPLY -gt $at && $REPLY -le $now ]] && at="$REPLY"
        fi
        if [[ "$at" =~ ^[0-9]+$ && $((now - at)) -gt $lim ]]; then echo "stalled $pid $((now - at))"; else echo "on $pid"; fi
        return
    fi
    # The holder lives but ps can't say whose it is, or ps reads nothing.
    if [[ $rc -eq 2 ]] || ! _agents_mem_ps_ok; then echo unknown; return; fi
    if [[ -f "$(_agents_mem_unit)" ]]; then echo stopped; else echo none; fi
}

# The file that runs the guard at login: the LaunchAgent on macOS, the systemd
# user service on Linux.
_agents_mem_unit() {
    if [[ "$OSTYPE" == darwin* ]]; then echo "$HOME/Library/LaunchAgents/$AGENTS_MEM_LABEL.plist"
    else echo "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/tuidev-memguard.service"; fi
}

# _agents_mem_guard_loop — `agents mem guard`: a look every AGENTS_MEM_POLL
# seconds while something needs watching, every AGENTS_MEM_IDLE (a minute with
# no agent session) otherwise (_agents_mem_next), for good (the LaunchAgent
# runs it, KeepAlive on failure), a heartbeat after each (_agents_mem_beat). One
# guard at a time (memguard.lock): a second one waits a minute and fails, so
# launchd tries again later; with the guard off it exits 0 and stays down.
_agents_mem_guard_loop() {
    local lock="$AGENTS_RUN_DIR/memguard.lock" sleeper=""
    if [[ "$AGENTS_MEM_GUARD" == off ]]; then echo "agents: the memory guard is off (AGENTS_MEM_GUARD=off)"; return 0; fi
    mkdir -p "$AGENTS_RUN_DIR" 2>/dev/null
    if ! _agents_lock "$lock"; then
        echo "agents: a memory guard already runs" >&2
        sleep 60
        return 1
    fi
    trap '[[ -n "$sleeper" ]] && kill "$sleeper" 2>/dev/null; _agents_unlock "$lock"; exit 0' TERM INT HUP
    _agents_mem_beat
    while :; do
        agents_mem_tick >/dev/null 2>&1 || true
        _agents_mem_beat
        sleep "${_AGENTS_MEM_NEXT:-$AGENTS_MEM_POLL}" &
        sleeper=$!
        wait "$sleeper"
        sleeper=""
    done
}

# _agents_mem_tsv_row — the menu's "memg" row:
#   memg STATE GUARD_PID WARN_KIB STOP_KIB LAST_EPOCH LAST_EVENT LAST_WHAT LAST_PROJECT LAST_FP_KIB
# STATE as _agents_mem_guard_state (on, stalled, unknown, stopped, off,
# none); WARN_KIB the guard's warning (_agents_mem_warn_kib); the last
# incident from memory.tsv ("-" and 0 when there is none).
_agents_mem_tsv_row() {
    local st gpid=- line e ev pid name label proj fp stop
    read -r st gpid _ <<<"$(_agents_mem_guard_state)"
    line="$(tail -n 1 "$AGENTS_DATA_DIR/memory.tsv" 2>/dev/null)"
    IFS=$'\t' read -r e ev pid name label proj _ fp _ <<<"$line"
    [[ "$e" =~ ^[0-9]+$ ]] || { e=0 ev=- name=- label=- proj=- fp=0; }
    stop="$(_agents_mem_kill_kib "$(_agents_mem_total)")"
    printf 'memg\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$st" "${gpid:--}" "$(_agents_mem_warn_kib "$stop")" \
        "$stop" "$e" "${ev:--}" "$(_agents_mem_what "${name:--}" "${label:--}")" "${proj:--}" "${fp:-0}"
}

# _agents_mem_mute_rows — the menu's mute rows, after the memg row:
#   mutes COUNT
#   mute NAME LEVEL_KIB CEIL_KIB MUTED_EPOCH   (COUNT of them)
# The mutes row comes even with COUNT 0: it tells the menu that this agents
# takes its mute and unmute clicks (`agents mem mute|unmute --notify`, a
# PID@START, `--hex`). One mute row per mute that holds: the program's
# identity, the size it was muted at, the size past which the guard speaks
# again (_agents_mem_mute_ceil) and when it was made. From memguard.mutes
# alone (_agents_mem_mutes_read): no process is started, and with no file
# nothing is read. AGENTS_MEM_IGNORE is a setting, not a mute: not listed.
_agents_mem_mute_rows() {
    local now id lv at n=0 out=""
    _agents_now now
    _agents_mem_mutes_read "$now"
    while IFS=$'\t' read -r id lv at _; do
        [[ -n "$id" ]] || continue
        _agents_mem_mute_ceil "$lv"
        out+="mute"$'\t'"$id"$'\t'"$lv"$'\t'"$REPLY"$'\t'"$at"$'\n'; n=$((n + 1))
    done <<<"$_AGENTS_MEM_MUTES"
    printf 'mutes\t%s\n%s' "$n" "$out"
}

# _agents_mem_show — `agents mem`: the machine's memory and swap as bars, the
# guard, the processes holding the most (by footprint on macOS) on a bar to the
# guard's stop size, with the session and project each runs in (a muted
# program marked, and how many are in the guard's line), and the last
# incidents (an escalation with why under it). The bars are awk/mem_view.awk's.
_agents_mem_show() {
    local total free level su stot st gpid gage top pids="" rows line pid fp cwds e ev name label proj session rss what n=0 stops="0 0" list=""
    local stop note late=0 now mark mutes=0
    IFS=$'\t' read -r total free level su stot <<<"$(agents_mem_machine)"
    read -r st gpid gage <<<"$(_agents_mem_guard_state)"
    _agents_now now
    _agents_mem_mutes_read "$now"
    while IFS= read -r line; do [[ -z "$line" ]] || mutes=$((mutes + 1)); done <<<"$_AGENTS_MEM_MUTES"
    stop="$(_agents_mem_kill_kib "$total")"
    # The ten holding the most: top's own order on macOS, ps's RSS elsewhere.
    if [[ "$OSTYPE" == darwin* ]]; then
        if top="$(_agents_mem_top -o mem -n 10 -stats pid,mem)"; then top="$(printf '%s\n' "$top" | _agents_mem_parse_top)"
        else [[ $? -ne 124 ]] || late=1; top=""; fi
    else
        top="$(LC_ALL=C ps axo pid=,rss= 2>/dev/null | sort -k2,2nr | head -n 10 | awk '{ print $1 "\t" $2 }')"
    fi
    while IFS=$'\t' read -r pid _; do [[ "$pid" =~ ^[0-9]+$ ]] && pids+="$pid "; done <<<"$top"
    rows="$(agents_snapshot | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" \
        -v self="$AGENTS_SELF" -v screen=0 -v max=400 -v pids=" $pids")"
    # shellcheck disable=SC2086  # one pid per word
    cwds="$(_agents_cwds $pids 2>/dev/null)"
    # Biggest first by what is shown: the footprint, or RSS when larger.
    top="$(printf '%s\n' "$top" | _ROWS="$rows" awk -F '\t' '
        BEGIN { n = split(ENVIRON["_ROWS"], r, "\n"); for (i = 1; i <= n; i++) { split(r[i], f, "\t"); rss[f[1]] = f[3] } }
        $1 ~ /^[0-9]+$/ { v = ($1 in rss && rss[$1] > $2) ? rss[$1] : $2; print $1 "\t" v }' | sort -t "$(printf '\t')" -k2,2nr)"
    while IFS=$'\t' read -r pid fp; do
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        line="$(awk -F '\t' -v p="$pid" '$1 == p { print; exit }' <<< "$rows")"
        [[ -n "$line" ]] || continue
        IFS=$'\t' read -r _ _ rss _ name label root rkind _ <<<"$line"
        [[ $rss -gt $fp ]] && fp="$rss"
        proj="$(awk -F '\t' -v p="$pid" '$1 == p { print $2; exit }' <<< "$cwds")"
        if [[ "$proj" == /* ]]; then proj="$(agents_project "$proj")"; else proj=-; fi
        session=-; [[ "$root" == - ]] || session="$rkind:$root"
        what="$(_agents_mem_what "$name" "$label")"
        # A muted program says so on its row, with the size it is quiet up to.
        mark=-
        if _agents_mem_muted "$name" "$what"; then
            if [[ $REPLY_CEIL -eq 0 ]]; then mark="ignored"
            elif [[ $fp -ge $REPLY_CEIL ]]; then mark="past its mute ($(_agents_mem_gb "$REPLY_CEIL"))"
            else mark="muted to $(_agents_mem_gb "$REPLY_CEIL")"; fi
        fi
        list+="$pid"$'\t'"$fp"$'\t'"$rss"$'\t'"$what"$'\t'"$proj"$'\t'"$session"$'\t'"$mark"$'\n'
    done <<<"$top"
    [[ ! -s "$AGENTS_DATA_DIR/memory.tsv" ]] || stops="$(_agents_mem_stops)"
    printf '%s' "$list" | W="${AGENTS_WIDTH:-120}" _agents_awk_colored "lib_fmt mem_view" -F '\t' \
        -v total="${total:--}" -v free="${free:--}" -v level="${level:--}" -v su="${su:--}" -v stot="${stot:--}" \
        -v gstate="$st" -v gpid="${gpid:--}" -v gage="${gage:-0}" -v gmode="$AGENTS_MEM_GUARD" -v stops="${stops% *}" -v escal="${stops#* }" \
        -v warn="$(_agents_mem_warn_kib "$stop")" -v stop="$stop" -v high="$_AGENTS_SWAP_HIGH" -v late="$late" -v wait="$_AGENTS_MEM_PROBE_WAIT" \
        -v mutes="$mutes"
    [[ -s "$AGENTS_DATA_DIR/memory.tsv" ]] || return 0
    echo
    # A quoted \~ stays \~ in bash 3.2's replacement: the tilde from a variable.
    local t="~"
    printf '%sINCIDENTS%s %s(%s; agents mem log)%s\n' "$C_B" "$C_0" "$C_DIM" "${AGENTS_DATA_DIR/#"$HOME"/$t}/memory.tsv" "$C_0"
    while IFS=$'\t' read -r e ev pid name label proj session fp _ _ _ note; do
        [[ "$e" =~ ^[0-9]+$ ]] || continue
        n=$((n + 1))
        printf '  %s  %-8s %-38.38s %-18.18s %8s  %s\n' "$(date -r "$e" '+%b %d %H:%M' 2>/dev/null || date -d "@$e" '+%b %d %H:%M' 2>/dev/null)" \
            "$ev" "$(_agents_mem_what "$name" "$label")" "$proj" "$(_agents_mem_gb "${fp:-0}")" "$session"
        [[ "$ev" != escalate || -z "$note" || "$note" == - ]] || printf '  %s%14s %s%s\n' "$C_DIM" "" "$note" "$C_0"
    done < <(tail -n 8 "$AGENTS_DATA_DIR/memory.tsv" 2>/dev/null)
}

# _agents_mem_stops — "STOPS ESCALATIONS": how many runaways the guard stopped
# in the last 7 days (an escalation, which stopped the command that kept
# starting one, counts as a stop), and how many of those were escalations.
_agents_mem_stops() {
    local now
    _agents_now now
    LC_ALL=C awk -F '\t' -v cut=$((now - 7 * 86400)) '
        ($2 == "stop" || $2 == "escalate") && $1 + 0 >= cut { n++; if ($2 == "escalate") x++ }
        END { print n + 0, x + 0 }' "$AGENTS_DATA_DIR/memory.tsv"
}

# _agents_mem_mute_find NAME|PID — the program to mute: REPLY its identity,
# REPLY_LEVEL the footprint in KiB (RSS when larger) of its largest process
# now. A PID names its process's program. A NAME is an identity as `agents
# mem` shows it (node (server.js)), or the program alone (node), which names
# the largest process of that name, looked for among the 400 holding the most
# (one worth a mute is large). One that does not run is taken from its
# last warning in memory.tsv, at the size warned about: the notification
# names this command, and the process may have ended since. False when there
# is neither. REPLY_COUNT: how many processes among those 400 run as that
# identity now (an interpreter's label is its script's basename, so one
# identity can cover unrelated programs); 0 for one taken from memory.tsv.
_agents_mem_mute_find() {
    local snap all rows pid rss name label what id="" pids="" level=0 v n=0 byname=""
    REPLY_COUNT=0
    snap="$(agents_snapshot)"
    all="$(printf '%s\n' "$snap" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=0 -v screen=0 -v max=400)"
    if [[ "$1" =~ ^[0-9]+$ ]]; then
        rows="$(printf '%s\n' "$snap" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=0 -v screen=0 -v max=1 -v pids=" $1 ")"
    else
        rows="$all"
    fi
    while IFS=$'\t' read -r pid _ _ _ name label _; do
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        what="$name"; [[ "$label" == - || -z "$label" ]] || what="$name ($label)"
        if [[ "$1" =~ ^[0-9]+$ || "$what" == "$1" ]]; then id="$what"; break; fi
        [[ -n "$byname" || "$name" != "$1" ]] || byname="$what"
    done <<<"$rows"
    [[ -n "$id" ]] || id="$byname"
    if [[ -n "$id" ]]; then
        while IFS=$'\t' read -r pid _ rss _ name label _; do
            [[ "$pid" =~ ^[0-9]+$ ]] || continue
            what="$name"; [[ "$label" == - || -z "$label" ]] || what="$name ($label)"
            [[ "$what" == "$id" ]] || continue
            [[ $((n += 1)) -le 8 ]] || break
            pids+="$pid "
            [[ $rss -le $level ]] || level="$rss"
        done <<<"$rows"
        # shellcheck disable=SC2086  # one pid per word
        while IFS=$'\t' read -r _ v; do
            [[ ! "$v" =~ ^[0-9]+$ || $v -le $level ]] || level="$v"
        done <<<"$(_agents_mem_fp $pids)"
        while IFS=$'\t' read -r pid _ _ _ name label _; do
            [[ "$pid" =~ ^[0-9]+$ ]] || continue
            what="$name"; [[ "$label" == - || -z "$label" ]] || what="$name ($label)"
            [[ "$what" != "$id" ]] || REPLY_COUNT=$((REPLY_COUNT + 1))
        done <<<"$all"
    elif [[ ! "$1" =~ ^[0-9]+$ && -s "$AGENTS_DATA_DIR/memory.tsv" ]]; then
        IFS=$'\t' read -r id level <<<"$(_T="$1" LC_ALL=C awk -F '\t' '
            $2 == "warn" && $8 ~ /^[1-9][0-9]*$/ {
                w = ($5 == "-" || $5 == "") ? $4 : $4 " (" $5 ")"
                if (w == ENVIRON["_T"]) { id = w; fp = $8 } else if ($4 == ENVIRON["_T"] && id != ENVIRON["_T"]) { id = w; fp = $8 }
            }
            END { if (id != "") print id "\t" fp }' "$AGENTS_DATA_DIR/memory.tsv" 2>/dev/null)"
    fi
    [[ -n "$id" && "$level" =~ ^[1-9][0-9]{0,10}$ ]] || return 1
    REPLY="$id" REPLY_LEVEL="$level"
}

# _agents_mem_mute_ends USED IDLE UNTIL — REPLY: when a mute ends, in words.
_agents_mem_mute_ends() {
    local d
    if [[ $3 -gt 0 ]]; then
        _agents_strftime d '%b %d %H:%M' "$3"; REPLY="$d"
    elif [[ $2 -gt 0 ]]; then
        _agents_strftime d '%b %d' $(($1 + $2)); REPLY="$d, $(($2 / 86400)) days after it last applied"
    else
        REPLY="never"
    fi
}

# What the menu's clicks send (configs/swiftbar/agents.10s.sh). SwiftBar
# makes a shell command line of an action's parameters, so a program's name,
# which a process chose, never goes there as it is unless it is plain:
#   PID@START   the process a menu row listed; one that is gone, or whose
#               pid now names another process, is refused (_agents_pid_token)
#   --hex HEX   a name as the hex digits of its bytes (_agents_mem_unhex)
#   --notify    the result as a notification: a click has no terminal
#               (_agents_mem_told)

# _agents_mem_unhex HEX — REPLY: the text HEX spells, two hex digits a byte.
# False (REPLY empty) for anything else: an odd length, over 256 bytes, a
# digit that is none, or a control character (a NUL, a tab or a newline is
# never part of a name).
_agents_mem_unhex() {
    local h="${1:-}" i c out=""
    REPLY=""
    [[ -n "$h" && ${#h} -le 512 && $((${#h} % 2)) -eq 0 && "$h" =~ ^[0-9a-fA-F]+$ ]] || return 1
    for ((i = 0; i < ${#h}; i += 2)); do
        [[ $((16#${h:i:2})) -ge 32 && $((16#${h:i:2})) -ne 127 ]] || return 1
        printf -v c '%b' "\\x${h:i:2}"
        out+="$c"
    done
    REPLY="$out"
}

# _agents_mem_told FUNC [ARG...] — FUNC ARG…, and with --notify among ARG
# (taken out of them) the first line of what it said as a notification too.
_agents_mem_told() {
    local f="$1" a note="" out rc=0 args=()
    shift
    for a in "$@"; do if [[ "$a" == --notify ]]; then note=1; else args+=("$a"); fi; done
    if [[ -z "$note" ]]; then "$f" ${args[@]+"${args[@]}"}; return; fi
    out="$("$f" ${args[@]+"${args[@]}"} 2>&1)" || rc=$?
    if [[ -z "$out" ]]; then :; elif [[ $rc -eq 0 ]]; then printf '%s\n' "$out"; else printf '%s\n' "$out" >&2; fi
    out="${out%%$'\n'*}"; out="${out#agents: }"
    [[ -z "$out" ]] || AGENTS_NOTIFY=true _agents_notify "$(tr '[:lower:]' '[:upper:]' <<<"${out:0:1}")${out:1}"
    return $rc
}

# _agents_mem_mute NAME|PID[@START]|--hex HEX [--for DURATION|--forever] —
# `agents mem mute`: hold back the size warnings about that program, at the
# size it holds now (_agents_mem_mute_find). A second mute of the same
# program replaces the first, at the new size. A name given as --hex is
# always a name, never a PID.
_agents_mem_mute() {
    local u="usage: agents mem mute NAME|PID [--for 7d|--forever]"
    local target="" idle="$_AGENTS_MEM_MUTE_IDLE" til=0 span="" now id level out="" line n=0 word ends hex="" many
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --forever) idle=0 span="" ;;
            --for)     span="$(agents_parse_duration "${2:-}")" || { echo "$u" >&2; return 2; }
                       idle=0; shift ;;
            --hex)     [[ -z "$target" ]] && _agents_mem_unhex "${2:-}" && [[ ! "$REPLY" =~ ^[0-9]+$ ]] || { echo "$u" >&2; return 2; }
                       target="$REPLY" hex=1; shift ;;
            -*)        echo "$u" >&2; return 2 ;;
            *)         [[ -z "$target" ]] || { echo "$u" >&2; return 2; }
                       target="$1" ;;
        esac
        shift
    done
    [[ -n "$target" ]] || { echo "$u" >&2; return 2; }
    # A PID@START (a menu row's process): its pid, when it is still that one.
    if [[ -z "$hex" ]] && _agents_token "$target"; then
        _agents_pid_token target "$target" "$u" || return 1
    fi
    _agents_now now
    if ! _agents_mem_mute_find "$target"; then
        if [[ "$target" =~ ^[0-9]+$ ]]; then echo "agents: no process with pid $target" >&2
        else echo "agents: nothing named '$target' is among the processes holding the most memory, and the guard has not warned about it (agents mem lists them; a PID names any process)" >&2; fi
        return 1
    fi
    id="$REPLY" level="$REPLY_LEVEL" many="$REPLY_COUNT"
    [[ -z "$span" ]] || til=$((now + span))
    _agents_mem_mutes_lock || { _agents_mem_mutes_nolock; return 1; }
    _agents_mem_mutes_read "$now"
    while IFS= read -r line; do
        [[ -n "$line" && "${line%%$'\t'*}" != "$id" ]] || continue
        out+="$line"$'\n'; n=$((n + 1))
    done <<<"$_AGENTS_MEM_MUTES"
    if [[ $n -ge $_AGENTS_MEM_MUTE_MAX ]]; then
        _agents_mem_mutes_unlock
        echo "agents: $n programs are muted already (agents mem mutes, agents mem unmute NAME)" >&2
        return 1
    fi
    out+="$id"$'\t'"$level"$'\t'"$now"$'\t'"$now"$'\t'"$idle"$'\t'"$til"$'\n'
    if ! _agents_mem_mutes_write "$out"; then
        _agents_mem_mutes_unlock
        echo "agents: cannot write $AGENTS_RUN_DIR/memguard.mutes" >&2
        return 1
    fi
    _agents_mem_mutes_unlock
    _agents_mem_mute_word "$id"; word="$REPLY"
    _agents_mem_mute_ends "$now" "$idle" "$til"; ends="$REPLY"
    _agents_mem_mute_ceil "$level"
    echo "muted $id at $(_agents_mem_gb "$level"): no size warning about it under $(_agents_mem_gb "$REPLY") (ends: $ends)"
    echo "still on: its stop size, the growth warning, and every warning while memory pressure is critical (agents mem unmute $word)"
    [[ "$many" -le 1 ]] || echo "$many processes run as $id now: the mute covers each of them"
}

# _agents_mem_unmute NAME|--hex HEX|--all — `agents mem unmute`: drop the
# mute of that identity; with none of exactly that name, of every script of
# that program (node: node (a.js) and node (b.js)); --all, every mute. A name
# given as --hex (the menu's click) is that one identity and nothing else:
# never --all, never a program's other scripts.
_agents_mem_unmute() {
    local now line id out="" gone="" exact=0 all=""
    if [[ $# -eq 2 && "$1" == --hex ]] && _agents_mem_unhex "$2"; then
        set -- "$REPLY"; exact=1
    elif [[ $# -eq 1 && "$1" == --all ]]; then
        all=1
    elif [[ $# -ne 1 || -z "$1" || "$1" == -* ]]; then
        echo "usage: agents mem unmute NAME|--all" >&2; return 2
    fi
    _agents_now now
    _agents_mem_mutes_lock || { _agents_mem_mutes_nolock; return 1; }
    _agents_mem_mutes_read "$now"
    [[ $'\n'"$_AGENTS_MEM_MUTES" != *$'\n'"$1"$'\t'* ]] || exact=1
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        id="${line%%$'\t'*}"
        if [[ -n "$all" || "$id" == "$1" ]] || [[ $exact == 0 && "$id" == "$1 ("*")" ]]; then
            gone+="$id"$'\n'
        else
            out+="$line"$'\n'
        fi
    done <<<"$_AGENTS_MEM_MUTES"
    if [[ -n "$gone" || $_AGENTS_MEM_MUTES_STALE == 1 ]] && ! _agents_mem_mutes_write "$out"; then
        _agents_mem_mutes_unlock
        echo "agents: cannot write $AGENTS_RUN_DIR/memguard.mutes" >&2
        return 1
    fi
    _agents_mem_mutes_unlock
    if [[ -z "$gone" ]]; then
        if [[ -n "$all" ]]; then echo "nothing is muted"; return 0; fi
        echo "agents: no mute for '$1' (agents mem mutes)" >&2
        return 1
    fi
    while IFS= read -r id; do [[ -z "$id" ]] || echo "unmuted $id"; done <<<"$gone"
}

# _agents_mem_mutes_list — `agents mem mutes`: each mute that holds, with the
# size it was made at, the size past which the guard speaks again and when
# it ends; then AGENTS_MEM_IGNORE.
_agents_mem_mutes_list() {
    local now id lv used idle til ceil n=0
    _agents_now now
    _agents_mem_mutes_read "$now"
    while IFS=$'\t' read -r id lv _ used idle til; do
        [[ -n "$id" ]] || continue
        [[ $((n += 1)) -gt 1 ]] || printf '%s%-36s %9s %12s  %s%s\n' "${C_DIM:-}" PROGRAM "MUTED AT" "SPEAKS PAST" ENDS "${C_0:-}"
        _agents_mem_mute_ceil "$lv"; ceil="$REPLY"
        _agents_mem_mute_ends "$used" "$idle" "$til"
        printf '%-36s %9s %12s  %s\n' "$id" "$(_agents_mem_gb "$lv")" "$(_agents_mem_gb "$ceil")" "$REPLY"
    done <<<"$_AGENTS_MEM_MUTES"
    [[ -z "${AGENTS_MEM_IGNORE:-}" ]] || echo "never warned about for its size (AGENTS_MEM_IGNORE): $AGENTS_MEM_IGNORE"
    [[ $n -gt 0 || -n "${AGENTS_MEM_IGNORE:-}" ]] || echo "nothing is muted (agents mem mute NAME|PID)"
}

# agents_mem [show|status|check [-n]|guard|log [N]|restart|mute …|unmute …|mutes] —
# `agents mem` (status is show's other name). The view fails, after what it
# could read, where the process table cannot be read: its list would be empty.
agents_mem() {
    local a
    case "${1:-show}" in
        show|status|mutes|guard|restart)
                a="${1:-show}"; [[ $# -eq 0 ]] || shift
                _agents_no_args "agents mem $a" "$@" || return
                set -- "$a" ;;
        log)    [[ $# -le 2 ]] || { echo "usage: agents mem log [N]" >&2; return 2; } ;;
    esac
    case "${1:-show}" in
        show|status)
                _agents_mem_show || return
                _agents_mem_ps_ok && return 0
                echo "agents: cannot read the process table (is ps blocked by a sandbox?): no process is listed" >&2
                return 1 ;;
        mute)   shift; _agents_mem_told _agents_mem_mute "$@" ;;
        unmute) shift; _agents_mem_told _agents_mem_unmute "$@" ;;
        mutes)  _agents_mem_mutes_list ;;
        check)  shift
                for a in "$@"; do
                    case "$a" in
                        -n|--dry-run) AGENTS_DRY_RUN=true ;;
                        *) echo "usage: agents mem check [-n]" >&2; return 2 ;;
                    esac
                done
                local out
                out="$(agents_mem_tick)" || return 1
                printf '%s\n' "${out:-nothing past the limits of the guard}" ;;
        guard)  _agents_mem_guard_loop ;;
        log)    [[ -z "${2:-}" || "$2" =~ ^[1-9][0-9]*$ ]] || { echo "usage: agents mem log [N]" >&2; return 2; }
                [[ -s "$AGENTS_DATA_DIR/memory.tsv" ]] || { echo "no memory incidents recorded"; return 0; }
                tail -n "${2:-20}" "$AGENTS_DATA_DIR/memory.tsv" ;;
        restart)
                [[ -f "$(_agents_mem_unit)" ]] \
                    || { echo "agents: the memory guard is not installed: tuidev install --pack monitoring" >&2; return 1; }
                if [[ "$OSTYPE" != darwin* ]]; then
                    systemctl --user restart tuidev-memguard.service \
                        || { echo "agents: systemd did not restart it; run 'agents mem guard' in a tmux pane" >&2; return 1; }
                    return 0
                fi
                launchctl bootstrap "gui/$UID" "$HOME/Library/LaunchAgents/$AGENTS_MEM_LABEL.plist" 2>/dev/null || true
                launchctl kickstart -k "gui/$UID/$AGENTS_MEM_LABEL" ;;
        *)      echo "usage: agents mem [status|check [-n]|guard|log [N]|restart|mute NAME|PID [--for 7d|--forever]|unmute NAME|--all|mutes]" >&2; return 2 ;;
    esac
}
