#!/bin/bash
#
# Optional pack: nvim
#
# Neovim with tuidev's LazyVim config, for a terminal editor next to (or
# instead of) a GUI one. Core no longer ships an editor: locally $EDITOR is
# VS Code or Cursor when present (see ~/.zshrc). This pack:
#   - installs neovim (on Linux, the upstream release when the package is
#     older than the config needs: see _nvim_install_direct);
#   - deploys configs/nvim into ~/.config/nvim, file by file (below);
#   - drops the vim/vi/v → nvim aliases into
#     $TUIDEV_STATE_DIR/shell.d/nvim.zsh — sourced by the managed ~/.zshrc.
#
# Entrypoint: nvim_install
# Invoked via: ./install.sh --pack nvim
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/pkg.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/pkg.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"
# shellcheck source=../../lib/reltree.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/reltree.sh"

NVIM_FORMULAE=(neovim)   # read by pack_array: update, health check, uninstall

# Neovim (LazyVim) config, file by file into ~/.config/nvim. A file that is an
# unmodified copy of any version we shipped (configs/nvim/shipped.sha256) is
# upgraded with a backup; one you edited is kept; new files are added. Runs on
# install and on every `update.sh --configs`, so config fixes reach existing
# machines. Files you added yourself are never touched.
#
# Only a tree tuidev owns is managed: an absent ~/.config/nvim, or one whose
# init.lua is (a shipped version of) ours or that the manifest records. Your own
# Neovim config — a LazyVim starter, kickstart, anything — is left alone, so
# our plugin specs never land in its lua/plugins/.
_nvim_config_is_ours() {
    local src_root="$1" dest_root="$2" init="$2/init.lua"
    [[ -e "$dest_root" ]] || return 0
    [[ -f "$init" ]] || return 1
    cmp -s "$init" "$src_root/init.lua" && return 0
    tuidev_is_shipped "$init" "$src_root/init.lua" "$src_root/shipped.sha256" init.lua && return 0
    tuidev_manifest_has dir "$dest_root" || tuidev_manifest_has file "$init"
}

_nvim_install_config() {
    local src_root="$REPO_ROOT/configs/nvim" dest_root="$HOME/.config/nvim" src rel
    [[ -d "$src_root" ]] || return 0
    command_exists nvim || return 0
    if ! _nvim_config_is_ours "$src_root" "$dest_root"; then
        print_info "keeping your own Neovim config in $dest_root (tuidev's is in $src_root)"
        return 0
    fi
    print_step "Neovim config -> $dest_root"
    while IFS= read -r src; do
        rel="${src#"$src_root"/}"
        [[ "$rel" == shipped.sha256 ]] && continue
        install_config "$dest_root/$rel" "$src" \
            --upgrade-shipped "$src_root/shipped.sha256" --shipped-name "$rel"
    done < <(find "$src_root" -type f -not -name '.*' | LC_ALL=C sort)
}

# The vim/vi/v aliases live in our own shell.d dir, not the user's ~/.zshrc.
_nvim_install_fragment() {
    local src="$REPO_ROOT/configs/zsh/nvim.zsh"
    [[ -f "$src" ]] || { print_warning "nvim fragment missing: $src"; return 0; }
    install_config "$TUIDEV_STATE_DIR/shell.d/nvim.zsh" "$src" --overwrite
}

# The oldest Neovim the LazyVim config runs on (LazyVim's documented minimum).
# apt's neovim is older (Debian 12: 0.7, Ubuntu 24.04: 0.9), so on Linux a
# package that is too old is followed by the upstream release tree.
NVIM_MIN_VERSION="0.11.2"

# _nvim_version_ok [MIN] — the nvim on PATH is at least MIN.
_nvim_version_ok() {
    command_exists nvim || return 1
    _nvim_bin_version_ok nvim "${1:-$NVIM_MIN_VERSION}"
}

# _nvim_release_ok — ~/.local/bin/nvim is our link into the release tree and
# that nvim is new enough: installed, whatever comes first on PATH (apt's
# /usr/bin/nvim before ~/.local/bin must not make every update download and
# swap the tree again).
_nvim_release_ok() {
    local link="$HOME/.local/bin/nvim"
    reltree_link_ours "$link" nvim && _nvim_bin_version_ok "$link"
}

# _nvim_bin_version_ok BIN [MIN] — BIN reports a version of at least MIN.
_nvim_bin_version_ok() {
    local bin="$1" min="${2:-$NVIM_MIN_VERSION}" v h1 h2 h3 w1 w2 w3
    v="$("$bin" --version 2>/dev/null | sed -n '1s/^NVIM v\{0,1\}\([0-9][0-9.]*\).*/\1/p')"
    [[ -n "$v" ]] || return 1
    IFS=. read -r h1 h2 h3 <<< "$v"
    IFS=. read -r w1 w2 w3 <<< "$min"
    h1="${h1:-0}" h2="${h2:-0}" h3="${h3:-0}" w1="${w1:-0}" w2="${w2:-0}" w3="${w3:-0}"
    (( h1 != w1 )) && { (( h1 > w1 )); return; }
    (( h2 != w2 )) && { (( h2 > w2 )); return; }
    (( h3 >= w3 ))
}

# `tuidev check`'s probe: on Linux our release tree counts as installed
# whatever PATH says, and an nvim older than the config needs as missing.
nvim_check() {
    if is_linux && _nvim_release_ok; then return 0; fi
    command_exists nvim || return 1
    is_linux || return 0
    _nvim_version_ok
}

# Linux release tree: ~/.local/share/tuidev/nvim (one version, swapped in whole),
# ~/.local/bin/nvim linked to it; sha256 checked, recorded for uninstall
# (scripts/lib/reltree.sh). A nvim that is new enough, ours included wherever
# it sits on PATH, is never touched, so a re-run does not download again.
_nvim_install_direct() {
    local arch
    case "$(uname -m)" in
        x86_64|amd64) arch=x86_64 ;;
        arm64|aarch64) arch=arm64 ;;
        *) print_warning "Neovim publishes no release for $(uname -m)"; return 1 ;;
    esac
    print_step "nvim: installing the release (the package is missing or older than $NVIM_MIN_VERSION)"
    reltree_install neovim/neovim latest "nvim-linux-$arch.tar.gz" nvim "nvim:bin/nvim"
}

nvim_install() {
    print_header "Pack: nvim"
    if reltree_configs_only; then
        :   # a configs-only repair (tuidev check --fix): nothing installed or downloaded
    elif is_linux && _nvim_release_ok; then
        print_success "neovim (already installed at $HOME/.local/bin/nvim)"
    elif is_linux && _nvim_version_ok; then
        print_success "neovim (already installed at $(command -v nvim))"
    else
        pkg_install "${NVIM_FORMULAE[@]}" || print_warning "neovim not installed (continuing)"
        if is_linux && { [[ "$DRY_RUN" == true ]] || ! _nvim_version_ok; }; then
            _nvim_install_direct \
                || print_warning "neovim is missing or older than $NVIM_MIN_VERSION: the LazyVim config needs a newer one (continuing)"
        fi
    fi
    _nvim_install_config
    _nvim_install_fragment
    print_success "nvim pack complete"
}

# Run if executed directly.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    nvim_install "$@"
fi
