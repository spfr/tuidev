#!/bin/bash
# ============================================================================
# tuidev performance audit
# ============================================================================
# What the OS does in the background that competes with agents (Spotlight,
# Time Machine, Low Power Mode, inotify, swap, file limits, daemon CPU, memory,
# free disk), measured on this machine, each with how it was measured and the
# fix. Reading changes nothing.
#
# Usage:
#   tuidev perf                    # report
#   tuidev perf --fix              # report, then each fix: what it does, its undo, one question each (y/N/all/quit)
#   tuidev perf --fix --yes        # apply the SAFE fixes without asking (for scripts); nothing else
#   tuidev perf --dry-run          # the plan and the commands --fix would run; changes nothing
#   tuidev perf --agent            # write a prompt with the findings for an agent CLI, and print the command to start it
#
# Every fix has one tier, the same in tuidev perf, mem, disk and tune:
#   SAFE     no root, can be undone: git config --global core.untrackedCache
#            true while it is unset, and tmutil addexclusion of the stores.
#            --fix asks; --fix --yes runs them.
#   CONFIRM  git config --global --unset core.fsmonitor (a setting you chose),
#            tuidev spotlight add on a package store, dev cache or worktrees
#            folder (via CoreServices), tuidev update --configs (only with
#            tuidev's block in ~/.zshrc) and tmutil thinlocalsnapshots /
#            10000000000 4 (thinned snapshots cannot be restored). Only after a
#            yes typed at a terminal, one at a time; --yes never runs them.
#   NEVER    what needs sudo (pmset -c lowpowermode 0, the inotify sysctl
#            drop-in), Spotlight's Search Privacy list when CoreServices is
#            unavailable, your shell profile, your repos. Printed with the
#            reason and the exact command or setting, for you.
#
# Without a terminal and without --yes nothing runs and nothing is asked: the
# plan is printed with the command to run. An empty answer, or end of input,
# is No. Each change is logged with its undo in ~/.config/tuidev/disk.log,
# and the checks are run again afterwards: what was flagged before and after.
# --agent writes the prompt and prints the command; at a terminal it asks
# before it starts an agent, from the handoff folder, under its own settings.
# Exit 0 always: a finding is advice, not a failure. See docs/performance.md.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/lib/manifest.sh"
# shellcheck source=lib/gitconfig.sh disable=SC1091
. "$SCRIPT_DIR/lib/gitconfig.sh"
# shellcheck source=lib/perf.sh disable=SC1091
. "$SCRIPT_DIR/lib/perf.sh"

FIX=false
ASSUME_YES=false
AGENT=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix|-f)     FIX=true; shift ;;
        # The two-tier flags of earlier releases: --fix now lists every fix.
        --all|--heavy) FIX=true; shift ;;
        --yes|-y)     ASSUME_YES=true; shift ;;
        --dry-run|-d) export DRY_RUN=true; FIX=true; shift ;;
        --agent)      AGENT=true; export TUIDEV_HANDOFF_AGENT=1; shift ;;
        --help|-h)    sed -n '2,38p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done
# A person at the keyboard: the only way a CONFIRM fix is ever asked about.
# shellcheck disable=SC2034  # read by scripts/lib/fix.sh
if [[ -t 0 ]]; then FIX_TTY=true; fi
fix_begin "$FIX" "$ASSUME_YES"

print_header "tuidev Performance"
perf_collect
perf_report

if $FIX; then
    echo ""
    tuidev_manifest_enable
    perf_apply
fi
# The audit's exit status is its own: the hand-off's (an agent's exit, a
# prompt that could not be written, which it says) is not.
if $AGENT; then
    perf_handoff || true
fi
exit 0
