#!/bin/bash
# ============================================================================
# tuidev memory and process audit
# ============================================================================
# What `agents` (the monitoring pack) already knows about memory and leftover
# processes, with the fixes it already has, in the same fix flow as tuidev
# perf and tuidev disk. Nothing is decided here: the report is `agents mem`,
# `agents doctor` and `agents reap -n`, and each fix is one of agents' own
# commands. Reading changes nothing.
#
# Usage:
#   tuidev mem                    # report
#   tuidev mem --fix              # report, then each fix: what it does, its undo, one question each (y/N/all/quit)
#   tuidev mem --fix --yes        # apply the SAFE fix without asking (for scripts); nothing else
#   tuidev mem --dry-run          # the plan and the commands --fix would run; changes nothing
#   tuidev mem --agent            # write a prompt with the findings for an agent CLI, and print the command to start it
#
# Every fix has one tier, the same in tuidev perf, mem, disk and tune:
#   SAFE     agents mem restart, when the memory guard is installed but not
#            running (or stalled): it starts the guard the monitoring pack
#            installed. --fix asks; --fix --yes runs it.
#   CONFIRM  agents reap -y: stops the leftover processes agents calls "safe
#            to stop" (stale trees no agent owns any more), SIGTERM first.
#            The whole list first; after a yes typed at a terminal, only if
#            agents still lists the same ones. --yes never runs it.
#   NEVER    the leftovers agents flags "check first" (they may be doing
#            work), and anything else the doctor reports: printed with the
#            command, for you.
#
# Without a terminal and without --yes nothing runs and nothing is asked.
# Each change is logged with its undo in ~/.config/tuidev/disk.log, and the
# same checks run again afterwards: what was flagged before and after.
# Without the monitoring pack (no `agents` on PATH) it says so and exits 0.
# Exit 0 always: a finding is advice. See docs/performance.md#memory.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/perf.sh disable=SC1091
. "$SCRIPT_DIR/lib/perf.sh"

FIX=false
ASSUME_YES=false
AGENT=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix|-f)     FIX=true; shift ;;
        --yes|-y)     ASSUME_YES=true; shift ;;
        --dry-run|-d) export DRY_RUN=true; FIX=true; shift ;;
        --agent)      AGENT=true; export TUIDEV_HANDOFF_AGENT=1; shift ;;
        --help|-h)    sed -n '2,35p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done
# A person at the keyboard: the only way a CONFIRM fix is ever asked about.
# shellcheck disable=SC2034  # read by scripts/lib/fix.sh
if [[ -t 0 ]]; then FIX_TTY=true; fi
fix_begin "$FIX" "$ASSUME_YES"

# The agents this install runs: the one on PATH, else the checkout's.
AGENTS=""
if command -v agents >/dev/null 2>&1; then AGENTS=agents
elif [[ -x "$SCRIPT_DIR/../bin/agents" ]]; then AGENTS="$SCRIPT_DIR/../bin/agents"
fi

print_header "tuidev Memory"
if [[ -z "$AGENTS" ]]; then
    print_info "The memory and process audit comes with the monitoring pack: tuidev install --pack monitoring"
    exit 0
fi

# One fix per index: its tier, the line that names it, the command as words
# (agents' own, never built from what it printed), what it changes, the undo.
MEM_TIER=()
MEM_TEXT=()
MEM_CMD=()
MEM_IMPACT=()
MEM_UNDO=()
MEM_NEVER=()      # "what<TAB>why<TAB>command" lines, report-only
MEM_GUARD=""      # the doctor's "memory guard" row: STATUS<TAB>DETAIL<TAB>FIX
MEM_REAP_OUT=""   # agents reap -n, as it printed it
MEM_REAP_OK=true  # false when agents reap -n failed (no process table)
MEM_REAP_N=0      # processes it would stop
MEM_REAP_LEFT=0   # flagged "check first", left out

# mem_collect — ask agents; fills the arrays. No fix is taken from agents'
# text: only the two commands named here are ever run.
mem_collect() {
    local row n
    MEM_TIER=(); MEM_TEXT=(); MEM_CMD=(); MEM_IMPACT=(); MEM_UNDO=(); MEM_NEVER=()
    MEM_GUARD=""; MEM_REAP_N=0; MEM_REAP_LEFT=0
    # doctor exits 1 when any of its rows failed (the sampler, say): its rows
    # are read either way.
    row="$("$AGENTS" doctor --tsv 2>/dev/null)" || true
    MEM_GUARD="$(printf '%s\n' "$row" | awk -F '\t' '$2 == "memory guard" { print $1 "\t" $3 "\t" $4; exit }')"
    MEM_REAP_OK=true
    MEM_REAP_OUT="$("$AGENTS" reap -n 2>&1 < /dev/null)" || MEM_REAP_OK=false
    n="$(printf '%s\n' "$MEM_REAP_OUT" | sed -n 's/^dry run: would send SIGTERM to \([0-9][0-9]*\) process.*/\1/p' | head -n 1)"
    [[ "$n" =~ ^[0-9]+$ ]] && MEM_REAP_N="$n"
    n="$(printf '%s\n' "$MEM_REAP_OUT" | sed -n 's/.*left out: \([0-9][0-9]*\) flagged.*/\1/p' | head -n 1)"
    [[ "$n" =~ ^[0-9]+$ ]] && MEM_REAP_LEFT="$n"
    if [[ "${MEM_GUARD%%$'\t'*}" == fail && "${MEM_GUARD##*$'\t'}" == "agents mem restart" ]]; then
        MEM_TIER+=(safe); MEM_TEXT+=("agents mem restart"); MEM_CMD+=("mem restart")
        MEM_IMPACT+=("starts the memory guard the monitoring pack installed; it changes no setting and stops nothing by being started")
        MEM_UNDO+=("none needed; AGENTS_MEM_GUARD=off in ~/.config/agents.conf turns the guard off")
    elif [[ "${MEM_GUARD%%$'\t'*}" == fail ]]; then
        MEM_NEVER+=("the memory guard: $(printf '%s' "$MEM_GUARD" | cut -f2)"$'\t'"agents has no command that repairs this by itself"$'\t'"$(printf '%s' "$MEM_GUARD" | cut -f3)")
    fi
    if (( MEM_REAP_N > 0 )); then
        MEM_TIER+=(confirm); MEM_TEXT+=("agents reap -y"); MEM_CMD+=("reap -y")
        MEM_IMPACT+=("stops $MEM_REAP_N leftover process(es) agents calls safe to stop (listed above): SIGTERM, then SIGKILL to any left after its grace period")
        MEM_UNDO+=("none: a stopped process is not started again; 'agents log' lists what was stopped")
    fi
    if (( MEM_REAP_LEFT > 0 )); then
        MEM_NEVER+=("$MEM_REAP_LEFT leftover process(es) flagged \"check first\""$'\t'"they may be doing work only you can judge"$'\t'"agents why PID   (then, by hand: agents reap --all)")
    fi
    return 0
}

# _mem_reap_set TEXT — the processes an `agents reap -n` plan names, one
# "PID NAME" per line, sorted: what a later plan is compared with.
_mem_reap_set() {
    printf '%s\n' "$1" | awk '/^ +[0-9]+ / { print $1, $2 }' | sort
}

# _mem_reap_changed — whether `agents reap -n` now names other processes than
# the plan that was shown (minutes may have passed): REPLY says how.
_mem_reap_changed() {
    local now
    REPLY=""
    if ! now="$("$AGENTS" reap -n 2>&1 < /dev/null)"; then
        REPLY="agents reap -n could not be read again"
        return 0
    fi
    [[ "$(_mem_reap_set "$now")" != "$(_mem_reap_set "$MEM_REAP_OUT")" ]] || return 1
    REPLY="agents reap -n now lists other processes than the ones shown"
    return 0
}

mem_report() {
    local i line
    "$AGENTS" mem show 2>&1 < /dev/null | awk '/^INCIDENTS/ { exit } { print }' || true
    echo ""
    case "${MEM_GUARD%%$'\t'*}" in
        ok)   print_success "Memory guard: $(printf '%s' "$MEM_GUARD" | cut -f2)" ;;
        fail) print_warning "Memory guard: $(printf '%s' "$MEM_GUARD" | cut -f2)" ;;
        "")   print_info "Memory guard: agents doctor has no row for it" ;;
        *)    print_info "Memory guard: $(printf '%s' "$MEM_GUARD" | cut -f2)"
              line="$(printf '%s' "$MEM_GUARD" | cut -f3)"
              [[ -z "$line" ]] || echo "    fix: $line" ;;
    esac
    echo "    how: agents doctor --tsv"
    if [[ "$MEM_REAP_OK" != true ]]; then
        print_info "Leftover processes: could not be read: $(printf '%s\n' "$MEM_REAP_OUT" | sed -n 1p)"
    elif (( MEM_REAP_N > 0 )); then
        print_warning "Leftover processes: $MEM_REAP_N that agents calls safe to stop"
        # The whole list: the fix stops exactly these, so none is left unshown.
        printf '%s\n' "$MEM_REAP_OUT" | sed 's/^/    /'
    elif (( MEM_REAP_LEFT > 0 )); then
        print_info "Leftover processes: none safe to stop; $MEM_REAP_LEFT flagged \"check first\""
    else
        print_success "Leftover processes: $(printf '%s\n' "$MEM_REAP_OUT" | sed -n 1p)"
    fi
    echo "    how: agents reap -n (a dry run: it stops nothing)"
    for i in ${MEM_TIER[@]+"${!MEM_TIER[@]}"}; do
        case "${MEM_TIER[$i]}" in
            safe) echo "    fix (SAFE, --fix does this): ${MEM_TEXT[$i]}" ;;
            *)    echo "    fix (CONFIRM, --fix asks at a terminal): ${MEM_TEXT[$i]}" ;;
        esac
        echo "    undo: ${MEM_UNDO[$i]}"
    done
    for line in ${MEM_NEVER[@]+"${MEM_NEVER[@]}"}; do
        echo "    fix (NEVER automated: $(printf '%s' "$line" | cut -f2)): $(printf '%s' "$line" | cut -f3)"
    done
    return 0
}

# mem_findings — the report as text for a hand-off prompt: counts, tiers and
# commands. No process's arguments beyond what agents reap -n printed.
mem_findings() {
    local i line
    echo "From 'tuidev mem' (agents doctor, agents reap -n). SAFE and CONFIRM fixes: 'tuidev mem --fix' asks before each."
    echo ""
    echo "- memory guard: $(printf '%s' "${MEM_GUARD:-unknown	no row}" | cut -f1,2 | tr '\t' ' ')"
    echo "- leftover processes agents calls safe to stop: $MEM_REAP_N; flagged \"check first\": $MEM_REAP_LEFT"
    for i in ${MEM_TIER[@]+"${!MEM_TIER[@]}"}; do
        echo "- [$(fix_label "${MEM_TIER[$i]}")] ${MEM_TEXT[$i]}"
        echo "    does: ${MEM_IMPACT[$i]}"
        echo "    undo: ${MEM_UNDO[$i]}"
    done
    for line in ${MEM_NEVER[@]+"${MEM_NEVER[@]}"}; do
        echo "- [NEVER] $(printf '%s' "$line" | cut -f1)"
        echo "    not automated because: $(printf '%s' "$line" | cut -f2)"
        echo "    command: $(printf '%s' "$line" | cut -f3)"
    done
    return 0
}

mem_apply() {
    local i tier rc done_n=0 total=${#MEM_TIER[@]} left=0 words before_n="$MEM_REAP_N" before_guard="${MEM_GUARD%%$'\t'*}" ran=()
    if (( total == 0 )); then
        print_info "Nothing here can be fixed for you$( (( ${#MEM_NEVER[@]} == 0 )) || echo ": see the fix lines above")."
        fix_offer_handoff "${#MEM_NEVER[@]}" mem_findings mem "memory and process findings"
        return 0
    fi
    print_step "Plan: the fixes --fix offers, each asked separately (default No)"
    for i in "${!MEM_TIER[@]}"; do
        printf '  %d. [%s] %s\n       impact: %s\n       undo: %s\n' "$((i + 1))" "$(fix_label "${MEM_TIER[$i]}")" "${MEM_TEXT[$i]}" "${MEM_IMPACT[$i]}" "${MEM_UNDO[$i]}"
        [[ "${MEM_TIER[$i]}" != confirm ]] || echo "       asks: only at a terminal; --yes never runs it"
    done
    if [[ "$FIX_MODE" == plan ]]; then
        print_info "Not a terminal and no --yes: nothing changed. Run 'tuidev mem --fix' in a terminal to be asked, or 'tuidev mem --fix --yes' for the SAFE fix alone."
        return 0
    fi
    echo ""
    for i in "${!MEM_TIER[@]}"; do
        tier="${MEM_TIER[$i]}"
        if [[ "$FIX_QUIT" == true ]]; then
            print_info "skipped: ${MEM_TEXT[$i]}: you quit"; left=$((left + 1)); continue
        fi
        if ! fix_allows "$tier"; then
            print_info "skipped ($(fix_label "$tier")): ${MEM_TEXT[$i]}: $(fix_skip_hint "tuidev mem --fix")"
            left=$((left + 1)); continue
        fi
        if [[ "$FIX_MODE" == ask ]]; then
            echo -e "  ${BOLD}[$(fix_label "$tier")]${NC} ${MEM_TEXT[$i]}"
            echo "    Does:   ${MEM_IMPACT[$i]}"
            echo "    Undo:   ${MEM_UNDO[$i]}"
        fi
        rc=0; fix_ask "$tier" "Apply it?" || rc=$?
        if (( rc != 0 )); then left=$((left + 1)); continue; fi
        # The yes was for the list shown: ask agents again, and stop nothing
        # when the leftovers it would stop are not the same ones now.
        if [[ "${MEM_CMD[$i]}" == "reap -y" && "$FIX_MODE" != dry ]] && _mem_reap_changed; then
            print_warning "skipped, changed since the plan: ${MEM_TEXT[$i]}: $REPLY. Run 'tuidev mem --fix' again to see the new list."
            left=$((left + 1)); continue
        fi
        # The command's words are this script's, one of two; agents asks no
        # question of its own (stdin is /dev/null, and reap has its -y).
        read -r -a words <<< "${MEM_CMD[$i]}"
        rc=0
        run_cmd "$AGENTS" "${words[@]}" < /dev/null || rc=$?
        perf_log mem "${words[0]}" "${MEM_TEXT[$i]}" "$rc" - - "${MEM_UNDO[$i]}"
        if (( rc == 0 )); then
            done_n=$((done_n + 1)); ran+=("${MEM_TEXT[$i]}")
            [[ "$FIX_MODE" == dry ]] || print_success "applied: ${MEM_TEXT[$i]}"
        else
            left=$((left + 1))
            print_warning "failed (exit $rc): ${MEM_TEXT[$i]}. Nothing else is tried for it."
        fi
    done
    echo ""
    if [[ "$FIX_MODE" == dry ]]; then
        print_info "Dry run: nothing changed."
        return 0
    fi
    print_info "$done_n of $total applied; each is in $(_perf_tilde "$TUIDEV_STATE_DIR/disk.log") with its undo"
    if (( done_n > 0 )); then
        # Measured again, with the same two commands.
        mem_collect
        print_step "Measured again"
        echo "    memory guard: $before_guard before, ${MEM_GUARD%%$'\t'*} now (agents doctor --tsv)"
        echo "    leftover processes safe to stop: $before_n before, $MEM_REAP_N now (agents reap -n)"
    fi
    fix_offer_handoff "$(( left + ${#MEM_NEVER[@]} ))" mem_findings mem "memory and process findings"
    return 0
}

mem_collect
mem_report
if $FIX; then
    echo ""
    mem_apply
fi
# The audit's exit status is its own: the hand-off's (an agent's exit, a
# prompt that could not be written, which it says) is not.
if $AGENT; then
    fix_handoff mem "memory and process findings" "$(mem_findings)" || true
fi
exit 0
