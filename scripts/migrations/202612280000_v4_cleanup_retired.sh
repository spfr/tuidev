#!/bin/bash
# Migration: 202612280000_v4_cleanup_retired
#
# Unloads and removes v3 background jobs and retired internal runtime files
# left behind when upgrading from v3.x to v4.0.0:
#   - macOS LaunchAgents: dev.tuidev.link, dev.tuidev.hc
#   - Linux systemd user units: tuidev-hc.timer, tuidev-hc.service
#   - Retired internal agents modules, awk programs, herdr-plugin, shell.d files
#
# Drops removed paths from the install manifest so `tuidev check` stays clean.
# Never touches user-owned configs (~/.config/herdr, ~/.config/nvim, ~/.vim,
# ~/.claude, ~/.codex, ~/.config/ghostty).

set -eo pipefail

MIGRATION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/ui.sh disable=SC1091
. "$MIGRATION_DIR/../lib/ui.sh"
# shellcheck source=../lib/manifest.sh disable=SC1091
. "$MIGRATION_DIR/../lib/manifest.sh"

cleaned=0

# --- 1. Retired background jobs ---------------------------------------------
if is_macos; then
    for label in dev.tuidev.link dev.tuidev.hc; do
        plist="$HOME/Library/LaunchAgents/$label.plist"
        if command -v launchctl >/dev/null 2>&1 \
            && launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1; then
            launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
            print_success "unloaded retired LaunchAgent $label"
            cleaned=$((cleaned + 1))
        fi
        if [[ -e "$plist" || -L "$plist" ]]; then
            rm -f "$plist"
            tuidev_manifest_drop file "$plist"
            print_success "removed retired LaunchAgent plist $plist"
            cleaned=$((cleaned + 1))
        fi
    done
else
    unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    systemd_ready=false
    if command -v systemctl >/dev/null 2>&1 \
        && systemctl --user show-environment >/dev/null 2>&1; then
        systemd_ready=true
        systemctl --user disable --now tuidev-hc.timer tuidev-hc.service 2>/dev/null || true
    fi
    unit_removed=false
    for unit_name in tuidev-hc.timer tuidev-hc.service; do
        unit="$unit_dir/$unit_name"
        if [[ -e "$unit" || -L "$unit" ]]; then
            rm -f "$unit"
            tuidev_manifest_drop file "$unit"
            print_success "removed retired systemd unit $unit"
            cleaned=$((cleaned + 1))
            unit_removed=true
        fi
    done
    if $systemd_ready && $unit_removed; then
        systemctl --user daemon-reload 2>/dev/null || true
    fi
fi

# --- 2. Retired internal runtime files --------------------------------------
retired_files=(
    "$TUIDEV_LIB_DIR/agents/board.sh"
    "$TUIDEV_LIB_DIR/agents/hc.sh"
    "$TUIDEV_LIB_DIR/agents/hcmirror.sh"
    "$TUIDEV_LIB_DIR/agents/hcphone.sh"
    "$TUIDEV_LIB_DIR/agents/herdrlabel.sh"
    "$TUIDEV_LIB_DIR/agents/link.sh"
    "$TUIDEV_LIB_DIR/agents/awk/board_pane.awk"
    "$TUIDEV_LIB_DIR/agents/awk/board_rows.awk"
    "$TUIDEV_LIB_DIR/agents/awk/board_trace.awk"
    "$TUIDEV_LIB_DIR/agents/awk/board_view.awk"
    "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link/herdr-plugin.toml"
    "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link/run.sh"
    "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh"
    "$TUIDEV_STATE_DIR/shell.d/nvim.zsh"
)

for f in "${retired_files[@]}"; do
    if [[ -e "$f" || -L "$f" ]]; then
        rm -f "$f"
        tuidev_manifest_drop file "$f"
        print_success "removed retired file $f"
        cleaned=$((cleaned + 1))
    fi
done

for d in "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" "$TUIDEV_LIB_DIR/herdr-plugins"; do
    if [[ -d "$d" ]]; then
        rmdir "$d" 2>/dev/null || true
    fi
done

if [[ "$cleaned" -eq 0 ]]; then
    print_info "v4 cleanup: no retired v3 background jobs or runtime files present"
fi
