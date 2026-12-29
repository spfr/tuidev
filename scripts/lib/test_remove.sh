#!/bin/bash
# Unit tests for scripts/remove.sh: selective bundle/pack removal, shared-pack
# protection, --force, --dry-run, non-interactive confirmation guard, managed
# block removal, gitconfig unset, LaunchAgent/systemd cleanup, secret/tuidev-sh
# guards, v4 profile/manifest updates, and Homebrew uninstall hints.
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

# Use the real scripts/remove.sh directly when profile.sh is v4.
# Before v4-packs-installer merges, stage scripts/ with a v4 profile.sh shim
# matching the exact shared v4.0 API contract.
REMOVE="$REPO_DIR/scripts/remove.sh"
if ! grep -q 'TUIDEV_PROFILE_VERSION' "$REPO_DIR/scripts/lib/profile.sh"; then
    stage="$tmp/repo"
    mkdir -p "$stage/scripts/install/packs"
    cp "$REPO_DIR/scripts/remove.sh" "$stage/scripts/remove.sh"
    chmod +x "$stage/scripts/remove.sh"
    cp -R "$REPO_DIR/scripts/lib" "$stage/scripts/lib"
    for p in "$REPO_DIR"/scripts/install/*.sh "$REPO_DIR"/scripts/install/packs/*.sh; do
        [[ -f "$p" ]] || continue
        cp "$p" "$stage/scripts/install/packs/$(basename "$p")"
    done
    cat > "$stage/scripts/lib/profile.sh" <<'EOF'
# Temporary pre-merge v4.0 profile.sh shim matching shared API contract.
if [[ -n "${_TUIDEV_PROFILE_LOADED:-}" ]]; then return 0; fi
_TUIDEV_PROFILE_LOADED=1
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
: "${TUIDEV_PROFILE_FILE_DEFAULT:=$TUIDEV_STATE_DIR/profile}"
TUIDEV_VALID_PACKS=(monitoring cooling sandbox secret ai-clis release-age ci sandbox-container remote tmux core ui fnm)
TUIDEV_VALID_BUNDLES=(care guard server shell)
TUIDEV_PRIMARY_BUNDLES=(care guard server shell)
TUIDEV_PROFILE_VERSION=""
TUIDEV_BUNDLES=""
TUIDEV_BUNDLES_ARR=()
TUIDEV_PACKS=""
TUIDEV_PACKS_ARR=()
TUIDEV_EXCLUDED_PACKS=""
TUIDEV_EXCLUDED_PACKS_ARR=()
TUIDEV_PROFILE_SUGGEST_KEY=""
TUIDEV_PROFILE_INSTALLED_AT=""
TUIDEV_PROFILE_REPO=""
TUIDEV_PROFILE_FOUND=false

tuidev_is_valid_bundle() {
    local b
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do [[ "$1" == "$b" ]] && return 0; done
    return 1
}
tuidev_is_valid_pack() {
    local p
    for p in "${TUIDEV_VALID_PACKS[@]}"; do [[ "$1" == "$p" ]] && return 0; done
    return 1
}
tuidev_bundle_packs() {
    case "$1" in
        care)   printf '%s\n' monitoring cooling ;;
        guard)  printf '%s\n' sandbox secret ai-clis release-age ci ;;
        server) printf '%s\n' remote sandbox tmux monitoring ;;
        shell)  printf '%s\n' core ui fnm ;;
        *) return 1 ;;
    esac
}
load_tuidev_profile() {
    local file="${1:-$TUIDEV_PROFILE_FILE_DEFAULT}" line k v
    TUIDEV_PROFILE_VERSION="" TUIDEV_BUNDLES="" TUIDEV_PACKS="" TUIDEV_EXCLUDED_PACKS=""
    TUIDEV_BUNDLES_ARR=() TUIDEV_PACKS_ARR=() TUIDEV_EXCLUDED_PACKS_ARR=()
    TUIDEV_PROFILE_SUGGEST_KEY="" TUIDEV_PROFILE_INSTALLED_AT="" TUIDEV_PROFILE_REPO=""
    TUIDEV_PROFILE_FOUND=false
    [[ -f "$file" ]] || return 1
    TUIDEV_PROFILE_FOUND=true
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        [[ "$line" == *=* ]] || continue
        k="${line%%=*}"; v="${line#*=}"
        case "$k" in
            version)        TUIDEV_PROFILE_VERSION="$v" ;;
            bundles)        TUIDEV_BUNDLES="${v//,/ }"; read -r -a TUIDEV_BUNDLES_ARR <<< "$TUIDEV_BUNDLES" || true ;;
            packs)          TUIDEV_PACKS="${v//,/ }"; read -r -a TUIDEV_PACKS_ARR <<< "$TUIDEV_PACKS" || true ;;
            excluded_packs) TUIDEV_EXCLUDED_PACKS="${v//,/ }"; read -r -a TUIDEV_EXCLUDED_PACKS_ARR <<< "$TUIDEV_EXCLUDED_PACKS" || true ;;
            suggest_key)    TUIDEV_PROFILE_SUGGEST_KEY="$v" ;;
            installed_at)   TUIDEV_PROFILE_INSTALLED_AT="$v" ;;
            repo)           TUIDEV_PROFILE_REPO="$v" ;;
        esac
    done < "$file"
}
tuidev_active_packs() {
    local p ex
    for p in ${TUIDEV_PACKS_ARR[@]+"${TUIDEV_PACKS_ARR[@]}"}; do
        ex=false
        for e in ${TUIDEV_EXCLUDED_PACKS_ARR[@]+"${TUIDEV_EXCLUDED_PACKS_ARR[@]}"}; do
            [[ "$e" == "$p" ]] && ex=true
        done
        $ex || printf '%s\n' "$p"
    done
}
tuidev_has_pack() {
    local p
    while IFS= read -r p; do [[ "$p" == "$1" ]] && return 0; done < <(tuidev_active_packs)
    return 1
}
tuidev_profile_remove_pack() {
    local p="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}" item kept="" found=false tmpf
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    for item in ${TUIDEV_PACKS_ARR[@]+"${TUIDEV_PACKS_ARR[@]}"}; do
        if [[ "$item" == "$p" ]]; then found=true; else kept="${kept:+$kept }$item"; fi
    done
    $found || return 1
    tmpf="$(mktemp "${TMPDIR:-/tmp}/tuidev-prof.XXXXXX")" || return 2
    awk -v v="$kept" '
        /^packs=/ && !done { print "packs=" v; done=1; next }
        { print }
    ' "$file" > "$tmpf" && mv "$tmpf" "$file"
}
tuidev_profile_remove_bundle() {
    local b="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}" item kept="" found=false tmpf
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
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
    cat > "$stage/scripts/lib/packs.sh" <<'EOF'
# Temporary pre-merge v4.0 packs.sh shim.
if [[ -n "${_TUIDEV_PACKS_LOADED:-}" ]]; then return 0; fi
_TUIDEV_PACKS_LOADED=1
. "$(dirname "${BASH_SOURCE[0]}")/profile.sh"
_TUIDEV_INSTALL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../install" && pwd)"
pack_script() { local f="$_TUIDEV_INSTALL_DIR/packs/$1.sh"; [[ -f "$f" ]] && printf '%s\n' "$f"; }
pack_array() {
    local p="$1" kind="$2" var f
    f="$(pack_script "$p")" || return 0
    var="$(printf '%s_%s' "$p" "$kind" | tr 'a-z-' 'A-Z_')"
    ( . "$f" >/dev/null 2>&1; eval "for _x in \"\${${var}[@]+\"\${${var}[@]}\"}\"; do printf '%s\n' \"\$_x\"; done" )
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
chmod +x "$STUBS/launchctl" "$STUBS/systemctl" "$STUBS/brew"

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
version=4
bundles=guard
packs=sandbox secret ai-clis release-age ci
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

# 3. Shared-pack protection between care and server; --force overrides
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
version=4
bundles=care server
packs=monitoring cooling remote sandbox tmux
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
bundle server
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
[[ "$out" == *"Keeping shared pack: monitoring"* && "$out" == *"server"* ]] || fail "shared pack not kept: $out"
[[ -f "$HOME/.local/bin/agents" ]] || fail "shared monitoring binary was removed"
[[ ! -e "$TUIDEV_LIB_DIR/fan/tuidev-fan" ]] || fail "cooling file not removed"
! grep -qx 'bundle care' "$TUIDEV_MANIFEST_FILE" || fail "bundle care still in manifest"
grep -qx 'bundle server' "$TUIDEV_MANIFEST_FILE" || fail "bundle server dropped"
grep -qx 'pack monitoring' "$TUIDEV_MANIFEST_FILE" || fail "shared pack monitoring dropped"
! grep -qx 'pack cooling' "$TUIDEV_MANIFEST_FILE" || fail "pack cooling still in manifest"
grep -qx 'bundles=server' "$TUIDEV_STATE_DIR/profile" || fail "profile bundles= wrong: $(cat "$TUIDEV_STATE_DIR/profile")"
grep -qx 'packs=monitoring remote sandbox tmux' "$TUIDEV_STATE_DIR/profile" || fail "profile packs= wrong: $(cat "$TUIDEV_STATE_DIR/profile")"

# Now remove monitoring directly with --force (still referenced by server)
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
version=4
bundles=
packs=core secret
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
: > "$HOME/.local/bin/secret"
printf 'pack core\npack secret\nfile %s\n' "$HOME/.local/bin/secret" > "$TUIDEV_MANIFEST_FILE"
out="$(run_rm secret --yes)"
[[ -f "$HOME/.local/bin/secret" && "$out" == *"core is still active"* ]] || fail "secret removed while core active: $out"
run_rm core --yes >/dev/null
[[ ! -e "$HOME/.local/bin/secret" ]] || fail "secret not removed once core is also removed"
grep -qx 'packs=' "$TUIDEV_STATE_DIR/profile" || fail "packs= not updated in profile: $(cat "$TUIDEV_STATE_DIR/profile")"
pass "secret binary kept while core remains, removed when neither remains"

# 5. core removal: managed blocks, tuidev-sh link guard, gitconfig guard
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
version=4
packs=core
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

# 6. Pack-owned managed blocks (ui, remote, tmux, release-age) + monitoring systemd units
fresh
cat > "$TUIDEV_STATE_DIR/profile" <<'EOF'
version=4
packs=ui remote tmux release-age monitoring
installed_at=2026-01-01T00:00:00Z
repo=/tmp/tuidev
EOF
mkdir -p "$HOME/.config/ghostty" "$HOME/.ssh" "$HOME/.config/tmux" \
         "$HOME/.config/systemd/user" "$TUIDEV_STATE_DIR/shell.d"
printf 'keep\n# >>> tuidev managed (tuidev-ghostty) >>>\na=1\n# <<< tuidev managed (tuidev-ghostty) <<<\n' > "$HOME/.config/ghostty/config"
printf 'Host keep\n# >>> tuidev managed (tuidev-remote) >>>\nHost x\n# <<< tuidev managed (tuidev-remote) <<<\n' > "$HOME/.ssh/config"
printf 'set -g base-index 1\n# >>> tuidev managed (tuidev-tmux) >>>\nset -g mouse on\n# <<< tuidev managed (tuidev-tmux) <<<\n' > "$HOME/.config/tmux/tmux.conf"
printf 'registry=https://example.invalid\n# >>> tuidev managed (tuidev-release-age) >>>\nmin-release-age=3\n# <<< tuidev managed (tuidev-release-age) <<<\n' > "$HOME/.npmrc"
printf 'tuidev\n' > "$HOME/.config/systemd/user/tuidev-sample.timer"
printf 'tuidev\n' > "$HOME/.config/systemd/user/tuidev-sample.service"
: > "$TUIDEV_STATE_DIR/shell.d/release-age.zsh"
cat > "$TUIDEV_MANIFEST_FILE" <<EOF
pack ui
pack remote
pack tmux
pack release-age
pack monitoring
block tuidev-release-age $HOME/.npmrc
file $HOME/.config/systemd/user/tuidev-sample.timer
file $TUIDEV_STATE_DIR/shell.d/release-age.zsh
EOF

run_rm ui remote tmux release-age monitoring --yes >/dev/null
! grep -q 'tuidev managed' "$HOME/.config/ghostty/config" && grep -qx 'keep' "$HOME/.config/ghostty/config" || fail "ghostty block"
! grep -q 'tuidev managed' "$HOME/.ssh/config" && grep -qx 'Host keep' "$HOME/.ssh/config" || fail "remote block"
! grep -q 'tuidev managed' "$HOME/.config/tmux/tmux.conf" && grep -qx 'set -g base-index 1' "$HOME/.config/tmux/tmux.conf" || fail "tmux block"
! grep -q 'tuidev managed' "$HOME/.npmrc" && grep -qx 'registry=https://example.invalid' "$HOME/.npmrc" || fail "release-age block"
[[ ! -e "$HOME/.config/systemd/user/tuidev-sample.timer" && ! -e "$HOME/.config/systemd/user/tuidev-sample.service" ]] || fail "monitoring systemd units"
[[ ! -e "$TUIDEV_STATE_DIR/shell.d/release-age.zsh" ]] || fail "release-age shell.d fragment"
[[ "$(cat "$CALLS")" == *"systemctl --user disable --now tuidev-sample.timer"* ]] || fail "expected systemctl call: $(cat "$CALLS")"
pass "pack-owned managed blocks, systemd unit removal, and shell.d cleanup"

echo ""
echo "All remove tests passed."