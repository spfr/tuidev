#!/bin/bash
# scripts/lib/spotlight.sh — macOS Spotlight Search Privacy exclusions via
# CoreServices (_MDCopyExclusionList / _MDSetExclusion) in spotlight.jxa.
#
# Never needs sudo, compiles nothing, and falls back cleanly (exit 3) when a
# macOS release lacks the private symbols or a sandbox blocks mds.
#
# Interface (source after ui.sh; bash 3.2 clean; honors DRY_RUN):
#   spotlight_available              true when the API responds (cached per run)
#   spotlight_list                   one canonical excluded path per line
#   spotlight_canonical DIR          canonical physical path (matches Spotlight)
#   spotlight_excluded_by DIR [LIST] prints the matching entry (exact or parent)
#   spotlight_is_excluded DIR [LIST] true when DIR or an ancestor is excluded
#   spotlight_add DIR                exclude DIR and verify by readback
#   spotlight_remove DIR             stop excluding DIR and verify by readback
#
# Tests set TUIDEV_SPOTLIGHT_HELPER to a stub script so the live Search Privacy
# list is never touched.

_SPOTLIGHT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ui.sh disable=SC1091
declare -F is_macos >/dev/null || . "$_SPOTLIGHT_LIB_DIR/ui.sh"

_SPOTLIGHT_JXA="$_SPOTLIGHT_LIB_DIR/spotlight.jxa"
# Cached availability ("yes", "no", or "" to probe again). Tests that swap
# stubs mid-process clear _SPOTLIGHT_AVAIL="".
_SPOTLIGHT_AVAIL=""

_spotlight_run() {
    if [[ -n "${TUIDEV_SPOTLIGHT_HELPER:-}" ]]; then
        "$TUIDEV_SPOTLIGHT_HELPER" "$@"
        return $?
    fi
    is_macos || return 3
    command_exists osascript || return 3
    [[ -f "$_SPOTLIGHT_JXA" ]] || return 3
    osascript -l JavaScript "$_SPOTLIGHT_JXA" "$@"
}

# spotlight_available — 0 when the CoreServices Search Privacy API works here.
spotlight_available() {
    case "$_SPOTLIGHT_AVAIL" in
        yes) return 0 ;;
        no)  return 1 ;;
    esac
    if _spotlight_run probe >/dev/null 2>&1; then
        _SPOTLIGHT_AVAIL=yes
        return 0
    fi
    _SPOTLIGHT_AVAIL=no
    return 1
}

# spotlight_list — print each excluded canonical path on its own line.
spotlight_list() {
    _spotlight_run list
}

# spotlight_canonical DIR — physical path with symlinks in parents resolved,
# matching Spotlight's canonical paths (/tmp -> /private/tmp). Leaves a path
# whose last component is a symlink or missing as normalized as possible.
spotlight_canonical() {
    local p="$1" real=""
    while [[ "$p" == ?*/ ]]; do p="${p%/}"; done
    if [[ -d "$p" && ! -L "$p" ]]; then
        real="$(cd "$p" 2>/dev/null && pwd -P)" || real=""
    fi
    printf '%s\n' "${real:-$p}"
}

# spotlight_excluded_by DIR [LIST_TEXT] — print the Search Privacy entry that
# excludes DIR (exact match or an ancestor directory) and return 0, or return 1.
# Pass pre-fetched LIST_TEXT when checking many directories in a loop.
spotlight_excluded_by() {
    local dir="$1" list="${2-}" canon excl
    if [[ $# -lt 2 ]]; then
        list="$(spotlight_list 2>/dev/null)" || return 1
    fi
    [[ -n "$list" ]] || return 1
    canon="$(spotlight_canonical "$dir")"
    while IFS= read -r excl; do
        [[ -n "$excl" ]] || continue
        while [[ "$excl" == ?*/ ]]; do excl="${excl%/}"; done
        if [[ "$canon" == "$excl" ]] || [[ "$excl" == "/" ]] || [[ "$canon" == "$excl"/* ]]; then
            printf '%s\n' "$excl"
            return 0
        fi
    done <<< "$list"
    return 1
}

# spotlight_is_excluded DIR [LIST_TEXT] — silent predicate version.
spotlight_is_excluded() {
    spotlight_excluded_by "$@" >/dev/null
}

# spotlight_add DIR — add DIR to Search Privacy (honors DRY_RUN).
spotlight_add() {
    local dir="${1:-}"
    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "    [DRY RUN] would run: tuidev spotlight add $(printf '%q' "$dir")"
        return 0
    fi
    _spotlight_run add "$dir"
}

# spotlight_remove DIR — remove DIR from Search Privacy (honors DRY_RUN).
spotlight_remove() {
    local dir="${1:-}"
    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "    [DRY RUN] would run: tuidev spotlight remove $(printf '%q' "$dir")"
        return 0
    fi
    _spotlight_run remove "$dir"
}
