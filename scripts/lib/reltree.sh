#!/bin/bash
# scripts/lib/reltree.sh - install a GitHub release's .tar.gz as a tree under
# ~/.local/share/tuidev/NAME, with commands linked into ~/.local/bin, for tools
# no apt/dnf/pacman package carries at a usable version (hunk, a current
# Neovim on Linux).
#
# Source after ui.sh. Idempotent; safe to source multiple times.
#
#   . "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
#   . "$(dirname "${BASH_SOURCE[0]}")/reltree.sh"
#
# Exposes:
#   reltree_dir NAME                   where the tree lives (XDG_DATA_HOME/tuidev/NAME)
#   reltree_arch [UNAME_M]             x64|arm64 for this machine, or fails
#   reltree_install REPO TAG ASSET NAME LINK:RELPATH...
#                                      download ASSET (sha256 checked by release.sh),
#                                      extract it, swap it in as the tree NAME, and
#                                      link ~/.local/bin/LINK -> tree/RELPATH. A RELPATH
#                                      of `?FILE` is the one regular file called FILE
#                                      anywhere in the tree (a layout we haven't seen).
#                                      Records the tree and each link as `tool`.
#
# The old tree is moved aside, the new one renamed into place, then the old one
# deleted, so a failure at any step leaves the previous install working. A
# LINK that is a file or link of someone else's is never replaced. Under
# DRY_RUN: no network, no writes. RELEASE_TAG holds the tag on success.

if [[ -n "${_TUIDEV_RELTREE_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_RELTREE_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/manifest.sh"
# shellcheck source=./release.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/release.sh"

reltree_dir() { printf '%s/tuidev/%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$1"; }

reltree_arch() {
    case "${1:-$(uname -m)}" in
        x86_64|amd64) echo x64 ;;
        arm64|aarch64) echo arm64 ;;
        *) return 1 ;;
    esac
}

# A link we may (re)place: absent, or already one of ours (into the tree).
_reltree_link_ok() {
    local link="$1" tree="$2"
    [[ ! -e "$link" && ! -L "$link" ]] && return 0
    if [[ -L "$link" ]]; then
        case "$(readlink "$link")" in "$tree"/*) return 0 ;; esac
    fi
    return 1
}

reltree_install() {
    local repo="$1" tag="$2" asset="$3" name="$4" tree bindir stage root spec link rel found pairs=""
    shift 4
    tree="$(reltree_dir "$name")"
    bindir="$HOME/.local/bin"
    if [[ "$DRY_RUN" == true ]]; then
        release_install "$repo" "$tag" "$asset" "$tree/$asset"
        echo -e "${YELLOW}[DRY RUN]${NC} unpack it as $tree and link $* into $bindir"
        return 0
    fi
    command_exists tar || { print_warning "unpacking $asset needs tar"; return 1; }
    mkdir -p "$(dirname "$tree")" "$bindir" || return 1
    stage="$(mktemp -d "$(dirname "$tree")/.${name}-stage.XXXXXX")" || return 1
    mkdir -p "$stage/x"
    if ! release_install "$repo" "$tag" "$asset" "$stage/$asset"; then
        rm -rf "$stage"; return 1
    fi
    if ! tar -xzf "$stage/$asset" -C "$stage/x" 2>/dev/null; then
        print_warning "could not unpack $asset"; rm -rf "$stage"; return 1
    fi
    rm -f "$stage/$asset"
    # A single top-level directory is the tree's root.
    root="$stage/x"
    if [[ "$(find "$stage/x" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" == 1 ]]; then
        found="$(find "$stage/x" -mindepth 1 -maxdepth 1 -type d)"
        [[ -z "$found" ]] || root="$found"
    fi
    # Resolve every link target inside the new tree before touching the old one.
    for spec in "$@"; do
        link="${spec%%:*}" rel="${spec#*:}"
        if [[ "$rel" == \?* ]]; then
            found="$(find "$root" -type f -name "${rel#\?}" | head -n 1)"
            [[ -n "$found" ]] || { print_warning "$asset has no ${rel#\?} in it"; rm -rf "$stage"; return 1; }
            rel="${found#"$root"/}"
        fi
        [[ -f "$root/$rel" ]] || { print_warning "$asset has no $rel in it"; rm -rf "$stage"; return 1; }
        chmod +x "$root/$rel" 2>/dev/null || true
        _reltree_link_ok "$bindir/$link" "$tree" \
            || { print_warning "$bindir/$link is not tuidev's; left alone"; rm -rf "$stage"; return 1; }
        pairs="$pairs$link:$rel"$'\n'
    done
    [[ ! -e "$tree" ]] || mv "$tree" "$stage/old"
    if ! mv "$root" "$tree"; then
        [[ ! -e "$stage/old" ]] || mv "$stage/old" "$tree"
        rm -rf "$stage"; return 1
    fi
    while IFS=: read -r link rel; do
        [[ -n "$link" ]] || continue
        ln -sfn "$tree/$rel" "$bindir/$link"
        tuidev_manifest_record tool "$bindir/$link"
    done <<< "$pairs"
    tuidev_manifest_record tool "$tree"
    rm -rf "$stage"
    print_success "$name ${RELEASE_TAG:-} installed to $tree (sha256 checked)"
}
