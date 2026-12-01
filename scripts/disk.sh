#!/bin/bash
# ============================================================================
# tuidev disk audit
# ============================================================================
# What developer and agent work has left on disk: tool caches, package stores,
# superseded runtimes, container storage, agent transcripts, build output of
# repos no one touches, leftover worktrees. Each with its size, a verdict
# (regenerable, stale, managed, yours), what it is, why, what reclaiming it
# costs, and the command. It says on stderr what it is doing (--verbose: every
# place and how).
# Reading changes nothing; nothing is deleted without a yes.
#
# Usage:
#   ./scripts/disk.sh               # summary: one line per item, grouped by what to do, then the next step
#   ./scripts/disk.sh --details     # every item in full: what, why, cost, command
#   ./scripts/disk.sh --explain ID  # one item in full (ID: the summary's third column)
#   ./scripts/disk.sh --agent       # ask Claude Code or Codex for a cleanup plan (read-only; sends them the audit)
#   ./scripts/disk.sh --json        # one JSON object, for an agent planning a cleanup
#   ./scripts/disk.sh --quick       # skip the repos in your code folders
#   ./scripts/disk.sh --min 1G      # hide items below a size (default 100M)
#   ./scripts/disk.sh --verbose     # say every place looked at and how, and which are not there
#   ./scripts/disk.sh --fix         # tier 1, one question each; then, at a terminal, offer to review tier 2
#   ./scripts/disk.sh --fix --all   # tier 1 and tier 2 together, one question each
#   ./scripts/disk.sh --fix --pick  # pick from tier 1 and tier 2 (What/Does/Impact preview), then one question each
#   ./scripts/disk.sh --fix --yes   # answer yes for you (needed without a terminal); see below for what it never runs
#   ./scripts/disk.sh --dry-run     # with --fix: print the plan, commands and log lines only
#
# Tier 1 runs only a tool's own cache command (go clean -cache, npm cache
# clean, pnpm store prune, uv cache prune, fnm uninstall of a superseded
# Node, ...). Tier 2 adds heavier ones: brew cleanup, go clean -modcache,
# playwright uninstall, docker or podman image prune -f (dangling images
# only, and only when the engine is this machine's), xcrun simctl delete
# unavailable, rm -rf of caches that have no cleanup command and of an idle
# repo's ignored build folders, fnm's dead links, and git worktree remove of
# a clean, idle worktree. Never a `yours` item.
#
# --yes answers yes to tier 1, and with --all to tier 2 commands that are a
# tool's own cache command and regenerable (brew cleanup, go clean
# -modcache, pnpm store prune, playwright uninstall). It never answers for
# what cannot be undone: worktree removal, every rm -rf of a folder, fnm's
# dead links, docker or podman image prune, xcrun simctl delete unavailable.
# Those run only after a yes typed at a terminal; with --yes, or without a
# terminal, each is skipped with one line saying so: run 'tuidev disk --fix
# --all' (or --pick) in a terminal, without --yes. Without a terminal and
# without --yes nothing runs. An empty answer, or end of input, is No; after
# each yes the item is checked again before it runs.
#
# Every command run is logged in ~/.config/tuidev/disk.log. Exit 0, or 2 on
# a bad option or ID. See docs/performance.md#disk.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/disk.sh disable=SC1091
. "$SCRIPT_DIR/lib/disk.sh"

FIX=false
HEAVY=false
PICK=false
JSON=false
DETAILS=false
AGENT=false
QUICK=""
EXPLAIN=""

# shellcheck disable=SC2034  # the DISK_* settings are read by the lib
while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix|-f)     FIX=true; shift ;;
        --heavy|--all) HEAVY=true; FIX=true; shift ;;
        --pick)       PICK=true; FIX=true; shift ;;
        --yes|-y)     DISK_ASSUME_YES=true; shift ;;
        --dry-run|-d) export DRY_RUN=true; shift ;;
        --json)       JSON=true; shift ;;
        --details)    DETAILS=true; shift ;;
        --agent)      AGENT=true; shift ;;
        --quick|-q)   QUICK=--quick; shift ;;
        --verbose|-v) DISK_VERBOSE=true; shift ;;
        --explain)
            [[ -n "${2:-}" ]] || { print_error "--explain takes an item ID (see --json)"; exit 2; }
            EXPLAIN="$2"; shift 2 ;;
        --min)
            kb="$(disk_parse_size "${2:-}")" || { print_error "--min takes a size: 0, 500M, 1G"; exit 2; }
            DISK_MIN_KB="$kb"; DISK_YOURS_MIN_KB="$kb"; shift 2 ;;
        --help|-h)    sed -n '2,50p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done

if { $FIX || $HEAVY || $PICK; } && { $JSON || $AGENT || [[ -n "$EXPLAIN" ]]; }; then
    print_error "--fix/--all/--pick goes alone: --json, --agent and --explain are for reading"
    exit 2
fi
# shellcheck disable=SC2034  # read by scripts/lib/disk.sh
if $HEAVY; then DISK_INCLUDE_HEAVY=true; fi

# One line per stage; --verbose adds every place looked at and how.
# shellcheck disable=SC2034
if [[ "$DISK_VERBOSE" == true ]]; then DISK_PROGRESS=true; else DISK_PROGRESS=brief; fi
# shellcheck disable=SC2034
if [[ -t 0 ]]; then DISK_INTERACTIVE=true; fi

disk_collect ${QUICK:+"$QUICK"}

if $JSON; then
    disk_json
    exit 0
fi
if [[ -n "$EXPLAIN" ]]; then
    disk_explain "$EXPLAIN" || exit 2
    exit 0
fi

if $AGENT; then
    disk_agent || exit 1
    exit 0
fi

print_header "tuidev Disk"
if $DETAILS; then disk_report; else disk_summary; fi

if $PICK; then
    echo ""
    disk_pick
elif $FIX; then
    echo ""
    disk_apply
fi
