#!/bin/bash
# Migration: tuidev no longer sets git's push.followTags.
#
# With it, a plain `git push` also pushes every annotated tag that points into
# what is pushed. Where a pushed tag is a release, that releases by accident.
# scripts/lib/gitconfig.sh stopped setting it; this takes it back out of the
# global git config of a machine an earlier install set it on.
#
# Unset only when both hold: the manifest records that tuidev set it
# (`gitconfig push.followTags true`), and the global file itself still says
# `true` (read without includes, as uninstall.sh does, because --unset edits
# only that file). A value you set or changed is yours and stays. Either way
# the record goes: the key is not tuidev's any more, so uninstall must not
# unset a `true` you choose later.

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

now="$(git config --global --no-includes --get "$key" 2>/dev/null || true)"

if [[ "$DRY_RUN" == true ]]; then
    if [[ "$now" == "$ours" ]]; then
        print_info "[DRY RUN] would unset git $key (tuidev set it) and drop its manifest record"
    else
        print_info "[DRY RUN] would drop the manifest record of git $key (yours now: '${now:-unset}')"
    fi
    exit 0
fi

if [[ "$now" == "$ours" ]]; then
    if ! git config --global --unset "$key"; then
        # Not worth a failed update; the record stays, so a rerun tries again.
        print_warning "could not unset git $key: do it yourself with git config --global --unset $key"
        exit 0
    fi
    print_success "unset git $key: tuidev set it, and a plain 'git push' no longer pushes annotated tags too"
    print_info "to keep that behaviour: git config --global $key true (or, for one push: git push --follow-tags)"
else
    print_info "git $key is '${now:-unset}' in your global config, not what tuidev set: left as it is"
fi
tuidev_manifest_drop gitconfig "$key" "$ours" \
    || print_warning "could not drop the manifest record of git $key (uninstall would unset a 'true' it finds)"
