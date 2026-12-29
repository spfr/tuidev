#!/bin/bash
# Unit tests for scripts/lib/migrate.sh and scripts/lib/manifest.sh.
# Uses synthetic temporary migration directories for runner tests and validates
# shipped migrations in scripts/migrations/.
# Run: bash scripts/lib/test_migrations.sh  -> exit 0 on pass (also /bin/bash).

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# Never resolve state from the developer's real HOME.
export TUIDEV_MIGRATIONS_DIR="$tmp/migrations"
export TUIDEV_MIGRATIONS_STATE="$tmp/state/migrations"
export TUIDEV_MANIFEST_FILE="$tmp/state/manifest"
export TUIDEV_NO_COLOR=1
mkdir -p "$TUIDEV_MIGRATIONS_DIR" "$tmp/state"

# shellcheck source=./ui.sh disable=SC1091
. "$SCRIPT_DIR/ui.sh"
# shellcheck source=./migrate.sh disable=SC1091
. "$SCRIPT_DIR/migrate.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$SCRIPT_DIR/manifest.sh"

# Writes a migration that touches "$tmp/ran-<n>" and exits with $2 (default 0).
make_migration() {
    local name="$1" rc="${2:-0}"
    cat > "$TUIDEV_MIGRATIONS_DIR/$name.sh" <<EOF
#!/bin/bash
echo ran >> "$tmp/ran-$name"
exit $rc
EOF
    chmod +x "$TUIDEV_MIGRATIONS_DIR/$name.sh"
}

# ---------------------------------------------------------------------------
# migrate.sh
# ---------------------------------------------------------------------------

# 1. Empty dir: nothing pending, run is a clean no-op.
[[ -z "$(tuidev_migrations_pending)" ]] || fail "empty dir should have nothing pending"
tuidev_run_migrations >/dev/null || fail "empty run failed"
pass "no migrations = no-op"

# 2. Pending list is chronological, by timestamp prefix — not glob order.
make_migration 202601010000_first
make_migration 202612310000_third
make_migration 202606150000_second
got="$(tuidev_migrations_pending | tr '\n' ' ')"
[[ "$got" == "202601010000_first 202606150000_second 202612310000_third " ]] \
    || fail "wrong pending order: '$got'"
pass "pending listed in chronological order"

# 3. --list changes nothing: no state file, no migration side effects.
tuidev_run_migrations --list >/dev/null || fail "--list failed"
[[ ! -e "$TUIDEV_MIGRATIONS_STATE" ]] || fail "--list created state file"
[[ ! -e "$tmp/ran-202601010000_first" ]] || fail "--list executed a migration"
pass "--list previews without running"

# 4. DRY_RUN=true behaves like --list.
DRY_RUN=true tuidev_run_migrations >/dev/null || fail "DRY_RUN failed"
[[ ! -e "$TUIDEV_MIGRATIONS_STATE" ]] || fail "DRY_RUN created state file"
[[ ! -e "$tmp/ran-202601010000_first" ]] || fail "DRY_RUN executed a migration"
pass "DRY_RUN previews without running"

# 5. A real run applies each migration once and records every id.
tuidev_run_migrations >/dev/null || fail "migration run failed"
for id in 202601010000_first 202606150000_second 202612310000_third; do
    [[ -f "$tmp/ran-$id" ]] || fail "$id did not run"
    tuidev_migration_applied "$id" || fail "$id not recorded as applied"
done
[[ -z "$(tuidev_migrations_pending)" ]] || fail "pending should be empty after run"
pass "run applies each migration and records it"

# 6. Re-running is a no-op — nothing executes a second time.
tuidev_run_migrations >/dev/null || fail "second run failed"
[[ "$(wc -l < "$tmp/ran-202601010000_first" | tr -d ' ')" == 1 ]] \
    || fail "first migration ran twice"
pass "re-run is a no-op"

# 7. A failing migration stops the run, is NOT recorded, and blocks the ones after it.
make_migration 202701010000_boom 1
make_migration 202701020000_after 0
tuidev_run_migrations >/dev/null 2>&1 && fail "failing migration should return non-zero"
tuidev_migration_applied 202701010000_boom && fail "failing migration must not be recorded"
[[ ! -e "$tmp/ran-202701020000_after" ]] || fail "migration after failure ran out of order"
pass "failure stops the run and is not recorded"

# 8. Retrying after fixing lets the rest proceed.
make_migration 202701010000_boom 0
tuidev_run_migrations >/dev/null || fail "retry failed"
tuidev_migration_applied 202701010000_boom || fail "fixed migration not recorded"
tuidev_migration_applied 202701020000_after || fail "following migration not recorded"
pass "failed migration is retried on the next run"

# 9. Baseline marks everything applied without running any of it.
rm -f "$TUIDEV_MIGRATIONS_STATE"
make_migration 202801010000_later 0
count="$(tuidev_migrations_baseline)"
[[ "$count" == 6 ]] || fail "baseline expected 6, got '$count'"
[[ ! -e "$tmp/ran-202801010000_later" ]] || fail "baseline executed a migration"
[[ -z "$(tuidev_migrations_pending)" ]] || fail "pending should be empty after baseline"
pass "baseline records without running"

# 10. Baseline is a no-op once state exists.
make_migration 202802010000_newest 0
count="$(tuidev_migrations_baseline)"
[[ -z "$count" || "$count" == 0 ]] || fail "baseline should skip existing state, got '$count'"
[[ "$(tuidev_migrations_pending)" == "202802010000_newest" ]] || fail "newest should stay pending"
pass "baseline skipped when state already exists"

# 10b. Pre-framework installs are not mistaken for fresh machines.
state_dir="$tmp/fresh-check"
mkdir -p "$state_dir"
mv "$TUIDEV_MIGRATIONS_STATE" "$tmp/state.bak"
tuidev_is_fresh_install "$state_dir" || fail "empty dir should be fresh"
printf 'version=4\npacks=core\n' > "$state_dir/profile"
tuidev_is_fresh_install "$state_dir" && fail "existing profile means NOT fresh"
rm -f "$state_dir/profile"
: > "$state_dir/manifest"
tuidev_is_fresh_install "$state_dir" && fail "existing manifest means NOT fresh"
rm -f "$state_dir/manifest"
tuidev_migration_mark 202601010000_first
tuidev_is_fresh_install "$state_dir" && fail "existing migrations state means NOT fresh"
mv "$tmp/state.bak" "$TUIDEV_MIGRATIONS_STATE"
pass "pre-framework installs are not mistaken for fresh machines"

# 10c. Synthetic end-to-end upgrade with existing v4 profile runs pending migration.
reg_home="$tmp/reginstall"
mkdir -p "$reg_home/.config/tuidev" "$reg_home/.local/bin"
printf 'version=4\npacks=core\n' > "$reg_home/.config/tuidev/profile"
printf 'legacy\n' > "$reg_home/.local/bin/old-tool"
# shellcheck disable=SC2030
(
    export HOME="$reg_home"
    export TUIDEV_STATE_DIR="$reg_home/.config/tuidev"
    export TUIDEV_MIGRATIONS_STATE="$reg_home/.config/tuidev/migrations"
    export TUIDEV_MIGRATIONS_DIR="$tmp/reg-migrations"
    mkdir -p "$TUIDEV_MIGRATIONS_DIR"
    cat > "$TUIDEV_MIGRATIONS_DIR/202701010000_drop_old_tool.sh" <<'EOF'
#!/bin/bash
rm -f "$HOME/.local/bin/old-tool"
EOF
    chmod +x "$TUIDEV_MIGRATIONS_DIR/202701010000_drop_old_tool.sh"
    tuidev_is_fresh_install && { echo "FAIL: existing install read as fresh"; exit 1; }
    [[ -n "$(tuidev_migrations_pending)" ]] || { echo "FAIL: nothing pending"; exit 1; }
    tuidev_run_migrations >/dev/null || { echo "FAIL: migration run failed"; exit 1; }
) || fail "upgrade path did not run synthetic migration"
[[ ! -e "$reg_home/.local/bin/old-tool" ]] || fail "synthetic migration did not run"
grep -qxF 202701010000_drop_old_tool "$reg_home/.config/tuidev/migrations" \
    || fail "synthetic migration not recorded"
pass "upgrade with pre-existing profile runs pending synthetic migration"

# 10d. Wiring guard: install.sh must gate baselining on tuidev_is_fresh_install.
install_sh="$SCRIPT_DIR/../../install.sh"
grep -q 'tuidev_is_fresh_install' "$install_sh" \
    || fail "install.sh no longer uses tuidev_is_fresh_install"
grep -q 'TUIDEV_MIGRATIONS_STATE' "$install_sh" \
    && fail "install.sh gates on the migrations state file again"
pass "install.sh gates baselining on the fresh-install check"

# 11. Files that don't match NNNNNNNNNNNN_slug.sh are ignored.
# shellcheck disable=SC2031
touch "$TUIDEV_MIGRATIONS_DIR/notes.md" "$TUIDEV_MIGRATIONS_DIR/helper.sh"
[[ "$(tuidev_migrations_pending)" == "202802010000_newest" ]] || fail "non-migration files picked up"
pass "only NNNNNNNNNNNN_slug.sh files are migrations"

# 12. Validate all shipped migrations in scripts/migrations/.
shipped=0
for f in "$SCRIPT_DIR/../migrations/"*.sh; do
    [[ -e "$f" ]] || continue
    shipped=$((shipped + 1))
    bash -n "$f" || fail "syntax error in $f"
    base="$(basename "$f")"
    [[ "$base" =~ ^[0-9]{12}_[a-z0-9_]+\.sh$ ]] || fail "bad migration name: $base"
done
[[ -f "$SCRIPT_DIR/../migrations/README.md" ]] || fail "scripts/migrations/README.md missing"
pass "$shipped shipped migration(s) validated (README.md present)"

# 12b. Test 202612280000_v4_cleanup_retired.sh in a throwaway HOME (idempotent).
if [[ -f "$SCRIPT_DIR/../migrations/202612280000_v4_cleanup_retired.sh" ]]; then
    c_home="$tmp/v4clean"
    c_bin="$tmp/v4clean-bin"
    c_log="$tmp/v4clean-launchctl.log"
    c_manifest="$c_home/.config/tuidev/manifest"
    mkdir -p "$c_bin" \
        "$c_home/Library/LaunchAgents" \
        "$c_home/.local/lib/tuidev/agents/awk" \
        "$c_home/.local/lib/tuidev/herdr-plugins/tuidev-link" \
        "$c_home/.config/tuidev/shell.d" \
        "$c_home/.config/herdr" \
        "$c_home/.vim"

    # Stub launchctl so tests never touch the host's launchd domain.
    cat > "$c_bin/launchctl" <<EOF
#!/bin/bash
echo "\$*" >> "$c_log"
exit 0
EOF
    chmod +x "$c_bin/launchctl"

    # Retired artifacts
    touch "$c_home/Library/LaunchAgents/dev.tuidev.link.plist" \
          "$c_home/Library/LaunchAgents/dev.tuidev.hc.plist" \
          "$c_home/.local/lib/tuidev/agents/board.sh" \
          "$c_home/.local/lib/tuidev/agents/hc.sh" \
          "$c_home/.local/lib/tuidev/agents/hcmirror.sh" \
          "$c_home/.local/lib/tuidev/agents/hcphone.sh" \
          "$c_home/.local/lib/tuidev/agents/herdrlabel.sh" \
          "$c_home/.local/lib/tuidev/agents/link.sh" \
          "$c_home/.local/lib/tuidev/agents/awk/board_pane.awk" \
          "$c_home/.local/lib/tuidev/agents/awk/board_rows.awk" \
          "$c_home/.local/lib/tuidev/agents/awk/board_trace.awk" \
          "$c_home/.local/lib/tuidev/agents/awk/board_view.awk" \
          "$c_home/.local/lib/tuidev/herdr-plugins/tuidev-link/herdr-plugin.toml" \
          "$c_home/.local/lib/tuidev/herdr-plugins/tuidev-link/run.sh" \
          "$c_home/.config/tuidev/shell.d/hc-auto.zsh" \
          "$c_home/.config/tuidev/shell.d/nvim.zsh"

    # Active & user-owned files that must survive untouched
    touch "$c_home/Library/LaunchAgents/dev.tuidev.sample.plist" \
          "$c_home/.local/lib/tuidev/agents/cli.sh" \
          "$c_home/.config/herdr/config.toml" \
          "$c_home/.vim/vimrc"

    cat > "$c_manifest" <<EOF
# test manifest
file $c_home/Library/LaunchAgents/dev.tuidev.link.plist
file $c_home/Library/LaunchAgents/dev.tuidev.hc.plist
file $c_home/Library/LaunchAgents/dev.tuidev.sample.plist
file $c_home/.local/lib/tuidev/agents/board.sh
file $c_home/.local/lib/tuidev/agents/hc.sh
file $c_home/.local/lib/tuidev/agents/hcmirror.sh
file $c_home/.local/lib/tuidev/agents/hcphone.sh
file $c_home/.local/lib/tuidev/agents/herdrlabel.sh
file $c_home/.local/lib/tuidev/agents/link.sh
file $c_home/.local/lib/tuidev/agents/awk/board_pane.awk
file $c_home/.local/lib/tuidev/agents/awk/board_rows.awk
file $c_home/.local/lib/tuidev/agents/awk/board_trace.awk
file $c_home/.local/lib/tuidev/agents/awk/board_view.awk
file $c_home/.local/lib/tuidev/herdr-plugins/tuidev-link/herdr-plugin.toml
file $c_home/.local/lib/tuidev/herdr-plugins/tuidev-link/run.sh
file $c_home/.config/tuidev/shell.d/hc-auto.zsh
file $c_home/.config/tuidev/shell.d/nvim.zsh
file $c_home/.local/lib/tuidev/agents/cli.sh
file $c_home/.vim/vimrc
EOF

    env HOME="$c_home" \
        PATH="$c_bin:$PATH" \
        TUIDEV_STATE_DIR="$c_home/.config/tuidev" \
        TUIDEV_LIB_DIR="$c_home/.local/lib/tuidev" \
        TUIDEV_MANIFEST_FILE="$c_manifest" \
        TUIDEV_NO_COLOR=1 \
        bash "$SCRIPT_DIR/../migrations/202612280000_v4_cleanup_retired.sh" >/dev/null \
        || fail "v4 cleanup migration failed"

    if [[ "$(uname -s)" == "Darwin" ]]; then
        [[ ! -e "$c_home/Library/LaunchAgents/dev.tuidev.link.plist" ]] || fail "dev.tuidev.link.plist not removed"
        [[ ! -e "$c_home/Library/LaunchAgents/dev.tuidev.hc.plist" ]] || fail "dev.tuidev.hc.plist not removed"
        grep -q "bootout gui/$(id -u)/dev.tuidev.link" "$c_log" || fail "dev.tuidev.link not booted out"
        grep -q "bootout gui/$(id -u)/dev.tuidev.hc" "$c_log" || fail "dev.tuidev.hc not booted out"
        grep -qF "dev.tuidev.link.plist" "$c_manifest" && fail "dev.tuidev.link.plist still in manifest"
        grep -qF "dev.tuidev.hc.plist" "$c_manifest" && fail "dev.tuidev.hc.plist still in manifest"
    fi
    [[ -f "$c_home/Library/LaunchAgents/dev.tuidev.sample.plist" ]] || fail "active sample plist removed"
    grep -qF "dev.tuidev.sample.plist" "$c_manifest" || fail "active sample plist dropped from manifest"

    for gone in \
        "$c_home/.local/lib/tuidev/agents/board.sh" \
        "$c_home/.local/lib/tuidev/agents/hc.sh" \
        "$c_home/.local/lib/tuidev/agents/hcmirror.sh" \
        "$c_home/.local/lib/tuidev/agents/hcphone.sh" \
        "$c_home/.local/lib/tuidev/agents/herdrlabel.sh" \
        "$c_home/.local/lib/tuidev/agents/link.sh" \
        "$c_home/.local/lib/tuidev/agents/awk/board_pane.awk" \
        "$c_home/.local/lib/tuidev/agents/awk/board_rows.awk" \
        "$c_home/.local/lib/tuidev/agents/awk/board_trace.awk" \
        "$c_home/.local/lib/tuidev/agents/awk/board_view.awk" \
        "$c_home/.local/lib/tuidev/herdr-plugins/tuidev-link/herdr-plugin.toml" \
        "$c_home/.local/lib/tuidev/herdr-plugins/tuidev-link/run.sh" \
        "$c_home/.config/tuidev/shell.d/hc-auto.zsh" \
        "$c_home/.config/tuidev/shell.d/nvim.zsh"; do
        [[ ! -e "$gone" ]] || fail "retired file not removed: $gone"
        grep -qF "$gone" "$c_manifest" && fail "retired file still in manifest: $gone"
    done
    [[ ! -d "$c_home/.local/lib/tuidev/herdr-plugins" ]] || fail "empty herdr-plugins dir not removed"

    for kept in \
        "$c_home/.local/lib/tuidev/agents/cli.sh" \
        "$c_home/.config/herdr/config.toml" \
        "$c_home/.vim/vimrc"; do
        [[ -f "$kept" ]] || fail "kept file was removed: $kept"
    done
    grep -qF "$c_home/.local/lib/tuidev/agents/cli.sh" "$c_manifest" || fail "cli.sh dropped from manifest"
    grep -qF "$c_home/.vim/vimrc" "$c_manifest" || fail "vimrc dropped from manifest"

    # Second run must be a clean no-op (exit 0).
    env HOME="$c_home" \
        PATH="$c_bin:$PATH" \
        TUIDEV_STATE_DIR="$c_home/.config/tuidev" \
        TUIDEV_LIB_DIR="$c_home/.local/lib/tuidev" \
        TUIDEV_MANIFEST_FILE="$c_manifest" \
        TUIDEV_NO_COLOR=1 \
        bash "$SCRIPT_DIR/../migrations/202612280000_v4_cleanup_retired.sh" >/dev/null \
        || fail "v4 cleanup migration second run failed"
    pass "202612280000_v4_cleanup_retired cleans retired v3 jobs/files and is idempotent"
fi

# ---------------------------------------------------------------------------
# manifest.sh
# ---------------------------------------------------------------------------

fake_home="$tmp/home"
mkdir -p "$fake_home"

# 13. Recording is off until a caller opts in.
tuidev_manifest_record formula ripgrep
[[ ! -f "$TUIDEV_MANIFEST_FILE" ]] || fail "recorded while disabled"
tuidev_manifest_present && fail "manifest should not exist yet"
pass "recording is opt-in"

# 14. DRY_RUN never writes, even when enabled.
tuidev_manifest_enable
DRY_RUN=true tuidev_manifest_record formula ripgrep
[[ ! -f "$TUIDEV_MANIFEST_FILE" ]] || fail "recorded under DRY_RUN"
pass "DRY_RUN records nothing"

# 15. Records land, deduplicate, and read back by kind.
tuidev_manifest_record bundle shell
tuidev_manifest_record pack core
tuidev_manifest_record formula ripgrep
tuidev_manifest_record formula ripgrep
tuidev_manifest_record formula fd
tuidev_manifest_record cask ghostty
tuidev_manifest_record block tuidev-zshrc "$fake_home/.zshrc"
tuidev_manifest_present || fail "manifest should exist"
got="$(tuidev_manifest_values formula | tr '\n' ' ')"
[[ "$got" == "ripgrep fd " ]] || fail "formula values: '$got'"
[[ "$(tuidev_manifest_values bundle)" == "shell" ]] || fail "bundle value"
[[ "$(tuidev_manifest_values pack)" == "core" ]] || fail "pack value"
[[ "$(tuidev_manifest_values cask)" == "ghostty" ]] || fail "cask value"
pass "records append, deduplicate, and read back by kind"

# 16. block records survive spaces in paths.
spaced="$tmp/dir with spaces/.zshrc"
tuidev_manifest_record block tuidev-zshrc "$spaced"
record="$(tuidev_manifest_values block | tail -1)"
[[ "${record%% *}" == "tuidev-zshrc" ]] || fail "block id: '${record%% *}'"
[[ "${record#* }" == "$spaced" ]] || fail "block path: '${record#* }'"
pass "block records round-trip paths with spaces"

# 17. tuidev_manifest_has and comments ignored.
tuidev_manifest_has formula ripgrep || fail "has(formula ripgrep) should be true"
tuidev_manifest_has formula nope && fail "has(formula nope) should be false"
[[ -z "$(tuidev_manifest_values '#')" ]] || fail "comments returned as records"
pass "tuidev_manifest_has + comments ignored"

# 18. Absent manifest reads as empty.
[[ -z "$(tuidev_manifest_values formula "$tmp/nonexistent")" ]] || fail "absent file"
pass "absent manifest reads as empty"

echo ""
echo "All migration + manifest lib tests passed."
