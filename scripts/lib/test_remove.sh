#!/bin/bash
# Unit tests for scripts/remove.sh: selective bundle/pack removal, shared-pack
# protection, --force, --dry-run, non-interactive confirmation guard, managed
# block removal, gitconfig unset, LaunchAgent/systemd cleanup, secret/tuidev-sh
# guards, profile/manifest updates, and Homebrew uninstall hints.
# Run: bash scripts/lib/test_remove.sh  -> exit 0 on pass (also under /bin/bash).
# shellcheck disable=SC2015,SC2016
set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$LIB_DIR/../.." && pwd)"
SH="$BASH"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test-remove.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

# Use the real scripts/remove.sh directly when profile.sh has bundle helpers.
# Before bundle-core merges, run scripts/remove.sh against a temp copy of
# scripts/ whose lib/profile.sh includes the exact shared-contract helpers so
# remove.sh itself carries zero duplicated bundle maps.
REMOVE="$REPO_DIR/scripts/remove.sh"
if ! grep -q '^tuidev_is_valid_bundle()' "$REPO_DIR/scripts/lib/profile.sh"; then
    stage="$tmp/repo"
    mkdir -p "$stage/scripts"
    cp "$REPO_DIR/scripts/remove.sh" "$stage/scripts/remove.sh"
    chmod +x "$stage/scripts/remove.sh"
    cp -R "$REPO_DIR/scripts/lib" "$stage/scripts/lib"
    cp -R "$REPO_DIR/scripts/install" "$stage/scripts/install"
    cat >> "$stage/scripts/lib/profile.sh" <<'EOF'
# Temporary pre-merge test shim matching bundle-core shared API contract.
TUIDEV_VALID_PACKS+=(secret)
TUIDEV_VALID_BUNDLES=(care guard server shell fleet)
TUIDEV_PRIMARY_BUNDLES=(care guard server shell)
TUIDEV_BUNDLES=""
TUIDEV_BUNDLES_ARR=()
tuidev_is_valid_bundle() {
    local b
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do [[ "$1" == "$b" ]] && return 0; done
    return 1
}
tuidev_bundle_packs() {
    case "$1" in
        care)   printf '%s\n' monitoring cooling ;;
        guard)  printf '%s\n' sandbox secret ai-clis release-age ci ;;
        server) printf '%s\n' remote sandbox tmux monitoring ;;
        shell)  printf '%s\n' core ui ;;
        fleet)  printf '%s\n' monitoring herdr herdr-core orchestration ;;
        *) return 1 ;;
    esac
}
_tuidev_load_bundles_shim() {
    local file="${1:-$TUIDEV_PROFILE_FILE_DEFAULT}" line val
    TUIDEV_BUNDLES=""
    TUIDEV_BUNDLES_ARR=()
    [[ -f "$file" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            bundles=*)
                val="${line#bundles=}"
                TUIDEV_BUNDLES="${val//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_BUNDLES_ARR=($TUIDEV_BUNDLES)
                ;;
        esac
    done < "$file"
}
_orig_load_tuidev_profile="$(declare -f load_tuidev_profile)"
eval "${_orig_load_tuidev_profile/load_tuidev_profile/load_tuidev_profile_base}"
load_tuidev_profile() {
    local rc=0
    load_tuidev_profile_base "$@" || rc=$?
    _tuidev_load_bundles_shim "${1:-$TUIDEV_PROFILE_FILE_DEFAULT}" || true
    return "$rc"
}
tuidev_profile_remove_bundle() {
    local b="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}" item kept="" found=false tmpf
    [[ -f "$file" ]] || return 2
    _tuidev_load_bundles_shim "$file" || return 2
    for item in ${TUIDEV_BUNDLES_ARR[@]+"${TUIDEV_BUNDLES_ARR[@]}"}; do
        if [[ "$item" == "$b" ]]; then found=true; else kept="${kept:+$kept }$item"; fi
    done
    $found || return 1
    tmpf="$(mktemp "${TMPDIR:-/tmp}/tuidev-prof.XXXXXX")" || return 2
    awk -v v="$kept" '
        /^bundles=/ && !done { if (v != "") print "bundles=" v; done=1; next }
        { print }
    ' "$file" > "$tmpf" && mv "$tmpf" "$file"
}
EOF
    REMOVE="$stage/scripts/remove.sh"
fi

STUBS="$tmp/stubs"
mkdir -p "$STUBS"
CALLS="$tmp/calls"
cat > "$STUBS/launchctl" <<'EOF'
#!/bin/bash
echo "launchctl $*" >> "$CALLS"
exit 0
EOF
cat > "$STUBS/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$CALLS"
exit 0
EOF
cat > "$STUBS/brew" <<'EOF'
#!/bin/bash
echo "brew $*" >> "$CALLS"
exit 0
EOF
cat > "$STUBS/herdr" <<'EOF'
#!/bin/bash
echo "herdr $*" >> "$CALLS"
exit 0
EOF
chmod +x "$STUBS/launchctl" "$STUBS/systemctl" "$STUBS/brew" "$STUBS/herdr"

fresh() {
    rm -rf "${tmp:?}/home"
    export HOME="$tmp/home"
    export TUIDEV_STATE_DIR="$HOME/.config/tuidev"
    export TUIDEV_LIB_DIR="$HOME/.local/lib/tuidev"
    export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
    export TUIDEV_BACKUP_DIR="$TUIDEV_STATE_DIR/backups"
    export XDG_CONFIG_HOME="$HOME/.config"
    export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
    export GIT_CONFIG_NOSYSTEM=1
    export TUIDEV_NO_COLOR=1 NO_COLOR=1
    export CALLS
    : > "$CALLS"
    mkdir -p "$HOME/.local/bin" "$TUIDEV_STATE_DIR" "$HOME/.config"
}

run_rm() { PATH="$STUBS:/usr/bin:/bin" "$SH" "$REMOVE" "$@" < /dev/null 2>&1; }

# 1. Help and argument validation
fresh
out="$(run_rm --help)"
[[ "$out" == *"Usage: tuidev remove"* && "$out" != *"./install.sh"* && "$out" != *"make "* ]] || fail "--help: $out"
rc=0; run_rm >/dev/null || rc=$?
[[ "$rc" == 2 ]] || fail "no args should exit 2, got $rc"
rc=0; out="$(run_rm nonexistent)" || rc=$?
[[ "$rc" == 2 && "$out" == *"Unknown bundle or pack"* ]] || fail "unknown target: rc=$rc $out"
rc=0; run_rm --bogus >/dev/null || rc=$?
[[ "$rc" == 2 ]] || fail "unknown option should exit 2, got $rc"
pass "help and argument validation"

# 2. Non-interactive without --yes fails safely; --dry-run changes nothing
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=custom
core=false
remote=false
sandbox=true
ui=false
extras=false
extra_packs=
bundles=guard
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
mkdir -p "$TUIDEV_STATE_DIR/sandbox"
: > "$HOME/.local/bin/sbx"
: > "$TUIDEV_STATE_DIR/sandbox/strict.sb"
: > "$HOME/.local/bin/secret"
cat > "$TUIDEV_MANIFEST_FILE" <<EOF
bundle guard
pack sandbox
file $HOME/.local/bin/sbx
file $TUIDEV_STATE_DIR/sandbox/strict.sb
file $HOME/.local/bin/secret
EOF
rc=0; out="$(run_rm guard)" || rc=$?
[[ "$rc" != 0 && "$out" == *"requires --yes"* && -f "$HOME/.local/bin/sbx" ]] || fail "non-tty guard: rc=$rc $out"
out="$(run_rm sandbox)"
[[ "$out" == *"Keeping shared pack: sandbox"* && -f "$HOME/.local/bin/sbx" ]] || fail "single pack in active bundle should be kept: $out"
out="$(run_rm sandbox --dry-run --force)"
[[ "$out" == *"[DRY RUN]"* && -f "$HOME/.local/bin/sbx" && -f "$TUIDEV_STATE_DIR/sandbox/strict.sb" ]] || fail "dry-run mutated files: $out"
grep -qx 'pack sandbox' "$TUIDEV_MANIFEST_FILE" || fail "dry-run mutated manifest"
pass "non-interactive guard and --dry-run"

# 3. Shared-pack protection between care and fleet; --force overrides
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=custom
core=false
remote=false
sandbox=false
ui=false
extras=false
extra_packs=monitoring cooling herdr herdr-core orchestration
bundles=care fleet
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
mkdir -p "$TUIDEV_LIB_DIR/agents/awk" "$TUIDEV_LIB_DIR/fan" "$HOME/Library/LaunchAgents"
: > "$HOME/.local/bin/agents"
: > "$TUIDEV_LIB_DIR/agents/awk/x.awk"
: > "$TUIDEV_LIB_DIR/fan/tuidev-fan"
printf 'agents\n' > "$HOME/Library/LaunchAgents/dev.tuidev.sample.plist"
cat > "$TUIDEV_MANIFEST_FILE" <<EOF
bundle care
bundle fleet
pack monitoring
pack cooling
formula bottom
formula terminal-notifier
formula unrelated-pkg
cask swiftbar
file $HOME/.local/bin/agents
file $TUIDEV_LIB_DIR/agents/awk/x.awk
file $TUIDEV_LIB_DIR/fan/tuidev-fan
file $HOME/Library/LaunchAgents/dev.tuidev.sample.plist
EOF

out="$(run_rm care --yes)"
[[ "$out" == *"Keeping shared pack: monitoring"* && "$out" == *"fleet"* ]] || fail "shared pack not kept: $out"
[[ -f "$HOME/.local/bin/agents" ]] || fail "shared monitoring binary was removed"
[[ ! -e "$TUIDEV_LIB_DIR/fan/tuidev-fan" ]] || fail "cooling file not removed"
! grep -qx 'bundle care' "$TUIDEV_MANIFEST_FILE" || fail "bundle care still in manifest"
grep -qx 'bundle fleet' "$TUIDEV_MANIFEST_FILE" || fail "bundle fleet dropped"
grep -qx 'pack monitoring' "$TUIDEV_MANIFEST_FILE" || fail "shared pack monitoring dropped"
! grep -qx 'pack cooling' "$TUIDEV_MANIFEST_FILE" || fail "pack cooling still in manifest"
grep -qx 'bundles=fleet' "$TUIDEV_STATE_DIR/profile" || fail "profile bundles= wrong: $(cat "$TUIDEV_STATE_DIR/profile")"
grep -qx 'extra_packs=monitoring herdr herdr-core orchestration' "$TUIDEV_STATE_DIR/profile" || fail "profile extra_packs wrong: $(cat "$TUIDEV_STATE_DIR/profile")"

# Now remove monitoring directly with --force (still referenced by fleet)
out="$(run_rm monitoring --yes --force)"
[[ ! -e "$HOME/.local/bin/agents" && ! -e "$TUIDEV_LIB_DIR/agents" ]] || fail "force did not remove monitoring files"
[[ ! -e "$HOME/Library/LaunchAgents/dev.tuidev.sample.plist" ]] || fail "LaunchAgent not removed"
[[ "$(cat "$CALLS")" == *"launchctl bootout"* ]] || fail "launchctl bootout not called: $(cat "$CALLS")"
[[ "$(cat "$CALLS")" != *"brew "* ]] || fail "remove.sh must never invoke brew: $(cat "$CALLS")"
[[ "$out" == *"brew uninstall bottom terminal-notifier"* && "$out" != *"unrelated-pkg"* ]] || fail "brew hint wrong: $out"
[[ "$out" != *"brew uninstall --cask swiftbar"* || "$(uname -s)" == Darwin ]] || fail "cask hint on non-macOS: $out"
pass "shared-pack protection, --force, LaunchAgent cleanup, and brew hints"

# 4. secret protection when core is active vs removed
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=custom
core=true
remote=false
sandbox=false
ui=false
extras=false
extra_packs=secret
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
: > "$HOME/.local/bin/secret"
printf 'pack core\npack secret\nfile %s\n' "$HOME/.local/bin/secret" > "$TUIDEV_MANIFEST_FILE"
out="$(run_rm secret --yes)"
[[ -f "$HOME/.local/bin/secret" && "$out" == *"core is still active"* ]] || fail "secret removed while core active: $out"
# Remove secret pack back to test removing core while secret is gone
run_rm core --yes >/dev/null
[[ ! -e "$HOME/.local/bin/secret" ]] || fail "secret not removed once core is also removed"
grep -qx 'core=false' "$TUIDEV_STATE_DIR/profile" || fail "core=false not set in profile"
pass "secret binary kept while core remains, removed when neither remains"

# 5. core removal: managed blocks, tuidev-sh link guard, gitconfig guard
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=custom
core=true
remote=false
sandbox=false
ui=false
extras=false
extra_packs=
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
cat > "$HOME/.zshrc" <<'EOF'
# user line before
# >>> tuidev managed (tuidev-zshrc) >>>
export TUIDEV_TEST=1
# <<< tuidev managed (tuidev-zshrc) <<<
# user line after
EOF
cat > "$HOME/.config/starship.toml" <<'EOF'
# >>> tuidev managed (tuidev-starship) >>>
format = "$all"
# <<< tuidev managed (tuidev-starship) <<<
EOF
ln -s /bin/sh "$HOME/.local/bin/tuidev-sh"
git config --file "$HOME/.gitconfig" core.pager delta
git config --file "$HOME/.gitconfig" push.autoSetupRemote false
cat > "$TUIDEV_MANIFEST_FILE" <<EOF
pack core
block tuidev-zshrc $HOME/.zshrc
block tuidev-starship $HOME/.config/starship.toml
file $HOME/.local/bin/tuidev-sh
gitconfig core.pager delta
gitconfig push.autoSetupRemote true
EOF
run_rm core --yes >/dev/null
grep -q 'user line before' "$HOME/.zshrc" && grep -q 'user line after' "$HOME/.zshrc" || fail "zshrc user lines lost"
! grep -q 'tuidev managed' "$HOME/.zshrc" || fail "tuidev-zshrc block still present"
[[ ! -e "$HOME/.config/starship.toml" ]] || fail "empty starship.toml not removed"
[[ ! -L "$HOME/.local/bin/tuidev-sh" ]] || fail "tuidev-sh link not removed"
! git config --file "$HOME/.gitconfig" --get core.pager >/dev/null 2>&1 || fail "unchanged git key not unset"
[[ "$(git config --file "$HOME/.gitconfig" --get push.autoSetupRemote)" == "false" ]] || fail "user-modified git key was unset"
pass "core removal preserves user lines, removes tuidev-sh link, unsets only unchanged git keys"

# 6. Pack-owned managed blocks (ui, remote, tmux, herdr, orchestration, release-age) + systemd units
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
profile=custom
core=false
remote=true
sandbox=false
ui=true
extras=false
extra_packs=tmux herdr herdr-core orchestration release-age
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
mkdir -p "$HOME/.config/ghostty" "$HOME/.ssh" "$HOME/.config/tmux" "$HOME/.config/herdr" "$HOME/.codex" \
         "$HOME/.config/systemd/user" "$TUIDEV_STATE_DIR/shell.d" "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link"
printf 'keep\n# >>> tuidev managed (tuidev-ghostty) >>>\na=1\n# <<< tuidev managed (tuidev-ghostty) <<<\n# >>> tuidev managed (tuidev-ghostty-herdr) >>>\nb=2\n# <<< tuidev managed (tuidev-ghostty-herdr) <<<\n' > "$HOME/.config/ghostty/config"
printf 'Host keep\n# >>> tuidev managed (tuidev-remote) >>>\nHost x\n# <<< tuidev managed (tuidev-remote) <<<\n' > "$HOME/.ssh/config"
printf 'set -g base-index 1\n# >>> tuidev managed (tuidev-tmux) >>>\nset -g mouse on\n# <<< tuidev managed (tuidev-tmux) <<<\n' > "$HOME/.config/tmux/tmux.conf"
printf 'keep=true\n# >>> tuidev managed (tuidev-keys) >>>\nk=1\n# <<< tuidev managed (tuidev-keys) <<<\n# >>> tuidev managed (tuidev-sidebar) >>>\ns=1\n# <<< tuidev managed (tuidev-sidebar) <<<\n' > "$HOME/.config/herdr/config.toml"
printf 'my notes\n<!-- >>> tuidev managed (tuidev-orchestration) >>> -->\npolicy\n<!-- <<< tuidev managed (tuidev-orchestration) <<< -->\n' > "$HOME/.codex/AGENTS.md"
printf 'registry=https://example.invalid\n# >>> tuidev managed (tuidev-release-age) >>>\nmin-release-age=3\n# <<< tuidev managed (tuidev-release-age) <<<\n' > "$HOME/.npmrc"
printf 'tuidev\n' > "$HOME/.config/systemd/user/tuidev-hc.timer"
printf 'tuidev\n' > "$HOME/.config/systemd/user/tuidev-hc.service"
: > "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh"
: > "$TUIDEV_STATE_DIR/shell.d/release-age.zsh"
: > "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link/plugin.toml"
cat > "$TUIDEV_MANIFEST_FILE" <<EOF
pack ui
pack remote
pack tmux
pack herdr
pack herdr-core
pack orchestration
pack release-age
block tuidev-release-age $HOME/.npmrc
file $HOME/.config/systemd/user/tuidev-hc.timer
file $TUIDEV_STATE_DIR/shell.d/hc-auto.zsh
file $TUIDEV_STATE_DIR/shell.d/release-age.zsh
file $TUIDEV_LIB_DIR/herdr-plugins/tuidev-link/plugin.toml
EOF

run_rm ui remote tmux herdr herdr-core orchestration release-age --yes >/dev/null
! grep -q 'tuidev managed' "$HOME/.config/ghostty/config" && grep -qx 'keep' "$HOME/.config/ghostty/config" || fail "ghostty blocks"
! grep -q 'tuidev managed' "$HOME/.ssh/config" && grep -qx 'Host keep' "$HOME/.ssh/config" || fail "remote block"
! grep -q 'tuidev managed' "$HOME/.config/tmux/tmux.conf" && grep -qx 'set -g base-index 1' "$HOME/.config/tmux/tmux.conf" || fail "tmux block"
! grep -q 'tuidev managed' "$HOME/.config/herdr/config.toml" && grep -qx 'keep=true' "$HOME/.config/herdr/config.toml" || fail "herdr blocks"
! grep -q 'tuidev managed' "$HOME/.codex/AGENTS.md" && grep -qx 'my notes' "$HOME/.codex/AGENTS.md" || fail "orchestration block"
! grep -q 'tuidev managed' "$HOME/.npmrc" && grep -qx 'registry=https://example.invalid' "$HOME/.npmrc" || fail "release-age block"
[[ ! -e "$HOME/.config/systemd/user/tuidev-hc.timer" && ! -e "$HOME/.config/systemd/user/tuidev-hc.service" ]] || fail "herdr-core systemd units"
[[ ! -e "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh" && ! -e "$TUIDEV_STATE_DIR/shell.d/release-age.zsh" ]] || fail "shell.d fragments"
[[ ! -e "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" ]] || fail "herdr plugin dir"
[[ "$(cat "$CALLS")" == *"herdr plugin unlink tuidev.link"* && "$(cat "$CALLS")" == *"systemctl --user disable --now tuidev-hc.timer"* ]] || fail "expected plugin/systemctl calls: $(cat "$CALLS")"
pass "pack-owned managed blocks, herdr plugin unlink, systemd unit removal, and shell.d cleanup"

echo ""
echo "All remove tests passed."
