#!/usr/bin/env bash
# ============================================================================
# tuidev Herdr agent detection sync
# ============================================================================
# tuidev's agent detection overrides (configs/herdr/agent-detection, written
# into ~/.config/herdr/agent-detection) brought in line with the manifests
# Herdr's server last fetched: the herdr pack's own step
# (herdr_detection_sync in scripts/lib/herdr.sh), with its checks against
# the screen captures, and nothing else. Herdr fetches new manifests on its
# own schedule, and an override built on the one before shadows the new one
# until it is rebuilt; so the monitoring pack's sampler runs this when it
# finds one stale (agents' _agents_detect_heal), and tuidev check --fix and
# tuidev update run the same sync.
#
# Usage: scripts/herdr_detection.sh [--dry-run]
#
# Only where the recorded install has the herdr pack. Another tuidev install,
# update or repair running (the update lock) wins: this leaves the overrides
# to it and exits 75 (EX_TEMPFAIL), so a caller can tell "did not run" from
# "ran": the sampler then records no attempt and tries again at its next look
# (5 minutes), not a day on. Otherwise exit 0 (the sync warns and goes on).
# The lock is held only for the sync itself: the sampler has already read the
# files and found a stale or missing override before it starts this.
# ============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/lib/config_write.sh"
# shellcheck source=lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/lib/manifest.sh"
# shellcheck source=lib/packs.sh disable=SC1091
. "$SCRIPT_DIR/lib/packs.sh"
# shellcheck source=lib/lock.sh disable=SC1091
. "$SCRIPT_DIR/lib/lock.sh"
# shellcheck source=lib/herdr.sh disable=SC1091
. "$SCRIPT_DIR/lib/herdr.sh"

case "${1:-}" in
    "")           ;;
    --dry-run|-n) DRY_RUN=true ;;
    -h|--help)    sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)            print_error "Unknown option: $1"; exit 2 ;;
esac

load_tuidev_profile || exit 0
case " $(tuidev_active_packs | tr '\n' ' ') " in *" herdr "*) ;; *) exit 0 ;; esac

if [[ "$DRY_RUN" != true ]]; then
    tuidev_update_lock >/dev/null 2>&1 || exit 75
    trap tuidev_update_unlock EXIT
    tuidev_manifest_enable
fi
herdr="$(herdr_direct_path)"; [[ -x "$herdr" ]] || herdr=herdr
herdr_detection_sync "$herdr" "$REPO_DIR/configs/herdr/agent-detection"
exit 0
