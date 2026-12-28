#!/bin/bash
# Tests for the end-of-install follow-ups: print_todo / print_todos (collected,
# de-duplicated, numbered, silent when empty), the warning counter, and that
# install.sh lists the todos of the packs it ran and the warning total.
# Run: bash scripts/lib/test_install_todos.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016,SC2030,SC2031,SC2034,SC2329

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
INSTALL="$REPO_DIR/install.sh"
SH="$BASH"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-todos.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home"
mkdir -p "$HOME"
unset TUIDEV_STATE_DIR TUIDEV_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CONFIG_HOME

# --- 1. the lib: empty, numbering, de-duplication, the counter ---------------------
# shellcheck source=scripts/lib/ui.sh disable=SC1091
. "$REPO_DIR/scripts/lib/ui.sh"
strip() { sed $'s/\033\\[[0-9;]*m//g'; }

[[ -z "$(print_todos)" ]] || fail "an empty list printed something"
pass "an empty list prints nothing"

print_todo "first step: run one"
print_todo "second step: run two"
print_todo "first step: run one"
print_todo ""
out="$(print_todos | strip)"
[[ "$(printf '%s\n' "$out" | grep -c '^  [0-9]\. ')" == 2 ]] || fail "expected 2 steps, got: $out"
grep -qx '  1\. first step: run one' <<<"$out" || fail "step 1 missing: $out"
grep -qx '  2\. second step: run two' <<<"$out" || fail "step 2 missing: $out"
grep -q 'To do by hand' <<<"$(printf '%s\n' "$out" | head -1)" || fail "no heading: $out"
pass "numbered, de-duplicated, empty lines skipped"

print_todo "first step: run on"
[[ "$(print_todos | strip | grep -c '^  [0-9]\. ')" == 3 ]] || fail "a near-duplicate was dropped"
pass "a near-duplicate line is kept"

DRY_RUN=true
grep -q 'dry run' <<<"$(print_todos | strip | head -1)" || fail "dry-run heading not worded as would-be"
DRY_RUN=false
pass "dry-run wording"

before="$TUIDEV_WARNINGS"
print_warning "one" > "$tmp/w1"
print_warning "two" > "$tmp/w2"
[[ "$TUIDEV_WARNINGS" == $((before + 2)) ]] || fail "warning counter is $TUIDEV_WARNINGS, expected $((before + 2))"
[[ "$(strip < "$tmp/w1")" == "⚠ one" ]] || fail "print_warning output changed: $(cat "$tmp/w1")"
pass "warnings are counted and print as before"

# --- 2. install.sh: the end of a dry run -------------------------------------------
tail_of() {
    "$SH" "$INSTALL" "$@" --dry-run < /dev/null 2>&1 | strip | sed -n '/Dry run complete: nothing was changed/,$p'
}

sh_out="$(tail_of --pack core)"
grep -q 'What would happen' <<<"$sh_out" || fail "core: outcome summary missing: $sh_out"
grep -q 'What to expect after a real run (the plan):' <<<"$sh_out" || fail "core: What to expect missing: $sh_out"
grep -q 'Next, after a real run (Quick-Start Guide):' <<<"$sh_out" || fail "core: quick-start missing: $sh_out"
grep -q 'Restart your shell' <<<"$sh_out" || fail "core: restart shell line missing"
grep -qE '^  - Agents, sandboxed: +tuidev install --pack ai-clis' <<<"$sh_out" \
    || fail "core: ai-clis offer missing: $sh_out"
pass "core dry run prints summary, What to expect, quick-start, and ai-clis offer"

with="$(tail_of --pack core --pack ai-clis)"
grep -q 'tuidev install --pack ai-clis' <<<"$with" && fail "ai-clis installed, but still asked for: $with"
pass "a run that installs ai-clis does not ask for it"

# Non-core bundle dry run: leaves shell untouched, omits zsh/suggest-key quick-start,
# and emits a PATH todo when ~/.local/bin is absent from PATH.
care_no_path="$(PATH="/usr/bin:/bin" tail_of --bundle care)"
[[ "$care_no_path" == *"left untouched"* && "$care_no_path" != *"Grey suggestion:"* && "$care_no_path" != *"exec zsh -l"* ]] \
    || fail "non-core bundle summary should omit zsh/suggest-key lines: $care_no_path"
[[ "$care_no_path" == *"Add ~/.local/bin to your shell PATH"* ]] \
    || fail "non-core bundle without ~/.local/bin on PATH should emit PATH todo: $care_no_path"
care_with_path="$(PATH="$HOME/.local/bin:/usr/bin:/bin" tail_of --bundle care)"
[[ "$care_with_path" != *"Add ~/.local/bin to your shell PATH"* ]] \
    || fail "non-core bundle with ~/.local/bin on PATH should not emit PATH todo: $care_with_path"
pass "non-core bundle omits shell/suggest-key lines and gates PATH todo on caller PATH"

if [[ "$(uname)" == Darwin ]]; then
    care_full="$(tail_of --bundle care --bundle guard --bundle server --bundle shell)"
    grep -q 'Click the terminal icon in the menu bar' <<<"$care_full" || fail "all bundles: menu bar step missing: $care_full"
    grep -qi 'Launch at login' <<<"$care_full" && fail "all bundles: still asks for Launch at login: $care_full"
    grep -q 'Monitor agents:' <<<"$care_full" || fail "all bundles: agents quick-start missing: $care_full"
    pass "all bundles list expected steps and tailored quick-start guide"
fi

# Warning count matches printed warnings.
for args in "--bundle care" "--bundle shell" "--bundle guard"; do
    # shellcheck disable=SC2086
    all="$("$SH" "$INSTALL" $args --dry-run < /dev/null 2>&1 | strip)"
    want="$(printf '%s\n' "$all" | grep -c '^⚠ ' || true)"
    n="$(printf '%s\n' "$all" | sed -n 's/^ℹ \([0-9][0-9]*\) warnings\{0,1\} above: scroll up, or run `tuidev check`$/\1/p')"
    [[ "${n:-0}" == "$want" ]] || fail "$args: $want warning(s) printed, line says '${n:-nothing}'"
done
pass "warning count matches what was printed"

# Performance check skipped in dry run, findings not counted as warnings on real run.
all="$("$SH" "$INSTALL" --pack core --dry-run < /dev/null 2>&1 | strip)"
[[ "$all" == *"Performance check: after a real run ('tuidev perf' measures this machine now)"* ]] || fail "dry run: skipped line missing: $all"
body="$(sed -n '/^# A dry run changed nothing, so the machine measured/,/^fi$/p' "$INSTALL")"
[[ -n "$body" ]] || fail "install.sh: performance step not found"
out="$(
    DRY_RUN=false TUIDEV_WARNINGS=3
    perf_collect() { return 0; }
    perf_report() { print_warning "a finding"; print_info "1 to change"; }
    eval "$body"; echo "count=$TUIDEV_WARNINGS"
)"
[[ "$out" == *"⚠ "*"a finding"*"count=3" ]] || fail "perf findings counted as warnings: $out"
pass "performance check: skipped in dry run, findings not counted as warnings"

# --- 3. summary, _dispatch_packs, _pack_order, fan control, platform skips ----------
for f in _collapse_cfg_list _format_outcome_list _landed _print_install_summary _print_next_steps _pack_order _dispatch_packs; do
    body="$(sed -n "/^$f() {/,/^}/p" "$INSTALL")"
    [[ -n "$body" ]] || fail "install.sh has no $f"
    eval "$body"
done
SB="$tmp/sbin"; mkdir -p "$SB"
for c in agents tmux; do printf '#!/bin/sh\n' > "$SB/$c"; chmod +x "$SB/$c"; done
summary() {
    (
        PATH="$SB:/usr/bin:/bin" DRY_RUN="$1" NO_CHECK=true POST_CHECK_RC=0 WITHOUT_PACKS=()
        _PLANNED_PACKS=" core monitoring tmux " _PACKS_OK=" core tmux " _PACKS_WARNED=" monitoring "
        _print_install_summary; _print_next_steps
    ) | strip
}
out="$(summary false)"
[[ "$out" == *"Packs with warnings (1):      monitoring (scroll up, or run tuidev check)"* ]] || fail "warned pack not named: $out"
[[ "$out" == *"agents samples sessions"* && "$out" == *"Monitor agents:"* && "$out" == *"Durable sessions:"* ]] || fail "landed lines missing: $out"
[[ "$out" == *"What to expect:"* && "$out" == *"Next (Quick-Start Guide):"* ]] || fail "real run headings missing: $out"
out="$(summary true)"
[[ "$out" == *"after a real run"* ]] || fail "dry run plan heading missing: $out"
pass "summary describes landed (real) or planned (dry run) packs and names warnings"

# Fan control claims follow LaunchDaemon on real run, Apple Silicon on dry run.
for f in _fan_daemon_installed _apple_silicon; do
    body="$(sed -n "/^$f() {/p" "$INSTALL")"
    [[ -n "$body" ]] || fail "install.sh has no one-line $f"
    eval "$body"
done
printf '#!/bin/sh\necho "${FAKE_ARM64:-1}"\n' > "$SB/sysctl"; chmod +x "$SB/sysctl"
fan() {
    (
        is_macos() { return 0; }
        PATH="$SB:/usr/bin:/bin" DRY_RUN="$1" FAKE_ARM64="$2" _FAN_PLIST="$3" NO_CHECK=true POST_CHECK_RC=0 WITHOUT_PACKS=()
        export FAKE_ARM64
        _PLANNED_PACKS=" core cooling " _PACKS_OK=" core cooling " _PACKS_WARNED=" "
        _print_install_summary
    ) | strip
}
: > "$tmp/fan.plist"
[[ "$(fan false 1 "$tmp/no-such.plist")" != *"fan daemon"* ]] || fail "claimed fan daemon without plist"
[[ "$(fan false 1 "$tmp/fan.plist")" == *"Apple Silicon fan daemon tracks sustained SoC temp"* ]] || fail "missing fan daemon claim"
[[ "$(fan true 1 "$tmp/no-such.plist")" == *"If this Mac has fans, a fan daemon tracks"* ]] || fail "dry run Apple Silicon plan missing"
[[ "$(fan true 0 "$tmp/no-such.plist")" != *"fan daemon"* ]] || fail "dry run Intel claimed fan daemon"
pass "fan control claim matches LaunchDaemon / Apple Silicon"

# Expected platform skips on Linux: sandbox and ui are info, not warnings.
mkdir -p "$tmp/linux"
printf '#!/bin/sh\ncase "$1" in -m) echo x86_64 ;; -r) echo 6.0 ;; *) echo Linux ;; esac\n' > "$tmp/linux/uname"
chmod +x "$tmp/linux/uname"
(
    exec > "$tmp/linux.out" 2>&1
    PATH="$tmp/linux:$PATH" DRY_RUN=true
    # shellcheck source=packs.sh disable=SC1091
    . "$SCRIPT_DIR/packs.sh"
    tuidev_manifest_record() { :; }
    w0=$TUIDEV_WARNINGS
    _RUN_PACKS=(sandbox ui); _dispatch_packs
    [[ "$_PACKS_OK" == " sandbox ui " && "$_PACKS_WARNED" == " " && "$TUIDEV_WARNINGS" == "$w0" ]] || exit 1
) || fail "sandbox/ui on Linux counted as warnings: $(strip < "$tmp/linux.out")"
grep -q "sandbox (Tier 1 / Seatbelt) is macOS-only" "$tmp/linux.out" && grep -q "ui pack is macOS-only" "$tmp/linux.out" \
    && ! grep -q '⚠' "$tmp/linux.out" || fail "platform skips not info: $(strip < "$tmp/linux.out")"
lx="$(PATH="$tmp/linux:$PATH" "$SH" "$INSTALL" --bundle shell --dry-run < /dev/null 2>&1 | strip)" || fail "shell dry run on faked Linux failed"
[[ "$lx" == *"ℹ ui is macOS-only; skipping it on Linux"* ]] || fail "bundle shell on Linux missing ui info: $lx"
lx="$(PATH="$tmp/linux:$PATH" "$SH" "$INSTALL" --pack ui --dry-run < /dev/null 2>&1 | strip)" || fail "--pack ui dry run on faked Linux failed"
[[ "$lx" == *"⚠ --pack ui is macOS-only; skipping on Linux"* ]] || fail "explicit --pack ui on Linux should warn: $lx"
pass "sandbox and ui off macOS: info for bundle, warning for explicit --pack ui"

# Config folding.
# shellcheck disable=SC2088
items="$(printf '%s\n' '~/.claude/agents/a.md' '~/.claude/agents/b.md' '~/.codex/agents/a.toml' '~/.claude/skills/x/SKILL.md' '~/.agents/skills/y/SKILL.md' '~/.zshrc')"
# shellcheck disable=SC2088
[[ "$(_collapse_cfg_list "$items")" == "$(printf '%s\n' '~/.claude/agents/*' '~/.codex/agents/*' '~/.claude/skills/*' '~/.agents/skills/*' '~/.zshrc')" ]] \
    || fail "config rows not folded: $(_collapse_cfg_list "$items")"
pass "config rows fold agents and skills cleanly"

# Dispatch outcome handling.
(
    exec > "$tmp/dispatch.out" 2>&1
    pack_script() { [[ "$1" != missing ]] && echo "/x/$1.sh"; }
    pack_entrypoint() { printf '%s_install\n' "${1//-/_}"; }
    pack_run() {
        case "$1" in
            ok)      ok_install() { :; } ;;
            gaveup)  gaveup_install() { print_warning "gaveup warning"; return 0; } ;;
            broken)  broken_install() { return 3; } ;;
            noentry) print_warning "/x/noentry.sh defines no noentry_install"; return 1 ;;
        esac
        "$1_install"
    }
    tuidev_manifest_record() { echo "$*" >> "$tmp/records"; }
    _RUN_PACKS=(ok gaveup broken noentry missing)
    _dispatch_packs
    [[ "$_PACKS_OK" == " ok " && "$_PACKS_WARNED" == " gaveup broken noentry missing " ]] || exit 1
) || fail "dispatch outcome: $(cat "$tmp/dispatch.out")"
[[ "$(cat "$tmp/records")" == $'pack ok\npack gaveup\npack broken' ]] || fail "manifest records: $(cat "$tmp/records")"
pass "dispatch handles ok, warning, error, missing entrypoint, and missing script"

echo "all install todo tests passed"
