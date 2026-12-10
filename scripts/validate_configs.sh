#!/usr/bin/env bash
# ============================================================================
# Configuration Validator — the one config check CI and `make validate-configs`
# run. Parses every shipped config with a real parser: bash -n / zsh -n for
# shell, jq for JSON, Python's tomllib for TOML, luac -p for Lua, and
# `ghostty +validate-config` when Ghostty is installed.
#
# Usage: scripts/validate_configs.sh [--strict]
#   --strict  a missing validator (jq, python3 >= 3.11, luac) is an error, not
#             a warning; CI passes it so a skipped check can never pass.
# Honors NO_COLOR / TUIDEV_NO_COLOR via scripts/lib/ui.sh.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"

STRICT=false
case "${1:-}" in
    --strict) STRICT=true ;;
    "") ;;
    *) die "usage: $0 [--strict]" 2 ;;
esac

ERRORS=0
WARNINGS=0

# Arithmetic *assignment*, not ((x++)): under `set -e`, ((x++)) returns non-zero
# when the old value is 0 and would abort on the first failure.
pass() { print_success "$1"; }
fail() { print_error "$1"; ERRORS=$((ERRORS + 1)); }
warn() { print_warning "$1"; WARNINGS=$((WARNINGS + 1)); }

# missing_tool WHAT — a validator is unavailable: an error under --strict.
missing_tool() {
    if [[ "$STRICT" == true ]]; then fail "$1"; else warn "$1"; fi
}

# rel FILE — path relative to the repo root, for readable output.
rel() { echo "${1#"$REPO_DIR"/}"; }

# first_cmd CMD... — print the first command that exists.
first_cmd() {
    local c
    for c in "$@"; do
        if command_exists "$c"; then echo "$c"; return 0; fi
    done
    return 1
}

print_header "Configuration Validator"

# ============================================================================
# Shell scripts
# ============================================================================
print_step "Shell scripts (bash -n)"

# macOS ships bash 3.2 as /bin/bash; when the bash on PATH is newer, parse with
# both, so a script only the new one accepts never passes here.
old_bash="" old_bash_version=""
if [[ -x /bin/bash ]]; then
    old_bash_version="$(/bin/bash --version | sed -n '1s/.*version \([0-9.]*\).*/\1/p')"
    [[ "${old_bash_version%%.*}" -lt "${BASH_VERSINFO[0]}" ]] && old_bash=/bin/bash
fi

for script in "$REPO_DIR"/*.sh \
              "$REPO_DIR"/scripts/*.sh \
              "$REPO_DIR"/scripts/lib/*.sh \
              "$REPO_DIR"/scripts/install/*.sh \
              "$REPO_DIR"/scripts/install/packs/*.sh \
              "$REPO_DIR"/bin/agents \
              "$REPO_DIR"/bin/secret \
              "$REPO_DIR"/lib/agents/*.sh \
              "$REPO_DIR"/configs/swiftbar/*.sh; do
    [[ -f "$script" ]] || continue
    if ! bash -n "$script" 2>/dev/null; then
        fail "$(rel "$script") - syntax error"
    elif [[ -n "$old_bash" ]] && ! "$old_bash" -n "$script" 2>/dev/null; then
        # A newer bash on PATH hides what macOS's own bash cannot parse.
        fail "$(rel "$script") - syntax error under $old_bash $old_bash_version"
    else
        pass "$(rel "$script")"
    fi
done
echo ""

# ============================================================================
# Perl (mcp-lazy and its test server: core modules only)
# ============================================================================
print_step "Perl (perl -c)"

if command -v perl >/dev/null 2>&1 && perl -MJSON::PP -MDigest::SHA -e 1 2>/dev/null; then
    for f in "$REPO_DIR"/bin/mcp-lazy "$REPO_DIR"/scripts/lib/testdata/*.pl; do
        [[ -f "$f" ]] || continue
        if err=$(perl -c "$f" 2>&1); then
            pass "$(rel "$f")"
        else
            fail "$(rel "$f") - $err"
        fi
    done
else
    missing_tool "perl with JSON::PP and Digest::SHA not installed - mcp-lazy not checked"
fi
echo ""

# ============================================================================
# JSON
# ============================================================================
print_step "JSON (jq)"

json_files=(
    configs/claude/settings.json
    configs/claude/settings.linux.json
)
if command_exists jq; then
    for f in "${json_files[@]}"; do
        if [[ ! -f "$REPO_DIR/$f" ]]; then
            fail "$f - file not found"
        elif jq empty "$REPO_DIR/$f" 2>/dev/null; then
            pass "$f"
        else
            fail "$f - invalid JSON"
        fi
    done
else
    missing_tool "jq not installed - JSON configs not checked"
fi
echo ""

# ============================================================================
# TOML
# ============================================================================
print_step "TOML (python3 tomllib)"

toml_files=(
    "$REPO_DIR/configs/starship/starship.toml"
    "$REPO_DIR/configs/codex/config.toml"
    "$REPO_DIR/configs/herdr/agent-detection/agy.rules.toml"
    "$REPO_DIR"/configs/orchestration/codex/agents/*.toml
    "$REPO_DIR/configs/herdr/config.toml"
    "$REPO_DIR/configs/herdr/keys.toml"
    "$REPO_DIR/configs/herdr/sidebar.toml"
    "$REPO_DIR"/configs/herdr/plugins/*/herdr-plugin.toml
    "$REPO_DIR"/configs/themes/*/palette.toml
)
if command_exists python3 && python3 -c 'import tomllib' 2>/dev/null; then
    for f in "${toml_files[@]}"; do
        if [[ ! -f "$f" ]]; then
            fail "$(rel "$f") - file not found"
        elif err=$(python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$f" 2>&1); then
            pass "$(rel "$f")"
        else
            fail "$(rel "$f") - ${err##*$'\n'}"
        fi
    done
else
    missing_tool "python3 >= 3.11 (tomllib) not available - TOML configs not checked"
fi
echo ""

# ============================================================================
# Lua (Neovim)
# ============================================================================
print_step "Lua (luac -p)"

# luac -p only parses. `lua -e "loadfile(f)"` is not a check: loadfile returns
# nil plus an error message and lua still exits 0.
lua_files=()
while IFS= read -r f; do lua_files+=("$f"); done < <(
    find "$REPO_DIR/configs/nvim" -name '*.lua' -type f | sort
)
if luac=$(first_cmd luac luac5.4 luac5.3 luac5.1); then
    for f in "${lua_files[@]}"; do
        if err=$("$luac" -p "$f" 2>&1); then
            pass "$(rel "$f")"
        else
            fail "$(rel "$f") - $err"
        fi
    done
else
    missing_tool "luac not installed - Lua configs not checked"
fi
echo ""

# ============================================================================
# Vim script (the vim pack's vimrc)
# ============================================================================
print_step "Vim script (vim -es)"

# Ex mode exits non-zero when sourcing the vimrc raised any error. State goes
# to a scratch dir so the check never touches ~/.local/state/vim.
vimrc="$REPO_DIR/configs/vim/vimrc"
if command -v vim >/dev/null 2>&1 && grep -q '^VIM' <<<"$(vim --version 2>/dev/null | head -1)"; then
    vim_state="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-vim.XXXXXX")"
    if err=$(XDG_STATE_HOME="$vim_state" vim -Nu "$vimrc" -i NONE -es +q </dev/null 2>&1); then
        pass "$(rel "$vimrc")"
    else
        fail "$(rel "$vimrc") - ${err:-vim reported an error}"
    fi
    rm -rf "$vim_state"
else
    missing_tool "vim not installed - vimrc not checked"
fi
echo ""

# ============================================================================
# zsh
# ============================================================================
print_step "zsh (.zshrc)"

zshrc="$REPO_DIR/configs/zsh/.zshrc"
if [[ -f "$zshrc" ]]; then
    if grep -qE '/Users/[a-zA-Z]+' "$zshrc"; then
        warn ".zshrc - contains hardcoded user paths"
    else
        pass ".zshrc - no hardcoded paths"
    fi

    if command_exists zsh; then
        if zsh -n "$zshrc" 2>/dev/null; then
            pass ".zshrc - syntax OK (zsh -n)"
        else
            fail ".zshrc - zsh -n syntax check failed"
        fi
    else
        missing_tool "zsh not installed - .zshrc syntax not checked"
    fi
else
    fail ".zshrc - file not found"
fi
# The packs' shell.d fragments are zsh too.
for frag in "$REPO_DIR"/configs/zsh/*.zsh; do
    [[ -f "$frag" ]] || continue
    if ! command_exists zsh; then
        missing_tool "zsh not installed - ${frag##*/} syntax not checked"
    elif zsh -n "$frag" 2>/dev/null; then
        pass "${frag##*/} - syntax OK (zsh -n)"
    else
        fail "${frag##*/} - zsh -n syntax check failed"
    fi
done
echo ""

# ============================================================================
# JXA (macOS Spotlight bridge; skipped on Linux)
# ============================================================================
if command_exists osacompile; then
    print_step "JXA (osacompile -l JavaScript)"
    jxa_out="$(mktemp "${TMPDIR:-/tmp}/tuidev-jxa.XXXXXX.scpt")"
    if err=$(osacompile -l JavaScript -o "$jxa_out" "$REPO_DIR/scripts/lib/spotlight.jxa" 2>&1); then
        pass "scripts/lib/spotlight.jxa"
    else
        fail "scripts/lib/spotlight.jxa - $err"
    fi
    rm -f "$jxa_out"
    echo ""
fi

# ============================================================================
# Ghostty
# ============================================================================
print_step "Ghostty"

ghostty_bin=$(first_cmd ghostty || true)
if [[ -z "$ghostty_bin" && -x /Applications/Ghostty.app/Contents/MacOS/ghostty ]]; then
    ghostty_bin=/Applications/Ghostty.app/Contents/MacOS/ghostty
fi

# Static checks run everywhere: repo policy (no `term` override) plus the
# mistakes this repo has made before. Each entry: "REGEX :: message".
ghostty_checks=(
    '^term\s*= :: do not override term (breaks tmux feature detection)'
    '^shell-integration\s*=\s*(true|false) :: shell-integration must be none, detect, bash, elvish, fish or zsh'
    'keybind\s*=.*=send_text: :: keybind action send_text is invalid (use text:)'
    '^(audible-bell|visual-bell)\s*= :: audible-bell/visual-bell are gone (use bell-features)'
    'keybind\s*=\s*[^=]*\+([a-z]+)\+\1\+ :: duplicate modifier in a keybind'
    'keybind\s*=.*=open_scrollback_editor :: open_scrollback_editor is invalid (use write_scrollback_file:open)'
    '^notify-on-command-finish-after\s*=\s*[0-9]+(\s*#.*)?$ :: notify-on-command-finish-after needs a unit (e.g. 10s)'
)
# The block every Mac with the ui pack gets binds no key that fires outside
# the context it was made for: a global key is taken from every other app,
# and a key that types Herdr's prefix is a literal ctrl+b without Herdr.
ghostty_base_checks=(
    '^keybind\s*=\s*([a-z_]+:)*global: :: a global key is opt-in: ship it as a commented example'
    '^keybind\s*=.*=text:\\x02 :: a key that types Herdr'"'"'s prefix belongs in configs/ghostty/herdr-keys (--pack herdr)'
)

# ghostty/config is the ui pack's block; ghostty/herdr-keys the herdr pack's.
for ghostty_name in config herdr-keys; do
    ghostty_config="$REPO_DIR/configs/ghostty/$ghostty_name"
    if [[ ! -f "$ghostty_config" ]]; then
        fail "ghostty/$ghostty_name - file not found"
        continue
    fi
    ghostty_ok=true
    ghostty_file_checks=("${ghostty_checks[@]}")
    [[ "$ghostty_name" != config ]] || ghostty_file_checks+=("${ghostty_base_checks[@]}")
    for check in "${ghostty_file_checks[@]}"; do
        if grep -qE "${check%% :: *}" "$ghostty_config"; then
            fail "ghostty/$ghostty_name - ${check#* :: }"
            ghostty_ok=false
        fi
    done
    [[ "$ghostty_ok" == true ]] && pass "ghostty/$ghostty_name - static checks"

    # Ghostty's own parser: unknown keys, bad values and bad keybinds all fail.
    if [[ -z "$ghostty_bin" ]]; then
        print_info "ghostty/$ghostty_name - Ghostty not installed, full parse skipped"
    elif err=$("$ghostty_bin" +validate-config --config-file="$ghostty_config" 2>&1); then
        pass "ghostty/$ghostty_name - ghostty +validate-config"
    else
        fail "ghostty/$ghostty_name - $err"
    fi
done
echo ""

# ============================================================================
# tmux
# ============================================================================
print_step "tmux"

tmux_conf="$REPO_DIR/configs/tmux/tmux.conf"
if [[ -f "$tmux_conf" ]]; then
    for setting in default-terminal prefix mouse; do
        if grep -q "$setting" "$tmux_conf"; then
            pass "tmux.conf - $setting set"
        else
            fail "tmux.conf - missing $setting"
        fi
    done
else
    fail "tmux.conf - file not found (configs/tmux/tmux.conf)"
fi
echo ""

# ============================================================================
# systemd units (the monitoring and herdr-core packs' timers and services). systemd-analyze
# runs only on a host with systemd, so this is a structural check that runs
# everywhere: known sections, Key=value lines with keys from a short list,
# a known Type=, plain time spans in [Timer], and what each kind needs.
# ============================================================================
print_step "systemd units"

# unit_check FILE — nothing and 0 when FILE passes; the first problem and 1.
unit_check() {
    LC_ALL=C awk -v kind="${1##*.}" '
        BEGIN {
            keys["Unit"] = " Description Documentation After Before Wants Requires PartOf "
            keys["Service"] = " Type ExecStart ExecStartPre ExecStop Environment KillMode SuccessExitStatus SyslogLevel LogLevelMax Restart RestartSec Nice IOSchedulingClass "
            keys["Timer"] = " OnBootSec OnStartupSec OnActiveSec OnUnitActiveSec OnUnitInactiveSec OnCalendar AccuracySec RandomizedDelaySec Persistent Unit "
            keys["Install"] = " WantedBy RequiredBy Alias "
        }
        function bad(m) { if (!err) err = "line " NR ": " m; }
        /^[ \t]*([#;]|$)/ { next }
        /^\[[A-Za-z]+\]$/ {
            sec = substr($0, 2, length($0) - 2)
            if (!(sec in keys)) bad("unknown section [" sec "]")
            next
        }
        !/^[A-Za-z][A-Za-z0-9]*=/ { bad("not Key=value: " $0); next }
        {
            k = $0; sub(/=.*/, "", k); v = $0; sub(/^[^=]*=/, "", v)
            if (sec == "") { bad(k " before any section"); next }
            if (index(keys[sec], " " k " ") == 0) bad(k " is not a key this check knows in [" sec "]")
            if (k == "Type" && v !~ /^(simple|exec|forking|oneshot|notify|dbus|idle)$/) bad("Type=" v)
            if (sec == "Timer" && k ~ /Sec$/ && v !~ /^[0-9]+(us|ms|s|min|h|d|w)?$/) bad(k "=" v " is not a time span")
            has[sec, k] = 1
        }
        END {
            if (!err && kind == "service" && !has["Service", "ExecStart"]) err = "a service needs [Service] ExecStart="
            if (!err && kind == "timer" && !(has["Timer", "OnBootSec"] || has["Timer", "OnStartupSec"] || has["Timer", "OnActiveSec"] || has["Timer", "OnUnitActiveSec"] || has["Timer", "OnCalendar"])) err = "a timer needs an On...= key in [Timer]"
            if (!err && !has["Unit", "Description"]) err = "[Unit] needs Description="
            if (err) { print err; exit 1 }
        }' "$1"
}

for f in "$REPO_DIR"/configs/agents/*.service "$REPO_DIR"/configs/agents/*.timer; do
    [[ -f "$f" ]] || continue
    if err="$(unit_check "$f")"; then
        pass "$(rel "$f")"
    else
        fail "$(rel "$f") - $err"
    fi
done
echo ""

# ============================================================================
# Theme palettes: every configs/themes/*/palette.toml must carry the exact
# 26-key color contract (see docs/theming.md); key sets must match across
# themes so `theme.sh apply` renders identically for any of them.
# ============================================================================
print_step "Theme palette contract"

theme_ref=""
for palette in "$REPO_DIR"/configs/themes/*/palette.toml; do
    [[ -f "$palette" ]] || continue
    name=$(basename "$(dirname "$palette")")
    keys=$(grep -oE '^[a-z0-9_]+ = "#[0-9a-f]{6}"' "$palette" | cut -d' ' -f1 | sort)
    count=$(printf '%s\n' "$keys" | grep -c .)
    if [[ "$count" -ne 26 ]]; then
        fail "$name/palette.toml - expected 26 color keys, found $count"
    elif [[ -z "$theme_ref" ]]; then
        theme_ref="$keys"; pass "$name/palette.toml - 26 keys"
    elif [[ "$keys" != "$theme_ref" ]]; then
        fail "$name/palette.toml - key set differs from the contract"
    else
        pass "$name/palette.toml - matches the contract"
    fi
done
echo ""

# ============================================================================
# Required files
# ============================================================================
print_step "Required files"

required_files=(
    README.md
    install.sh
    uninstall.sh
    Makefile
    configs/zsh/.zshrc
    configs/nvim/init.lua
    configs/starship/starship.toml
    configs/herdr/config.toml
    configs/themes/tokyo-night/palette.toml
    configs/themes/catppuccin-mocha/palette.toml
    configs/themes/catppuccin-latte/palette.toml
    configs/ghostty/config
    scripts/health_check.sh
    scripts/notify.sh
    configs/ssh/config
    configs/tmux/tmux.conf
)
for f in "${required_files[@]}"; do
    if [[ -f "$REPO_DIR/$f" ]]; then
        pass "$f"
    else
        fail "$f missing"
    fi
done

# ============================================================================
# Summary
# ============================================================================
print_header "Validation Summary"
echo "Errors:   $ERRORS"
echo "Warnings: $WARNINGS"
echo ""

if [[ $ERRORS -gt 0 ]]; then
    print_error "VALIDATION FAILED"
    exit 1
fi
print_success "VALIDATION PASSED"
