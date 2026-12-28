#!/bin/bash
# Tests for install.sh's v4 chooser, flags, bundles, exclusions, --suggest-key,
# --list-bundles, --list-packs, and --help.
# Run: bash scripts/lib/test_install_choose.sh  -> exit 0 on pass (also /bin/bash).
#
# shellcheck disable=SC2015,SC2016,SC2034

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
INSTALL="$REPO_DIR/install.sh"
SH="$BASH"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-choose.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home"
mkdir -p "$HOME"
unset TUIDEV_STATE_DIR TUIDEV_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CONFIG_HOME

if [[ "$(uname)" == Darwin ]]; then DEF="--bundle care"; else DEF="--bundle server"; fi

choose() {
    local rc=0
    printf '%s' "$1" | "$SH" "$INSTALL" --choose > "$tmp/out" 2> "$tmp/err" || rc=$?
    OUT="$(cat "$tmp/out")"; ERR="$(cat "$tmp/err")"; RC=$rc
}

# --- 1. Menu choices 1-4 and default Enter ---
check() {
    choose "$1"
    [[ "$RC" == 0 ]] || fail "answer '$1': exit $RC (err: $ERR)"
    [[ "$OUT" == "$2" ]] || fail "answer '$1': stdout '$OUT', want '$2'"
    [[ "$(wc -l < "$tmp/out" | tr -d ' ')" == 1 ]] || fail "answer '$1': not one line"
    [[ "$ERR" == *"What should this machine get?"* && "$ERR" == *"1)"* && "$ERR" == *"5)"* && "$ERR" == *"Existing apps & configs are detected and kept"* ]] \
        || fail "answer '$1': menu missing on stderr: $ERR"
    [[ "$OUT" != *"What should"* ]] || fail "menu leaked to stdout"
}
check $'1\n' "--bundle care"
check $'2\n' "--bundle guard"
check $'3\n' "--bundle shell"
check $'4\n' "--bundle server"
check $'\n'  "$DEF"
check '2'    "--bundle guard"
pass "--choose: 1-4 print their bundle flags, Enter takes OS default ($DEF)"

# --- 2. Invalid/cancel answers exit 1 ---
for input in $'q\n' $'Q\n' '' $'9\n' $'0\n' $'full\n' $'--profile full\n' $'$(id)\n' $'1;2\n'; do
    choose "$input"
    [[ "$RC" == 1 && -z "$OUT" ]] || fail "answer '$input': rc=$RC out='$OUT'"
done
pass "--choose: q, EOF and invalid answers exit 1 with empty stdout"

# --- 3. ?, 1+-4+ toggle wizard, 5 custom ---
check $'?\n3\n' "--bundle shell"
[[ "$ERR" == *"Bundles"* && "$ERR" == *"Packs"* ]] || fail "? did not show catalog: $ERR"

choose $'1+\ncooling\n'
[[ "$RC" == 0 && "$OUT" == "--bundle care --without cooling" ]] \
    || fail "1+ toggle off cooling: rc=$RC out='$OUT'"
choose $'1+\n+core\n'
[[ "$RC" == 0 && "$OUT" == "--bundle care --pack core" ]] \
    || fail "1+ toggle on core: rc=$RC out='$OUT'"
choose $'3+\n-core\n'
[[ "$RC" == 0 && "$OUT" == "--bundle shell --without core" ]] \
    || fail "3+ toggle off core: rc=$RC out='$OUT'"
choose $'2+\n-secret +tmux\n'
[[ "$RC" == 0 && "$OUT" == "--bundle guard --without secret --pack tmux" ]] \
    || fail "2+ explicit -/+ operators: rc=$RC out='$OUT'"
choose $'5\n-cooling +tmux\n'
[[ "$RC" == 0 && "$OUT" == *"--without cooling"* && "$OUT" == *"--pack tmux"* ]] \
    || fail "5 custom wizard: rc=$RC out='$OUT'"
choose $'4+\nbogus\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Unknown selection: bogus"* ]] \
    || fail "4+ unknown selection should fail: rc=$RC out='$OUT' err='$ERR'"
pass "--choose: ?, 1+-4+ toggle wizard, 5 custom, and unknown rejection"

# --- 4. Existing install shows option 6 (add packs/bundles) ---
mkdir -p "$HOME/.config/tuidev"
cat > "$HOME/.config/tuidev/profile" <<'EOF'
version=4
bundles=care
packs=monitoring cooling
installed_at=2026-12-28T00:00:00Z
repo=/tmp/fake
EOF
choose $'6\ntmux guard\n'
[[ "$RC" == 0 && "$OUT" == "--pack tmux --bundle guard" ]] \
    || fail "6 add packs/bundles: rc=$RC out='$OUT' err='$ERR'"
[[ "$ERR" == *"Already installed here:"* && "$ERR" == *"6) Add packs or bundles"* ]] \
    || fail "existing install menu missing option 6: $ERR"
rm -rf "$HOME/.config/tuidev"
pass "--choose: option 6 adds missing packs and bundles on existing install"

# --- 5. --profile is rejected naming --bundle care|guard|server|shell ---
for args in "--profile desktop" "--profile=minimal" "--profile full"; do
    rc=0
    # shellcheck disable=SC2086
    out="$("$SH" "$INSTALL" $args --dry-run < /dev/null 2>&1)" || rc=$?
    [[ "$rc" != 0 && "$out" == *"--bundle care|guard|server|shell"* ]] \
        || fail "$args should be rejected naming --bundle care|guard|server|shell: rc=$rc out='$out'"
done
pass "--profile is rejected with clear --bundle hint"

# --- 6. --without validates against all 13 packs (including core) ---
out="$("$SH" "$INSTALL" --bundle shell --without core --dry-run < /dev/null 2>&1)" || fail "--bundle shell --without core failed: $out"
[[ "$out" == *"core not selected"* && "$out" == *"--without: core"* ]] || fail "--without core did not gate shell config: $out"
rc=0; out="$("$SH" "$INSTALL" --bundle care --without bogus --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" != 0 && "$out" == *"unknown --without pack: bogus"* ]] || fail "--without bogus: rc=$rc $out"
rc=0; out="$("$SH" "$INSTALL" --pack monitoring --without monitoring --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" != 0 && "$out" == *"nothing left to install"* ]] || fail "all packs excluded should fail: rc=$rc $out"
pass "--without supports all 13 packs including core and rejects bogus/empty runs"

# --- 7. --list-bundles, --list-packs, --help ---
lb="$("$SH" "$INSTALL" --list-bundles)"
for b in care guard server shell; do
    [[ "$lb" == *"$b"* ]] || fail "--list-bundles missing $b: $lb"
done
[[ "$lb" != *"fleet"* ]] || fail "--list-bundles still lists dropped fleet"

lp="$("$SH" "$INSTALL" --list-packs)"
for p in monitoring cooling sandbox secret ai-clis release-age ci sandbox-container remote tmux core ui fnm; do
    [[ "$lp" == *"$p"* ]] || fail "--list-packs missing $p: $lp"
done
for gone in herdr nvim vim hunk orchestration extras; do
    [[ "$lp" != *"  $gone "* ]] || fail "--list-packs still lists dropped pack $gone"
done

hp="$("$SH" "$INSTALL" --help)"
[[ "$hp" == *"--bundle"* && "$hp" == *"--pack"* && "$hp" == *"--without"* && "$hp" != *"--profile"* ]] \
    || fail "--help out of date: $hp"
pass "--list-bundles, --list-packs, and --help match v4"

# --- 8. --suggest-key validation and recorded re-run ---
rc=0; out="$("$SH" "$INSTALL" --pack core --suggest-key bogus --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" != 0 && "$out" == *"unknown suggest key"* ]] || fail "--suggest-key bogus: rc=$rc $out"
out="$("$SH" "$INSTALL" --pack core --suggest-key tab --dry-run < /dev/null 2>&1)" || fail "--suggest-key tab failed: $out"
[[ "$out" == *"suggestion key it would record (suggest_key): tab"* ]] || fail "dry run suggest_key output: $out"
pass "--suggest-key validates and previews"

# --- 9. Fresh default and recorded re-run (no flags, non-TTY) ---
out="$("$SH" "$INSTALL" --dry-run < /dev/null 2>&1)" || fail "fresh default dry run failed: $out"
[[ "$out" == *"defaulting to $DEF"* ]] || fail "expected fresh default $DEF: $out"

mkdir -p "$HOME/.config/tuidev"
cat > "$HOME/.config/tuidev/profile" <<'EOF'
version=4
bundles=care
packs=monitoring cooling
excluded_packs=cooling
installed_at=2026-12-28T00:00:00Z
repo=/tmp/fake
EOF
out="$("$SH" "$INSTALL" --dry-run < /dev/null 2>&1)" || fail "recorded rerun failed: $out"
[[ "$out" == *"re-running this machine's recorded packs: --pack monitoring"* && "$out" == *"still left out, as recorded: cooling"* ]] \
    || fail "recorded rerun output: $out"
pass "fresh default and recorded re-run honor v4 profile and exclusions"

# --- 10. All 4 bundles dry-run cleanly ---
for b in care guard server shell; do
    out="$("$SH" "$INSTALL" --bundle "$b" --dry-run < /dev/null 2>&1)" || fail "--bundle $b dry-run failed: $out"
    [[ "$out" == *"--bundle: $b"* && "$out" == *"Dry run complete: nothing was changed"* ]] \
        || fail "--bundle $b dry-run output unexpected: $out"
done
pass "all 4 bundles dry-run cleanly"

echo ""
echo "All install choose/v4 tests passed."
