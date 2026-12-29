#!/bin/bash
# scripts/lib/test_theme.sh - functional tests for scripts/theme.sh.
# Run directly: bash scripts/lib/test_theme.sh
# Exit code: 0 on success, non-zero on failure.
#
# Everything runs against scratch HOMEs and a private tmux socket dir, so the
# tests never touch the real ~/.config or a running tmux server.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
THEME="$REPO_ROOT/scripts/theme.sh"

# shellcheck source=./config_write.sh disable=SC1091
. "$SCRIPT_DIR/config_write.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
# theme.sh reloads a live tmux server; point it at a private, empty socket dir.
unset TMUX
export TMUX_TMPDIR="$tmp/tmux"
mkdir -p "$TMUX_TMPDIR"
trap 'tmux kill-server >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
export TUIDEV_NO_COLOR=1
unset XDG_CONFIG_HOME TUIDEV_STATE_DIR
# Block rewrites in this shell take backups: keep them out of the real
# ~/.config/tuidev. Not exported: theme.sh and the migration derive theirs
# from the scratch HOME, and a test checks that.
# shellcheck disable=SC2034  # read by config_write.sh's tuidev_backup
TUIDEV_BACKUP_DIR="$tmp/backups"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# fake_install HOME_DIR — reproduce what install.sh's _install_cross_cutting and
# the ui pack do: append each shipped config as its own managed block.
fake_install() {
    write_managed_block "$1/.config/starship.toml"  tuidev-starship \
        "$(cat "$REPO_ROOT/configs/starship/starship.toml")" >/dev/null
    write_managed_block "$1/.config/tmux/tmux.conf" tuidev-tmux \
        "$(cat "$REPO_ROOT/configs/tmux/tmux.conf")" >/dev/null
    write_managed_block "$1/.config/ghostty/config" tuidev-ghostty \
        "$(cat "$REPO_ROOT/configs/ghostty/config")" >/dev/null
}

# starship_sane FILE [themed] — the whole point of the ordering guard: the
# shipped prompt config must still be top-level TOML, not swallowed by our
# palette table. Pass "themed" to also require the palette table itself.
# Skipped (with a notice) without python3 or its tomllib (the Alpine test image).
starship_sane() {
    command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 unavailable"; return 0; }
    python3 - "$1" "${2:-}" <<'PY'
import sys
try:
    import tomllib
except ModuleNotFoundError:
    print("SKIP: tomllib unavailable"); sys.exit(0)
d = tomllib.load(open(sys.argv[1], "rb"))
assert d.get("palette") == "tuidev", f"top-level palette is {d.get('palette')!r}"
assert isinstance(d.get("format"), str), "shipped `format` is not top-level"
tuidev = d.get("palettes", {}).get("tuidev", {})
assert "format" not in tuidev, "shipped config leaked into palettes.tuidev"
if sys.argv[2] == "themed":
    assert tuidev.get("green"), "palettes.tuidev missing colors"
PY
}

new_home() {
    local h="$tmp/$1"
    mkdir -p "$h/.config/tmux" "$h/.config/ghostty"
    printf '%s' "$h"
}

# ============================================================================
# 1. Palette contract
# ============================================================================
keys_of() { grep -oE '^[a-z0-9_]+ = "#[0-9a-f]{6}"' "$1" | cut -d' ' -f1 | sort; }
ref=""
for palette in "$REPO_ROOT"/configs/themes/*/palette.toml; do
    got="$(keys_of "$palette")"
    if [[ -z "$ref" ]]; then
        ref="$got"
    elif [[ "$got" != "$ref" ]]; then
        fail "palette key sets differ: $palette"
    fi
done
count="$(printf '%s\n' "$ref" | grep -c .)"
[[ "$count" == "26" ]] || fail "expected 26 contract keys, got $count"
pass "all palettes share one 26-key contract"

# ============================================================================
# 2-3. Discovery and inspection
# ============================================================================
HOME="$(new_home discovery)" out="$("$THEME" list)"
grep -q "tokyo-night" <<< "$out"      || fail "list missing tokyo-night"
grep -q "catppuccin-mocha" <<< "$out" || fail "list missing catppuccin-mocha"
grep -q "catppuccin-latte" <<< "$out" || fail "list missing catppuccin-latte"
pass "list discovers shipped themes"

out="$("$THEME" show tokyo-night)"
grep -q 'ansi_bright_white  *#c0caf5' <<< "$out" || fail "show missing ansi_bright_white"
pass "show prints the palette"

# ============================================================================
# 4-6. Normal path: install, then theme
# ============================================================================
HOME="$(new_home normal)"; export HOME
TMUX_CONF="$HOME/.config/tmux/tmux.conf"
TMUX_THEME="$HOME/.config/tmux/theme.conf"
GHOSTTY_CONF="$HOME/.config/ghostty/config"
STARSHIP_CONF="$HOME/.config/starship.toml"

echo "# USER_TMUX_LINE" > "$TMUX_CONF"
echo "# USER_GHOSTTY_LINE" > "$GHOSTTY_CONF"
fake_install "$HOME"
echo "# USER_STARSHIP_TRAILER" >> "$STARSHIP_CONF"

before="$(cat "$TMUX_CONF" "$GHOSTTY_CONF" "$STARSHIP_CONF")"
out="$("$THEME" apply catppuccin-mocha --dry-run)"
grep -q "1e1e2e" <<< "$out" || fail "dry-run did not preview colors"
[[ "$(cat "$TMUX_CONF" "$GHOSTTY_CONF" "$STARSHIP_CONF")" == "$before" ]] \
    || fail "dry-run mutated a config"
[[ -f "$HOME/.config/tuidev/theme" ]] && fail "dry-run wrote the state file"
[[ -e "$TMUX_THEME" ]] && fail "dry-run wrote theme.conf"
pass "--dry-run mutates nothing"

"$THEME" apply tokyo-night >/dev/null
for f in "$TMUX_THEME" "$GHOSTTY_CONF" "$STARSHIP_CONF"; do
    grep -qF "tuidev managed (tuidev-theme)" "$f" || fail "no managed block in $f"
done
grep -qF "tuidev managed (tuidev-theme)" "$TMUX_CONF" \
    && fail "tmux theme written into tmux.conf (must go to theme.conf)"
grep -qF "USER_TMUX_LINE" "$TMUX_CONF"           || fail "user tmux line lost"
grep -qF "USER_GHOSTTY_LINE" "$GHOSTTY_CONF"     || fail "user ghostty line lost"
grep -qF "USER_STARSHIP_TRAILER" "$STARSHIP_CONF" || fail "user starship line lost"
grep -qF "1a1b26" <<< "$(read_managed_block "$GHOSTTY_CONF" tuidev-theme)" \
    || fail "tokyo-night bg not written"
[[ "$(cat "$HOME/.config/tuidev/theme")" == "tokyo-night" ]] || fail "state file wrong"
starship_sane "$STARSHIP_CONF" themed || fail "starship.toml broken after install-then-theme"
pass "install-then-theme: blocks written, user content and TOML intact"

"$THEME" apply catppuccin-mocha >/dev/null
for f in "$TMUX_THEME" "$GHOSTTY_CONF" "$STARSHIP_CONF"; do
    n="$(grep -cF "# >>> tuidev managed (tuidev-theme) >>>" "$f")"
    [[ "$n" == "1" ]] || fail "block duplicated in $f ($n copies)"
done
# Assert inside the theme block: the shipped tuidev-ghostty block legitimately
# still carries Tokyo Night's own hexes.
block="$(read_managed_block "$GHOSTTY_CONF" tuidev-theme)"
grep -qF "1e1e2e" <<< "$block" || fail "catppuccin bg not written"
grep -qF "1a1b26" <<< "$block" && fail "tokyo-night bg survived the swap"
grep -qF "USER_GHOSTTY_LINE" "$GHOSTTY_CONF" || fail "user line lost on re-apply"
starship_sane "$STARSHIP_CONF" themed || fail "starship.toml broken after re-apply"
pass "re-apply replaces, never duplicates"

# ============================================================================
# 7. A palette missing a contract key fails loudly and writes nothing
# ============================================================================
(
    export TUIDEV_THEMES_DIR="$tmp/themes"
    mkdir -p "$TUIDEV_THEMES_DIR/broken"
    grep -v '^accent = ' "$REPO_ROOT/configs/themes/tokyo-night/palette.toml" \
        > "$TUIDEV_THEMES_DIR/broken/palette.toml"
    snapshot="$(cat "$GHOSTTY_CONF")"
    if out="$("$THEME" apply broken 2>&1)"; then
        fail "apply of a broken palette succeeded"
    fi
    grep -q "accent" <<< "$out" || fail "error did not name the missing key"
    [[ "$(cat "$GHOSTTY_CONF")" == "$snapshot" ]] || fail "broken apply mutated a config"
)
pass "missing key fails loudly, writes nothing"

# ============================================================================
# 8. Regression: theme applied BEFORE install must not corrupt starship.toml
# ============================================================================
# TOML has no way to close a table, so a [palettes.tuidev] table written into a
# not-yet-installed starship.toml would swallow everything install.sh appends
# after it. apply must refuse instead.
HOME="$(new_home preinstall)"; export HOME
STARSHIP_CONF="$HOME/.config/starship.toml"

out="$("$THEME" apply tokyo-night 2>&1)"
grep -q "skipping starship" <<< "$out" || fail "apply did not skip an uninstalled starship.toml"
grep -q "tuidev install" <<< "$out"        || fail "skip message does not say how to fix it"
if [[ -f "$STARSHIP_CONF" ]]; then
    grep -qF "palettes.tuidev" "$STARSHIP_CONF" && fail "wrote a palette table pre-install"
fi
grep -qF "1a1b26" "$HOME/.config/ghostty/config" || fail "ghostty should still be themed"
pass "theme-before-install: starship refused, other targets still themed"

fake_install "$HOME"
starship_sane "$STARSHIP_CONF" || fail "fake install produced a broken starship.toml"
"$THEME" apply catppuccin-mocha >/dev/null
starship_sane "$STARSHIP_CONF" themed || fail "starship.toml broken after install-then-reapply"
grep -qF "89b4fa" "$STARSHIP_CONF" || fail "palette not written after install"
pass "theme-before-install then install then re-apply: config sane and themed"

# ============================================================================
# 9. Regression: an install that lands AFTER the theme must not win
# ============================================================================
# install.sh appends tuidev-ghostty below our block, and ghostty is
# last-write-wins, so the shipped colors would silently override the theme.
# apply must move its block back to the end.
HOME="$(new_home reorder)"; export HOME
GHOSTTY_CONF="$HOME/.config/ghostty/config"

"$THEME" apply catppuccin-mocha >/dev/null 2>&1
fake_install "$HOME"

theme_line="$(grep -nF '# >>> tuidev managed (tuidev-theme) >>>' "$GHOSTTY_CONF" | cut -d: -f1)"
ship_line="$(grep -nF '# >>> tuidev managed (tuidev-ghostty) >>>' "$GHOSTTY_CONF" | cut -d: -f1)"
[[ "$theme_line" -lt "$ship_line" ]] || fail "setup wrong: shipped block should follow the theme"

out="$("$THEME" apply catppuccin-mocha 2>&1)"
grep -q "moving it to the end" <<< "$out" || fail "apply did not report the reorder"

n="$(grep -cF '# >>> tuidev managed (tuidev-theme) >>>' "$GHOSTTY_CONF")"
[[ "$n" == "1" ]] || fail "reorder duplicated the theme block ($n copies)"
last="$(grep -v '^[[:space:]]*$' "$GHOSTTY_CONF" | tail -n1)"
[[ "$last" == "# <<< tuidev managed (tuidev-theme) <<<" ]] \
    || fail "theme block is not last in ghostty config (last line: $last)"
grep -qF "tuidev managed (tuidev-ghostty)" "$GHOSTTY_CONF" || fail "shipped ghostty block lost"
grep -qF "1e1e2e" <<< "$(read_managed_block "$GHOSTTY_CONF" tuidev-theme)" \
    || fail "theme colors missing after reorder"
pass "install-after-theme: theme block moved back to last, shipped block intact"

# ============================================================================
# 10. tmux: theme.conf is sourced ABOVE the TPM block
# ============================================================================
# Anything after TPM's `run` resets status-right after plugins hooked it —
# tmux-continuum's autosave dies silently. The shipped tmux.conf must source
# theme.conf before the TPM block, and nothing may be appended after it.
shipped="$REPO_ROOT/configs/tmux/tmux.conf"
src_line="$(grep -nE '^source-file -q ~/.config/tmux/theme\.conf$' "$shipped" | cut -d: -f1)"
tpm_line="$(grep -nF "run '~/.config/tmux/plugins/tpm/tpm'" "$shipped" | cut -d: -f1)"
[[ -n "$src_line" ]] || fail "shipped tmux.conf does not source theme.conf"
[[ -n "$tpm_line" ]] || fail "shipped tmux.conf has no TPM run line"
[[ "$src_line" -lt "$tpm_line" ]] || fail "theme.conf is sourced after the TPM run line"
pass "shipped tmux.conf sources theme.conf above TPM"

# ============================================================================
# 11. tmux: a pre-2.4 theme block inside tmux.conf is moved out on apply
# ============================================================================
HOME="$(new_home legacy-apply)"; export HOME
TMUX_CONF="$HOME/.config/tmux/tmux.conf"
TMUX_THEME="$HOME/.config/tmux/theme.conf"
fake_install "$HOME"
write_managed_block "$TMUX_CONF" tuidev-theme "# LEGACY_THEME" >/dev/null

"$THEME" apply catppuccin-mocha >/dev/null
grep -qF "tuidev managed (tuidev-theme)" "$TMUX_CONF" && fail "legacy block left in tmux.conf"
grep -qF "tuidev managed (tuidev-tmux)" "$TMUX_CONF"  || fail "shipped tmux block lost"
grep -qF "1e1e2e" "$TMUX_THEME"                        || fail "theme.conf not written"
pass "apply moves a legacy tmux.conf theme block into theme.conf"

# ============================================================================
# 12. fzf + glow: the shell.d fragment
# ============================================================================
HOME="$(new_home zsh)"; export HOME
FRAG="$HOME/.config/tuidev/shell.d/theme.zsh"

"$THEME" apply tokyo-night --dry-run >/dev/null 2>&1 || fail "dry-run apply failed"
[[ -e "$FRAG" || -e "$HOME/.config/tuidev/manifest" ]] && fail "dry-run wrote the shell fragment or manifest"
pass "--dry-run writes no shell fragment"

for t in tokyo-night catppuccin-mocha catppuccin-latte; do
    rm -f "$FRAG"
    "$THEME" apply "$t" >/dev/null 2>&1 || fail "apply $t failed"
    [[ -s "$FRAG" ]] || fail "$t: no shell fragment written"
    grep -qxF "file $FRAG" "$HOME/.config/tuidev/manifest" || fail "$t: fragment not in the manifest"
    if command -v zsh >/dev/null 2>&1; then
        zsh -n "$FRAG" || fail "$t: fragment is not valid zsh"
    else
        echo "SKIP: zsh not installed - $t fragment syntax not checked"
    fi
done
pass "the fragment is written, recorded in the manifest and valid zsh for every theme"

"$THEME" apply tokyo-night >/dev/null 2>&1
want='--color=fg:#c0caf5,bg:#1a1b26,hl:#bb9af7,fg+:#c0caf5,bg+:#292e42,hl+:#7dcfff,info:#7aa2f7,prompt:#7dcfff,pointer:#7dcfff,marker:#9ece6a,spinner:#9ece6a,header:#9ece6a,border:#414868,gutter:#1a1b26'
grep -qF "\" $want\"" "$FRAG" || fail "tokyo-night fzf colors differ from the expected string"
# Same colors as the Tokyo Night block in the shipped .zshrc, except border
# (#565f89 there, no palette key for it; ansi_bright_black here).
zrc="$(tr -d '\n' < "$REPO_ROOT/configs/zsh/.zshrc" | sed -E 's/.*FZF_DEFAULT_OPTS=.([^'"'"']*)'"'"'.*/\1/' | tr -s ' ' | sed 's/^ //')"
for kv in fg:#c0caf5 bg:#1a1b26 hl:#bb9af7 'fg+:#c0caf5' 'bg+:#292e42' 'hl+:#7dcfff' info:#7aa2f7 prompt:#7dcfff pointer:#7dcfff marker:#9ece6a spinner:#9ece6a header:#9ece6a gutter:#1a1b26; do
    grep -qF "$kv" <<< "$zrc" || fail "the shipped .zshrc no longer has fzf color $kv (update the mapping)"
    grep -qF "$kv" <<< "$want" || fail "fragment lacks fzf color $kv"
done
pass "tokyo-night fzf colors equal the shipped .zshrc's, border aside"

"$THEME" apply catppuccin-latte >/dev/null 2>&1
grep -qxF '  _TUIDEV_GLOW_STYLE=light' "$FRAG" || fail "latte did not get glow style light"
"$THEME" apply catppuccin-mocha >/dev/null 2>&1
grep -qxF '  _TUIDEV_GLOW_STYLE=dark' "$FRAG" || fail "mocha did not get glow style dark"
# The fragment's glow takes the place of the shipped .zshrc's, which wraps at
# the pane's width at a terminal: both must keep doing that.
# shellcheck disable=SC2016  # the fragment's own text
grep -qF '[[ -t 1 ]] && _w=(-w "${COLUMNS:-80}")' "$FRAG" || fail "the fragment's glow lost the pane-width wrap"
# shellcheck disable=SC2016
grep -qF 'command glow -w "${COLUMNS:-80}"' "$REPO_ROOT/configs/zsh/.zshrc" || fail "the shipped .zshrc's glow no longer wraps at COLUMNS: bring the fragment's in step"
pass "glow style follows the palette (latte light, mocha dark), and wraps at the pane's width"

if command -v zsh >/dev/null 2>&1; then
    "$THEME" apply tokyo-night >/dev/null 2>&1
    # shellcheck disable=SC2016  # the zsh program is meant to expand its own $1
    got="$(env -u GLAMOUR_STYLE zsh -fc 'FZF_DEFAULT_OPTS="--height 50% --layout=reverse"; source "$1"; a=$FZF_DEFAULT_OPTS; source "$1"; [[ $a == $FZF_DEFAULT_OPTS ]] && print same; print -r -- $FZF_DEFAULT_OPTS' _ "$FRAG")"
    [[ "$(head -n1 <<< "$got")" == same ]] || fail "sourcing the fragment twice changed FZF_DEFAULT_OPTS"
    [[ "$(tail -n1 <<< "$got")" == "--height 50% --layout=reverse $want" ]] \
        || fail "fzf options not preserved / colors not appended: $got"
    # After a theme switch the old suffix goes, not piles up.
    "$THEME" apply catppuccin-latte >/dev/null 2>&1
    got="$(zsh -fc 'FZF_DEFAULT_OPTS="--height 50%"; source "$1"; "$2" apply tokyo-night >/dev/null 2>&1; source "$1"; print -r -- $FZF_DEFAULT_OPTS' _ "$FRAG" "$THEME")"
    [[ "$(grep -o -- '--color=' <<< "$got" | wc -l)" -eq 1 ]] || fail "theme switch left two --color options: $got"
    pass "fragment is idempotent and keeps the other fzf options"

    # glow wrapper, against a stub that records its arguments.
    mkdir -p "$tmp/bin"
    printf '#!/bin/sh\necho "ARGS:$*"\n' > "$tmp/bin/glow"
    chmod +x "$tmp/bin/glow"
    "$THEME" apply catppuccin-latte >/dev/null 2>&1
    # shellcheck disable=SC2016
    gz() { PATH="$tmp/bin:$PATH" env -u GLAMOUR_STYLE "$@" zsh -fc 'source "$1"; shift; glow "$@"' _ "$FRAG" "${GZ_ARGS[@]}"; }
    GZ_ARGS=(README.md);        [[ "$(gz)" == "ARGS:--style light README.md" ]] || fail "glow: default style not added: $(gz)"
    GZ_ARGS=(-s dark README.md); [[ "$(gz)" == "ARGS:-s dark README.md" ]] || fail "glow: explicit -s overridden"
    GZ_ARGS=(config);           [[ "$(gz)" == "ARGS:config" ]] || fail "glow: subcommand got a style"
    GZ_ARGS=(README.md);        [[ "$(gz GLAMOUR_STYLE=dark)" == "ARGS:--style dark README.md" ]] || fail "glow: GLAMOUR_STYLE did not win"
    mkdir -p "$HOME/.config/glow"; echo "style: pink" > "$HOME/.config/glow/glow.yml"
    GZ_ARGS=(README.md);        [[ "$(gz)" == "ARGS:README.md" ]] || fail "glow: own glow.yml style overridden"
    rm -rf "$HOME/.config/glow"
    # Without glow on PATH the fragment defines nothing.
    [[ "$(zsh -fc 'PATH=/usr/bin:/bin; source "$1"; whence -w glow' _ "$FRAG")" == *none* ]] \
        || echo "NOTE: a glow on /usr/bin:/bin made the absent-glow check inconclusive"
    pass "glow wrapper: adds the palette's style, yields to -s, subcommands, GLAMOUR_STYLE and glow.yml"
else
    echo "SKIP: zsh not installed - fragment idempotence and glow wrapper not run"
fi

# ============================================================================
# 13. tmux actually loads theme.conf through the shipped tmux.conf
# ============================================================================
# A private server (socket under $TMUX_TMPDIR, scratch HOME) started from the
# installed tmux.conf must end up with the theme's status-style. Agent
# sandboxes can deny the socket; that is a SKIP, not a theme bug.
if ! command -v tmux >/dev/null 2>&1; then
    echo "SKIP: tmux not installed — live theme.conf load not checked"
# new-session exits 0 even when the server never starts; has-session tells.
elif ! { tmux -f /dev/null new-session -d 2>/dev/null && tmux has-session 2>/dev/null; }; then
    echo "SKIP: tmux cannot create a server socket here (sandboxed?) — live theme.conf load not checked"
else
    tmux kill-server >/dev/null 2>&1 || true
    HOME="$(new_home live)"; export HOME
    fake_install "$HOME"
    "$THEME" apply catppuccin-mocha >/dev/null
    got="$(tmux -f "$HOME/.config/tmux/tmux.conf" new-session -d \; show -gv status-style)"
    tmux kill-server >/dev/null 2>&1 || true
    [[ "$got" == *"1e1e2e"* ]] || fail "tmux did not load theme.conf (status-style: $got)"
    pass "tmux loads theme.conf via the shipped tmux.conf"
fi

# apply stages its snippets in a temp folder: gone when it ends, a dry run's too.
mkdir -p "$tmp/stage-tmp"
HOME="$(new_home stage)" TMPDIR="$tmp/stage-tmp" "$THEME" apply tokyo-night >/dev/null
HOME="$(new_home stage2)" TMPDIR="$tmp/stage-tmp" "$THEME" apply tokyo-night --dry-run >/dev/null
left="$(find "$tmp/stage-tmp" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')"
[[ "$left" == 0 ]] || fail "theme.sh apply left $left folder(s) in TMPDIR: $(ls "$tmp/stage-tmp")"
pass "apply leaves no staging folder behind"

echo ""
echo "All theme tests passed."
