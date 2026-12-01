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
#   ./scripts/perf.sh              # report
#   ./scripts/perf.sh --fix        # report, tier 1 fixes (no root), then, at a terminal, offer tier 2
#   ./scripts/perf.sh --fix --all  # tier 1 and tier 2 together, one question each
#   ./scripts/perf.sh --fix --yes  # answer yes for you (needed without a terminal); see below for what it never runs
#   ./scripts/perf.sh --dry-run    # with --fix: print the commands and log lines instead
#
# Tier 1: git config --global (core.untrackedCache, core.fsmonitor) and
# tmutil addexclusion of the package stores. Tier 2: sudo pmset -c
# lowpowermode 0 (macOS), the inotify sysctl drop-in with sudo (Linux),
# tuidev update --configs (only when ~/.zshrc has tuidev's block), and
# tmutil thinlocalsnapshots / 10000000000 4.
#
# --yes answers yes to tier 1, and with --all to sudo pmset and the inotify
# drop-in. It never answers for thinning local snapshots (thinned snapshots
# cannot be restored, and may hold the only copy of files changed since the
# last backup) or for tuidev update --configs (it runs migrations that ask
# their own questions): those run only after a yes typed at a terminal; with
# --yes, or without a terminal, each is skipped with one line saying so: run
# 'tuidev perf --fix --all' in a terminal, without --yes. Without a terminal
# and without --yes nothing runs. An empty answer, or end of input, is No.
#
# Each change is logged with its undo in ~/.config/tuidev/disk.log.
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
HEAVY=false
ASSUME_YES=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix|-f)     FIX=true; shift ;;
        --all|--heavy) HEAVY=true; FIX=true; shift ;;
        --yes|-y)     ASSUME_YES=true; shift ;;
        --dry-run|-d) export DRY_RUN=true; shift ;;
        --help|-h)    sed -n '2,34p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done
# shellcheck disable=SC2034  # read by scripts/lib/perf.sh
$HEAVY && PERF_INCLUDE_HEAVY=true
# True only at a terminal without --yes: when a fix that needs a typed yes may run.
# shellcheck disable=SC2034  # read by scripts/lib/perf.sh
! $ASSUME_YES && [[ -t 0 ]] && PERF_INTERACTIVE_TIER2=true
# shellcheck disable=SC2034  # read by scripts/lib/perf.sh (why such a fix is skipped)
PERF_ASSUME_YES=$ASSUME_YES

# Yes only for y or yes typed, then Enter; anything else is no. What was
# typed while the audit ran is thrown away first, so a stray key never answers.
confirm() {
    $ASSUME_YES && return 0
    [[ -t 0 ]] || return 1
    local reply=""
    perl -MPOSIX=tcflush,TCIFLUSH -e 'tcflush(0, TCIFLUSH)' 2>/dev/null \
        || while IFS= read -r -t 1 -n 1 _; do :; done
    read -r -p "  $1 [y/N] " reply || true
    case "$reply" in y|Y|yes|Yes|YES) return 0 ;; esac
    return 1
}

print_header "tuidev Performance"
perf_collect
perf_report

eligible=$(( PERF_AUTO_TOTAL ))
if [[ "$PERF_INCLUDE_HEAVY" == true ]]; then
    eligible=$(( PERF_AUTO_TOTAL + PERF_HEAVY_TOTAL ))
fi

if $FIX && (( eligible > 0 )) && ! $ASSUME_YES && [[ ! -t 0 ]] && [[ "$DRY_RUN" != true ]]; then
    # Nothing to ask with: a fix without a terminal needs an explicit --yes.
    echo ""
    perf_plan || true
    print_info "Not a terminal and no --yes: nothing changed. Run it in a terminal, or add --yes to apply the plan above."
elif $FIX && (( eligible > 0 )); then
    echo ""
    tuidev_manifest_enable
    if [[ "$DRY_RUN" == true ]]; then perf_apply; else perf_apply confirm; fi
elif $FIX && (( PERF_HEAVY_TOTAL > 0 )) && [[ -t 0 ]]; then
    echo ""
    tuidev_manifest_enable
    perf_apply confirm
elif $FIX && (( PERF_HEAVY_TOTAL > 0 )); then
    print_info "No Tier 1 fixes; $PERF_HEAVY_TOTAL Tier 2 fix(es) available with '--fix --all'."
elif $FIX; then
    print_info "Nothing here can be fixed without you: see the fix lines above."
fi
