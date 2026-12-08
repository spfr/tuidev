#!/bin/bash
#
# Optional pack: hunk
#
# Installs hunk (https://hunk.dev), a review-first terminal diff viewer for
# agent-written changesets: multi-file review, watch mode, inline agent notes,
# and a pager mode for git. It is 0.x; `--profile full` includes it. Nothing is written
# into $HOME but the install itself: hunk's git pager wiring is a one-line opt-in printed below.
#
# Homebrew where it is the package manager; otherwise (Linux without brew, or
# brew failing) the upstream release tarball, checked against the sha256 the
# release lists, unpacked under ~/.local/share/tuidev/hunk and linked as
# ~/.local/bin/hunk (scripts/lib/reltree.sh).
#
# Entrypoint: hunk_install
# Invoked via: ./install.sh --pack hunk
#
# Upstream: https://github.com/modem-dev/hunk

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/pkg.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/pkg.sh"
# shellcheck source=../../lib/reltree.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/reltree.sh"

# Homebrew formula (homebrew-core) — declared so `update.sh --packages` can
# discover and upgrade it. Not packaged by apt/dnf/pacman.
HUNK_FORMULAE=(hunk)
HUNK_REPO="modem-dev/hunk"

# The tarball's layout is not assumed: the one file called `hunk` in it is
# linked. Only runs when neither our ~/.local/bin/hunk link nor any hunk on
# PATH is there, so a re-run (and `tuidev update`) never downloads again;
# `rm ~/.local/bin/hunk` and re-run for the newest release.
_hunk_install_direct() {
    local arch
    if ! arch="$(reltree_arch)"; then
        print_warning "hunk publishes no release binary for $(uname -m)"
        return 1
    fi
    print_step "hunk: installing the release binary"
    reltree_install "$HUNK_REPO" latest "hunkdiff-linux-$arch.tar.gz" hunk "hunk:?hunk"
}

_hunk_missing() {
    print_warning "hunk not installed (continuing)"
    print_info "Install it yourself: brew install hunk  |  npm i -g hunkdiff  (see https://github.com/modem-dev/hunk#install)"
    print_todo "Install hunk: brew install hunk  or  npm i -g hunkdiff"
}

# Our release link, ~/.local/bin/hunk into ~/.local/share/tuidev/hunk.
_hunk_release_ok() { reltree_link_ours "$HOME/.local/bin/hunk" hunk; }

# `tuidev check`'s probe: our release link counts as installed whatever PATH
# says; otherwise a hunk on PATH.
hunk_check() { _hunk_release_ok || command_exists hunk; }

hunk_install() {
    print_header "Pack: hunk"

    if reltree_configs_only; then
        :   # a configs-only repair (tuidev check --fix): nothing installed or downloaded
    elif is_linux && _hunk_release_ok; then
        print_success "hunk (already installed at $HOME/.local/bin/hunk)"
    elif is_linux && command_exists hunk && [[ "$(pkg_manager 2>/dev/null)" != brew ]]; then
        print_success "hunk (already installed at $(command -v hunk))"
    elif is_linux && [[ "$(pkg_manager 2>/dev/null)" != brew ]]; then
        _hunk_install_direct || _hunk_missing
    else
        pkg_install "${HUNK_FORMULAE[@]}" || true
        if [[ "$DRY_RUN" != true ]] && ! command_exists hunk; then
            if is_linux; then _hunk_install_direct || _hunk_missing; else _hunk_missing; fi
        fi
    fi

    print_info "Review changes:  hunk diff [--watch]   |   hunk show [REV]"
    print_info "Opt in as git's pager:  git config --global core.pager \"hunk pager\""
    print_success "hunk pack complete"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    hunk_install "$@"
fi
