# shellcheck shell=bash
# lib/agents/util.sh — small helpers the other modules share.
#
# Owns: running the awk programs in awk/, durations, --since windows and
#   clock times, a word of a line, a word quoted for /bin/sh, the PID@START
#   token, a command with a timeout or in the background, and the state
#   files in the run and data directories: lock directories, epoch stamps,
#   replacing or removing a file safely.
# Uses: _AGENTS_AWK_DIR (set by bin/agents); snapshot.sh (_agents_start) for
#   a lock's or a state file's holder.
# Public: _AGENTS_TOKEN_RE, _agents_token, _agents_awk, _agents_awk_eval,
#   _agents_no_args, agents_parse_duration, _agents_window, _agents_now, _agents_clock,
#   _agents_strftime, _agents_field, _agents_quote, _agents_timeout, _agents_bg,
#   _agents_bg_wait, _agents_detach, _agents_lock, _agents_unlock,
#   _agents_holder_check, _agents_mypid, _AGENTS_MINUTE_DUE, _agents_stamp_age, _agents_replace,
#   _agents_rm_if_same, _agents_path_insert, _agents_path_is_minimal, _agents_ensure_path.

# A process named across time: PID@START, START being its start time as
# snapshot.sh records it (ps's lstart, spaces as underscores), so a pid
# that now names another process is told apart. The one pattern for it:
# matched with [[ WORD =~ $_AGENTS_TOKEN_RE ]], BASH_REMATCH[1] is the pid
# and [3] the start, empty for a bare PID.
_AGENTS_TOKEN_RE='^([0-9]+)(@([A-Za-z0-9_:]+))?$'

# _agents_token WORD — true when WORD is a PID@START (a bare PID is not),
# with BASH_REMATCH set as above.
_agents_token() { [[ "${1:-}" =~ $_AGENTS_TOKEN_RE && -n "${BASH_REMATCH[3]}" ]]; }

# _agents_awk "FILE..." [AWK_OPTION...] — awk, under LC_ALL=C, running the
# concatenation of awk/FILE.awk... (the shared lib_*.awk first, then the
# program) over stdin. The options (-F, -v) go before the program.
_agents_awk() {
    local f names files=()
    IFS=' ' read -r -a names <<<"$1"
    for f in "${names[@]}"; do files+=(-f "$_AGENTS_AWK_DIR/$f.awk"); done
    shift
    LC_ALL=C awk "$@" "${files[@]}"
}

# _agents_awk_eval "FILE..." PROGRAM [AWK_OPTION...] — the same, with a
# one-line PROGRAM given as text (agents_secs; the tests' probes).
_agents_awk_eval() {
    _agents_awk "$1" "${@:3}" -f /dev/fd/3 3<<<"$2"
}

# _agents_no_args WHAT [ARG...] — for a command that takes no argument, WHAT
# as typed ("agents stale", "agents mem mutes"): false (2), with one line
# naming the first ARG and the command's own help, when it was given one.
_agents_no_args() {
    local what="$1" help
    shift
    [[ $# -gt 0 ]] || return 0
    help="${what#agents }"
    help="agents ${help%% *} --help"
    [[ "$what" != agents ]] || help="agents --help"
    case "$1" in
        -?*) echo "$what: unknown option $1 ($help)" >&2 ;;
        *)   echo "$what: unexpected argument '$1' ($help)" >&2 ;;
    esac
    return 2
}

# agents_parse_duration 30m|2h|1h30m|90s|1d — seconds; non-zero on bad input.
agents_parse_duration() {
    local s="$1" total=0 n unit
    [[ "$s" =~ ^([0-9]+[smhd])+$ ]] || return 1
    while [[ -n "$s" ]]; do
        [[ "$s" =~ ^([0-9]+)([smhd])(.*)$ ]] || return 1
        n=$((10#${BASH_REMATCH[1]})); unit="${BASH_REMATCH[2]}"; s="${BASH_REMATCH[3]}"
        case "$unit" in
            m) n=$((n * 60)) ;;
            h) n=$((n * 3600)) ;;
            d) n=$((n * 86400)) ;;
        esac
        total=$((total + n))
    done
    [[ $total -gt 0 ]] || return 1
    echo "$total"
}

# _agents_window SINCE [NOW] — set the caller's start, now, off and period
# (declare them local) for a --since window: a duration back from now (24h,
# 7d, 30m) or today (since local midnight). The window is [start, now]; the
# one before it is [start - period, now - period) (for today: yesterday up to
# this time of day); off is the UTC offset in seconds. NOW (epoch) is the
# clock to use instead of a fresh one, and off is then its own (date -d @NOW
# on GNU and BusyBox, -r on BSD). False on any other SINCE.
# shellcheck disable=SC2034  # it sets the caller's variables
_agents_window() {
    local z secs
    if [[ "${2:-}" =~ ^[0-9]+$ ]]; then
        now=$2
        _agents_strftime z %z "$now"
        [[ -n "$z" ]] || z="$(date +%z)"
    else
        _agents_strftime z '%s %z'
        read -r now z <<<"$z"
    fi
    off=0
    if [[ "$z" =~ ^([+-])([0-9][0-9])([0-9][0-9])$ ]]; then
        off=$(( 10#${BASH_REMATCH[2]} * 3600 + 10#${BASH_REMATCH[3]} * 60 ))
        [[ "${BASH_REMATCH[1]}" == + ]] || off=$((-off))
    fi
    if [[ "$1" == today ]]; then
        start=$(( now - (now + off) % 86400 )); period=86400
    elif secs="$(agents_parse_duration "$1")"; then
        start=$((now - secs)); period=$secs
    else
        return 1
    fi
}

# _agents_timeout SECS CMD... — run CMD (stdin from /dev/null), killing it
# after SECS with every process it started: 124 then, as coreutils' timeout
# says (macOS has none). Job control (set -m, in a subshell) gives CMD and
# the watcher a process group each, so a kill reaches grandchildren that
# would otherwise hold a $( ) pipe open, and the watcher's sleep goes with
# it when CMD finishes first (errexit off, so nothing skips that). `wait`
# is silenced: bash 3.2 reports a killed job on stderr.
_agents_timeout() {
    local secs="$1"; shift
    (
        # The subshell's own stderr is closed, and CMD gets the caller's back
        # (fd 9): under load bash writes "child setpgid (N to N): Operation not
        # permitted" when a job it starts wins the race for its process group,
        # and that line would pass for something CMD said.
        exec 9>&2 2>/dev/null
        set +e -m
        "$@" </dev/null 2>&9 9>&- &
        pid=$!
        ( sleep "$secs"; kill -TERM -- "-$pid" ) >/dev/null 2>&1 9>&- &
        watcher=$!
        wait "$pid" 2>/dev/null; rc=$?
        # The watcher gone means it fired: CMD was killed for taking too long.
        kill -TERM -- "-$watcher" 2>/dev/null || [[ $rc -lt 128 ]] || rc=124
        # A watcher that has just fired may still be alive for that kill to
        # reach; CMD ended by SIGTERM (143) is the cut-off all the same.
        [[ $rc -ne 143 ]] || rc=124
        exit "$rc"
    )
}

# _agents_bg FD CMD... — start CMD now, in the background, for
# _agents_bg_wait FD to collect later: a process substitution on file
# descriptor FD (5 to 9), so nothing touches the disk. A slow probe (lsof,
# pmset) then runs while ps does. CMD's exit status follows its output.
_agents_bg() {
    local fd="$1"; shift
    [[ "$fd" =~ ^[5-9]$ ]] || return 2
    eval "exec $fd< <(\"\$@\"; printf '\\n%s\\n' \"\$?\")"
}

# _agents_bg_wait VAR FD — wait for what _agents_bg started on FD and close
# it: VAR gets its output (trailing newlines dropped, as $( ) drops them),
# and its exit status is returned.
_agents_bg_wait() {
    local _out="" _rc
    IFS= read -r -d "" _out <&"$2" || true    # it reads to the end: always false
    eval "exec $2<&-"
    _out="${_out%$'\n'}"
    _rc="${_out##*$'\n'}"
    _out="${_out%$'\n'*}"
    while [[ "$_out" == *$'\n' ]]; do _out="${_out%$'\n'}"; done
    printf -v "$1" '%s' "$_out"
    [[ "$_rc" =~ ^[0-9]+$ ]] || _rc=1
    return "$_rc"
}

# _agents_detach CMD... — run CMD in the background, immune to hangups, with
# no terminal, and forget it (no job to wait for). Its pid is in $!.
_agents_detach() {
    ( trap '' HUP; "$@" ) </dev/null >/dev/null 2>&1 &
    disown $! 2>/dev/null
}

# _agents_lock_hold DIR — make DIR/holder, "PID START" of this shell (its
# start time from _agents_start; "-" when ps can't tell), only if there is
# none: true for the one run that made it, with that text in REPLY. bash
# makes it itself under noclobber (O_EXCL).
_agents_lock_hold() {
    local me start rc=0
    _agents_mypid me
    start="$(_agents_start "$me")"
    REPLY="$me ${start:--}"
    set -C
    { printf '%s\n' "$REPLY" > "$1/holder"; } 2>/dev/null || rc=1
    set +C
    return "$rc"
}

# _agents_lock DIR [TRIES [PAUSE]] — take the lock DIR, trying TRIES times
# (default 1), PAUSE seconds apart (default 0.1). A run holds it once it has
# made the directory and its DIR/holder (_agents_lock_hold): mkdir alone does
# not decide, because the mkdir of uutils coreutils (Ubuntu from 25.10) can
# succeed for two runs at once. The first failed try takes a held
# lock over only when its holder is gone (_agents_holder_check: the pid ended,
# or names another process now), however long it has held it; only a lock
# whose holder can't be told (no holder file, no start time to check) is
# taken over by age, once older than a minute. False when it could not be
# had; _agents_unlock DIR releases it.
_agents_lock() {
    local lock="$1" tries="${2:-1}" pause="${3:-0.1}" i=0 me
    until mkdir "$lock" 2>/dev/null && _agents_lock_hold "$lock"; do
        if [[ $i -eq 0 ]] && _agents_lock_takeover "$lock"; then i=1; continue; fi
        i=$((i + 1))
        [[ $i -lt $tries ]] || return 1
        sleep "$pause" 2>/dev/null || sleep 1
    done
    me="$REPLY"
    _AGENTS_LOCKS="${_AGENTS_LOCKS:-}$lock"$'\t'"$me"$'\n'
}

# _agents_unlock DIR — release a lock this shell took, only while it is still
# its own (the holder file says so): never one another run took over since.
_agents_unlock() {
    local lock="$1" line mine="" keep="" h=""
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        if [[ "${line%%$'\t'*}" == "$lock" ]]; then mine="${line#*$'\t'}"; else keep+="$line"$'\n'; fi
    done <<<"${_AGENTS_LOCKS:-}"
    _AGENTS_LOCKS="$keep"
    [[ -z "$mine" ]] || { read -r h < "$lock/holder"; } 2>/dev/null
    if [[ -n "$mine" && "$h" == "$mine" ]]; then
        rm -f "$lock/holder"; rmdir "$lock" 2>/dev/null
    fi
    return 0
}

# _agents_lock_takeover DIR — remove the held lock DIR when its holder is
# gone (or, unknown, the lock is older than a minute). Of two runs that found
# the same dead holder, only the one that renames its holder file goes on.
_agents_lock_takeover() {
    local lock="$1" h="" pid="" start="" moved
    { read -r h < "$lock/holder"; } 2>/dev/null
    read -r pid start _ <<<"$h"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
        _agents_holder_check "" "" "$pid" "$start"
        case $? in
            0) return 1 ;;
            2) [[ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]] || return 1 ;;
        esac
    else
        [[ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]] || return 1
        # A run killed between writing its holder file and renaming it left
        # only the half-written one: without this the lock could never be
        # removed, and never taken again.
        rm -f "$lock"/holder.* 2>/dev/null
    fi
    if [[ -n "$h" ]]; then
        moved="$lock/holder.$$.$RANDOM"
        mv "$lock/holder" "$moved" 2>/dev/null || return 1
        if [[ "$(cat "$moved" 2>/dev/null)" != "$h" ]]; then
            mv "$moved" "$lock/holder" 2>/dev/null; return 1   # a new holder's: give it back
        fi
        rm -f "$moved"
    fi
    rmdir "$lock" 2>/dev/null
}

# _agents_holder_check FILE CONTENT PID START — is PID, which the state file
# FILE (holding CONTENT) records with start time START, still that process?
# 0: yes, its start time matches. 1: no: kill -0 says "No such process", it
# is a zombie, or the pid now names a process with another start time (a
# reused pid); FILE
# (unless "") is removed if it still holds CONTENT. 2: it exists, but START
# is unknown ("-") or ps can't tell (a permission error, EPERM, also proves
# nothing).
_agents_holder_check() {
    local file="$1" content="$2" pid="$3" start="$4" err now=""
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
        # A live holder, the usual case, costs one ps: _agents_start answers
        # nothing for a pid that is gone or a zombie, and when ps can't tell.
        [[ -z "$start" || "$start" == - ]] || now="$(_agents_start "$pid" 2>/dev/null)"
        [[ -n "$now" && "$now" == "$start" ]] && return 0
        if [[ -z "$now" ]]; then
            { ! err="$(kill -0 "$pid" 2>&1)" && [[ "$err" == *"No such process"* ]]; } || _agents_zombie "$pid" || return 2
        fi
    fi
    [[ -z "$file" ]] || _agents_rm_if_same "$file" "$content"
    return 1
}

# _agents_mypid VAR — set VAR to this shell's own pid, in a subshell too:
# $BASHPID, or in bash 3.2 (where a subshell's $$ is its parent's) the parent
# pid of a child it execs.
_agents_mypid() {
    if [[ ${BASH_VERSINFO[0]} -ge 4 ]]; then
        printf -v "$1" '%s' "$BASHPID"
    else
        # shellcheck disable=SC2016  # expanded by sh
        printf -v "$1" '%s' "$(exec sh -c 'echo "$PPID"')"
    fi
}

# _AGENTS_MINUTE_DUE — when a once-a-minute job (agents sample, auto-reap) is
# due again: 55 s after the last. The menu bar's backstop is a 60 s timer, and
# its whole-second clock reads land either side of the minute: at 60 a job
# would wait for every other refresh.
_AGENTS_MINUTE_DUE=55

# _agents_stamp_age VAR FILE NOW — set VAR to the seconds from the epoch on
# FILE's first line to NOW; NOW itself when FILE is missing or damaged (the
# stamp then counts as long ago).
_agents_stamp_age() {
    local _stamp=""
    [[ -r "$2" ]] && read -r _stamp < "$2"
    [[ "$_stamp" =~ ^[0-9]+$ ]] || _stamp=0
    printf -v "$1" '%s' "$(( $3 - _stamp ))"
}

# _agents_commas WORD... — the words joined by commas (a pid list for lsof or ps).
_agents_commas() {
    local out
    printf -v out '%s,' "$@"
    printf '%s' "${out%,}"
}

# _agents_replace FILE TEXT — FILE now holds TEXT (and a newline): written
# beside it and renamed over it, so a reader never sees half of it.
_agents_replace() {
    { printf '%s\n' "$2" > "$1.$$"; } 2>/dev/null && mv -f "$1.$$" "$1" && return 0
    rm -f "$1.$$"
    return 1
}

# _agents_rm_if_same FILE CONTENT — remove FILE only if it still holds CONTENT,
# so a reader never deletes a state file another `agents` just rewrote.
_agents_rm_if_same() {
    local now=""
    [[ -f "$1" ]] && now="$(cat "$1" 2>/dev/null)"
    [[ "$now" == "$2" ]] && rm -f "$1"
    return 0
}

# _agents_now VAR — set VAR to the epoch: the one clock of the `agents tsv`
# refresh this runs in (_AGENTS_CLOCK, a local of agents_tsv: never exported,
# never read from the environment), else a test's fixed AGENTS_NOW (only with
# AGENTS_TESTING), else date's.
_agents_now() {
    local t="${_AGENTS_CLOCK:-}"
    [[ -n "$t" || -z "${AGENTS_TESTING:-}" ]] || t="${AGENTS_NOW:-}"
    [[ -n "$t" ]] || _agents_strftime t %s
    printf -v "$1" '%s' "$t"
}

# _agents_strftime VAR FORMAT [EPOCH] — set VAR to what `date +FORMAT` prints
# for EPOCH (default: now). bash 4.2+ formats it itself (printf %()T, the same
# strftime), with no date process: a menu refresh asked date six times. Else,
# and under the test harness (AGENTS_TESTING: its tests stop the clock with
# a date function), date: -d @EPOCH on GNU and BusyBox, -r on BSD.
_agents_strftime() {
    if [[ -z "${AGENTS_TESTING:-}" ]] && (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2) )); then
        printf -v "$1" "%($2)T" "${3:--1}"
        return 0
    fi
    local _d
    if [[ -n "${3:-}" ]]; then
        _d="$(date -d "@$3" "+$2" 2>/dev/null || date -r "$3" "+$2" 2>/dev/null)"
    else
        _d="$(date "+$2")"
    fi
    printf -v "$1" '%s' "$_d"
}

# _agents_quote WORD — WORD as one single-quoted /bin/sh word.
_agents_quote() { local sq="'" r="'\\''"; printf "'%s'" "${1//$sq/$r}"; }

_agents_field() { local a; read -r -a a <<<"$2"; echo "${a[$1 - 1]}"; }   # N WORDS
_agents_clock() { date -r "$1" +%H:%M 2>/dev/null || date -d "@$1" +%H:%M 2>/dev/null; }

# _agents_no_desktop_login — true on macOS when this account has no desktop
# session (an SSH-only login): launchd has no gui domain, so a LaunchAgent
# can't be started now and waits for the next login. Asked once a run
# (_AGENTS_NOGUI); the same test as health_check.sh's no_desktop_login.
_agents_no_desktop_login() {
    local out
    if [[ -z "${_AGENTS_NOGUI:-}" ]]; then
        _AGENTS_NOGUI=false
        if [[ "${OSTYPE:-}" == darwin* ]] && command -v launchctl >/dev/null 2>&1; then
            # launchd's two answers for a gui domain that is not there (the second on newer macOS).
            out="$(launchctl print "gui/$UID" 2>&1 >/dev/null)" || true
            case "$out" in
                *"Could not find domain"*|*"Domain does not support specified action"*) _AGENTS_NOGUI=true ;;
            esac
        fi
    fi
    [[ "$_AGENTS_NOGUI" == true ]]
}
_AGENTS_NO_GUI_WHY="no desktop login for this account (SSH?): launchd starts it at your next login"

# _agents_path_insert VAR ADD TIER — insert ADD into the colon-separated PATH
# held in variable VAR right before the first entry at or below TIER
# (`local` > `cargo` > `brew-bin` > `brew-sbin` > `usr-local` > `usr-sbin` >
# system dirs), or at the end when none is present. No-op if ADD (ignoring
# trailing slashes) is already present; skips empty segments and never emits a
# leading colon. Zero forks, bash 3.2-safe.
_agents_path_insert() {
    local _ap_v="$1" _ap_add="$2" _ap_tier="$3" _ap_rest _ap_part _ap_norm _ap_an _ap_pre="" _ap_post="" _ap_split=0
    _ap_rest="${!_ap_v:-}"
    [[ -n "$_ap_add" ]] || return 0
    _ap_an="$_ap_add"
    while [[ "$_ap_an" == ?*/ ]]; do _ap_an="${_ap_an%/}"; done
    while [[ -n "$_ap_rest" ]]; do
        case "$_ap_rest" in
            *:*) _ap_part="${_ap_rest%%:*}"; _ap_rest="${_ap_rest#*:}" ;;
            *)   _ap_part="$_ap_rest"; _ap_rest="" ;;
        esac
        [[ -n "$_ap_part" ]] || continue
        _ap_norm="$_ap_part"
        while [[ "$_ap_norm" == ?*/ ]]; do _ap_norm="${_ap_norm%/}"; done
        [[ "$_ap_norm" != "$_ap_an" ]] || return 0
        if [[ $_ap_split -eq 0 ]]; then
            case "$_ap_norm" in
                "$HOME/.cargo/bin")
                    [[ "$_ap_tier" == local ]] && _ap_split=1 ;;
                /opt/homebrew/bin|/home/linuxbrew/.linuxbrew/bin|"$HOME/.linuxbrew/bin")
                    case "$_ap_tier" in local|cargo) _ap_split=1 ;; esac ;;
                /opt/homebrew/sbin|/home/linuxbrew/.linuxbrew/sbin|"$HOME/.linuxbrew/sbin")
                    case "$_ap_tier" in local|cargo|brew-bin) _ap_split=1 ;; esac ;;
                /usr/local/bin)
                    case "$_ap_tier" in local|cargo|brew-bin|brew-sbin) _ap_split=1 ;; esac ;;
                /usr/local/sbin)
                    case "$_ap_tier" in local|cargo|brew-bin|brew-sbin|usr-local) _ap_split=1 ;; esac ;;
                /System/Cryptexes/App/usr/bin|/usr/bin|/bin|/usr/sbin|/sbin)
                    _ap_split=1 ;;
            esac
        fi
        if [[ $_ap_split -eq 0 ]]; then _ap_pre+="${_ap_pre:+:}$_ap_part"
        else _ap_post+="${_ap_post:+:}$_ap_part"; fi
    done
    if [[ -n "$_ap_pre" && -n "$_ap_post" ]]; then printf -v "$_ap_v" '%s:%s:%s' "$_ap_pre" "$_ap_add" "$_ap_post"
    elif [[ -n "$_ap_post" ]]; then printf -v "$_ap_v" '%s:%s' "$_ap_add" "$_ap_post"
    elif [[ -n "$_ap_pre" ]]; then printf -v "$_ap_v" '%s:%s' "$_ap_pre" "$_ap_add"
    else printf -v "$_ap_v" '%s' "$_ap_add"
    fi
}

# _agents_path_is_minimal PATH — true when every non-empty segment of PATH is
# a stock OS/system directory (launchd, systemd, non-login sshd, /etc/paths),
# or when PATH is empty.
_agents_path_is_minimal() {
    local _ap_rest="$1" _ap_part _ap_norm
    while [[ -n "$_ap_rest" ]]; do
        case "$_ap_rest" in
            *:*) _ap_part="${_ap_rest%%:*}"; _ap_rest="${_ap_rest#*:}" ;;
            *)   _ap_part="$_ap_rest"; _ap_rest="" ;;
        esac
        [[ -n "$_ap_part" ]] || continue
        _ap_norm="$_ap_part"
        while [[ "$_ap_norm" == ?*/ ]]; do _ap_norm="${_ap_norm%/}"; done
        case "$_ap_norm" in
            /System/Cryptexes/App/usr/bin|/usr/local/bin|/usr/local/sbin|/usr/bin|/bin|/usr/sbin|/sbin|/usr/local/games|/usr/games) ;;
            *) return 1 ;;
        esac
    done
    return 0
}

# _agents_ensure_path — when `agents` runs directly under a minimal system
# PATH (SwiftBar menu clicks, non-login SSH from `map`/`board`, launchd/systemd),
# insert ~/.local/bin and existing user/Homebrew prefixes ahead of system dirs.
# Leaves custom/caller/test PATHs and AGENTS_TESTING runs untouched.
_agents_ensure_path() {
    [[ -z "${AGENTS_TESTING:-}" ]] || return 0
    _agents_path_is_minimal "${PATH:-}" || return 0
    local p="${PATH:-}" d
    [[ -n "${p//:/}" ]] || p="/usr/bin:/bin:/usr/sbin:/sbin"
    _agents_path_insert p "$HOME/.local/bin" local
    [[ ! -d "$HOME/.cargo/bin" ]] || _agents_path_insert p "$HOME/.cargo/bin" cargo
    for d in /opt/homebrew/bin /home/linuxbrew/.linuxbrew/bin "$HOME/.linuxbrew/bin"; do
        [[ ! -d "$d" ]] || _agents_path_insert p "$d" brew-bin
    done
    for d in /opt/homebrew/sbin /home/linuxbrew/.linuxbrew/sbin "$HOME/.linuxbrew/sbin"; do
        [[ ! -d "$d" ]] || _agents_path_insert p "$d" brew-sbin
    done
    [[ ! -d /usr/local/bin ]] || _agents_path_insert p /usr/local/bin usr-local
    [[ ! -d /usr/local/sbin ]] || _agents_path_insert p /usr/local/sbin usr-sbin
    export PATH="$p"
}
