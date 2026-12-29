# shellcheck shell=bash
# lib/agents/snapshot.sh — what runs right now, read once per run.
#
# Owns: the ps snapshot, a process's start time, listening ports, working
#   directories, the pids never flagged stale (launchd jobs, systemd
#   services, our own keep-awake holder), the listener plan (which processes
#   lsof can leave out), and agents_collect, the full record set every view
#   starts from.
# Uses: config.sh, util.sh, classify.sh (agents_classify, agents_enrich),
#   watched.sh (_agents_watched, _agents_watch_info), awake.sh
#   (_agents_awake_pid), runs.sh (_agents_runs_feed), where.sh
#   (_agents_tmux_up, _agents_panes).
# Public: agents_snapshot, agents_collect, agents_secs, _agents_start,
#   _agents_cwds, _agents_proc_paths, _agents_rex_env_raw,
#   _agents_rex_env_parse, _agents_rex_panes.

# One line per process: pid ppid uid user %cpu rss(KiB) cputime etime
# lstart(5 words) args. BSD option syntax, which macOS and procps both take.
agents_snapshot() {
    LC_ALL=C ps axww -o pid=,ppid=,uid=,user=,pcpu=,rss=,time=,etime=,lstart=,args= 2>/dev/null
}

# agents_secs TIME — [DD-][HH:]MM:SS[.cc] to whole seconds.
# shellcheck disable=SC2016  # awk source
agents_secs() { printf '%s\n' "$1" | _agents_awk_eval lib_proc '{ print secs($1) }'; }

# _agents_start PID — the process's start time as one token, or nothing when
# it is gone. A zombie counts as gone: it has exited and only waits for its
# parent to reap it, which a container's init may do late.
# One ps, read by bash: it runs for every lock and state file.
_agents_start() {
    local st a b c d e
    read -r st a b c d e _ <<<"$(LC_ALL=C ps -o stat=,lstart= -p "$1" 2>/dev/null)"
    [[ -n "$e" && "$st" != Z* ]] && printf '%s_%s_%s_%s_%s\n' "$a" "$b" "$c" "$d" "$e"
    return 0
}

# _agents_zombie PID — succeeds when PID has exited but is not yet reaped
# (kill -0 still finds it).
_agents_zombie() {
    local st
    read -r st _ <<<"$(LC_ALL=C ps -o stat= -p "$1" 2>/dev/null)"
    [[ "$st" == Z* ]]
}

# _agents_listeners [--skip "PID…" | --only PID,…] — "pid port" for every
# TCP listener we can see (our own processes, unprivileged). Fails when they
# could not be listed (no lsof or ss, or it failed): "no ports found" then is
# not "no ports" (agents_collect's probe row). lsof exits 1 with no output
# when nothing listens; an error also says so on stderr. --skip leaves those
# processes out, --only asks about those alone (agents_collect's listener
# plan); ss, which lists every socket at once, ignores both.
_agents_listeners() {
    local out rc=0 sel=()
    case "${1:-}" in
        --skip) [[ -z "${2:-}" ]] || sel=(-p "^${2// /,^}") ;;
        --only) sel=(-a -p "${2:-}") ;;
    esac
    if command -v lsof >/dev/null 2>&1; then
        out="$(lsof -b -w -nP "${sel[@]}" -iTCP -sTCP:LISTEN -Fpn 2>&1)" || rc=$?
        printf '%s\n' "$out" | awk '
            /^p/ { p = substr($0, 2) }
            /^n/ { port = $0; sub(/.*:/, "", port); if (!seen[p " " port]++) print p " " port }'
        [[ $rc -eq 0 || -z "$out" ]]
    elif command -v ss >/dev/null 2>&1; then
        out="$(ss -Hltnp 2>/dev/null)" || return 1
        printf '%s\n' "$out" | awk '{
            port = $4; sub(/.*:/, "", port); s = $0
            while (match(s, /pid=[0-9]+/)) { print substr(s, RSTART + 4, RLENGTH - 4) " " port; s = substr(s, RSTART + RLENGTH) } }'
    else
        return 1
    fi
}

# _agents_cwds [--stdout] PID... — "pid<TAB>cwd" lines. With --stdout, each
# one's stdout too, from the same lsof: then every line is
# "pid<TAB>path<TAB>cwd|1" (agents_enrich reads both forms).
_agents_cwds() {
    if [[ "${1:-}" == --stdout ]]; then shift; _agents_proc_paths cwd,1 "$@"; else _agents_proc_paths cwd "$@"; fi
}

# A refresh asks for the cwds of nearly the same processes as the one before
# (the sessions, the stale trees, the commands still running), and lsof takes
# as long for one pid as for ten. So agents_collect starts the lookup early,
# alongside ps, for the pids the last run asked about (cwd.hint in the run
# dir), and afterwards asks only about the new ones. Every answer is still
# this run's: the hint only says which pids to ask about. Where /proc answers
# at once (Linux), there is nothing to start early.

# _agents_cwd_prefetch FD [--stdout] — start that early lookup on FD (as
# _agents_bg), and set the caller's hint to the pids it asks about
# (" pid pid "); false, with hint empty, when there is none to make.
_agents_cwd_prefetch() {
    local fd="$1" h=""
    shift
    hint=""
    [[ ! -d /proc/self/fd && -f "$AGENTS_RUN_DIR/cwd.hint" ]] || return 1
    { read -r h < "$AGENTS_RUN_DIR/cwd.hint"; } 2>/dev/null || true
    [[ "$h" =~ ^[0-9]+( [0-9]+)*$ ]] || return 1
    # shellcheck disable=SC2086  # one pid per word
    _agents_bg "$fd" _agents_cwds "$@" $h
    hint=" $h "
}

# _agents_cwds_hinted VAR FD HINT [--stdout] PID... — set VAR to what
# _agents_cwds would print for PID...: the early lookup's lines (on FD, for
# the pids in HINT; "" when none was started) for the pids it asked about,
# and one lookup now for the rest. PID... become the next run's hint (a plain
# write: a reader that catches it half-written only asks again).
_agents_cwds_hinted() {
    local _var="$1" fd="$2" hint="$3" so="" pre="" line p want=" " rest=() out=""
    shift 3
    [[ "${1:-}" == --stdout ]] && { so=--stdout; shift; }
    if [[ -n "$hint" ]]; then
        _agents_bg_wait pre "$fd" || true
        for p in "$@"; do if [[ "$hint" == *" $p "* ]]; then want+="$p "; else rest+=("$p"); fi; done
        while IFS= read -r line; do
            [[ -n "$line" && "$want" == *" ${line%%$'\t'*} "* ]] && out+="$line"$'\n'
        done <<<"$pre"
    else
        rest=("$@")
    fi
    [[ ${#rest[@]} -eq 0 ]] || out+="$(_agents_cwds $so "${rest[@]}")"
    if [[ -d "$AGENTS_RUN_DIR" && ! -d /proc/self/fd ]]; then
        { printf '%s\n' "$*" > "$AGENTS_RUN_DIR/cwd.hint"; } 2>/dev/null
    fi
    while [[ "$out" == *$'\n' ]]; do out="${out%$'\n'}"; done
    printf -v "$_var" '%s' "$out"
}

# _agents_proc_paths cwd|FD|cwd,FD PID... — "pid<TAB>path" for each process's
# working directory or open file descriptor FD: from /proc on Linux ("-" when
# it can't be read), else one lsof for all of them (-b: never block on a
# stale mount). Asked for both (cwd,1), each line ends in a third column
# naming which one it is: "pid<TAB>path<TAB>cwd|1".
_agents_proc_paths() {
    local what="$1" p w link tag=""
    shift
    [[ $# -gt 0 ]] || return 0
    [[ "$what" == *,* ]] && tag=1
    if [[ -d /proc/self/fd ]]; then
        for p in "$@"; do
            for w in ${what//,/ }; do
                link="$w"; [[ "$w" == cwd ]] || link="fd/$w"
                printf '%s\t%s%s\n' "$p" "$(readlink "/proc/$p/$link" 2>/dev/null || echo -)" "${tag:+$'\t'$w}"
            done
        done
    elif command -v lsof >/dev/null 2>&1; then
        lsof -b -w -a -d "$what" -Fpfn -p "$(_agents_commas "$@")" 2>/dev/null | awk -v tag="$tag" '
            /^p/ { p = substr($0, 2) } /^f/ { f = substr($0, 2) } /^n/ { print p "\t" substr($0, 2) (tag ? "\t" f : "") }'
    fi
}

# _agents_rex_env_raw PID... — one "PID WORD…" line per PID that runs, its
# environment among the words: /proc/PID/environ on Linux, else one `ps -E`
# (macOS shows a process's environment after its command line; only your
# own), given 2s. False (124) when that was cut off.
_agents_rex_env_raw() {
    local p kv line
    if [[ -r /proc/self/environ ]]; then
        for p in "$@"; do
            [[ "$p" =~ ^[0-9]+$ && -r "/proc/$p/environ" ]] || continue
            line="$p"
            while IFS= read -r -d '' kv; do
                [[ "$kv" != REX_* || "$kv" == *[[:space:]]* ]] || line+=" $kv"
            done 2>/dev/null < "/proc/$p/environ"
            printf '%s\n' "$line"
        done
        return 0
    fi
    _agents_timeout 2 env LC_ALL=C ps -E -ww -o pid=,command= -p "$(_agents_commas "$@")" 2>/dev/null
}

# _agents_rex_env_parse [all] < LINES — "pid<TAB>SESSION<TAB>BLOCK<TAB>SERVER"
# from _agents_rex_env_raw's lines, for each process started in a Rex
# terminal: the last REX_SESSION=, REX_BLOCK= and REX_SERVER= words (the
# environment comes after the arguments), which Rex sets in every pane; "-"
# for a block or a server that is missing or not an id or an address. With
# all, also "pid<TAB>-<TAB>-<TAB>-" for each process without a session.
# shellcheck disable=SC2016  # awk source
_agents_rex_env_parse() {
    awk -v all="${1:-}" '
    function last(s, key,   v) {
        v = ""
        while (match(s, "[ \t]" key "=[^ \t]*")) { v = substr(s, RSTART + length(key) + 2, RLENGTH - length(key) - 2); s = substr(s, RSTART + RLENGTH) }
        return v
    }
    {
        p = $1; s = $0; sub(/^[ \t]*[0-9]+/, "", s)
        if (p !~ /^[0-9]+$/) next
        ses = last(s, "REX_SESSION"); blk = last(s, "REX_BLOCK"); srv = last(s, "REX_SERVER")
        if (ses !~ /^session:[A-Za-z0-9-]+$/) { if (all != "") print p "\t-\t-\t-"; next }
        if (blk !~ /^block:[A-Za-z0-9-]+$/) blk = "-"
        if (srv !~ /^[a-z][a-z0-9+]*:\/\/[A-Za-z0-9%\/._:@-]+$/) srv = "-"
        print p "\t" ses "\t" blk "\t" srv
    }'
}

# _agents_rex_panes RECORDS — agents_enrich's RPANES: "pid<TAB>SESSION<TAB>
# BLOCK<TAB>SERVER" (_agents_rex_env_parse) for the sessions whose "where"
# record (in RECORDS) places them in Rex. A session's environment holds for as
# long as it lives: its answer is kept in the run dir (rex.env), keyed by
# PID@START, and only a session not in it is asked about, all of them in one
# read. Never under the test harness (AGENTS_TESTING): a test redefines it.
_agents_rex_panes() {
    [[ -z "${AGENTS_TESTING:-}" ]] || return 0
    local t p k r st lp="" lst="" tok rest out="" keep="" have=$'\n' cache="$AGENTS_RUN_DIR/rex.env" line raw rc=0 ask=() toks=" "
    while IFS=$'\t' read -r t p k r _ _ _ _ st _; do
        if [[ "$t" == agent ]]; then lp="$p"; lst="$st"
        elif [[ "$t" == where && "$k" == app && "$r" == Rex && "$p" =~ ^[0-9]+$ ]]; then
            if [[ "$p" == "$lp" && -n "$lst" ]]; then toks+="$p@$lst "; fi
            ask+=("$p")
        fi
    done <<<"$1"
    [[ ${#ask[@]} -gt 0 ]] || return 0
    if [[ -r "$cache" ]]; then
        while IFS= read -r line; do have+="$line"$'\n'; done < "$cache"
    fi
    set --
    for p in "${ask[@]}"; do
        tok=""
        if [[ "$toks" == *" $p@"* ]]; then tok="${toks#*" $p@"}"; tok="$p@${tok%% *}"; fi
        if [[ -n "$tok" && "$have" == *$'\n'"$tok"$'\t'* ]]; then
            rest="${have#*$'\n'"$tok"$'\t'}"; rest="${rest%%$'\n'*}"
            keep+="$tok"$'\t'"$rest"$'\n'
            [[ "$rest" == -* ]] || out+="$p"$'\t'"$rest"$'\n'
        else
            set -- "$@" "$p"
        fi
    done
    if [[ $# -gt 0 ]]; then
        raw="$(_agents_rex_env_raw "$@")" || rc=$?
        # Every pid that answered, "-" for one outside Rex; a cut-off keeps nothing.
        while IFS=$'\t' read -r p rest; do
            [[ -n "$p" ]] || continue
            [[ "$rest" == -* ]] || out+="$p"$'\t'"$rest"$'\n'
            [[ $rc -eq 124 || "$toks" != *" $p@"* ]] && continue
            tok="${toks#*" $p@"}"; keep+="$p@${tok%% *}"$'\t'"$rest"$'\n'
        done <<<"$(printf '%s\n' "$raw" | _agents_rex_env_parse all)"
    fi
    printf '%s' "$out"
    # Rewritten (whole, never half) only when this run's answers differ.
    if [[ -n "$keep" && $'\n'"$keep" != "$have" && -d "$AGENTS_RUN_DIR" ]]; then
        _agents_replace "$cache" "${keep%$'\n'}" || true
    fi
    return 0
}

# _agents_launchd_pids < `launchctl list` — the PIDs of running launchd jobs.
_agents_launchd_pids() { awk 'NR > 1 && $1 ~ /^[0-9]+$/ { print $1 }'; }

# _agents_cgroup_service < /proc/PID/cgroup — true when the process runs in a
# systemd .service unit (a user or system service, not a terminal scope).
_agents_cgroup_service() {
    awk -F ':' '{ n = split($NF, a, "/"); if (a[n] ~ /\.service$/) f = 1 } END { exit !f }'
}

# _agents_keep_pids SNAPSHOT — never stale: our keep-awake holder, launchd jobs
# (LaunchAgents, Homebrew services) on macOS, systemd services on Linux.
_agents_keep_pids() {
    local p
    _agents_awake_pid
    if command -v launchctl >/dev/null 2>&1; then
        launchctl list 2>/dev/null | _agents_launchd_pids
    elif [[ -r /proc/self/cgroup ]]; then
        for p in $(printf '%s\n' "$1" | awk '$2 == 1 { print $1 }'); do
            _agents_cgroup_service 2>/dev/null < "/proc/$p/cgroup" && echo "$p"
        done
    fi
    return 0
}

# The listener plan. lsof spends its time in the file tables it walks, and a
# few processes hold most of the descriptors (a virtual machine's tens of
# thousands, browsers, system agents) while their ports reach no record. So
# each classify pass names the processes whose ports no record can show
# (classify.awk's lsink), and the next run's lsof leaves those out
# (listen.skip in the run dir). Nothing is taken on trust: the pass checks
# every pid that was left out against this run's snapshot and, before the
# records are final, asks lsof about any whose ports may show now (a reused
# pid, a process that exec'd another command). A damaged or half-written
# list only costs that second ask: it is a plain write.

# _agents_listen_skip VAR — set VAR to the last run's plan, the pids to
# leave out: "" for none, or when the list is damaged or too long for one
# argument.
_agents_listen_skip() {
    local _s=""
    { read -r _s < "$AGENTS_RUN_DIR/listen.skip"; } 2>/dev/null || true
    [[ ${#_s} -le 65536 && "$_s" =~ ^[0-9]+( [0-9]+)*$ ]] || _s=""
    printf -v "$1" '%s' "$_s"
}

# _agents_collect_classify — agents_collect's classify pass, on its ps,
# listen, keep, panes, hot, clock, feed and lskip (dynamic scope): sets
# recs. When a pid lsof left out may matter now, lsof is asked about it
# (lprobe=fail when that fails) and the pass runs again with its ports. The
# next run's plan is kept; a plan line never reaches recs.
_agents_collect_classify() {
    local full relisten="-" skip="-" more
    full="$(printf '%s\n' "$ps" | AGENTS_LISTEN_PLAN=1 AGENTS_LISTEN_SKIP="$lskip" AGENTS_HOG_CLOCK="$clock" AGENTS_HOG_HOT="$hot" AGENTS_JOBS_PROC="$feed" agents_classify "$listen" "$keep" "$panes")"
    _agents_take_plan
    if [[ "$relisten" != - ]]; then
        more="$(_agents_listeners --only "$relisten")" || lprobe=fail
        [[ -z "$more" ]] || listen+="${listen:+$'\n'}$more"
        full="$(printf '%s\n' "$ps" | AGENTS_LISTEN_PLAN=1 AGENTS_HOG_CLOCK="$clock" AGENTS_HOG_HOT="$hot" AGENTS_JOBS_PROC="$feed" agents_classify "$listen" "$keep" "$panes")"
        _agents_take_plan
    fi
    [[ "$skip" != - ]] || skip=""
    if [[ "$skip" != "$lskip" && -d "$AGENTS_RUN_DIR" ]]; then
        { printf '%s\n' "$skip" > "$AGENTS_RUN_DIR/listen.skip"; } 2>/dev/null
    fi
    return 0
}

# _agents_take_plan — split the caller's full (the classify output) into
# recs and its last line, the plan: relisten and skip ("-" for none). A
# suffix removal and byte offsets, under LC_ALL=C: in a UTF-8 locale bash
# widens the whole output first, ten times the cost.
_agents_take_plan() {
    local p LC_ALL=C
    recs="${full%$'\n'lplan$'\t'*}"
    if [[ ${#recs} -lt ${#full} ]]; then
        p="${full:${#recs}+7}"
    elif [[ "$full" == lplan$'\t'* ]]; then
        p="${full#lplan$'\t'}"; recs=""
    else
        return 0
    fi
    relisten="${p%%$'\t'*}"; skip="${p#*$'\t'}"
    [[ "$relisten" =~ ^[0-9]+(,[0-9]+)*$ ]] || relisten=-
}

# agents_collect — the full record set for this moment, ending in
# "probe listen ok|fail": whether the listening ports could be listed (when
# not, a stale tree's "no ports" proves nothing, and auto-reap leaves it).
# Each session's "where" record (its tmux pane, ssh or terminal app)
# comes just before. With _AGENTS_FEED=1 (agents tsv) and history on, it also
# hands what it saw to the run ledger (_agents_runs_feed): the same snapshot
# and lsof, plus the tool shells' stdout from that lsof.
agents_collect() {
    local ps listen keep kbg="" panes="" tbg="" recs pids lprobe=ok enr feed="" hint="" lskip=""
    [[ "${_AGENTS_FEED:-}" == 1 && "$AGENTS_HISTORY" == 1 ]] && feed=1
    # Listing the listeners scans every process (lsof): the slowest probe, so
    # it runs while ps reads the process table, leaving out the processes
    # whose ports no record could show last run (_agents_listen_skip); so do
    # launchctl on macOS, whose jobs (pids never stale) need no snapshot,
    # tmux's pane list, and the cwd lookup for the pids the last run asked
    # about (_agents_cwd_prefetch).
    _agents_listen_skip lskip
    _agents_bg 5 _agents_listeners ${lskip:+--skip "$lskip"}
    if command -v launchctl >/dev/null 2>&1; then _agents_bg 7 _agents_keep_pids ""; kbg=1; fi
    if _agents_tmux_up; then _agents_bg 9 _agents_panes; tbg=1; fi
    _agents_cwd_prefetch 8 ${feed:+--stdout} || true
    local clock
    _agents_now clock    # read with the ps below, not after lsof
    ps="$(agents_snapshot)"
    _agents_bg_wait listen 5 || lprobe=fail
    if [[ -n "$kbg" ]]; then _agents_bg_wait keep 7; else keep="$(_agents_keep_pids "$ps")"; fi
    [[ -z "$tbg" ]] || _agents_bg_wait panes 9 || true
    if [[ -z "$ps" ]]; then
        [[ -z "$hint" ]] || _agents_bg_wait _ 8 || true
        echo "agents: cannot read the process table (is ps blocked by a sandbox?)" >&2
        return 1
    fi
    # Hogs by CPU are judged over time: the streaks go from run to run.
    local hotf="$AGENTS_RUN_DIR/hog.state" hot="" newhot=""
    [[ -r "$hotf" ]] && hot="$(<"$hotf")"
    _agents_collect_classify
    local type pid kind rest watch="" where="" runs=""
    set --
    while IFS=$'\t' read -r type pid kind rest; do
        case "$type" in
            agent|cand) set -- "$@" "$pid" ;;
            stale) set -- "$@" "$pid"; runs=1 ;;
            act) [[ "$kind" == tool ]] && { set -- "$@" "$pid"; runs=1; } ;;   # its origin
            watch) watch+="$pid"$'\t'"$kind"$'\t'"$rest"$'\n' ;;  # kind: the path; rest: read|exists
            where) where+="where"$'\t'"$pid"$'\t'"$kind"$'\t'"$rest"$'\n' ;;
            hot) newhot+="${newhot:+$'\n'}hot"$'\t'"$pid"$'\t'"$kind"$'\t'"$rest" ;;   # agents_enrich drops them
        esac
    done <<<"$recs"
    [[ "$newhot" == "$hot" ]] || { mkdir -p "$AGENTS_RUN_DIR" && _agents_replace "$hotf" "$newhot"; } 2>/dev/null
    _agents_cwds_hinted pids 8 "$hint" ${feed:+--stdout} "$@"
    enr="$(printf '%s\n' "$recs" | agents_enrich "$pids" "$(_agents_watched "$watch")" "$(_agents_rex_panes "$recs")")"
    [[ -z "$enr" ]] || printf '%s\n' "$enr"
    # Runs are tool commands and stale trees: with neither, nothing to feed.
    [[ -z "$feed" || -z "$runs" ]] || _agents_runs_feed "$enr" "$recs" "$pids"
    _agents_watch_info "$watch"     # "watched" rows: the evidence agents_assess reads
    printf '%s' "$where"
    # Desktop app conversations (desktop.sh), less the Codex threads a live
    # codex CLI session in the same directory already shows.
    if [[ "${AGENTS_DESKTOP:-1}" == 1 ]]; then
        local codex_cwds="" desk="" dtype dkind _df dcwd _drest
        if [[ -n "$enr" ]]; then
            while IFS=$'\t' read -r dtype _df dkind _df _df _df _df _df _df _df _df _df dcwd _drest; do
                if [[ "$dtype" == agent && "$dkind" == codex && -n "$dcwd" && "$dcwd" != - ]]; then
                    [[ ${#dcwd} -gt 1 ]] && dcwd="${dcwd%/}"
                    codex_cwds+="${codex_cwds:+$'\n'}$dcwd"
                fi
            done <<<"$enr"
        fi
        desk="$(_agents_desktop_rows "$codex_cwds")"
        [[ -z "$desk" ]] || printf '%s\n' "$desk"
    fi
    printf 'probe\tlisten\t%s\n' "$lprobe"
}
