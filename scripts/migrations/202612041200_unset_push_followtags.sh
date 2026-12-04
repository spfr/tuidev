#!/bin/bash
# Migration: tuidev no longer sets git's push.followTags.
#
# With it, a plain `git push` also pushes every annotated tag that points into
# what is pushed. Where a pushed tag is a release, that releases by accident.
# scripts/lib/gitconfig.sh stopped setting it; this takes it back out of the
# global git config of a machine an earlier install set it on.
#
# Only where the manifest records that tuidev set it (`gitconfig
# push.followTags true`). Each global file is read and edited on its own
# (`--file`, without includes): ~/.gitconfig, and git's XDG file
# (${XDG_CONFIG_HOME:-~/.config}/git/config), or $GIT_CONFIG_GLOBAL when that
# is set. `git config --global --get` reads only ~/.gitconfig while it exists,
# so a key in the XDG file would be missed. In each file the key is unset
# (every line of it, --unset-all) only when every value it has there is
# tuidev's `true`; a file where any value is something else is yours and
# stays as it is.
#
# The record then goes: the key is not tuidev's any more, so uninstall must not
# unset a `true` you choose later. When an unset fails (the file not writable,
# say), the record stays and the warning gives the command; this migration is
# recorded as done all the same and does not run again, so that command is how
# the key goes.

set -eo pipefail

MIGRATION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/ui.sh disable=SC1091
. "$MIGRATION_DIR/../lib/ui.sh"
# shellcheck source=../lib/manifest.sh disable=SC1091
. "$MIGRATION_DIR/../lib/manifest.sh"

key="push.followTags"
ours="true"

tuidev_manifest_has gitconfig "$key $ours" || exit 0
# Without git there is nothing to read or unset; the record waits for uninstall.
command_exists git || exit 0

# The global files git reads, each once.
files=()
if [[ -n "${GIT_CONFIG_GLOBAL:-}" ]]; then
    files=("$GIT_CONFIG_GLOBAL")
else
    for f in "$HOME/.gitconfig" "${XDG_CONFIG_HOME:-$HOME/.config}/git/config"; do
        [[ ${#files[@]} -gt 0 && "$f" -ef "${files[0]}" ]] || files+=("$f")
    done
fi

failed=false unset_any=false found=false
for f in "${files[@]}"; do
    [[ -f "$f" ]] || continue
    values="$(git config --file "$f" --no-includes --get-all "$key" 2>/dev/null || true)"
    [[ -n "$values" ]] || continue
    found=true
    shown="$(tuidev_pretty_path "$f")"
    if [[ -n "$(printf '%s\n' "$values" | grep -vx "$ours" || true)" ]]; then
        print_info "git $key in $shown is not only what tuidev set ($(printf '%s\n' "$values" | paste -sd, -)): left as it is"
        continue
    fi
    if [[ "$DRY_RUN" == true ]]; then
        print_info "[DRY RUN] would unset git $key in $shown (tuidev set it)"
        continue
    fi
    if git config --file "$f" --unset-all "$key"; then
        unset_any=true
        print_success "unset git $key in $shown: tuidev set it, and a plain 'git push' no longer pushes annotated tags too"
    else
        failed=true
        print_warning "could not unset git $key in $shown: do it yourself with git config --file $shown --unset-all $key (this does not run again)"
    fi
done

if ! $found; then
    print_info "git $key is not set in your global git config files themselves (one in an [include]d file is yours): left as it is"
fi
if [[ "$DRY_RUN" == true ]]; then
    print_info "[DRY RUN] would drop the manifest record of git $key"
    exit 0
fi
if $unset_any; then
    print_info "to keep that behaviour: git config --global $key true (or, for one push: git push --follow-tags)"
fi
# A failed unset keeps the record: uninstall still knows tuidev set the key.
$failed && exit 0
tuidev_manifest_drop gitconfig "$key" "$ours" \
    || print_warning "could not drop the manifest record of git $key (uninstall would unset a 'true' it finds)"
