#!/bin/bash
# scripts/install/packs/ui.sh - install pack: Ghostty terminal config.
#
# Contract (shared by all pack scripts under scripts/install/packs/):
#   - Source scripts/lib/ui.sh.
#   - Respect DRY_RUN=true|false from environment.
#   - Expose a function named after the pack (here: ui_install).
#   - When sourced, only define functions; do nothing.
#   - When executed directly, call the entrypoint function.
#
# Scope of 'ui':
#   Ghostty config (managed block). macOS only — no-op + print_info elsewhere.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# No casks in v4; Ghostty itself is installed by core, and Rectangle was dropped.
# shellcheck disable=SC2034  # read by pack_array
UI_CASKS=()

# _ui_ghostty_block_has FILE REGEX — does tuidev's Ghostty block in FILE, as
# it stands, have a line matching REGEX?
_ui_ghostty_block_has() {
    local block
    [[ -f "$1" ]] || return 1
    # Read whole, then matched: under pipefail a `| grep -q` that stops at
    # the first match can end the reader with SIGPIPE and read as "no".
    block="$(read_managed_block "$1" tuidev-ghostty 2>/dev/null)" || return 1
    grep -qE "$2" <<< "$block"
}

# Ghostty config (terminal emulator), a managed block. The global quick-terminal
# key is opt-in. The run that takes it out of a block on disk says so, once,
# with the line that brings it back.
_ui_install_ghostty() {
    local ghostty_src="$REPO_ROOT/configs/ghostty/config"
    if [[ ! -f "$ghostty_src" ]]; then
        print_warning "Ghostty config missing in repo: $ghostty_src"
        return 0
    fi
    print_step "installing Ghostty config (managed block)"
    local ghostty_dest="$HOME/.config/ghostty/config" ghostty_was=""
    local palette_re='^keybind = cmd\+p=text:' quick_re='^keybind = global:[^=]*=toggle_quick_terminal'
    local had_palette=false had_quick=false
    [[ ! -f "$ghostty_dest" ]] || ghostty_was="$(cksum < "$ghostty_dest")"
    ! _ui_ghostty_block_has "$ghostty_dest" "$palette_re" || had_palette=true
    ! _ui_ghostty_block_has "$ghostty_dest" "$quick_re" || had_quick=true
    install_config "$ghostty_dest" "$ghostty_src" --managed-block tuidev-ghostty
    if [[ "$had_palette" == true ]] && ! grep -qE "$palette_re" "$ghostty_src"; then
        print_info "Ghostty: Cmd+P left this block: outside a multiplexer it typed a literal ctrl+b and an \"a\"."
        print_info "  To bind it yourself, add outside tuidev's blocks:"
        # print_info is `echo -e`: four backslashes print one.
        print_info "    keybind = cmd+p=text:\\\\x02a"
    fi
    if [[ "$had_quick" == true ]] && ! grep -qE "$quick_re" "$ghostty_src"; then
        print_info "Ghostty: Ctrl+\` no longer opens the quick terminal: a global key is taken from every app (it is VS Code's toggle-terminal)."
        print_info "  To keep it, add outside tuidev's blocks:"
        print_info "    keybind = global:ctrl+grave_accent=toggle_quick_terminal"
    fi
    # Ghostty reads its config at start: an open one keeps the old keys.
    if [[ -f "$ghostty_dest" && "$(cksum < "$ghostty_dest")" != "$ghostty_was" ]] \
        && pgrep -xq ghostty 2>/dev/null; then
        print_info "Ghostty's config changed: press Cmd+Shift+, in Ghostty to reload it"
        print_todo "Reload Ghostty's config: press Cmd+Shift+, in Ghostty"
    fi
}

ui_install() {
    print_header "Pack: ui"

    if ! is_macos; then
        # An expected skip: information, not a pack warning.
        print_info "ui pack is macOS-only; skipping on this platform"
        return 0
    fi

    _ui_install_ghostty

    print_success "ui pack complete"
}

ui_check() {
    is_macos || return 0
    local ghostty_dest="$HOME/.config/ghostty/config"
    [[ -f "$ghostty_dest" ]] && grep -qF 'tuidev managed (tuidev-ghostty)' "$ghostty_dest"
}

# Run if executed directly.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    ui_install "$@"
fi
