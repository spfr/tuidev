#!/bin/bash
# The Ghostty keys that fire outside the context they were made for: the ui
# pack's block binds neither Cmd+P nor a global key, the herdr pack adds Cmd+P
# in a block of its own, and a run that takes a key out of an existing block
# says how to get it back.
# Run: bash scripts/lib/test_ghostty.sh  -> exit 0 on pass (also /bin/bash).
#
# A throwaway HOME; the real ~/.config/ghostty/config is never read or written.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

for v in XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME TUIDEV_REPO TUIDEV_HOME DRY_RUN TUIDEV_GHOSTTY_MANAGED; do unset "$v"; done
export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1 NO_COLOR=1
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME" "$tmp/stub"
# No Ghostty "running" (the reload hint), and no Homebrew for uninstall.sh.
printf '#!/bin/sh\nexit 1\n' > "$tmp/stub/pgrep"; chmod +x "$tmp/stub/pgrep"
cp "$tmp/stub/pgrep" "$tmp/stub/brew"
export PATH="$tmp/stub:$PATH"

# shellcheck source=../install/ui.sh disable=SC1091
. "$REPO_DIR/scripts/install/ui.sh"
# shellcheck source=../install/packs/herdr.sh disable=SC1091
. "$REPO_DIR/scripts/install/packs/herdr.sh"
tuidev_manifest_enable

BASE="$REPO_DIR/configs/ghostty/config"
KEYS="$REPO_DIR/configs/ghostty/herdr-keys"
G="$HOME/.config/ghostty/config"
PALETTE='keybind = cmd+p=text:\x02a'
QUICK='keybind = global:ctrl+grave_accent=toggle_quick_terminal'

# active FILE — its lines that bind a key (comments and blanks left out).
active() { grep -E '^[[:space:]]*keybind[[:space:]]*=' "$1" || true; }
# binds FILE GREP_ARGS... — does a key-binding line of FILE match? (Not a pipe
# into grep -q: under pipefail its early exit could read as "no".)
binds() { local f="$1"; shift; grep -q "$@" <<< "$(active "$f")"; }
# fresh [LINE...] — a new HOME whose Ghostty config holds LINEs, if any.
fresh() {
    rm -rf "$HOME"; mkdir -p "$HOME/.config/ghostty"; rm -f "$G"
    [[ $# -eq 0 ]] || printf '%s\n' "$@" > "$G"
    unset TUIDEV_GHOSTTY_MANAGED
}
# old_block — the block as releases up to 3.29 wrote it: today's, with the
# two keys still bound.
old_block() {
    write_managed_block "$G" tuidev-ghostty "$(cat "$BASE"; printf '%s\n' "$PALETTE" "$QUICK")" >/dev/null
}

# 1. What ships: the ui pack's block binds neither key; each is there as a
#    commented line to copy. The herdr pack's fragment binds Cmd+P only.
binds "$BASE" -E '(cmd|command|super)\+p=' && fail "configs/ghostty/config binds Cmd+P: outside Herdr that is a literal ctrl+b"
binds "$BASE" 'global:' && fail "configs/ghostty/config binds a global key: taken from every other app"
binds "$BASE" 'toggle_quick_terminal' && fail "configs/ghostty/config binds the quick terminal by default"
grep -qxF "#   $QUICK" "$BASE" || fail "configs/ghostty/config: no commented quick-terminal line to copy"
binds "$KEYS" -E '(cmd|command|super)\+p=' || fail "the check for a Cmd+P binding sees none in the herdr fragment"
[[ "$(active "$KEYS")" == "$PALETTE" ]] || fail "configs/ghostty/herdr-keys should bind Cmd+P and nothing else: $(active "$KEYS")"
pass "the ui pack's Ghostty block binds neither Cmd+P nor a global key; the herdr fragment binds Cmd+P only"

# 2. A first install: the block, no notice about keys that were never there.
fresh
out="$(_ui_install_ghostty 2>&1)" || fail "_ui_install_ghostty failed: $out"
[[ "$(read_managed_block "$G" tuidev-ghostty)" == "$(cat "$BASE")" ]] || fail "the Ghostty block is not the shipped config"
[[ "$out" != *"left this block"* && "$out" != *"quick terminal"* ]] || fail "a first install was told about keys it never had: $out"
_ui_install_ghostty >/dev/null 2>&1
[[ "${TUIDEV_GHOSTTY_MANAGED:-}" == true ]] || fail "the ui pack did not say it manages the Ghostty config"
pass "ui pack: a first install gets the block and no notice"

# 3. An update of a block that had the keys: both go, the run says so with the
#    exact line that brings each back, lines outside the block stay, and the
#    next run is quiet.
fresh "# mine" "font-size = 15"
old_block
out="$(DRY_RUN=true _ui_install_ghostty 2>&1)" || fail "_ui_install_ghostty failed (dry run): $out"
[[ "$(active "$G" | grep -cF -e "$PALETTE" -e "$QUICK")" == 2 ]] || fail "a dry run rewrote the Ghostty block"
[[ "$out" == *"$PALETTE"* && "$out" == *"$QUICK"* ]] || fail "a dry run did not preview the keys that go: $out"
out="$(_ui_install_ghostty 2>&1)" || fail "_ui_install_ghostty failed (update): $out"
binds "$G" -F -e "$PALETTE" -e "$QUICK" && fail "the keys stayed in the block: $(active "$G")"
[[ "$out" == *"Cmd+P"*"--pack herdr"*"$PALETTE"* ]] || fail "no word on Cmd+P and how to bind it again: $out"
[[ "$out" == *"quick terminal"*"VS Code"*"$QUICK"* ]] || fail "no word on the quick terminal and how to bind it again: $out"
[[ "$(head -2 "$G")" == "# mine"$'\n'"font-size = 15" ]] || fail "lines outside the block were lost: $(head -3 "$G")"
out="$(_ui_install_ghostty 2>&1)"
[[ "$out" != *"left this block"* && "$out" != *"quick terminal"* ]] || fail "the notice came a second time: $out"
pass "ui pack: an update takes both keys out, says how to get each back, once; a dry run previews it"

# 4. herdr pack: Cmd+P only beside tuidev's Ghostty block. No Ghostty config,
#    or one tuidev does not manage, is left alone (no file made, none changed).
fresh
out="$(_herdr_install_ghostty_key 2>&1)" || fail "_herdr_install_ghostty_key failed: $out"
[[ ! -e "$G" && -z "$out" ]] || fail "herdr pack made a Ghostty config where there was none: $out"
fresh "font-size = 15"
before="$(cat "$G")"
out="$(_herdr_install_ghostty_key 2>&1)"
[[ "$(cat "$G")" == "$before" && -z "$out" ]] || fail "herdr pack wrote into a Ghostty config tuidev does not manage: $out"
pass "herdr pack: no Cmd+P block without tuidev's Ghostty block"

# 5. ...and with it: a block of its own, recorded, the same on a second run.
fresh "# mine"
_ui_install_ghostty >/dev/null 2>&1
unset TUIDEV_GHOSTTY_MANAGED   # as in `update --configs`: each pack in a subshell
out="$(_herdr_install_ghostty_key 2>&1)" || fail "_herdr_install_ghostty_key failed: $out"
[[ "$(read_managed_block "$G" tuidev-ghostty-herdr)" == "$(cat "$KEYS")" ]] || fail "the Cmd+P block is not the shipped fragment"
[[ "$(active "$G" | grep -cF "$PALETTE")" == 1 ]] || fail "Cmd+P is not bound exactly once: $(active "$G")"
[[ "$out" == *"reloads its config"* ]] || fail "no reload hint for the new key: $out"
tuidev_manifest_has block "tuidev-ghostty-herdr $G" || fail "the Cmd+P block is not in the manifest"
before="$(cat "$G")"
out="$(_herdr_install_ghostty_key 2>&1)"
[[ "$(cat "$G")" == "$before" && "$out" != *"reloads its config"* ]] || fail "a second run changed the file or repeated the hint: $out"
# The ui pack's rewrite leaves the herdr pack's block alone (update order: ui, then herdr).
_ui_install_ghostty >/dev/null 2>&1
[[ "$(cat "$G")" == "$before" ]] || fail "the ui pack's run changed the herdr pack's block"
pass "herdr pack: Cmd+P in its own managed block, recorded, idempotent"

# 6. A dry run writes nothing; in the dry run of a first install (the ui
#    pack's block not on disk yet) it still previews the block.
fresh
out="$(export DRY_RUN=true; _ui_install_ghostty 2>&1; _herdr_install_ghostty_key 2>&1)"
[[ ! -e "$G" ]] || fail "a dry run wrote a Ghostty config"
[[ "$out" == *"would write managed block 'tuidev-ghostty-herdr'"* ]] || fail "the dry run of a first install does not preview the Cmd+P block: $out"
pass "herdr pack: a dry run writes nothing and previews the block"

# 7. A Cmd+P line of the user's, outside tuidev's blocks, wins: no block, and
#    one written earlier goes, wherever the line stands. Their file is
#    otherwise as it was.
for mine in 'keybind = cmd+p=unbind' 'keybind=super+p=new_tab' '  keybind = global:cmd+p=toggle_quick_terminal' \
            'keybind = command+key_p=unbind' 'keybind = cmd+p>x=new_tab'; do
    fresh
    _ui_install_ghostty >/dev/null 2>&1
    printf '%s\n' "$mine" >> "$G"
    before="$(cat "$G")"
    out="$(_herdr_install_ghostty_key 2>&1)" || fail "_herdr_install_ghostty_key failed ($mine): $out"
    [[ "$(cat "$G")" == "$before" && "$out" == *"binds Cmd+P itself"* ]] || fail "herdr pack bound Cmd+P over the user's '$mine': $out"
done
# The line added later, above the block an earlier run wrote (so Ghostty
# would still take the block's): the block is removed.
fresh "# mine"
_ui_install_ghostty >/dev/null 2>&1
_herdr_install_ghostty_key >/dev/null 2>&1
{ echo 'keybind = cmd+p=unbind'; cat "$G"; } > "$tmp/g.new" && cat "$tmp/g.new" > "$G"
out="$(DRY_RUN=true _herdr_install_ghostty_key 2>&1)"
grep -qF "tuidev managed (tuidev-ghostty-herdr)" "$G" || fail "a dry run removed the Cmd+P block"
out="$(_herdr_install_ghostty_key 2>&1)" || fail "_herdr_install_ghostty_key failed (unbind above): $out"
grep -qF "tuidev managed (tuidev-ghostty-herdr)" "$G" && fail "the Cmd+P block stayed below the user's unbind"
[[ "$(active "$G" | grep -c 'cmd+p')" == 1 && "$(head -2 "$G")" == "keybind = cmd+p=unbind"$'\n'"# mine" ]] || fail "the user's lines changed: $(head -3 "$G")"
grep -qF "tuidev managed (tuidev-ghostty)" "$G" || fail "the ui pack's block went with it"
pass "herdr pack: your own Cmd+P line wins, and removes a block written earlier"

# 8. What is not a Cmd+P line of the user's: a comment, another chord, and
#    the binding inside an old tuidev block (that one is tuidev's to move).
fresh '# keybind = cmd+p=unbind' 'keybind = cmd+shift+p=toggle_command_palette' 'keybind = shift+cmd+p=new_tab' 'keybind = ctrl+p=new_tab'
old_block
_herdr_ghostty_own_key "$G" && fail "a comment, another chord or tuidev's own old block counted as the user's Cmd+P"
_herdr_install_ghostty_key >/dev/null 2>&1
grep -qF "tuidev managed (tuidev-ghostty-herdr)" "$G" || fail "the Cmd+P block was not written beside an old tuidev block"
pass "herdr pack: comments, other chords and tuidev's own old block are not the user's Cmd+P"

# 9. An update end to end, in the order `update --configs` runs the packs:
#    with the herdr pack Cmd+P is still bound (once), without it it is gone;
#    the quick terminal is gone either way.
fresh; old_block
( _ui_install_ghostty; _herdr_install_ghostty_key ) >/dev/null 2>&1
[[ "$(active "$G" | grep -cF "$PALETTE")" == 1 ]] || fail "update with the herdr pack: Cmd+P not bound once: $(active "$G")"
binds "$G" 'toggle_quick_terminal' && fail "update: the global quick-terminal key is still bound"
fresh; old_block
( _ui_install_ghostty ) >/dev/null 2>&1
binds "$G" 'cmd+p' && fail "update without the herdr pack: Cmd+P is still bound"
pass "update: Cmd+P stays only with the herdr pack; the global key goes"

# 10. uninstall.sh removes the herdr pack's block with the rest (its record).
fresh "# mine"
_ui_install_ghostty >/dev/null 2>&1
_herdr_install_ghostty_key >/dev/null 2>&1
out="$(PATH="$tmp/stub:/usr/bin:/bin" bash "$REPO_DIR/uninstall.sh" --all </dev/null 2>&1)" || fail "uninstall.sh: $(printf '%s\n' "$out" | tail -8)"
[[ "$(cat "$G")" == "# mine" ]] || fail "uninstall left tuidev's Ghostty blocks or lost the user's line: $(cat "$G")"
pass "uninstall.sh removes both Ghostty blocks and keeps the user's lines"

echo ""
echo "All Ghostty key tests passed."
