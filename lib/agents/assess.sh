# shellcheck shell=bash
# lib/agents/assess.sh — a flagged item: evidence and a verdict.
#
# Why an item is listed, how far to trust that, and what to do about it. The
# verdict is made in one place, agents_assess; `agents why`, `json`, `tsv` (the
# menu), `agents reap` and auto-reap only read its rows.
#
# Owns: agents_assess (awk/assess.awk) and `agents why`.
# Uses: config.sh, util.sh, snapshot.sh (agents_collect), palette.sh (colors),
#   triage.sh (_agents_triage_rows).
# Public: agents_assess, agents_why, _agents_with_needs.

# agents_assess [PID] < RECORDS — evidence and a verdict for each flagged item
# (stale trees; commands flagged stuck, long or dup), or with PID,
# for that one item whatever it is. Two row types:
#   need PID START FLAG ACTION CONF CODE AUTO OWNER SHORT VERDICT OKIND OPROJ
#        AGE CPU PORTS WATCHED QUIET LAST MARKER
#   evid PID fact|next|auto TEXT
# FLAG: stale stuck long dup wait tool mcp keepawake session other agent hog.
# ACTION: stop (safe to stop), check (check first), leave (leave it), info.
# CONF: high medium low, how sure the verdict is. AUTO: 1 when auto-reap may
# stop it: a stale tree that listens on no port (the ports could be listed:
# the "probe listen" row), that a sample saw under an agent before it was
# orphaned (sample.state; never a caffeinate without -t), or a stuck loop
# whose condition reads its watched file and that file has been quiet for
# 2 x AGENTS_WAIT_STUCK. OWNER: the owning session's pid ("-" once it ended).
# QUIET: seconds since the watched file changed. MARKER: 1 when its last line
# says the work it waits for has finished.
agents_assess() {
    local now
    _agents_now now
    AGENTS_TARGET="${1:-}" NOW="$now" HOME="$HOME" AGENTS_WAIT_STUCK="$AGENTS_WAIT_STUCK" \
    AGENTS_AUTO_REAP="$AGENTS_AUTO_REAP" AGENTS_HISTORY="$AGENTS_HISTORY" AGENTS_SEEN="$AGENTS_DATA_DIR/sample.state" \
    AGENTS_MEM_WARN_KIB=$((AGENTS_MEM_WARN * 1048576)) _agents_awk assess -F '\t' -v OFS='\t'
}

# _agents_with_needs RECORDS — agents_assess rows first, then each session's
# triage row (triage.sh), then the records (agents_json, the menu and the triage
# view build an item when they meet it, so they need its verdict before that).
_agents_with_needs() {
    [[ -n "$1" ]] || return 0
    printf '%s\n' "$1" | agents_assess
    _agents_triage_rows "$1"
    printf '%s\n' "$1"
}

# _agents_why_text NEEDS RECORDS — `agents why` as text, from agents_assess
# rows for one pid and the records (for the command line).
_agents_why_text() {
    local type pid start flag conf verdict cmd what kind text facts="" next="" autot=""
    while IFS=$'\t' read -r type pid kind text; do
        [[ "$type" == evid ]] || continue
        case "$kind" in
            fact) facts+="  $text"$'\n' ;;
            next) next+="  $text"$'\n' ;;
            auto) autot="  $text"$'\n' ;;
        esac
    done <<<"$1"
    IFS=$'\t' read -r type pid start flag _ conf _ _ _ _ verdict _ <<<"$(awk -F '\t' '$1 == "need" { print; exit }' <<< "$1")"
    cmd="$(awk -F '\t' -v p="$pid" -v t="$flag" 'NF >= 14 && $2 == p && (t == "hog") == ($1 == "hog") { print ($1 == "hog" ? $3 : $14); exit }' <<< "$2")"
    case "$flag" in
        stale) what="stale process (its session ended)" ;;
        stuck) what="stuck polling loop" ;;
        wait)  what="polling loop" ;;
        long)  what="long-running command" ;;
        dup)   what="duplicate command" ;;
        tool)  what="command" ;;
        mcp)   what="MCP server" ;;
        keepawake) what="keep-awake helper" ;;
        session) what="nested agent session" ;;
        agent) what="agent session" ;;
        hog)   what="hog" ;;
        *)     what="process" ;;
    esac
    [[ ${#cmd} -le 200 ]] || cmd="${cmd:0:197}..."
    printf '%s%s%s · pid %s@%s\n  %s\n\n' "$C_B" "$what" "$C_0" "$pid" "$start" "$cmd"
    printf '%sverdict:%s %s\nconfidence: %s\n\n' "$C_B" "$C_0" "$verdict" "$conf"
    printf '%sevidence:%s\n%s\n' "$C_B" "$C_0" "$facts"
    printf '%snext:%s\n%s%s' "$C_B" "$C_0" "$next" "$autot"
}

# _agents_why_list RECORDS — `agents why` without a PID: each flagged item,
# one line with its pid, flag, name and agents_assess's verdict (the one
# `agents reap` and the menu read), or a line saying none is flagged.
_agents_why_list() {
    # shellcheck disable=SC2016  # awk source
    { printf '%s\n' "$1" | agents_assess; printf '%s\n' "$1"; } | _agents_awk_eval "lib_proc lib_activity" '
        $1 == "need" { if (!seen[$2]++) { o[++n] = $2; fl[$2] = $4; tx[$2] = $11 }; next }
        NF >= 14 && ($1 == "stale" || $1 == "act") && !($2 in nm) { nm[$2] = substr(cmd_name($14), 1, 12) }
        END {
            if (!n) { print "nothing flagged: no stale processes, stuck polling loops, or long or duplicate commands"; exit }
            print n " flagged (agents why PID explains one):"
            for (i = 1; i <= n; i++) printf "  %-7s %-6s %-12s %s\n", o[i], fl[o[i]], ((o[i] in nm) ? nm[o[i]] : "-"), tx[o[i]]
        }' -F '\t'
}

# agents_why [--copy] [PID[@START]] — the evidence and verdict for one item;
# --copy puts the text on the clipboard instead (the menu's Copy details).
# Without a PID, the flagged items with their verdicts (_agents_why_list).
agents_why() {
    local copy="" token="" given="" a pid want="" recs now needs text
    for a in "$@"; do
        case "$a" in
            --copy) copy=1 ;;
            -*)     echo "agents why: unknown option $a (agents why --help)" >&2; return 2 ;;
            *)      [[ -z "$given" ]] || { _agents_no_args "agents why" "$a"; return; }
                    token="$a" given=1 ;;
        esac
    done
    if [[ -z "$given" && -z "$copy" ]]; then
        recs="$(agents_collect)" || return 1
        _agents_why_list "$recs"; return 0
    fi
    if [[ ! "$token" =~ $_AGENTS_TOKEN_RE ]]; then
        echo "usage: agents why [--copy] [PID[@START]]" >&2; return 2
    fi
    pid="${BASH_REMATCH[1]}" want="${BASH_REMATCH[3]}"
    recs="$(AGENTS_HERDR_MODE="${copy:+async}" agents_collect)" || return 1
    now="$(awk -F '\t' -v p="$pid" 'NF >= 14 && $2 == p { print $9; exit }' <<< "$recs")"
    if [[ -n "$want" && -n "$now" && "$now" != "$want" ]]; then
        echo "agents: pid $pid now names another process (not the one listed)" >&2; return 1
    fi
    needs="$(printf '%s\n' "$recs" | agents_assess "$pid")"
    if [[ -z "$needs" ]]; then
        echo "agents: pid $pid is not a session, a command a session runs, a stale process or a hog" >&2; return 1
    fi
    if [[ -n "$copy" ]]; then
        text="$(C_B='' C_0='' _agents_why_text "$needs" "$recs")"
        if command -v pbcopy >/dev/null 2>&1; then printf '%s\n' "$text" | pbcopy; else printf '%s\n' "$text"; fi
        return 0
    fi
    _agents_why_text "$needs" "$recs"
}
