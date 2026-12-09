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
#   reltree_configs_only               true under TUIDEV_CONFIGS_ONLY=1 (a
#                                      configs-only repair: nothing installed)
#   reltree_link_ours LINK NAME        LINK is our link into the tree NAME, and
#                                      its target is there and executable
#   reltree_install REPO TAG ASSET NAME LINK:RELPATH...
#                                      download ASSET (sha256 checked by release.sh),
#                                      extract it, swap it in as the tree NAME, and
#                                      link ~/.local/bin/LINK -> tree/RELPATH. A RELPATH
#                                      of `?FILE` is the one regular file called FILE
#                                      anywhere in the tree (a layout we haven't seen).
#                                      Records the tree and each link made as `tool`.
#
# The old tree is moved aside, the new one renamed into place, then the old one
# deleted, so a failure at any step leaves the previous install working. The
# work runs in a subshell whose EXIT trap removes the stage dir and puts the
# old tree back when the new one is not in place, so Ctrl-C, SIGTERM or SIGHUP
# leave nothing behind; one arriving during the swap waits until the tree and
# its links are in place. A LINK that is a file or link of someone else's is
# never replaced; a link that cannot be made is a warning and is not recorded.
# Under DRY_RUN: no network, no writes. Under TUIDEV_CONFIGS_ONLY=1: nothing
# at all, quietly, status 0. RELTREE_STATUS says how it went (installed,
# skipped, failed); RELEASE_TAG holds the tag on success, RELEASE_ERROR the
# reason on failure (already printed as a warning).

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

# shellcheck disable=SC2034  # read by callers
RELTREE_STATUS=""

reltree_dir() { printf '%s/tuidev/%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$1"; }

# `tuidev check --fix` exports TUIDEV_CONFIGS_ONLY=1 for a configs-only repair.
reltree_configs_only() { [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]]; }

# reltree_link_ours LINK NAME: installed, whatever PATH puts first.
reltree_link_ours() {
    local link="$1" tree
    tree="$(reltree_dir "$2")"
    [[ -L "$link" && -x "$link" ]] || return 1
    case "$(readlink "$link")" in "$tree"/*) return 0 ;; esac
    return 1
}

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

# The fetch's EXIT trap: the old tree goes back when the new one is not in
# place, then the stage dir goes. An old tree that cannot be put back keeps
# its stage dir, so it is never deleted.
_reltree_cleanup() {
    [[ -n "$_RT_STAGE" && -d "$_RT_STAGE" ]] || return 0
    if [[ -e "$_RT_STAGE/old" && ! -e "$_RT_TREE" && ! -L "$_RT_TREE" ]]; then
        if ! mv "$_RT_STAGE/old" "$_RT_TREE" 2>/dev/null; then
            printf 'err could not put the previous tree back: it is in %s/old\n' "$_RT_STAGE" >&3
            return 0
        fi
    fi
    rm -rf "$_RT_STAGE"
}

# _reltree_fetch REPO TAG ASSET NAME TREE BINDIR LINK:RELPATH... — the
# download, unpack and swap, run in a subshell of its own (as herdr_core.sh's
# fetch is), so its EXIT trap cleans up however it ends, an interrupt
# included, and touches no trap of the installer's. It reports on fd 3, one
# line each: `tag TAG`, `tree` (the new tree is in place), `link PATH` (made),
# `warn MSG` (a link not made), then `ok`; or `err MSG`.
_reltree_fetch() {
    local repo="$1" tag="$2" asset="$3" name="$4" tree="$5" bindir="$6"
    local root spec link rel found pairs="" linked=true
    shift 6
    _RT_STAGE="" _RT_TREE="$tree" _RT_SIG=""
    trap '_reltree_cleanup' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    _rt_err() { printf 'err %s\n' "$1" >&3; return 1; }

    _RT_STAGE="$(mktemp -d "$(dirname "$tree")/.${name}-stage.XXXXXX")" \
        || { _rt_err "could not create a stage dir next to $tree"; return 1; }
    mkdir -p "$_RT_STAGE/x" || { _rt_err "could not create a stage dir next to $tree"; return 1; }
    if ! RELEASE_QUIET=1 release_install "$repo" "$tag" "$asset" "$_RT_STAGE/$asset"; then
        _rt_err "${RELEASE_ERROR:-the download of $asset failed}"; return 1
    fi
    printf 'tag %s\n' "${RELEASE_TAG:-}" >&3
    if ! tar -xzf "$_RT_STAGE/$asset" -C "$_RT_STAGE/x" 2>/dev/null; then
        _rt_err "could not unpack $asset"; return 1
    fi
    rm -f "$_RT_STAGE/$asset"
    # A single top-level directory is the tree's root.
    root="$_RT_STAGE/x"
    if [[ "$(find "$_RT_STAGE/x" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" == 1 ]]; then
        found="$(find "$_RT_STAGE/x" -mindepth 1 -maxdepth 1 -type d)"
        [[ -z "$found" ]] || root="$found"
    fi
    # Resolve every link target inside the new tree before touching the old one.
    for spec in "$@"; do
        link="${spec%%:*}" rel="${spec#*:}"
        if [[ "$rel" == \?* ]]; then
            found="$(find "$root" -type f -name "${rel#\?}" | head -n 1)"
            [[ -n "$found" ]] || { _rt_err "$asset has no ${rel#\?} in it"; return 1; }
            rel="${found#"$root"/}"
        fi
        [[ -f "$root/$rel" ]] || { _rt_err "$asset has no $rel in it"; return 1; }
        chmod +x "$root/$rel" 2>/dev/null || true
        _reltree_link_ok "$bindir/$link" "$tree" || { _rt_err "$bindir/$link is not tuidev's; left alone"; return 1; }
        pairs="$pairs$link:$rel"$'\n'
    done

    # The swap. An interrupt now is held until the new tree and its links are
    # in place, or the old tree is back, then acted on.
    trap '_RT_SIG=130' INT
    trap '_RT_SIG=143' TERM
    trap '_RT_SIG=129' HUP
    if [[ -e "$tree" || -L "$tree" ]] && ! mv "$tree" "$_RT_STAGE/old" 2>/dev/null; then
        _rt_err "could not move the previous $tree aside; it is left as it was"
        [[ -z "$_RT_SIG" ]] || exit "$_RT_SIG"
        return 1
    fi
    if ! mv "$root" "$tree" 2>/dev/null; then
        _rt_err "could not move the new tree into $tree; the previous one is kept"
        [[ -z "$_RT_SIG" ]] || exit "$_RT_SIG"
        return 1   # the EXIT trap puts the old tree back
    fi
    printf 'tree\n' >&3
    while IFS=: read -r link rel; do
        [[ -n "$link" ]] || continue
        if ln -sfn "$tree/$rel" "$bindir/$link" 2>/dev/null; then
            printf 'link %s\n' "$bindir/$link" >&3
        else
            printf 'warn could not link %s to %s\n' "$bindir/$link" "$tree/$rel" >&3
            linked=false
        fi
    done <<< "$pairs"
    [[ "$linked" != true ]] || printf 'ok\n' >&3
    [[ -z "$_RT_SIG" ]] || exit "$_RT_SIG"
    [[ "$linked" == true ]]
}

# shellcheck disable=SC2034  # RELTREE_STATUS and RELEASE_ERROR are read by callers
reltree_install() {
    local repo="$1" tag="$2" asset="$3" name="$4" tree bindir out line rc=0 err="" placed=false ok=false
    shift 4
    RELTREE_STATUS=failed
    tree="$(reltree_dir "$name")"
    bindir="$HOME/.local/bin"
    if reltree_configs_only; then
        RELTREE_STATUS=skipped
        return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
        release_install "$repo" "$tag" "$asset" "$tree/$asset"
        echo -e "${YELLOW}[DRY RUN]${NC} unpack it as $tree and link $* into $bindir"
        RELTREE_STATUS=installed
        return 0
    fi
    command_exists tar || { print_warning "unpacking $asset needs tar"; return 1; }
    mkdir -p "$(dirname "$tree")" "$bindir" || return 1
    { out="$( (_reltree_fetch "$repo" "$tag" "$asset" "$name" "$tree" "$bindir" "$@") 3>&1 1>&4 )" || rc=$?; } 4>&1
    while IFS= read -r line; do
        case "$line" in
            "tag "*)  RELEASE_TAG="${line#tag }" ;;
            tree)     placed=true ;;
            "link "*) tuidev_manifest_record tool "${line#link }" ;;
            "warn "*) print_warning "${line#warn }" ;;
            "err "*)  err="${line#err }" ;;
            ok)       ok=true ;;
        esac
    done <<< "$out"
    [[ "$placed" != true ]] || tuidev_manifest_record tool "$tree"
    if [[ "$ok" == true ]]; then
        RELTREE_STATUS=installed
        print_success "$name ${RELEASE_TAG:-} installed to $tree (sha256 checked)"
        return "$rc"
    fi
    RELEASE_ERROR="${err:-the install of $name stopped (status $rc)}"
    if [[ -n "$err" || $rc -gt 1 ]]; then print_warning "$RELEASE_ERROR"; fi
    [[ $rc -ne 0 ]] || rc=1
    return "$rc"
}
