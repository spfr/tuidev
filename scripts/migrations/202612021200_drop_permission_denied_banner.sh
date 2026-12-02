#!/bin/bash
# Migration: the "Auto mode denied a tool call" banner is gone.
#
# The shipped Claude Code settings ran notify.sh on every PermissionDenied
# event: a banner with nothing to act on (the agent carries on, and one that
# is really stuck raises "Needs your approval" or "Waiting for your input").
# The hook left configs/claude/settings*.json, and the ai-clis pack takes it
# out of ~/.claude/settings.json in two cases by itself: an unmodified shipped
# copy is replaced, and an edited file is three-way merged, which drops a
# PermissionDenied list the user never touched.
#
# It stays for good in the other two: an edited file the merge has no base for
# (additions only, so nothing is ever removed), and one whose PermissionDenied
# list also holds a hook of the user's (both sides changed it, so the user's
# list is kept whole). This removes it there, before the pack runs.
#
# Removed: under hooks.PermissionDenied only, each hook whose command is the
# shipped string, exactly; then a matcher group that removal left without a
# hook, then a PermissionDenied list it left empty. A command the user changed
# (another message, another path) is theirs and stays, as does every other
# hook. An unmodified shipped copy is not edited: that would turn it into an
# "edited" file the pack no longer replaces.

set -eo pipefail

MIGRATION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/ui.sh disable=SC1091
. "$MIGRATION_DIR/../lib/ui.sh"
# shellcheck source=../lib/config_write.sh disable=SC1091
. "$MIGRATION_DIR/../lib/config_write.sh"

settings="$HOME/.claude/settings.json"
claude_src="$MIGRATION_DIR/../../configs/claude"
# The command as Claude Code runs it (the JSON string, unescaped).
banner="\"\$HOME/.local/bin/notify.sh\" 'Claude Code' 'Auto mode denied a tool call' 'Auto mode'"
by_hand="to drop the banner, delete the PermissionDenied hook that runs notify.sh ... 'Auto mode denied a tool call' from $settings"

[[ -f "$settings" ]] || exit 0

if ! command_exists jq; then
    if grep -qF "Auto mode denied a tool call" "$settings"; then
        print_warning "jq not found: $settings left as it is ($by_hand)"
    fi
    exit 0
fi

# shellcheck disable=SC2016  # $cmd is jq's, not the shell's
jq_ours='def ours: type == "object" and .command == $cmd;'
# shellcheck disable=SC2016
jq_count="$jq_ours"'
[ (.hooks? // {}) | objects | .PermissionDenied | arrays | .[] | objects
  | .hooks | arrays | .[] | select(ours) ] | length'
# Run only once jq_count is above 0, so hooks.PermissionDenied is an array.
# shellcheck disable=SC2016
jq_drop="$jq_ours"'
.hooks.PermissionDenied |= map(
    if type == "object" and (.hooks | type) == "array" and any(.hooks[]; ours)
    then (.hooks |= map(select(ours | not))) | select(.hooks | length > 0)
    else . end)
| if (.hooks.PermissionDenied | length) == 0 then del(.hooks.PermissionDenied) else . end'

if ! _tuidev_json_valid "$settings" || ! count="$(jq --arg cmd "$banner" "$jq_count" "$settings" 2>/dev/null)"; then
    if grep -qF "Auto mode denied a tool call" "$settings"; then
        print_warning "$settings is not valid JSON: left as it is ($by_hand)"
    fi
    exit 0
fi
[[ "$count" -gt 0 ]] || exit 0

if tuidev_is_shipped "$settings" "$claude_src/settings.json" "$claude_src/shipped.sha256" settings; then
    print_info "$settings is an unmodified shipped copy: tuidev update --configs replaces it, without the 'Auto mode denied a tool call' banner"
    exit 0
fi

if [[ "$DRY_RUN" == true ]]; then
    print_info "[DRY RUN] would back up $settings and remove its 'Auto mode denied a tool call' notification hook"
    exit 0
fi

# A banner is not worth a failed update: from here on, a file that cannot be
# rewritten is left as it was, with the edit to make by hand.
tmp="$(mktemp "${TMPDIR:-/tmp}/tuidev-migrate.XXXXXX")" || {
    print_warning "could not create a temp file: $settings left as it is ($by_hand)"
    exit 0
}
trap 'rm -f "$tmp"' EXIT
if ! jq --arg cmd "$banner" "$jq_drop" "$settings" > "$tmp" || ! _tuidev_json_valid "$tmp"; then
    print_warning "could not rewrite $settings: left as it is ($by_hand)"
    exit 0
fi
if ! backup="$(tuidev_backup "$settings")"; then
    print_warning "could not back up $settings: left as it is ($by_hand)"
    exit 0
fi
# The lib's writer: through a symlinked settings.json to its target, keeping
# the mode, renamed into place.
if ! _tuidev_place_copy "$tmp" "$settings"; then
    print_warning "could not write $settings: left as it is ($by_hand)"
    exit 0
fi
print_success "removed the 'Auto mode denied a tool call' notification hook from $settings (backup: $backup)"
print_info "Claude Code still notifies when it needs your approval or waits for your input."
