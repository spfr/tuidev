#!/bin/bash
# The login shell change is recorded and can be undone: install.sh records the
# shell from before its chsh (once), and uninstall.sh prints the chsh that puts
# it back, without running it.
# Run: bash scripts/lib/test_login_shell.sh  -> exit 0 on pass (also /bin/bash).
#
# A throwaway HOME; chsh, dscl and getent are stubs, so no login shell is
# read or changed on this machine.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

for v in XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME TUIDEV_REPO TUIDEV_HOME DRY_RUN STUB_LOGIN_SHELL STUB_CHSH_RC; do unset "$v"; done
export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1 NO_COLOR=1
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME" "$tmp/stub"
REAL_PATH="$PATH"
CHSH_LOG="$tmp/chsh.log"

# The account database: STUB_LOGIN_SHELL is the login shell; unset, the
# lookup fails. chsh logs its arguments and exits STUB_CHSH_RC.
cat > "$tmp/stub/dscl" <<'EOF'
#!/bin/sh
[ -n "${STUB_LOGIN_SHELL:-}" ] || exit 1
echo "UserShell: $STUB_LOGIN_SHELL"
EOF
cat > "$tmp/stub/getent" <<'EOF'
#!/bin/sh
[ -n "${STUB_LOGIN_SHELL:-}" ] || exit 2
echo "$2:x:1000:1000:Some Name:/home/NAME:$STUB_LOGIN_SHELL"
EOF
# shellcheck disable=SC2016  # stub bodies expand in the stub, not here
printf '#!/bin/sh\necho "chsh $*" >> "%s"\nexit "${STUB_CHSH_RC:-0}"\n' "$CHSH_LOG" > "$tmp/stub/chsh"
printf '#!/bin/sh\nexit 1\n' > "$tmp/stub/brew"   # uninstall.sh: no Homebrew to ask
chmod +x "$tmp/stub"/*
export PATH="$tmp/stub:$PATH"

# shellcheck source=./ui.sh disable=SC1091
. "$SCRIPT_DIR/ui.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$SCRIPT_DIR/manifest.sh"

records() { tuidev_manifest_values shell | tr '\n' ' '; }
reset() { rm -rf "$HOME"; mkdir -p "$HOME"; : > "$CHSH_LOG"; }

# 1. The probe reads the account database, not $SHELL; $SHELL only when the
#    database does not answer (and a failed lookup never ends a `set -e` run).
# as_macos / as_linux CMD... — CMD with the platform probe answering that.
# shellcheck disable=SC2329,SC2317  # is_macos is invoked by the lib
as_macos() { is_macos() { return 0; }; "$@"; }
# shellcheck disable=SC2329,SC2317
as_linux() { is_macos() { return 1; }; "$@"; }
[[ "$(STUB_LOGIN_SHELL=/bin/bash SHELL=/bin/zsh as_macos tuidev_login_shell)" == /bin/bash ]] \
    || fail "macOS: the login shell is not Directory Services' UserShell"
[[ "$(STUB_LOGIN_SHELL=/usr/bin/fish SHELL=/bin/zsh as_linux tuidev_login_shell)" == /usr/bin/fish ]] \
    || fail "Linux: the login shell is not getent's seventh field"
for as in as_macos as_linux; do
    out="$(SHELL=/bin/dash "$as" tuidev_login_shell)" || fail "a failed lookup ended the run"
    [[ "$out" == /bin/dash ]] || fail "no answer from the account database: \$SHELL was not the fallback ($out)"
done
[[ "$(unset SHELL; tuidev_login_shell)" == "" ]] || fail "nothing known should print an empty line"
pass "tuidev_login_shell: the account database's shell, \$SHELL only as the fallback"

# 2. The record: off until enabled, never in a dry run, never for an unknown
#    shell or one that is already the new one.
reset
tuidev_manifest_record_login_shell /bin/bash /bin/zsh
[[ ! -e "$TUIDEV_MANIFEST_FILE" ]] || fail "recorded while recording is off"
tuidev_manifest_enable
DRY_RUN=true tuidev_manifest_record_login_shell /bin/bash /bin/zsh
[[ ! -e "$TUIDEV_MANIFEST_FILE" ]] || fail "a dry run recorded the login shell"
tuidev_manifest_record_login_shell "" /bin/zsh
tuidev_manifest_record_login_shell bash /bin/zsh
tuidev_manifest_record_login_shell /bin/zsh /bin/zsh
[[ -z "$(records)" ]] || fail "recorded an unknown shell, a relative one or the new one itself: $(records)"
# Kept once: the shell from before tuidev, whatever a later run finds.
tuidev_manifest_record_login_shell /bin/bash /bin/zsh
[[ "$(records)" == "/bin/bash " ]] || fail "the previous login shell was not recorded: $(records)"
tuidev_manifest_record_login_shell /usr/bin/fish /bin/zsh
tuidev_manifest_record_login_shell /bin/bash /bin/zsh
[[ "$(records)" == "/bin/bash " ]] || fail "a later run replaced or added to the record: $(records)"
pass "the shell record: opt-in, never in a dry run, only a known other shell, kept once"

# 3. install.sh's own chsh step, run as it stands in the file: the record is
#    written only when chsh succeeded, with the shell from before it.
step="$tmp/chsh-step.sh"
awk '/^    if \[\[ "\$SHELL" != \*zsh \]\] && command_exists zsh; then$/ { on = 1 }
     on { sub(/^    /, ""); print }
     on && /^fi$/ { exit }' "$REPO_DIR/install.sh" > "$step"
# shellcheck disable=SC2016  # install.sh's own text
grep -qF 'chsh -s "$zsh_path"' "$step" || fail "install.sh's chsh step not found (did its first line change?)"
[[ "$(grep -c 'tuidev_manifest_record_login_shell' "$REPO_DIR/install.sh")" == 1 ]] || fail "install.sh should record the login shell in one place"
# root is not asked for a password: `id -u` 0 takes the branch that runs chsh.
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$1" in -u) echo 0 ;; *) echo tester ;; esac\n' > "$tmp/stub/id"; chmod +x "$tmp/stub/id"
zsh_real="$(PATH="$REAL_PATH" command -v zsh 2>/dev/null || true)"
if [[ -n "$zsh_real" && -f /etc/shells ]] && grep -qxF "$zsh_real" /etc/shells; then
    # run_step — the step in a shell of its own, as install.sh has it: set -e,
    # recording on, $SHELL not zsh. The database says STUB_LOGIN_SHELL.
    run_step() {
        ( set -eo pipefail; SHELL=/bin/bash; tuidev_manifest_enable
          # shellcheck disable=SC1090  # the lines cut out of install.sh above
          . "$step" ) 2>&1
    }
    reset
    out="$(STUB_LOGIN_SHELL=/bin/bash DRY_RUN=true run_step)" || fail "chsh step failed (dry run): $out"
    [[ ! -s "$CHSH_LOG" && ! -e "$TUIDEV_MANIFEST_FILE" && "$out" == *"DRY RUN"* ]] || fail "a dry run ran chsh or recorded: $out"
    out="$(STUB_LOGIN_SHELL=/bin/bash STUB_CHSH_RC=1 run_step)" || fail "chsh step failed (chsh refused): $out"
    [[ "$(cat "$CHSH_LOG")" == "chsh -s $zsh_real" ]] || fail "chsh was not run once: $(cat "$CHSH_LOG")"
    [[ -z "$(records)" && "$out" == *"could not change default shell"* ]] || fail "a failed chsh was recorded: $(records) $out"
    out="$(STUB_LOGIN_SHELL=/bin/bash run_step)" || fail "chsh step failed: $out"
    [[ "$(records)" == "/bin/bash " ]] || fail "install did not record the login shell it replaced: '$(records)' $out"
    # Again, after a chsh by hand to another shell: the first record stays.
    out="$(STUB_LOGIN_SHELL=/usr/bin/fish run_step)" || fail "chsh step failed (second run): $out"
    [[ "$(records)" == "/bin/bash " ]] || fail "a re-install overwrote the recorded login shell: $(records)"
    # The database already says zsh ($SHELL was stale): nothing to put back.
    reset
    out="$(STUB_LOGIN_SHELL="$zsh_real" run_step)" || fail "chsh step failed (already zsh): $out"
    [[ -z "$(records)" ]] || fail "recorded zsh as the shell to go back to: $(records)"
    pass "install.sh records the login shell it replaced: after a chsh that worked, once, never in a dry run"
else
    echo "SKIP: install.sh's chsh step (no zsh listed in /etc/shells here)"
fi
rm -f "$tmp/stub/id"

# 4. uninstall.sh prints the exact command and never runs chsh.
# un [ARGS] — uninstall.sh --all against a manifest that records /bin/bash
# (or none: UN_RECORD=""), with the database saying STUB_LOGIN_SHELL.
un() {
    reset
    mkdir -p "$TUIDEV_STATE_DIR"
    printf '# manifest\nprofile minimal\n' > "$TUIDEV_MANIFEST_FILE"
    [[ -z "${UN_RECORD-/bin/bash}" ]] || printf 'shell %s\n' "${UN_RECORD-/bin/bash}" >> "$TUIDEV_MANIFEST_FILE"
    PATH="$tmp/stub:/usr/bin:/bin" bash "$REPO_DIR/uninstall.sh" --all "$@" </dev/null 2>&1
}
out="$(STUB_LOGIN_SHELL=/bin/zsh un)" || fail "uninstall.sh: $(printf '%s\n' "$out" | tail -8)"
[[ "$out" == *"Your login shell is still zsh (/bin/zsh)"*"changed it from /bin/bash"* ]] || fail "uninstall says nothing about the login shell: $(printf '%s\n' "$out" | tail -6)"
[[ "$(printf '%s\n' "$out" | tail -n 1)" == *"    chsh -s /bin/bash" ]] || fail "the last line is not the exact command: $(printf '%s\n' "$out" | tail -n 2)"
[[ ! -s "$CHSH_LOG" ]] || fail "uninstall ran chsh: $(cat "$CHSH_LOG")"
[[ ! -e "$TUIDEV_MANIFEST_FILE" ]] || fail "uninstall kept the manifest"
out="$(STUB_LOGIN_SHELL=/opt/homebrew/bin/zsh un --dry-run)" || fail "uninstall.sh --dry-run: $(printf '%s\n' "$out" | tail -8)"
[[ "$out" == *"    chsh -s /bin/bash" && ! -s "$CHSH_LOG" ]] || fail "a dry run does not print the command, or ran chsh"
grep -qx 'shell /bin/bash' "$TUIDEV_MANIFEST_FILE" || fail "a dry run removed the record"
pass "uninstall.sh prints 'chsh -s PREVIOUS' last, in a dry run too, and never runs chsh"

# 5. Nothing to say: the shell is the recorded one again, or one chosen
#    since, or nothing was recorded. A recorded shell that is gone gets no
#    command naming it.
out="$(STUB_LOGIN_SHELL=/bin/bash un)" || fail "uninstall.sh (restored): $out"
[[ "$out" != *"chsh -s"* ]] || fail "a hint although the login shell is the recorded one again"
out="$(STUB_LOGIN_SHELL=/usr/bin/fish un)" || fail "uninstall.sh (another shell): $out"
[[ "$out" != *"chsh -s"* ]] || fail "a hint although the login shell is no longer zsh"
out="$(UN_RECORD="" STUB_LOGIN_SHELL=/bin/zsh un)" || fail "uninstall.sh (no record): $out"
[[ "$out" != *"chsh -s"* ]] || fail "a hint without a record: tuidev did not change this login shell"
out="$(UN_RECORD="$tmp/gone/ksh" STUB_LOGIN_SHELL=/bin/zsh un)" || fail "uninstall.sh (shell gone): $out"
[[ "$out" == *"no longer on this machine"* && "$out" != *"chsh -s $tmp/gone/ksh"* ]] || fail "a command naming a shell that is gone: $(printf '%s\n' "$out" | tail -3)"
out="$(UN_RECORD="bash; rm -rf x" STUB_LOGIN_SHELL=/bin/zsh un)" || fail "uninstall.sh (odd record): $out"
[[ "$out" != *"chsh -s"* ]] || fail "a record that is not a path was printed as a command"
pass "uninstall.sh says nothing when the shell is back, yours, or was never recorded"

echo ""
echo "All login shell tests passed."
