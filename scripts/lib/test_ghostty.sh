#!/bin/bash
# Tests for scripts/install/packs/ui.sh (Ghostty config managed block, no casks).
# Run: bash scripts/lib/test_ghostty.sh  -> exit 0 on pass (also /bin/bash).

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

for v in XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME TUIDEV_REPO TUIDEV_HOME DRY_RUN; do unset "$v"; done
export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1 NO_COLOR=1
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME" "$tmp/stub"
printf '#!/bin/sh\nexit 1\n' > "$tmp/stub/pgrep"; chmod +x "$tmp/stub/pgrep"
cp "$tmp/stub/pgrep" "$tmp/stub/brew"
export PATH="$tmp/stub:$PATH"

# shellcheck source=../install/packs/ui.sh disable=SC1091
. "$REPO_DIR/scripts/install/packs/ui.sh"
tuidev_manifest_enable

BASE="$REPO_DIR/configs/ghostty/config"
G="$HOME/.config/ghostty/config"
PALETTE='keybind = cmd+p=text:\x02a'
QUICK='keybind = global:ctrl+grave_accent=toggle_quick_terminal'

active() { grep -E '^[[:space:]]*keybind[[:space:]]*=' "$1" || true; }
binds() { local f="$1"; shift; grep -q "$@" <<< "$(active "$f")"; }
fresh() {
    rm -rf "$HOME"; mkdir -p "$HOME/.config/ghostty"; rm -f "$G"
    [[ $# -eq 0 ]] || printf '%s\n' "$@" > "$G"
}
old_block() {
    write_managed_block "$G" tuidev-ghostty "$(cat "$BASE"; printf '%s\n' "$PALETTE" "$QUICK")" >/dev/null
}

# 1. UI_CASKS is empty (Rectangle dropped) and shipped config binds neither Cmd+P nor global quick-terminal.
[[ ${#UI_CASKS[@]} -eq 0 ]] || fail "UI_CASKS should be empty in v4: ${UI_CASKS[*]}"
binds "$BASE" -E '(cmd|command|super)\+p=' && fail "configs/ghostty/config binds Cmd+P"
binds "$BASE" 'global:' && fail "configs/ghostty/config binds a global key"
binds "$BASE" 'toggle_quick_terminal' && fail "configs/ghostty/config binds quick terminal by default"
grep -qxF "#   $QUICK" "$BASE" || fail "configs/ghostty/config: no commented quick-terminal line to copy"
pass "ui pack declares no casks and Ghostty block binds neither Cmd+P nor a global key"

# 2. First install writes the managed block with no removal notice, and ui_check passes on macOS.
fresh
out="$(_ui_install_ghostty 2>&1)" || fail "_ui_install_ghostty failed: $out"
[[ "$(read_managed_block "$G" tuidev-ghostty)" == "$(cat "$BASE")" ]] || fail "Ghostty block mismatch"
[[ "$out" != *"left this block"* && "$out" != *"quick terminal"* ]] || fail "unexpected notice on first install: $out"
if is_macos; then
    ui_check || fail "ui_check should pass after Ghostty block is installed"
fi
pass "ui pack first install writes Ghostty block with no notice"

# 3. Updating an old block removes both keys, prints notice once, preserves user lines; dry run previews.
fresh "# mine" "font-size = 15"
old_block
out="$(DRY_RUN=true _ui_install_ghostty 2>&1)" || fail "dry run failed: $out"
[[ "$(active "$G" | grep -cF -e "$PALETTE" -e "$QUICK")" == 2 ]] || fail "dry run modified Ghostty config"
[[ "$out" == *"$PALETTE"* && "$out" == *"$QUICK"* ]] || fail "dry run did not preview removed keys: $out"
out="$(_ui_install_ghostty 2>&1)" || fail "update failed: $out"
binds "$G" -F -e "$PALETTE" -e "$QUICK" && fail "removed keys remained: $(active "$G")"
[[ "$out" == *"Cmd+P"*"$PALETTE"* ]] || fail "missing Cmd+P notice: $out"
[[ "$out" == *"quick terminal"*"VS Code"*"$QUICK"* ]] || fail "missing quick-terminal notice: $out"
[[ "$(head -2 "$G")" == "# mine"$'\n'"font-size = 15" ]] || fail "user lines lost"
out="$(_ui_install_ghostty 2>&1)"
[[ "$out" != *"left this block"* && "$out" != *"quick terminal"* ]] || fail "notice repeated on second run: $out"
pass "ui pack update removes old keys, prints notice once, preserves user lines, respects dry-run"

# 4. uninstall.sh removes tuidev-ghostty and preserves user lines.
fresh "# mine"
_ui_install_ghostty >/dev/null 2>&1
out="$(PATH="$tmp/stub:/usr/bin:/bin" bash "$REPO_DIR/uninstall.sh" --all </dev/null 2>&1)" || fail "uninstall.sh: $(printf '%s\n' "$out" | tail -8)"
[[ "$(cat "$G")" == "# mine" ]] || fail "uninstall left Ghostty block or lost user line: $(cat "$G")"
pass "uninstall.sh removes Ghostty block and keeps user lines"

echo ""
echo "All Ghostty key tests passed."
