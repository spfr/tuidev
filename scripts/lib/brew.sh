#!/bin/bash
# scripts/lib/brew.sh - shared Homebrew helpers for install packs.
#
# Source after ui.sh. Idempotent; safe to source multiple times.
#
#   . "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
#   . "$(dirname "${BASH_SOURCE[0]}")/brew.sh"
#
# Exposes:
#   brew_update_once        runs `brew update --quiet` at most once per process
#   brew_has_formula NAME   true if a formula is installed
#   brew_has_cask NAME      true if a cask is installed
#   brew_install_formula N  idempotent formula install via run_cmd
#   brew_install_cask N     idempotent cask install via run_cmd
#   brew_install_formulae … idempotent install of one or more formulae
#   brew_install_casks …    idempotent install of one or more casks
#
# Caching: first `brew_has_formula` / `brew_has_cask` call populates a
# newline-separated list via `brew list` once instead of once per probe.
# Plain strings (not associative arrays) keep this compatible with the
# macOS-shipped bash 3.2.

if [[ -n "${_TUIDEV_BREW_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_BREW_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
# Manifest recording. A no-op unless a caller enabled it (install.sh does), so
# packs get "record what we installed" for free without knowing about it.
# shellcheck source=./manifest.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/manifest.sh"

export _TUIDEV_INSTALLED_FORMULAE=""
export _TUIDEV_INSTALLED_CASKS=""
export _TUIDEV_BREW_FORMULA_CACHED=0
export _TUIDEV_BREW_CASK_CACHED=0

_brew_cache_formulae() {
    [[ "$_TUIDEV_BREW_FORMULA_CACHED" = 1 ]] && return 0
    if command_exists brew; then
        _TUIDEV_INSTALLED_FORMULAE="$(brew list --formula -1 2>/dev/null)"
    fi
    _TUIDEV_BREW_FORMULA_CACHED=1
}

_brew_cache_casks() {
    [[ "$_TUIDEV_BREW_CASK_CACHED" = 1 ]] && return 0
    if command_exists brew; then
        _TUIDEV_INSTALLED_CASKS="$(brew list --cask -1 2>/dev/null)"
    fi
    _TUIDEV_BREW_CASK_CACHED=1
}

brew_has_formula() {
    _brew_cache_formulae
    [[ -n "$_TUIDEV_INSTALLED_FORMULAE" ]] && \
        printf '%s\n' "$_TUIDEV_INSTALLED_FORMULAE" | grep -qxF "$1"
}

brew_has_cask() {
    _brew_cache_casks
    [[ -n "$_TUIDEV_INSTALLED_CASKS" ]] && \
        printf '%s\n' "$_TUIDEV_INSTALLED_CASKS" | grep -qxF "$1"
}

# Run `brew update --quiet` at most once per process. Packs that need a
# fresh index just call this; the second+ callers are no-ops.
brew_update_once() {
    [[ -n "${_TUIDEV_BREW_UPDATED:-}" ]] && return 0
    if ! command_exists brew; then
        _TUIDEV_BREW_UPDATED=1
        return 0
    fi
    print_step "updating Homebrew metadata"
    run_cmd brew update --quiet || print_warning "brew update failed (continuing)"
    _TUIDEV_BREW_UPDATED=1
}

# The .app bundle name (without .app) a cask installs.
tuidev_cask_app() {
    case "$1" in
        ghostty)       echo "Ghostty" ;;
        rectangle)     echo "Rectangle" ;;
        swiftbar)      echo "SwiftBar" ;;
        tailscale-app) echo "Tailscale" ;;
        *)             printf '%s%s\n' "$(printf '%s' "${1:0:1}" | tr '[:lower:]' '[:upper:]')" "${1:1}" ;;
    esac
}

# CLI binary a cask also exposes on PATH, when checking manually-installed copies.
tuidev_cask_binary() {
    case "$1" in
        ghostty)       echo "ghostty" ;;
        tailscale-app) echo "tailscale" ;;
        *)             echo "" ;;
    esac
}

# tuidev_cask_find_app CASK — print path to an existing .app bundle if found.
# Honors TUIDEV_APP_DIRS (colon-separated) for testing; defaults to /Applications:~/Applications.
tuidev_cask_find_app() {
    local app dir dirs="${TUIDEV_APP_DIRS:-/Applications:$HOME/Applications}"
    local -a dir_list=()
    app="$(tuidev_cask_app "$1")"
    IFS=: read -r -a dir_list <<<"$dirs"
    for dir in ${dir_list[@]+"${dir_list[@]}"}; do
        [[ -n "$dir" ]] || continue
        # Contents/Info.plist: an emptied leftover directory is not an app.
        if [[ -f "$dir/$app.app/Contents/Info.plist" ]]; then
            printf '%s\n' "$dir/$app.app"
            return 0
        fi
    done
    return 1
}

# The command a formula puts on PATH, when it differs from the formula name.
# Empty for formulae that ship no command (zsh plugins).
tuidev_formula_binary() {
    case "$1" in
        ripgrep)   echo rg ;;
        neovim)    echo nvim ;;
        git-delta) echo delta ;;
        tealdeer)  echo tldr ;;
        bottom)    echo btm ;;
        zsh-autosuggestions|zsh-completions|zsh-syntax-highlighting) echo "" ;;
        *)         echo "$1" ;;
    esac
}

# _brew_cmd_provided CMD — CMD is on PATH from a non-system source (another
# formula, a manual install). macOS system copies in /usr/bin and friends —
# Apple's git shim, /usr/bin/jq — don't count: the pack wants the brew build.
_brew_cmd_provided() {
    local p
    p="$(command -v "$1")" || return 1
    if is_macos; then
        case "$p" in /usr/bin/*|/bin/*|/usr/sbin/*|/sbin/*) return 1 ;; esac
    fi
    return 0
}

brew_install_formula() {
    local f="$1" bin
    bin="$(tuidev_formula_binary "$f")"
    if brew_has_formula "$f"; then
        print_success "$f (already present)"
        tuidev_record_outcome pkg_existing "$f"
    elif [[ -n "$bin" ]] && _brew_cmd_provided "$bin"; then
        # Something else already provides the command (another formula such
        # as `tldr` for tealdeer, a system package, a manual install). Leave
        # it: installing would conflict or shadow what the user chose.
        print_success "$f (\`$bin\` already provided by $(command -v "$bin"))"
        tuidev_record_outcome pkg_existing "$f"
    elif [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]]; then
        return 0   # tuidev check --fix re-applies configs only: no installs
    else
        print_step "installing $f"
        if run_cmd brew install "$f"; then
            print_success "$f"
            [[ "$DRY_RUN" == true ]] || _TUIDEV_INSTALLED_FORMULAE="${_TUIDEV_INSTALLED_FORMULAE}"$'\n'"$f"
            # Only formulae *we* installed are recorded, so uninstall never
            # removes one the user already had.
            tuidev_manifest_record formula "$f"
            tuidev_record_outcome pkg_installed "$f"
        else
            print_warning "failed: $f (continuing)"
        fi
    fi
}

brew_install_cask() {
    local c="$1" app_path="" bin=""
    if brew_has_cask "$c"; then
        print_success "$c (already installed via Homebrew)"
        tuidev_record_outcome pkg_existing "$c"
    elif app_path="$(tuidev_cask_find_app "$c")"; then
        print_success "$c (already installed at $(tuidev_pretty_path "$app_path") — keeping your copy)"
        tuidev_record_outcome pkg_existing "$c"
    elif { bin="$(tuidev_cask_binary "$c")"; [[ -n "$bin" ]] && _brew_cmd_provided "$bin"; }; then
        print_success "$c (\`$bin\` already installed at $(command -v "$bin") — keeping it)"
        tuidev_record_outcome pkg_existing "$c"
    elif [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]]; then
        return 0   # tuidev check --fix re-applies configs only: no installs
    elif ! command_exists brew; then
        print_warning "Homebrew not found — skipping app $c (install from https://brew.sh)"
        return 1
    else
        print_step "installing cask $c"
        if run_cmd brew install --cask "$c"; then
            print_success "$c"
            [[ "$DRY_RUN" == true ]] || _TUIDEV_INSTALLED_CASKS="${_TUIDEV_INSTALLED_CASKS}"$'\n'"$c"
            tuidev_manifest_record cask "$c"
            tuidev_record_outcome pkg_installed "$c"
        else
            print_warning "failed: $c (continuing)"
        fi
    fi
}

# Plural convenience wrappers — install each argument via the singular helper.
# Callers decide whether to brew_update_once first. Usage:
#   brew_install_formulae "${PACK_FORMULAE[@]}"
#   brew_install_casks    "${PACK_CASKS[@]}"
brew_install_formulae() {
    local f
    for f in "$@"; do brew_install_formula "$f"; done
}

brew_install_casks() {
    local c
    for c in "$@"; do brew_install_cask "$c"; done
}
