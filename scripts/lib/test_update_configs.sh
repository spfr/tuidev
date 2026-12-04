#!/bin/bash
# End-to-end test of `update.sh --configs` on a config that an install from
# before managed blocks left a copy of the shipped lines in, outside the
# block: only that copy goes. The user's lines before and after it stay, a
# linked file stays a link (its target written), a read-only file and a dry
# run leave the file byte for byte. A throwaway HOME, no profile (so no pack
# runs); the real HOME is never touched.
# Run: bash scripts/lib/test_update_configs.sh  -> exit 0 on pass (also /bin/bash).
set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$LIB_DIR/../.." && pwd)"
UPDATE="$REPO_DIR/scripts/update.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test-upcfg.XXXXXX")"
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1 NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL TUIDEV_BACKUP_DIR TUIDEV_MANIFEST_FILE
# shellcheck source=./config_write.sh disable=SC1091
. "$LIB_DIR/config_write.sh"

SRC="$REPO_DIR/configs/starship/starship.toml"
DEST="$HOME/.config/starship.toml"
B="$(tuidev_block_begin tuidev-starship)"; E="$(tuidev_block_end tuidev-starship)"

# legacy FILE pre|post — the user's lines, the shipped lines straight in the
# file (above or below the block), and the block itself.
legacy() {
    mkdir -p "$(dirname "$1")"
    if [[ "$2" == pre ]]; then
        { echo '# mine before'; cat "$SRC"; echo '# mine between'; echo "$B"; cat "$SRC"; echo "$E"; echo '# mine after'; } > "$1"
    else
        { echo '# mine before'; echo "$B"; cat "$SRC"; echo "$E"; echo '# mine between'; cat "$SRC"; echo '# mine after'; } > "$1"
    fi
}
# kept FILE — the user's three lines, in order, and the shipped lines once (in the block).
kept() {
    [[ "$(grep -n '^# mine' "$1" | cut -d: -f2-)" == "# mine before"$'\n'"# mine between"$'\n'"# mine after" ]] || return 1
    [[ "$(grep -cxF "[username]" "$1")" == 1 ]] || return 1   # one table of the shipped file: in the block only
    [[ "$(read_managed_block "$1" tuidev-starship)" == "$(cat "$SRC")" ]]
}
run() { bash "$UPDATE" --configs --yes --no-check "$@" < /dev/null 2>&1; }
fresh() { chmod -R u+w "$tmp/home" 2>/dev/null || true; rm -rf "${tmp:?}/home"; mkdir -p "$HOME/.config" "$TUIDEV_STATE_DIR"; }

# A dry run: said, nothing written.
fresh; legacy "$DEST" pre; cp "$DEST" "$tmp/orig"
out="$(run --dry-run)" || fail "update --configs --dry-run failed: $(tail -5 <<< "$out")"
[[ "$out" == *"duplicated OUTSIDE managed block (exact-pre)"* && "$out" == *"[DRY RUN] would remove the copy of tuidev's lines outside block 'tuidev-starship'"* ]] \
    || fail "a dry run did not say what it would remove: $out"
cmp -s "$DEST" "$tmp/orig" || fail "a dry run changed the file: $(diff "$tmp/orig" "$DEST" | head -5)"
pass "a dry run says which lines it would remove and leaves the file byte for byte"

# Above the block, and below it: only the copy goes.
for where in pre post; do
    fresh; legacy "$DEST" "$where"
    out="$(run)" || fail "update --configs ($where) failed: $(tail -5 <<< "$out")"
    [[ "$out" == *"removed the copy of tuidev's lines outside block 'tuidev-starship'"* ]] || fail "no removal said ($where): $out"
    kept "$DEST" || fail "the user's lines were lost, or the copy stayed ($where): $(grep -n '^# mine\|tuidev managed' "$DEST")"
    [[ -n "$(ls -A "$TUIDEV_STATE_DIR/backups" 2>/dev/null)" ]] || fail "no backup ($where): $(ls -AR "$HOME/.config")"
done
pass "a copy above or below the block: only the copy goes, the user's lines before and after it stay, a backup is kept"

# A linked file: the link stays, its target gets the change and keeps its mode.
fresh; legacy "$HOME/dotfiles/starship.toml" pre; chmod 640 "$HOME/dotfiles/starship.toml"
ln -s ../dotfiles/starship.toml "$DEST"
out="$(run)" || fail "update --configs (link) failed: $(tail -5 <<< "$out")"
[[ -L "$DEST" && "$(readlink "$DEST")" == ../dotfiles/starship.toml ]] || fail "the link was replaced by a file"
kept "$HOME/dotfiles/starship.toml" || fail "the link's target: $(grep -n '^# mine\|tuidev managed' "$HOME/dotfiles/starship.toml")"
[[ "$(file_mode "$HOME/dotfiles/starship.toml")" == 640 ]] || fail "the target's mode is now $(file_mode "$HOME/dotfiles/starship.toml")"
pass "a linked file stays a link; its target loses the copy and keeps its mode"

# Read-only: left as it is, said.
fresh; legacy "$DEST" pre; chmod 444 "$DEST"; cp "$DEST" "$tmp/orig"
out="$(run)" || fail "update --configs (read-only) failed: $(tail -5 <<< "$out")"
cmp -s "$DEST" "$tmp/orig" && [[ "$(file_mode "$DEST")" == 444 ]] || fail "a read-only file was rewritten"
[[ "$out" == *"is read-only, so it was left as it is"* ]] || fail "a read-only file: nothing said: $out"
pass "a read-only file is left byte for byte, with a warning"

echo "all update --configs tests passed"
