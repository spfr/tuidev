#!/bin/bash
# scripts/lib/bootstrap.sh - upfront prerequisite detection and interactive
# bootstrapping (Xcode Command Line Tools and Homebrew on macOS, plus upfront
# guidance for AI CLIs and Linux package managers).
#
# Sources ui.sh and pkg.sh itself. Idempotent; bash 3.2-clean.
#
# Policy:
#   - Never silently installs a third-party dependency.
#   - Under DRY_RUN=true or without a terminal (--yes / piped / CI), only checks
#     and prints what is needed (never prompts or mutates).
#   - On an interactive macOS terminal, offers to install missing Homebrew
#     (which also installs Xcode Command Line Tools automatically) or Xcode CLT
#     after showing the exact official command and getting explicit confirmation.
#   - After Homebrew installs, loads `brew shellenv` into the running installer
#     so the rest of the install completes in one pass.
#
# Exposes:
#   tuidev_has_clt                      true if Xcode Command Line Tools are installed (or non-macOS)
#   tuidev_bootstrap_clt [INTERACTIVE]  offer to install Xcode Command Line Tools on macOS
#   tuidev_bootstrap_brew [INTERACTIVE] [RERUN_HINT]  offer to install Homebrew on macOS
#   tuidev_preflight_prereqs INTERACTIVE NEEDS_CLT NEEDS_AI_CLIS RERUN_HINT

if [[ -n "${_TUIDEV_BOOTSTRAP_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_BOOTSTRAP_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
# shellcheck source=./pkg.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/pkg.sh"

TUIDEV_BREW_INSTALL_URL="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"

# True when Xcode Command Line Tools are present (always true off macOS).
tuidev_has_clt() {
    is_macos || return 0
    xcode-select -p >/dev/null 2>&1
}

# _bootstrap_confirm PROMPT — yes/no prompt defaulting to Yes on an interactive
# terminal. Always returns 1 when not interactive.
_bootstrap_confirm() {
    local prompt="$1" reply=""
    printf '%s [Y/n]: ' "$prompt" >&2
    read -r reply || return 1
    case "$reply" in
        ""|y|Y|yes|YES) return 0 ;;
        *)              return 1 ;;
    esac
}

# tuidev_bootstrap_clt INTERACTIVE — ensure Xcode Command Line Tools on macOS.
# Returns 0 when present (or under DRY_RUN), 1 when still missing.
tuidev_bootstrap_clt() {
    local interactive="${1:-false}"
    is_macos || return 0
    if tuidev_has_clt; then
        print_success "Xcode Command Line Tools: installed ($(xcode-select -p 2>/dev/null || echo present))"
        return 0
    fi

    if [[ "${DRY_RUN:-false}" == true ]]; then
        print_warning "Xcode Command Line Tools not found (needed for git, Homebrew, and Apple Silicon fan control)."
        print_info "[DRY RUN] would offer to run: xcode-select --install"
        return 0
    fi

    print_warning "Xcode Command Line Tools are not installed."
    print_info "They provide git, swiftc (for --pack cooling), and compilers required by Homebrew."

    if [[ "$interactive" != true ]]; then
        print_info "Install them with: xcode-select --install"
        print_todo "Install Xcode Command Line Tools: xcode-select --install"
        return 1
    fi

    if ! _bootstrap_confirm "Install Xcode Command Line Tools now (runs Apple's xcode-select --install)?"; then
        print_info "Skipped Xcode Command Line Tools. Install later with: xcode-select --install"
        print_todo "Install Xcode Command Line Tools: xcode-select --install"
        return 1
    fi

    print_step "launching Apple's Xcode Command Line Tools installer"
    xcode-select --install 2>/dev/null || true
    print_info "Click 'Install' in the macOS dialog and wait for it to finish."

    local reply=""
    while ! tuidev_has_clt; do
        printf '%s' "Press Enter once installation finishes (or type 's' to skip for now): " >&2
        read -r reply || break
        case "$reply" in
            s|S|skip|q|Q) break ;;
        esac
        if ! tuidev_has_clt; then
            print_info "Still waiting for Xcode Command Line Tools..."
        fi
    done

    if tuidev_has_clt; then
        print_success "Xcode Command Line Tools installed"
        return 0
    fi
    print_warning "Xcode Command Line Tools not detected yet (continuing; packs that need them may warn)."
    print_todo "Finish installing Xcode Command Line Tools (xcode-select --install), then re-run tuidev install"
    return 1
}

# tuidev_bootstrap_brew INTERACTIVE [RERUN_HINT] — ensure Homebrew on macOS.
# Activates Homebrew if already on disk, or offers to run the official brew.sh
# installer interactively after explicit user confirmation.
tuidev_bootstrap_brew() {
    local interactive="${1:-false}" rerun="${2:-tuidev install}"
    is_macos || return 0

    tuidev_ensure_path --with-brew
    if command_exists brew; then
        print_success "Homebrew: $(command -v brew)"
        return 0
    fi

    if [[ "${DRY_RUN:-false}" == true ]]; then
        print_warning "Homebrew not found (needed on macOS to install shell tools, Ghostty, Rectangle, SwiftBar, and packs)."
        print_info "[DRY RUN] would offer to install Homebrew from https://brew.sh (also installs Xcode Command Line Tools if needed)"
        return 0
    fi

    print_warning "Homebrew is not installed."
    print_info "tuidev uses Homebrew on macOS to install CLI tools, Ghostty, Rectangle, SwiftBar, and packs."
    if ! tuidev_has_clt; then
        print_info "Homebrew's official installer also installs Xcode Command Line Tools automatically."
    fi
    print_info "Official installer (https://brew.sh):"
    print_info "    /bin/bash -c \"\$(curl -fsSL $TUIDEV_BREW_INSTALL_URL)\""

    if [[ "$interactive" != true ]]; then
        print_info "Packages will be skipped with a warning; configs are still written."
        print_todo "Install Homebrew (https://brew.sh), then re-run: $rerun"
        return 1
    fi

    if ! _bootstrap_confirm "Install Homebrew now using the official brew.sh installer?"; then
        print_warning "Continuing without Homebrew — packages will be skipped; configs will still be written."
        print_todo "Install Homebrew (https://brew.sh), then re-run: $rerun"
        return 1
    fi

    if ! command_exists curl; then
        print_error "curl is required to download Homebrew's installer."
        print_todo "Install Homebrew (https://brew.sh), then re-run: $rerun"
        return 1
    fi

    print_step "running the official Homebrew installer (may ask for your macOS password)"
    (
        brew_script="$(mktemp "${TMPDIR:-/tmp}/tuidev-brew-install.XXXXXX")"
        trap 'rm -f "$brew_script"' EXIT INT TERM HUP
        if curl -q -fsSL --retry 2 --connect-timeout 15 --max-time 120 \
            --proto '=https' --proto-redir '=https' "$TUIDEV_BREW_INSTALL_URL" -o "$brew_script"; then
            /bin/bash "$brew_script" || print_warning "Homebrew installer exited non-zero"
        else
            print_warning "could not download Homebrew's installer from $TUIDEV_BREW_INSTALL_URL"
        fi
    )

    # Activate Homebrew in this installer process so every pack sees `brew` now.
    tuidev_ensure_path --with-brew
    if command_exists brew; then
        print_success "Homebrew installed and activated: $(command -v brew)"
        return 0
    fi

    print_warning "Homebrew is still not found on PATH — packages will be skipped for now."
    print_todo "Finish installing Homebrew (https://brew.sh), then re-run: $rerun"
    return 1
}

# tuidev_preflight_prereqs INTERACTIVE NEEDS_CLT NEEDS_AI_CLIS RERUN_HINT
# Checks OS prerequisites upfront before running packs so the user gets one
# smooth pass instead of discovering missing Homebrew / Xcode CLT halfway in.
tuidev_preflight_prereqs() {
    local interactive="${1:-false}" needs_clt="${2:-false}" needs_ai="${3:-false}" rerun="${4:-tuidev install}"

    tuidev_ensure_path --with-brew

    if is_macos; then
        tuidev_bootstrap_brew "$interactive" "$rerun" || true
        if [[ "$needs_clt" == true ]] || ! tuidev_has_clt; then
            tuidev_bootstrap_clt "$interactive" || true
        fi
    else
        local mgr
        if mgr="$(pkg_manager 2>/dev/null)"; then
            print_success "Package manager: $mgr"
            if [[ "$mgr" != brew ]] && [[ "$(id -u)" -ne 0 ]] && ! { command_exists sudo && sudo -n true 2>/dev/null; }; then
                print_info "No passwordless sudo: $mgr packages will be printed as sudo commands to run yourself."
            fi
        else
            print_warning "No supported package manager found (brew, apt-get, dnf, pacman)."
            print_info "Packages will be skipped with upstream links; configs are still written."
        fi
    fi

    if [[ "$needs_ai" == true ]]; then
        local have_claude=false have_codex=false
        command_exists claude && have_claude=true
        command_exists codex && have_codex=true
        if $have_claude || $have_codex; then
            local found=""
            $have_claude && found="claude"
            $have_codex && found="${found:+$found, }codex"
            print_success "AI CLI(s) detected: $found"
        else
            print_info "No AI CLI (claude / codex) detected yet — --pack ai-clis writes their sandbox configs so they are ready as soon as you install them:"
            print_info "    Claude Code: https://code.claude.com/docs/en/setup"
            print_info "    Codex:       https://github.com/openai/codex"
            print_todo "Install Claude Code (https://code.claude.com/docs/en/setup) and/or Codex (https://github.com/openai/codex)"
        fi
    fi
}
