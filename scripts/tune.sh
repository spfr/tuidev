#!/bin/bash
# ============================================================================
# tuidev tune: the three audits in one run
# ============================================================================
# tuidev perf (what the OS does behind your agents), tuidev mem (memory and
# leftover processes) and tuidev disk (what tools and agents left on disk),
# one after the other, with the same flags and the same fix flow. It adds no
# check and no fix of its own.
#
# Usage:
#   tuidev tune                    # the three reports
#   tuidev tune --fix              # each audit's fixes, one question each (y/N/all/quit); q stops the whole run
#   tuidev tune --fix --yes        # the SAFE fixes of all three, without asking; nothing else
#   tuidev tune --dry-run          # the plans and the commands --fix would run; changes nothing
#   tuidev tune --agent            # one prompt with all three audits' findings for an agent CLI, and the command to start it
#   tuidev tune --quick            # the disk audit skips the repos in your code folders
#
# The tiers are the same everywhere: SAFE (--fix asks; --yes runs them),
# CONFIRM (only after a yes typed at a terminal, one at a time) and NEVER
# (printed with the reason, for you). Without a terminal and without --yes
# nothing runs and nothing is asked. "all" at a question covers the SAFE
# fixes left in that audit. With --fix at a terminal, what is left at the end
# can go to an agent CLI in one prompt: it is asked once, default No.
# Exit 0, or 2 on a bad option. See docs/performance.md#fixes.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/fix.sh disable=SC1091
. "$SCRIPT_DIR/lib/fix.sh"

FIX=false
ASSUME_YES=false
AGENT=false
QUICK=false
ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix|-f)     FIX=true; ARGS+=(--fix); shift ;;
        --yes|-y)     ASSUME_YES=true; ARGS+=(--yes); shift ;;
        --dry-run|-d) export DRY_RUN=true; FIX=true; ARGS+=(--dry-run); shift ;;
        --agent)      AGENT=true; shift ;;
        --quick|-q)   QUICK=true; shift ;;
        --help|-h)    sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done
# shellcheck disable=SC2034  # read by scripts/lib/fix.sh
if [[ -t 0 ]]; then FIX_TTY=true; fi
fix_begin "$FIX" "$ASSUME_YES"

work="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-tune.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# Each audit adds what it left open to one file, and says when the person quit.
export TUIDEV_HANDOFF_PART="$work/findings"
export TUIDEV_FIX_QUIT_FILE="$work/quit"

# With --agent each audit adds its findings; without it, a --fix run adds
# what it left open, for the one question at the end.
if $AGENT; then ARGS+=(--agent); export TUIDEV_HANDOFF_AGENT=1; fi

for audit in perf mem disk; do
    if [[ -e "$TUIDEV_FIX_QUIT_FILE" ]]; then
        print_info "You quit: tuidev $audit was not run."
        continue
    fi
    extra=()
    if [[ "$audit" == disk ]] && $QUICK; then extra=(--quick); fi
    rc=0
    "$SCRIPT_DIR/$audit.sh" ${ARGS[@]+"${ARGS[@]}"} ${extra[@]+"${extra[@]}"} || rc=$?
    (( rc == 0 )) || print_warning "tuidev $audit ended with exit $rc; the next audit still runs"
    echo ""
done

unset TUIDEV_HANDOFF_PART
if $AGENT; then
    fix_handoff_parts tune "performance, memory and disk findings" "$work/findings" || true
elif [[ "$FIX_MODE" == ask && -s "$work/findings" && ! -e "$TUIDEV_FIX_QUIT_FILE" ]]; then
    reply=""
    tuidev_drain_input
    read -r -p "  Some items are left to your judgement. Write one prompt for an agent CLI to go through them with you? [y/N] " reply || true
    case "$reply" in
        y|Y|yes|Yes|YES) fix_handoff_parts tune "performance, memory and disk findings" "$work/findings" || true ;;
    esac
fi
# tune's exit status is its own: the hand-off's is not.
exit 0
