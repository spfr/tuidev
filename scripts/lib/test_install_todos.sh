#!/bin/bash
# Tests for the end-of-install follow-ups: print_todo / print_todos (collected,
# de-duplicated, numbered, silent when empty), the warning counter, and that
# install.sh lists the todos of the packs it ran and the warning total.
# Run: bash scripts/lib/test_install_todos.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016,SC2030,SC2031,SC2034,SC2329  # `a && b || fail` checks; install.sh state set in subshells for its functions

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

print_todo "first step: run on"   # a prefix of another line is not a duplicate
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
tail_of() {  # tail_of ARGS... -> the text after the closing header
    "$SH" "$INSTALL" "$@" --dry-run < /dev/null 2>&1 | strip | sed -n '/Dry run complete: nothing was changed/,$p'
}

min="$(tail_of --profile minimal)"
grep -q 'What would happen' <<<"$min" || fail "minimal: outcome summary missing: $min"
grep -q 'What to expect after a real run (the plan):' <<<"$min" || fail "minimal: What to expect (as a plan) missing: $min"
grep -q 'Next, after a real run (Quick-Start Guide):' <<<"$min" || fail "minimal: the quick-start is not worded as a plan: $min"
grep -q 'Restart your shell' <<<"$min" || fail "minimal: the always-steps are gone"
grep -q 'Agent multiplexer:' <<<"$min" && fail "minimal: quick-start showed herdr without pack: $min"
grep -qE '^  - Agents, sandboxed: +tuidev install --pack ai-clis' <<<"$min" \
    || fail "minimal: the ai-clis offer is missing: $min"
grep -qE '^ +[0-9]+\. .*--pack ai-clis' <<<"$min" && fail "minimal: the ai-clis offer is a numbered step: $min"
pass "minimal dry run prints summary, What to expect, quick-start, and ai-clis offer"

with="$(tail_of --profile minimal --pack ai-clis)"
grep -q 'tuidev install --pack ai-clis' <<<"$with" && fail "ai-clis installed, but still asked for: $with"
pass "a run that installs ai-clis does not ask for it"

# Non-core bundle dry run: leaves shell untouched, omits zsh/suggest-key quick-start,
# and emits a PATH todo when ~/.local/bin is absent from PATH (and omits it when present).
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
    full="$(tail_of --profile full)"
    grep -q 'Click the terminal icon in the menu bar' <<<"$full" || fail "full: the menu bar step is missing: $full"
    # SwiftBar starts by itself (the pack's login job): no manual step for it.
    grep -qi 'Launch at login' <<<"$full" && fail "full: still asks you to turn on Launch at login: $full"
    grep -q 'Agent multiplexer:' <<<"$full" || fail "full: tailored herdr quick-start missing: $full"
    grep -q 'Monitor agents:' <<<"$full" || fail "full: tailored agents quick-start missing: $full"
    [[ "$full" != "$min" ]] || fail "minimal and full ended with the same text"
    pass "full lists the steps and tailored quick-start guide of its packs, not minimal's"
fi

# The warnings line counts the warnings this run printed, and is absent
# without any.
for p in minimal full; do
    all="$("$SH" "$INSTALL" --profile "$p" --dry-run < /dev/null 2>&1 | strip)"
    want="$(printf '%s\n' "$all" | grep -c '^⚠ ' || true)"
    n="$(printf '%s\n' "$all" | sed -n 's/^ℹ \([0-9][0-9]*\) warnings\{0,1\} above: scroll up, or run `tuidev check`$/\1/p')"
    [[ "${n:-0}" == "$want" ]] || fail "$p: $want warning(s) printed, the line says '${n:-nothing}'"
done
pass "the warning line counts what was printed, and is absent without warnings"

# A dry run measures nothing for the performance check: the machine as it is
# would report what the plan itself fixes (git's untrackedCache, the open
# files limit of tuidev's .zshrc). A real run's findings stay out of the
# warning count: they have their own line, and tuidev check does not list them.
all="$("$SH" "$INSTALL" --profile minimal --dry-run < /dev/null 2>&1 | strip)"
[[ "$all" == *"Performance check: after a real run ('tuidev perf' measures this machine now)"* ]] || fail "dry run: no line for the skipped check: $all"
[[ "$all" != *"core.untrackedCache is unset"* && "$all" != *"Open files:"* && "$all" != *"to change:"* ]] || fail "dry run: the check ran on the machine before the plan: $all"
body="$(sed -n '/^# A dry run changed nothing, so the machine measured/,/^fi$/p' "$INSTALL")"
[[ -n "$body" ]] || fail "install.sh: the performance step is not where this test looks"
out="$(
    DRY_RUN=false TUIDEV_WARNINGS=3
    perf_collect() { return 0; }
    perf_report() { print_warning "a finding"; print_info "1 to change"; }
    eval "$body"; echo "count=$TUIDEV_WARNINGS"
)"
[[ "$out" == *"⚠ "*"a finding"*"count=3" ]] || fail "a real run: perf findings counted as the run's warnings: $out"
pass "the performance check: none in a dry run; a real run's findings are not counted as warnings"

# --- 3. the summary speaks of what landed; packs that warned are named ----------------
# install.sh's own functions, against set state: no pack really runs.
for f in _collapse_cfg_list _format_outcome_list _landed _print_install_summary _print_next_steps _pack_order _dispatch_packs; do
    body="$(sed -n "/^$f() {/,/^}/p" "$INSTALL")"   # in a variable first: bash 3.2
    [[ -n "$body" ]] || fail "install.sh has no $f"
    eval "$body"
done
SB="$tmp/sbin"; mkdir -p "$SB"
for c in agents tmux; do printf '#!/bin/sh\n' > "$SB/$c"; chmod +x "$SB/$c"; done
summary() {  # summary DRY_RUN — the summary and next steps for the state below
    (
        PATH="$SB:/usr/bin:/bin" DRY_RUN="$1" NO_CHECK=true POST_CHECK_RC=0 WITHOUT_PACKS=()
        _PLANNED_PACKS=" core monitoring herdr tmux " _PACKS_OK=" core tmux " _PACKS_WARNED=" monitoring herdr "
        _print_install_summary; _print_next_steps
    ) | strip
}
out="$(summary false)"
[[ "$out" == *"Packs with warnings (2):      monitoring, herdr (scroll up, or run tuidev check)"* ]] || fail "the packs that warned are not named: $out"
[[ "$out" != *"herdr keeps agent panes"* && "$out" != *"Agent multiplexer:"* ]] || fail "herdr gave up (no binary) but the summary speaks of it: $out"
[[ "$out" == *"agents samples sessions"* && "$out" == *"Monitor agents:"* && "$out" == *"Durable sessions:"* ]] || fail "what landed is missing: $out"
[[ "$out" == *"What to expect:"* && "$out" == *"Next (Quick-Start Guide):"* ]] || fail "a real run's headings: $out"
out="$(summary true)"
[[ "$out" == *"herdr keeps agent panes"* && "$out" == *"Agent multiplexer:"* && "$out" == *"after a real run"* ]] || fail "a dry run describes the plan: $out"
pass "the summary: lines for what landed (a real run) or was planned (a dry run), the packs that warned named"

# Fan control: the cooling pack finishes cleanly with no daemon on an Intel or
# a fanless Mac, so the line follows the daemon's LaunchDaemon (a dry run:
# the plan, on Apple Silicon only). A faked Mac, sysctl and plist path.
for f in _fan_daemon_installed _apple_silicon; do
    body="$(sed -n "/^$f() {/p" "$INSTALL")"
    [[ -n "$body" ]] || fail "install.sh has no one-line $f"
    eval "$body"
done
printf '#!/bin/sh\necho "${FAKE_ARM64:-1}"\n' > "$SB/sysctl"; chmod +x "$SB/sysctl"
fan() {  # fan DRY_RUN ARM64 PLIST — the summary with cooling planned and run cleanly
    (
        is_macos() { return 0; }
        PATH="$SB:/usr/bin:/bin" DRY_RUN="$1" FAKE_ARM64="$2" _FAN_PLIST="$3" NO_CHECK=true POST_CHECK_RC=0 WITHOUT_PACKS=()
        export FAKE_ARM64
        _PLANNED_PACKS=" core cooling " _PACKS_OK=" core cooling " _PACKS_WARNED=" "
        _print_install_summary
    ) | strip
}
: > "$tmp/fan.plist"
[[ "$(fan false 1 "$tmp/no-such.plist")" != *"fan daemon"* ]] || fail "no LaunchDaemon (an Intel or a fanless Mac), yet the summary claims fan control"
[[ "$(fan false 1 "$tmp/fan.plist")" == *"Apple Silicon fan daemon tracks sustained SoC temp"* ]] || fail "the daemon is installed, but the summary says nothing"
[[ "$(fan true 1 "$tmp/no-such.plist")" == *"If this Mac has fans, a fan daemon tracks"* ]] || fail "a dry run on Apple Silicon does not describe the plan"
[[ "$(fan true 0 "$tmp/no-such.plist")" != *"fan daemon"* ]] || fail "a dry run on an Intel Mac plans fan control"
pass "fan control is claimed only where its LaunchDaemon is; a dry run plans it on Apple Silicon only"

# Expected platform skips are information, not pack warnings: sandbox and ui
# off macOS (remote and full select sandbox on every OS). A faked Linux uname,
# the real packs through _dispatch_packs.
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
) || fail "sandbox/ui on Linux count as warnings: $(strip < "$tmp/linux.out")"
grep -q "sandbox (Tier 1 / Seatbelt) is macOS-only" "$tmp/linux.out" && grep -q "ui pack is macOS-only" "$tmp/linux.out" \
    && ! grep -q '⚠' "$tmp/linux.out" || fail "the platform skips are not said as information: $(strip < "$tmp/linux.out")"
lx="$(PATH="$tmp/linux:$PATH" "$SH" "$INSTALL" --profile desktop --dry-run < /dev/null 2>&1 | strip)" || fail "desktop dry run on a faked Linux: $(tail -3 <<<"$lx")"
# The core pack runs for real here and may warn on its own: a package this
# machine's manager lacks, or no manager tuidev knows (Alpine). So the row is
# either absent or names core alone, never sandbox or ui.
warned="$(sed -n 's/^  - Packs with warnings ([0-9]*): *\(.*\) (scroll up.*/\1/p' <<<"$lx")"
[[ "$lx" == *"ℹ ui is macOS-only; skipping it on Linux"* && "$lx" == *"ℹ sandbox (Tier 1 / Seatbelt) is macOS-only"* \
    && ( "$lx" != *"Packs with warnings"* || "$warned" == core ) ]] \
    || fail "desktop on a faked Linux: $(grep -E 'macOS-only|Packs with warnings' <<<"$lx")"
lx="$(PATH="$tmp/linux:$PATH" "$SH" "$INSTALL" --core --ui --dry-run < /dev/null 2>&1 | strip)" || fail "--ui dry run on a faked Linux"
[[ "$lx" == *"⚠ --ui is macOS-only; skipping on Linux"* ]] || fail "a typed --ui off macOS is no longer a warning: $(grep -E 'macOS-only' <<<"$lx")"
pass "sandbox and ui off macOS: an info line each, no pack warning (a typed --ui still warns)"

# Config folding: the items hold a literal ~/ (tuidev_pretty_path).
# shellcheck disable=SC2088
items="$(printf '%s\n' '~/.config/nvim/init.lua' '~/.config/nvim/lua/a.lua' '~/.claude/agents/a.md' '~/.claude/agents/b.md' \
    '~/.codex/agents/a.toml' '~/.claude/skills/x/SKILL.md' '~/.agents/skills/y/SKILL.md' '~/.agents/skills/z/SKILL.md' '~/.zshrc')"
# shellcheck disable=SC2088
[[ "$(_collapse_cfg_list "$items")" == "$(printf '%s\n' '~/.config/nvim/*' '~/.claude/agents/*' '~/.codex/agents/*' '~/.claude/skills/*' '~/.agents/skills/*' '~/.zshrc')" ]] \
    || fail "config rows not folded: $(_collapse_cfg_list "$items")"
pass "config rows fold nvim, agents and skills into one row each"

# Dispatch: a pack that warns (and gave up) or fails is "with warnings"; one
# whose script or entrypoint is missing is never recorded as installed.
(
    exec > "$tmp/dispatch.out" 2>&1
    pack_script() { [[ "$1" != missing ]] && echo "/x/$1.sh"; }
    pack_entrypoint() { printf '%s_install\n' "${1//-/_}"; }
    pack_run() {
        case "$1" in
            ok)      ok_install() { :; } ;;
            gaveup)  gaveup_install() { print_warning "gaveup is not installed (continuing)"; print_todo "Install gaveup"; return 0; } ;;
            broken)  broken_install() { return 3; } ;;
            noentry) print_warning "/x/noentry.sh defines no noentry_install"; return 1 ;;
        esac
        "$1_install"
    }
    tuidev_manifest_record() { echo "$*" >> "$tmp/records"; }
    _RUN_PACKS=(ok gaveup broken noentry missing)
    _dispatch_packs
    [[ "$_PACKS_OK" == " ok " && "$_PACKS_WARNED" == " gaveup broken noentry missing " ]] || exit 1
)  || fail "dispatch outcome: $(cat "$tmp/dispatch.out")"
[[ "$(cat "$tmp/records")" == $'pack ok\npack gaveup\npack broken' ]] || fail "manifest records: $(cat "$tmp/records")"
grep -q "pack 'gaveup' finished with 1 warning(s)" "$tmp/dispatch.out" && grep -q "pack 'broken' finished with errors (exit 3" "$tmp/dispatch.out" \
    && grep -q "pack missing: missing (not recorded as installed)" "$tmp/dispatch.out" || fail "dispatch messages: $(cat "$tmp/dispatch.out")"
pass "dispatch: warnings or a failed status mark a pack; a missing script or entrypoint is not recorded"

# Order: monitoring before herdr-core, however the flags came.
(
    PACKS_CORE=true PACKS_REMOTE=false PACKS_SANDBOX=false PACKS_UI=false PACKS_EXTRAS=false
    EXTRA_PACKS=(herdr-core tmux monitoring); _pack_order
    [[ "${_RUN_PACKS[*]}" == "core tmux monitoring herdr-core" ]] || { echo "${_RUN_PACKS[*]}"; exit 1; }
    EXTRA_PACKS=(monitoring herdr-core); _pack_order
    [[ "${_RUN_PACKS[*]}" == "core monitoring herdr-core" ]] || { echo "${_RUN_PACKS[*]}"; exit 1; }
) || fail "pack order"
pass "pack order: monitoring runs before herdr-core"

echo "all install todo tests passed"
