#!/bin/bash
# Unit tests for scripts/lib/bootstrap.sh, ui.sh's tuidev_ensure_path,
# and health_check.sh --brief. Uses stub binaries in a temp dir so nothing
# touches the real system or network.
# Run: bash scripts/lib/test_bootstrap.sh  -> exit 0 on pass.
#
# shellcheck disable=SC2015,SC2016

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-boot.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1
export TUIDEV_SKIP_BREW_PATH=1
unset XDG_CONFIG_HOME
mkdir -p "$HOME" "$TUIDEV_STATE_DIR" "$tmp/stubs"

# --- 1. tuidev_ensure_path adds ~/.local/bin idempotently -----------------------
# shellcheck source=./ui.sh disable=SC1091
. "$SCRIPT_DIR/ui.sh"

OLD_PATH="$PATH"
PATH="/usr/bin:/bin"
tuidev_ensure_path
[[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || fail "tuidev_ensure_path did not add ~/.local/bin: $PATH"
first="$PATH"
tuidev_ensure_path
[[ "$PATH" == "$first" ]] || fail "tuidev_ensure_path is not idempotent: $PATH vs $first"
PATH="$OLD_PATH"
pass "tuidev_ensure_path adds ~/.local/bin once and is idempotent"

# --- 2. bootstrap helpers with stubbed Darwin environment -----------------------
# Stub uname=Darwin, xcode-select (failing by default), curl (must never run).
cat > "$tmp/stubs/uname" <<'EOF'
#!/bin/bash
echo Darwin
EOF
cat > "$tmp/stubs/xcode-select" <<'EOF'
#!/bin/bash
if [[ "$1" == "-p" ]]; then
    [[ -n "${STUB_HAVE_CLT:-}" ]] && { echo "/Library/Developer/CommandLineTools"; exit 0; }
    exit 2
fi
echo "xcode-select $*" >> "$STUB_LOG"
exit 0
EOF
cat > "$tmp/stubs/curl" <<'EOF'
#!/bin/bash
echo "curl $*" >> "$STUB_LOG"
exit 1
EOF
chmod +x "$tmp/stubs/uname" "$tmp/stubs/xcode-select" "$tmp/stubs/curl"

export STUB_LOG="$tmp/stub.log"

run_boot() {
    # shellcheck disable=SC2030
    (
        PATH="$tmp/stubs:/usr/bin:/bin"
        export TUIDEV_SKIP_BREW_PATH=1
        # shellcheck source=./bootstrap.sh disable=SC1091
        . "$SCRIPT_DIR/bootstrap.sh"
        "$@"
    )
}

# Dry-run: never mutates or calls curl / xcode-select --install.
: > "$STUB_LOG"
out="$(DRY_RUN=true run_boot tuidev_preflight_prereqs true true true "tuidev install --profile full" 2>&1)"
[[ "$out" == *"[DRY RUN] would offer to install Homebrew"* ]] || fail "dry-run brew message missing: $out"
[[ "$out" == *"[DRY RUN] would offer to run: xcode-select --install"* ]] || fail "dry-run clt message missing: $out"
[[ ! -s "$STUB_LOG" ]] || fail "dry-run invoked stubs: $(cat "$STUB_LOG")"
pass "DRY_RUN=true reports missing Homebrew/CLT without invoking anything"

# Non-interactive: warns, records todos, never calls curl or xcode-select --install.
: > "$STUB_LOG"
# shellcheck disable=SC2031
out="$(
    PATH="$tmp/stubs:/usr/bin:/bin"
    export TUIDEV_SKIP_BREW_PATH=1 DRY_RUN=false
    # shellcheck source=./bootstrap.sh disable=SC1091
    . "$SCRIPT_DIR/bootstrap.sh"
    tuidev_preflight_prereqs false true true "tuidev install --profile full" 2>&1
    echo "---TODOS---"
    print_todos
)"
[[ "$out" == *"Homebrew is not installed"* && "$out" == *"Xcode Command Line Tools are not installed"* ]] \
    || fail "non-interactive missing prereqs warnings absent: $out"
[[ "$out" == *"Install Homebrew (https://brew.sh), then re-run: tuidev install --profile full"* ]] \
    || fail "non-interactive brew todo missing: $out"
[[ "$out" == *"Install Xcode Command Line Tools: xcode-select --install"* ]] \
    || fail "non-interactive clt todo missing: $out"
[[ "$out" == *"No AI CLI (claude / codex) detected yet"* ]] \
    || fail "non-interactive ai-clis guidance missing: $out"
[[ ! -s "$STUB_LOG" ]] || fail "non-interactive invoked stubs: $(cat "$STUB_LOG")"
pass "non-interactive preflight warns, records todos, and invokes nothing"

# Interactive decline (n / n): respects refusal and invokes nothing.
: > "$STUB_LOG"
out="$(printf 'n\nn\n' | run_boot tuidev_preflight_prereqs true true false "tuidev install --profile full" 2>&1)"
[[ "$out" == *"Continuing without Homebrew"* && "$out" == *"Skipped Xcode Command Line Tools"* ]] \
    || fail "interactive decline messages missing: $out"
[[ ! -s "$STUB_LOG" ]] || fail "interactive decline still invoked stubs: $(cat "$STUB_LOG")"
pass "interactive decline skips Homebrew and Xcode CLT without running them"

# Detected claude CLI suppresses the "no AI CLI" note.
printf '#!/bin/bash\nexit 0\n' > "$tmp/stubs/claude"
chmod +x "$tmp/stubs/claude"
out="$(STUB_HAVE_CLT=1 run_boot tuidev_preflight_prereqs false false true "tuidev install" 2>&1)"
[[ "$out" == *"AI CLI(s) detected: claude"* ]] || fail "detected claude not reported: $out"
rm -f "$tmp/stubs/claude"
pass "ai-clis preflight detects installed CLIs"

# --- 3. health_check.sh --brief hides passing ✓ lines, shows summary & fails ---
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=minimal
core=true
remote=false
sandbox=false
ui=false
extras=false
EOF
# Use Linux uname so macOS-only probes skip cleanly and minimal runs fast.
printf '#!/bin/bash\necho Linux\n' > "$tmp/stubs/uname"
brief_out="$(PATH="$tmp/stubs:/usr/bin:/bin" bash "$REPO_DIR/scripts/health_check.sh" --brief 2>&1)" || true
[[ "$brief_out" != *"✓ "* ]] || fail "--brief printed passing check lines: $brief_out"
[[ "$brief_out" == *"Required passed:"* && "$brief_out" == *"Required failed:"* ]] \
    || fail "--brief omitted summary: $brief_out"
pass "health_check.sh --brief hides passing lines while keeping warnings/failures and summary"

# --- 4. install.sh missing flag values give clear errors ------------------------
for flag in --profile --pack; do
    err="$("$BASH" "$REPO_DIR/install.sh" "$flag" 2>&1 || true)"
    [[ "$err" == *"$flag: missing"* ]] || fail "$flag without value did not print a clear error: $err"
done
pass "install.sh --profile / --pack without a value fail with a clear message"

# --- 5. update.sh --check reports newly added packs in full profile -------------
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=full
core=true
remote=false
sandbox=false
ui=false
extras=true
extra_packs=ai-clis orchestration monitoring cooling herdr tmux release-age ci
EOF
upd_out="$(PATH="$tmp/stubs:/usr/bin:/bin" bash "$REPO_DIR/scripts/update.sh" --check < /dev/null 2>&1)" || true
[[ "$upd_out" == *"New packs in profile 'full'"* && "$upd_out" == *"Added to 'full' since your install: remote herdr-core nvim vim hunk fnm sandbox-container secret. tuidev update installs them"* ]] \
    || fail "update.sh --check did not report new full-profile packs: $upd_out"
pass "update.sh --check surfaces packs newly added to the user's profile"

# --- 6. update --self installs what full gained; other profiles get the hint ----
# A copy of the repo (no git, no release: no pull) whose every pack is a stub
# that logs its run; --no-check, so only update.sh runs.
ur="$tmp/urepo"; mkdir -p "$ur"
cp -R "$REPO_DIR/scripts" "$REPO_DIR/lib" "$REPO_DIR/configs" "$REPO_DIR/bin" "$REPO_DIR/VERSION" "$ur/"
for f in "$ur"/scripts/install/*.sh "$ur"/scripts/install/packs/*.sh; do
    n="$(basename "$f" .sh)"
    printf '%s_install() { echo "%s reapply=${TUIDEV_REAPPLY:-}" >> "$PACK_LOG"; }\n' "${n//-/_}" "$n" > "$f"
done
# One pack the update adds and one it re-runs leave a step for the human.
printf 'sandbox_container_install() { echo "sandbox-container reapply=${TUIDEV_REAPPLY:-}" >> "$PACK_LOG"; print_todo "Start the container runtime: podman machine start"; }\n' > "$ur/scripts/install/packs/sandbox-container.sh"
printf 'tmux_install() { echo "tmux reapply=${TUIDEV_REAPPLY:-}" >> "$PACK_LOG"; print_todo "Install the tmux plugins: open tmux and press prefix + I"; }\n' > "$ur/scripts/install/packs/tmux.sh"
export PACK_LOG="$tmp/packs.log"
full_profile() {
    printf 'profile=full\ncore=true\nremote=false\nsandbox=false\nui=false\nextras=true\nextra_packs=ai-clis orchestration monitoring cooling herdr tmux release-age ci fnm secret\n%brepo=%s\n' "${1:-}" "$ur" > "$TUIDEV_STATE_DIR/profile"
}
self() { : > "$PACK_LOG"; env -u TUIDEV_REPO -u TUIDEV_HOME PATH="$tmp/stubs:/usr/bin:/bin" GIT_CONFIG_NOSYSTEM=1 bash "$ur/scripts/update.sh" --self --no-check "$@" < /dev/null 2>&1; }
ran_new() { grep -v 'reapply=1$' "$PACK_LOG" | tr '\n' '|'; }

full_profile 'excluded_packs=nvim\n'
upd_out="$(self --dry-run)" || fail "update --self --dry-run: $upd_out"
[[ "$upd_out" == *"Installing them now"* && "$upd_out" == *"[DRY RUN] herdr_core_install (pack=herdr-core)"* && -z "$(ran_new)" ]] || fail "--dry-run ran or did not say: $(ran_new) $upd_out"
grep -q '^extra_packs=ai-clis orchestration monitoring cooling herdr tmux release-age ci fnm secret$' "$TUIDEV_STATE_DIR/profile" || fail "--dry-run changed the profile"
upd_out="$(self)" || fail "update --self (full): $(tail -20 <<< "$upd_out")"
[[ "$upd_out" == *"Added to 'full' since your install: remote herdr-core vim hunk sandbox-container. Installing them now"* ]] || fail "update --self did not say what it adds: $upd_out"
# They run after the profile'"'"'s own packs, each with TUIDEV_REAPPLY=1 (installed, but no container runtime started).
[[ "$(tail -n 5 "$PACK_LOG" | tr '\n' '|')" == "remote reapply=1|herdr-core reapply=1|vim reapply=1|hunk reapply=1|sandbox-container reapply=1|" && "$upd_out" == *"installing the new pack: remote"* ]] || fail "the new packs, installed in order with TUIDEV_REAPPLY=1: $(tail -n 5 "$PACK_LOG" | tr '\n' '|')"
grep -q '^extra_packs=ai-clis orchestration monitoring cooling herdr tmux release-age ci fnm secret herdr-core vim hunk sandbox-container$' "$TUIDEV_STATE_DIR/profile" \
    && grep -q '^remote=true$' "$TUIDEV_STATE_DIR/profile" && grep -q '^excluded_packs=nvim$' "$TUIDEV_STATE_DIR/profile" \
    || fail "the profile does not record them (or lost the exclusion): $(cat "$TUIDEV_STATE_DIR/profile")"
grep -qx 'pack herdr-core' "$TUIDEV_STATE_DIR/manifest" || fail "the manifest does not record the new pack"
# Their steps for the human, listed after the run as an install lists them.
[[ "${upd_out##*Update Complete}" == *"To do by hand:"*"1. Install the tmux plugins: open tmux and press prefix + I"*"2. Start the container runtime: podman machine start"* ]] \
    || fail "the packs' to-dos are not listed at the end: $upd_out"
upd_out="$(self)" || fail "update --self again: $(tail -20 <<< "$upd_out")"
[[ "$upd_out" != *"New packs in profile"* && "$upd_out" != *"installing the new pack"* && -z "$(ran_new)" ]] || fail "the next update installed again: $(ran_new)"
# Another profile: the hint, nothing installed.
printf 'profile=remote\ncore=true\nremote=false\nsandbox=false\nui=false\nextras=false\nextra_packs=\nrepo=%s\n' "$ur" > "$TUIDEV_STATE_DIR/profile"
upd_out="$(self)" || fail "update --self (remote): $(tail -20 <<< "$upd_out")"
[[ "$upd_out" == *"Add them anytime: tuidev install --remote"* && -z "$(ran_new)" ]] || fail "a remote profile: $(ran_new) $upd_out"
pass "update --self: full installs the packs it gained (in order, recorded in the profile and manifest, --without kept out; --dry-run only says; their to-dos listed at the end); other profiles get the command"

echo ""
echo "All bootstrap tests passed."
