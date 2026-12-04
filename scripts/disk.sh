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
#   tuidev disk                     # summary: one line per item, grouped by what to do, then the next step
#   tuidev disk --details           # every item in full: what, why, cost, command
#   tuidev disk --explain ID        # one item in full (ID: the summary's third column)
#   tuidev disk --json              # one JSON object, for an agent planning a cleanup
#   tuidev disk --quick             # skip the repos in your code folders
#   tuidev disk --min 1G            # hide items below a size (default 100M)
#   tuidev disk --verbose           # say every place looked at and how, and which are not there
#   tuidev disk --fix               # the plan, then each cleanup: what it does, its undo, one question each (y/N/all/quit)
#   tuidev disk --fix --yes         # run the SAFE cleanups without asking (for scripts); nothing else
#   tuidev disk --fix --pick        # pick from the list (What/Does/Impact/Undo preview), then one question each
#   tuidev disk --dry-run           # the plan, commands and log lines --fix would produce; changes nothing
#   tuidev disk --agent             # write a prompt with the findings for an agent CLI, and print the command to start it
#
# Every cleanup has one tier, the same in tuidev perf, mem, disk and tune:
#   SAFE     a tool's own cache command (go clean -cache, npm cache clean,
#            pnpm store prune, uv cache prune, ...): the tool fills the cache
#            again by itself. --fix asks (a: yes to every SAFE one left);
#            --fix --yes runs them.
#   CONFIRM  what frees real space or cannot be undone: fnm uninstall or uv
#            python uninstall of a superseded runtime, brew cleanup, go clean
#            -modcache, playwright uninstall, docker or podman image prune -f
#            (dangling images only, and only when the engine is this
#            machine's), xcrun simctl delete unavailable, rm -rf of caches
#            that have no cleanup command and of an idle repo's ignored build
#            folders, fnm's dead links, and git worktree remove of a clean,
#            idle worktree. Only after a yes typed at a terminal, one at a
#            time; --yes never runs one, and "all" does not cover one.
#   NEVER    a `yours` item (a worktree or repo that holds work, transcripts,
#            VM disks, volumes), another tool's storage, anything by hand.
#            Listed with the reason; no command is run for one.
#
# Without a terminal and without --yes nothing runs and nothing is asked: the
# plan is printed with the command to run. With --yes, or without a terminal,
# each CONFIRM cleanup is skipped with one line saying so. An empty answer,
# or end of input, is No; q stops; after each yes the item is checked again
# before it runs. --all and --heavy, the two-tier flags of earlier releases,
# are accepted and mean --fix.
#
# Every command run is logged in ~/.config/tuidev/disk.log with the bytes
# before and after (du, measured again) and how to get it back. --agent
# starts nothing by itself: it writes the prompt (paths, sizes and commands,
# no file contents), prints the command, and asks at a terminal before it
# starts an agent from the handoff folder. Exit 0, or 2 on a bad option or
# ID. See docs/performance.md#disk.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/disk.sh disable=SC1091
. "$SCRIPT_DIR/lib/disk.sh"

FIX=false
PICK=false
JSON=false
DETAILS=false
AGENT=false
ASSUME_YES=false
QUICK=""
EXPLAIN=""

# shellcheck disable=SC2034  # the DISK_* settings are read by the lib
while [[ $# -gt 0 ]]; do
    case "$1" in
        --fix|-f)     FIX=true; shift ;;
        # The two-tier flags of earlier releases: --fix now lists every cleanup.
        --heavy|--all) FIX=true; shift ;;
        --pick)       PICK=true; FIX=true; shift ;;
        --yes|-y)     ASSUME_YES=true; shift ;;
        --dry-run|-d) export DRY_RUN=true; shift ;;
        --json)       JSON=true; shift ;;
        --details)    DETAILS=true; shift ;;
        --agent)      AGENT=true; export TUIDEV_HANDOFF_AGENT=1; shift ;;
        --quick|-q)   QUICK=--quick; shift ;;
        --verbose|-v) DISK_VERBOSE=true; shift ;;
        --explain)
            [[ -n "${2:-}" ]] || { print_error "--explain takes an item ID (see --json)"; exit 2; }
            EXPLAIN="$2"; shift 2 ;;
        --min)
            kb="$(disk_parse_size "${2:-}")" || { print_error "--min takes a size: 0, 500M, 1G"; exit 2; }
            DISK_MIN_KB="$kb"; DISK_YOURS_MIN_KB="$kb"; shift 2 ;;
        --help|-h)    sed -n '2,57p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) print_error "Unknown option: $1"; exit 2 ;;
    esac
done

if $FIX && { $JSON || [[ -n "$EXPLAIN" ]]; }; then
    print_error "--fix/--pick goes alone: --json and --explain are for reading"
    exit 2
fi
# --dry-run alone shows what --fix would do (with a reading mode it is ignored).
if [[ "${DRY_RUN:-false}" == true ]] && ! $JSON && ! $AGENT && [[ -z "$EXPLAIN" ]]; then FIX=true; fi

# One line per stage; --verbose adds every place looked at and how.
# shellcheck disable=SC2034
if [[ "$DISK_VERBOSE" == true ]]; then DISK_PROGRESS=true; else DISK_PROGRESS=brief; fi
# A person at the keyboard: the only way a CONFIRM cleanup is ever asked about.
# shellcheck disable=SC2034  # read by scripts/lib/fix.sh
if [[ -t 0 ]]; then FIX_TTY=true; fi
fix_begin "$FIX" "$ASSUME_YES"

disk_collect ${QUICK:+"$QUICK"}

if $JSON; then
    disk_json
    exit 0
fi
if [[ -n "$EXPLAIN" ]]; then
    disk_explain "$EXPLAIN" || exit 2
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
# The audit's exit status is its own: the hand-off's (an agent's exit, a
# prompt that could not be written, which it says) is not.
if $AGENT; then
    disk_handoff || true
fi
exit 0
