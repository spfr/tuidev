#!/bin/bash
# Unit tests for scripts/lib/migrate.sh and scripts/lib/manifest.sh.
# Run: bash scripts/lib/test_migrations.sh  -> exit 0 on pass.
#
# Everything runs against a throwaway HOME and a throwaway migrations dir; the
# real ~/.config/tuidev is never touched.

set -e
unset XDG_CONFIG_HOME   # state paths below assume $HOME/.config/tuidev

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

export TUIDEV_NO_COLOR=1
# Never resolve state from the developer's real HOME.
TUIDEV_STATE_DIR="$tmp/state"   # not exported: child migrations derive it from their own HOME
export TUIDEV_MIGRATIONS_DIR="$tmp/migrations"
export TUIDEV_MIGRATIONS_STATE="$tmp/state/migrations"
export TUIDEV_MANIFEST_FILE="$tmp/state/manifest"
mkdir -p "$TUIDEV_MIGRATIONS_DIR" "$tmp/state"

# shellcheck source=./ui.sh disable=SC1091
. "$SCRIPT_DIR/ui.sh"
# shellcheck source=./migrate.sh disable=SC1091
. "$SCRIPT_DIR/migrate.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$SCRIPT_DIR/manifest.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# Writes a migration that touches "$tmp/ran-<n>" and exits with $2 (default 0).
make_migration() {
    local id="$1" code="${2:-0}"
    cat > "$TUIDEV_MIGRATIONS_DIR/$id.sh" <<EOF
#!/bin/bash
echo "\$\$" >> "$tmp/ran-$id"
exit $code
EOF
}

# ---------------------------------------------------------------------------
# migrate.sh
# ---------------------------------------------------------------------------

# 1. Empty dir: nothing pending, run is a clean no-op.
[[ -z "$(tuidev_migrations_pending)" ]] || fail "empty dir should have no pending"
tuidev_run_migrations >/dev/null || fail "empty run should succeed"
pass "no migrations = no-op"

# 2. Pending list is chronological, by timestamp prefix — not glob order.
make_migration 202601010000_first
make_migration 202612310000_third
make_migration 202606150000_second
got="$(tuidev_migrations_pending | tr '\n' ' ')"
[[ "$got" == "202601010000_first 202606150000_second 202612310000_third " ]] \
    || fail "pending order: '$got'"
pass "pending listed in chronological order"

# 3. --list changes nothing: no state file, no migration side effects.
tuidev_run_migrations --list >/dev/null
[[ ! -f "$TUIDEV_MIGRATIONS_STATE" ]] || fail "--list wrote state"
[[ ! -e "$tmp/ran-202601010000_first" ]] || fail "--list executed a migration"
pass "--list previews without running"

# 4. DRY_RUN=true behaves like --list.
DRY_RUN=true tuidev_run_migrations >/dev/null
[[ ! -f "$TUIDEV_MIGRATIONS_STATE" ]] || fail "DRY_RUN wrote state"
[[ ! -e "$tmp/ran-202601010000_first" ]] || fail "DRY_RUN executed a migration"
pass "DRY_RUN previews without running"

# 5. A real run applies each migration once and records every id.
tuidev_run_migrations >/dev/null || fail "run should succeed"
for id in 202601010000_first 202606150000_second 202612310000_third; do
    [[ -f "$tmp/ran-$id" ]] || fail "$id did not run"
    [[ "$(wc -l < "$tmp/ran-$id" | tr -d ' ')" == 1 ]] || fail "$id ran more than once"
    grep -qxF "$id" "$TUIDEV_MIGRATIONS_STATE" || fail "$id not recorded"
done
pass "run applies each migration and records it"

# 6. Re-running is a no-op — nothing executes a second time.
tuidev_run_migrations >/dev/null || fail "second run should succeed"
[[ "$(wc -l < "$tmp/ran-202601010000_first" | tr -d ' ')" == 1 ]] \
    || fail "migration re-ran on second invocation"
[[ -z "$(tuidev_migrations_pending)" ]] || fail "nothing should be pending"
[[ "$(wc -l < "$TUIDEV_MIGRATIONS_STATE" | tr -d ' ')" == 3 ]] \
    || fail "state file gained duplicate ids"
pass "re-run is a no-op"

# 7. A failing migration stops the run, is NOT recorded, and blocks the ones
#    after it — so nothing runs out of order on the retry.
make_migration 202701010000_boom 1
make_migration 202702010000_after
if tuidev_run_migrations >/dev/null 2>&1; then
    fail "failing migration should make the run return non-zero"
fi
grep -qxF 202701010000_boom "$TUIDEV_MIGRATIONS_STATE" && fail "failed id was recorded"
[[ -e "$tmp/ran-202702010000_after" ]] && fail "later migration ran after a failure"
pass "failure stops the run and is not recorded"

# 8. The failed migration is retried next time; fixing it lets the rest proceed.
make_migration 202701010000_boom 0
tuidev_run_migrations >/dev/null || fail "run should succeed once the migration is fixed"
grep -qxF 202701010000_boom "$TUIDEV_MIGRATIONS_STATE" || fail "fixed id not recorded"
[[ -f "$tmp/ran-202702010000_after" ]] || fail "later migration still did not run"
pass "failed migration is retried on the next run"

# 9. Baseline marks everything applied without running any of it.
rm -f "$TUIDEV_MIGRATIONS_STATE"
rm -f "$tmp"/ran-*
count="$(tuidev_migrations_baseline)"
[[ "$count" == 5 ]] || fail "baseline count: '$count'"
[[ -z "$(tuidev_migrations_pending)" ]] || fail "baseline left something pending"
[[ -z "$(find "$tmp" -maxdepth 1 -name 'ran-*' -print -quit)" ]] \
    || fail "baseline executed a migration"
pass "baseline records without running"

# 10. Baseline is a no-op once state exists (never re-baselines an upgrade).
make_migration 202801010000_later
tuidev_migrations_baseline >/dev/null
got="$(tuidev_migrations_pending)"
[[ "$got" == "202801010000_later" ]] || fail "baseline clobbered pending: '$got'"
pass "baseline skipped when state already exists"

# 10b. REGRESSION: an install that predates the migration framework must NOT be
#      treated as fresh. It has a profile (and/or manifest) but no migrations
#      state file, and baselining it would suppress the very fixups it needs.
state_dir="$tmp/statedir"
mkdir -p "$state_dir"
# Later cases depend on the state test 10 left behind; put it back afterwards.
cp "$TUIDEV_MIGRATIONS_STATE" "$tmp/state.bak"
rm -f "$TUIDEV_MIGRATIONS_STATE"
tuidev_is_fresh_install "$state_dir" || fail "empty state dir should read as fresh"
: > "$state_dir/profile"
tuidev_is_fresh_install "$state_dir" && fail "a pre-existing profile means NOT fresh"
rm -f "$state_dir/profile"
: > "$state_dir/manifest"
tuidev_is_fresh_install "$state_dir" && fail "a pre-existing manifest means NOT fresh"
rm -f "$state_dir/manifest"
tuidev_migration_mark 202601010000_first
tuidev_is_fresh_install "$state_dir" && fail "an existing migrations state means NOT fresh"
mv "$tmp/state.bak" "$TUIDEV_MIGRATIONS_STATE"
pass "pre-framework installs are not mistaken for fresh machines"

# 10c. REGRESSION (end to end): the reviewer's scenario. A machine with a
#      pre-existing ~/.config/tuidev/profile and a real pre-2.0 orphan must
#      RUN the prune migration, not baseline it away. Drives install.sh's own
#      decision path via the same guard install.sh uses.
reg_home="$tmp/reginstall"
mkdir -p "$reg_home/.config/tuidev" "$reg_home/.local/bin"
printf 'profile=desktop\ncore=true\n' > "$reg_home/.config/tuidev/profile"
printf 'legacy helper\n' > "$reg_home/.local/bin/ai-workflow.sh"
# The overrides below are deliberately subshell-local so the fixture dirs the
# rest of this file uses survive; SC2030/SC2031 flag exactly that on purpose.
# shellcheck disable=SC2030
(
    export HOME="$reg_home"
    # ui.sh resolved TUIDEV_STATE_DIR from the real HOME when it was sourced;
    # without this the check reads the developer's own ~/.config/tuidev.
    export TUIDEV_STATE_DIR="$reg_home/.config/tuidev"
    export TUIDEV_MIGRATIONS_STATE="$reg_home/.config/tuidev/migrations"
    export TUIDEV_MIGRATIONS_DIR="$SCRIPT_DIR/../migrations"
    tuidev_is_fresh_install && { echo "FAIL: existing install read as fresh"; exit 1; }
    [[ -n "$(tuidev_migrations_pending)" ]] || { echo "FAIL: nothing pending"; exit 1; }
    tuidev_run_migrations >/dev/null || { echo "FAIL: migration run failed"; exit 1; }
) || fail "reviewer scenario: upgrade path did not run migrations"
[[ ! -e "$reg_home/.local/bin/ai-workflow.sh" ]] \
    || fail "reviewer scenario: orphan survived — migration was suppressed"
grep -qxF 202608310900_prune_pre2_orphans "$reg_home/.config/tuidev/migrations" \
    || fail "reviewer scenario: migration not recorded"
pass "upgrade with pre-existing profile RUNS the orphan prune"

# 10d. Wiring guard: install.sh must gate baselining on the fresh-install check,
#      never on the bare state file (the bug this suite exists to prevent).
install_sh="$SCRIPT_DIR/../../install.sh"
grep -q 'tuidev_is_fresh_install' "$install_sh" \
    || fail "install.sh no longer uses tuidev_is_fresh_install"
grep -q 'TUIDEV_MIGRATIONS_STATE' "$install_sh" \
    && fail "install.sh gates on the migrations state file again — that was the bug"
pass "install.sh gates baselining on the fresh-install check"

# 11. Files that don't match the naming convention are ignored.
# shellcheck disable=SC2031  # the subshell above intentionally did not leak
touch "$TUIDEV_MIGRATIONS_DIR/notes.md" "$TUIDEV_MIGRATIONS_DIR/helper.sh"
got="$(tuidev_migrations_pending)"
[[ "$got" == "202801010000_later" ]] || fail "non-migration files picked up: '$got'"
pass "only NNNNNNNNNNNN_slug.sh files are migrations"

# ---------------------------------------------------------------------------
# The migrations shipped in the repo
# ---------------------------------------------------------------------------

# 12. Every shipped migration is syntactically valid and correctly named.
shipped=0
for f in "$SCRIPT_DIR/../migrations/"*.sh; do
    [[ -e "$f" ]] || continue
    shipped=$((shipped + 1))
    bash -n "$f" || fail "syntax error in $f"
    base="$(basename "$f")"
    [[ "$base" =~ ^[0-9]{12}_[a-z0-9_]+\.sh$ ]] || fail "bad migration name: $base"
done
[[ $shipped -gt 0 ]] || fail "no migrations shipped in scripts/migrations/"
pass "$shipped shipped migration(s) parse and are named correctly"

# 13. The pre-2.0 orphan prune does what it claims, against a fake HOME.
fake_home="$tmp/home"
mkdir -p "$fake_home/.local/bin" "$fake_home/.config" \
         "$fake_home/.local/share/gemini" "$fake_home/.local/share/mcp"
echo "legacy" > "$fake_home/.local/bin/ai-workflow.sh"
echo "legacy" > "$fake_home/.config/mcp-env.template"
echo "mine"   > "$fake_home/.local/share/mcp/keep.json"

HOME="$fake_home" TUIDEV_NO_COLOR=1 \
    bash "$SCRIPT_DIR/../migrations/202608310900_prune_pre2_orphans.sh" >/dev/null \
    || fail "prune migration failed"

[[ ! -e "$fake_home/.local/bin/ai-workflow.sh" ]] || fail "ai-workflow.sh not removed"
[[ ! -e "$fake_home/.config/mcp-env.template" ]]  || fail "mcp-env.template not removed"
[[ ! -d "$fake_home/.local/share/gemini" ]]       || fail "empty gemini dir not removed"
[[ -f "$fake_home/.local/share/mcp/keep.json" ]]  || fail "non-empty mcp dir was destroyed"
find "$fake_home/.config/tuidev/backups" -name 'ai-workflow.sh.*' | grep -q . \
    || fail "removed file was not backed up"
pass "prune migration removes orphans, backs them up, keeps user data"

# 14. …and is safe to run a second time by hand.
HOME="$fake_home" TUIDEV_NO_COLOR=1 \
    bash "$SCRIPT_DIR/../migrations/202608310900_prune_pre2_orphans.sh" >/dev/null \
    || fail "prune migration is not re-runnable"
pass "prune migration is re-runnable"

# 14b. The opencode split carries the pack over only when OpenCode is in use.
oc_home="$tmp/oc-home"; oc_bin="$tmp/oc-bin"
mkdir -p "$oc_home/.config/tuidev" "$oc_bin"
printf '#!/bin/sh\n' > "$oc_bin/opencode"; chmod +x "$oc_bin/opencode"
oc_mig="$SCRIPT_DIR/../migrations/202609221800_split_opencode_pack.sh"
oc_packs() { grep '^extra_packs=' "$oc_home/.config/tuidev/profile" | cut -d= -f2-; }

printf 'profile=remote\nextra_packs=ai-clis herdr\n' > "$oc_home/.config/tuidev/profile"
HOME="$oc_home" PATH="/usr/bin:/bin" bash "$oc_mig" >/dev/null || fail "opencode migration failed (absent)"
[[ "$(oc_packs)" == "ai-clis herdr" ]] || fail "opencode added without the CLI: $(oc_packs)"

printf 'extra_packs=herdr\n' > "$oc_home/.config/tuidev/profile"
HOME="$oc_home" PATH="$oc_bin:/usr/bin:/bin" bash "$oc_mig" >/dev/null || fail "opencode migration failed (no ai-clis)"
[[ "$(oc_packs)" == "herdr" ]] || fail "opencode added without ai-clis: $(oc_packs)"

printf 'extra_packs=ai-clis herdr\n' > "$oc_home/.config/tuidev/profile"
HOME="$oc_home" PATH="$oc_bin:/usr/bin:/bin" bash "$oc_mig" >/dev/null || fail "opencode migration failed"
HOME="$oc_home" PATH="$oc_bin:/usr/bin:/bin" bash "$oc_mig" >/dev/null || fail "opencode migration not re-runnable"
[[ "$(oc_packs)" == "ai-clis herdr opencode" ]] || fail "opencode not carried over once: $(oc_packs)"
pass "opencode split migration: opt-in kept, carried over once when in use"

# 14c. 3.0: nvim / tmux are carried into extra_packs only where tuidev set them up.
v3_home="$tmp/v3-home"
v3_mig="$SCRIPT_DIR/../migrations/202609231200_v3_optional_nvim_tmux.sh"
v3_packs() { grep '^extra_packs=' "$v3_home/.config/tuidev/profile" | cut -d= -f2-; }
mkdir -p "$v3_home/.config/tuidev" "$v3_home/.config/nvim" "$v3_home/.config/tmux"

printf 'profile=desktop\nextra_packs=herdr\n' > "$v3_home/.config/tuidev/profile"
echo "-- my own config" > "$v3_home/.config/nvim/init.lua"
echo "set -g mouse on"  > "$v3_home/.config/tmux/tmux.conf"
HOME="$v3_home" bash "$v3_mig" >/dev/null || fail "v3 nvim/tmux migration failed (user-owned)"
[[ "$(v3_packs)" == "herdr" ]] || fail "user-owned nvim/tmux carried over: $(v3_packs)"

# A remote node records tmux (its profile includes the pack) even with a
# tmux.conf of its own; the user's Neovim config still stays out.
printf 'profile=remote\nextra_packs=herdr\n' > "$v3_home/.config/tuidev/profile"
HOME="$v3_home" bash "$v3_mig" >/dev/null || fail "v3 nvim/tmux migration failed (remote)"
[[ "$(v3_packs)" == "herdr tmux" ]] || fail "remote profile did not carry tmux: $(v3_packs)"
grep -qx 'set -g mouse on' "$v3_home/.config/tmux/tmux.conf" || fail "remote: tmux.conf touched"
printf 'profile=remote\nextra_packs=herdr\n' > "$v3_home/.config/tuidev/profile"

cp "$SCRIPT_DIR/../../configs/nvim/init.lua" "$v3_home/.config/nvim/init.lua"
printf '%s\n' "# >>> tuidev managed (tuidev-tmux) >>>" "set -g mouse on" \
    "# <<< tuidev managed (tuidev-tmux) <<<" > "$v3_home/.config/tmux/tmux.conf"
HOME="$v3_home" bash "$v3_mig" >/dev/null || fail "v3 nvim/tmux migration failed"
HOME="$v3_home" bash "$v3_mig" >/dev/null || fail "v3 nvim/tmux migration not re-runnable"
[[ "$(v3_packs)" == "herdr nvim tmux" ]] || fail "nvim/tmux not carried over once: $(v3_packs)"
pass "v3 nvim/tmux migration: carries over tuidev-owned setups once, leaves the user's alone"

# 14d. 3.0: bosun, yazi and nnn leave extra_packs; everything else stays.
drop_mig="$SCRIPT_DIR/../migrations/202609231210_v3_drop_tui_packs.sh"
printf 'profile=desktop\nextra_packs=yazi herdr bosun nnn fnm\n' > "$v3_home/.config/tuidev/profile"
HOME="$v3_home" bash "$drop_mig" >/dev/null || fail "drop-packs migration failed"
HOME="$v3_home" bash "$drop_mig" >/dev/null || fail "drop-packs migration not re-runnable"
[[ "$(v3_packs)" == "herdr fnm" ]] || fail "removed packs not dropped: $(v3_packs)"
grep -qx 'profile=desktop' "$v3_home/.config/tuidev/profile" || fail "drop-packs touched other lines"
pass "v3 drop-packs migration removes bosun/yazi/nnn only, idempotently"

# 14e. 3.0: the cc/cx fragment is backed up and removed; nothing else is touched.
wrap_mig="$SCRIPT_DIR/../migrations/202609231220_v3_drop_ai_wrappers.sh"
mkdir -p "$v3_home/.config/tuidev/shell.d"
echo "cc() { :; }" > "$v3_home/.config/tuidev/shell.d/ai-clis.zsh"
echo "oc() { :; }" > "$v3_home/.config/tuidev/shell.d/opencode.zsh"
HOME="$v3_home" bash "$wrap_mig" >/dev/null || fail "drop-wrappers migration failed"
HOME="$v3_home" bash "$wrap_mig" >/dev/null || fail "drop-wrappers migration not re-runnable"
[[ ! -e "$v3_home/.config/tuidev/shell.d/ai-clis.zsh" ]] || fail "ai-clis.zsh not removed"
[[ -f "$v3_home/.config/tuidev/shell.d/opencode.zsh" ]]  || fail "opencode.zsh was touched"
find "$v3_home/.config/tuidev/backups" -name 'ai-clis.zsh.*' | grep -q . || fail "ai-clis.zsh not backed up"
pass "v3 drop-wrappers migration removes the cc/cx fragment with a backup, idempotently"

# 14f. …and claims the native sandbox only when settings.json has the block.
mkdir -p "$v3_home/.claude"
echo '{"model":"x"}' > "$v3_home/.claude/settings.json"
echo "cc() { :; }" > "$v3_home/.config/tuidev/shell.d/ai-clis.zsh"
out="$(HOME="$v3_home" bash "$wrap_mig" 2>&1)" || fail "drop-wrappers migration failed (no sandbox)"
[[ "$out" == *"merges the sandbox block"* && "$out" != *"turns on its native sandbox"* ]] \
    || fail "user settings without sandbox: $out"
cp "$SCRIPT_DIR/../../configs/claude/settings.json" "$v3_home/.claude/settings.json"
echo "cc() { :; }" > "$v3_home/.config/tuidev/shell.d/ai-clis.zsh"
out="$(HOME="$v3_home" bash "$wrap_mig" 2>&1)" || fail "drop-wrappers migration failed (sandbox)"
[[ "$out" == *"turns on its native sandbox"* ]] || fail "settings with sandbox: $out"
cmp -s "$SCRIPT_DIR/../../configs/claude/settings.json" "$v3_home/.claude/settings.json" \
    || fail "drop-wrappers migration touched settings.json"
pass "v3 drop-wrappers migration reports the Claude sandbox state truthfully"

# 14g. 3.2.3: opencode leaves extra_packs and its oc fragment goes, with a backup;
# ~/.config/opencode is the user's and stays.
ocd_mig="$SCRIPT_DIR/../migrations/202609281300_drop_opencode_pack.sh"
printf 'profile=desktop\nextra_packs=ai-clis opencode herdr\n' > "$v3_home/.config/tuidev/profile"
mkdir -p "$v3_home/.config/opencode"
echo '{}' > "$v3_home/.config/opencode/opencode.json"
HOME="$v3_home" bash "$ocd_mig" >/dev/null || fail "drop-opencode migration failed"
HOME="$v3_home" bash "$ocd_mig" >/dev/null || fail "drop-opencode migration not re-runnable"
[[ "$(v3_packs)" == "ai-clis herdr" ]] || fail "opencode not dropped: $(v3_packs)"
[[ ! -e "$v3_home/.config/tuidev/shell.d/opencode.zsh" ]] || fail "opencode.zsh not removed"
find "$v3_home/.config/tuidev/backups" -name 'opencode.zsh.*' | grep -q . || fail "opencode.zsh not backed up"
[[ -f "$v3_home/.config/opencode/opencode.json" ]] || fail "drop-opencode touched ~/.config/opencode"
pass "drop-opencode migration drops the pack and the oc fragment only, idempotently"

# 14h. cmux leaves extra_packs, idempotently.
cmux_mig="$SCRIPT_DIR/../migrations/202609291200_drop_cmux_pack.sh"
printf 'profile=desktop\nextra_packs=ai-clis cmux tmux\n' > "$v3_home/.config/tuidev/profile"
HOME="$v3_home" bash "$cmux_mig" >/dev/null || fail "drop-cmux migration failed"
HOME="$v3_home" bash "$cmux_mig" >/dev/null || fail "drop-cmux migration not re-runnable"
[[ "$(v3_packs)" == "ai-clis tmux" ]] || fail "cmux not dropped: $(v3_packs)"
pass "drop-cmux migration drops the pack from extra_packs, idempotently"

# 14i. mosh leaves extra_packs (--remote owns it), idempotently.
mosh_mig="$SCRIPT_DIR/../migrations/202609291210_drop_mosh_pack.sh"
printf 'profile=desktop\nremote=false\nextra_packs=ai-clis mosh tmux\n' > "$v3_home/.config/tuidev/profile"
out="$(HOME="$v3_home" bash "$mosh_mig" 2>&1)" || fail "drop-mosh migration failed"
[[ "$out" == *"--remote now owns it"* ]] || fail "drop-mosh migration: no --remote hint: $out"
HOME="$v3_home" bash "$mosh_mig" >/dev/null || fail "drop-mosh migration not re-runnable"
[[ "$(v3_packs)" == "ai-clis tmux" ]] || fail "mosh not dropped: $(v3_packs)"
pass "drop-mosh migration drops the pack from extra_packs, idempotently"

# 14j. nvm without fnm gets a warning; nothing under ~/.nvm is touched.
fnm_mig="$SCRIPT_DIR/../migrations/202609291220_zshrc_fnm_only.sh"
mkdir -p "$v3_home/.nvm"
echo '# nvm' > "$v3_home/.nvm/nvm.sh"
out="$(HOME="$v3_home" NVM_DIR='' PATH=/usr/bin:/bin bash "$fnm_mig" 2>&1)" || fail "fnm-only migration failed"
[[ "$out" == *"no longer loads nvm"* && "$out" == *"--pack fnm"* ]] || fail "fnm-only migration: no warning: $out"
[[ -f "$v3_home/.nvm/nvm.sh" ]] || fail "fnm-only migration touched ~/.nvm"
rm -rf "$v3_home/.nvm"
out="$(HOME="$v3_home" NVM_DIR='' PATH=/usr/bin:/bin bash "$fnm_mig" 2>&1)" || fail "fnm-only migration failed without nvm"
[[ -z "$out" ]] || fail "fnm-only migration spoke without nvm: $out"
pass "fnm-only migration warns nvm users and touches nothing"

# 14k. The tailscale cask record becomes tailscale-app, once, idempotently.
ts_mig="$SCRIPT_DIR/../migrations/202610141200_tailscale_app_cask.sh"
ts_manifest="$v3_home/.config/tuidev/manifest"
printf 'pack remote\ncask tailscale\nformula mosh\n' > "$ts_manifest"
HOME="$v3_home" TUIDEV_STATE_DIR='' TUIDEV_MANIFEST_FILE='' bash "$ts_mig" >/dev/null || fail "tailscale-app migration failed"
HOME="$v3_home" TUIDEV_STATE_DIR='' TUIDEV_MANIFEST_FILE='' bash "$ts_mig" >/dev/null || fail "tailscale-app migration not re-runnable"
[[ "$(cat "$ts_manifest")" == "$(printf 'pack remote\ncask tailscale-app\nformula mosh')" ]] \
    || fail "tailscale record not renamed: $(cat "$ts_manifest")"
printf 'cask tailscale-app\ncask tailscale\n' > "$ts_manifest"
HOME="$v3_home" TUIDEV_STATE_DIR='' TUIDEV_MANIFEST_FILE='' bash "$ts_mig" >/dev/null || fail "tailscale-app migration failed on a duplicate"
[[ "$(cat "$ts_manifest")" == "cask tailscale-app" ]] || fail "duplicate tailscale record kept: $(cat "$ts_manifest")"
rm -f "$ts_manifest"
pass "tailscale-app migration renames the cask record, idempotently"

# 14l. Toolchains leave the shipped .zshrc: the ones on this machine move to
# ~/.zshrc.local once, under one marked section; nothing else is written.
tc_mig="$SCRIPT_DIR/../migrations/202611121200_zshrc_toolchains_to_local.sh"
tc_home="$tmp/tc-home"
# A fake brew prefix without Ruby, and a PATH without jenv: the developer's
# own Homebrew must not leak in.
tc_run() {
    env -u ANDROID_HOME -u JENV_ROOT HOME="$tc_home" HOMEBREW_PREFIX="$tmp/tc-brew" \
        PATH=/usr/bin:/bin TUIDEV_STATE_DIR='' TUIDEV_BACKUP_DIR='' bash "$tc_mig"
}
# shellcheck disable=SC2016  # zsh lines, written out unexpanded
tc_reset() {   # tc_reset [OWN LINE FOR ~/.zshrc]: a home with the old shipped block
    rm -rf "$tc_home"; mkdir -p "$tc_home" "$tmp/tc-brew"
    {
        printf '%s\n' "${1:-# my own line}"
        printf '%s\n' "# >>> tuidev managed (tuidev-zshrc) >>>"
        printf '%s\n' 'eval "$(jenv init -)"' 'export ANDROID_HOME="$HOME/Library/Android/sdk"' \
            'export PATH="$PATH:$ANDROID_HOME/platform-tools"' 'export PATH="$HOME/.yarn/bin:$PATH"'
        printf '%s\n' "# <<< tuidev managed (tuidev-zshrc) <<<"
    } > "$tc_home/.zshrc"
}
tc_sections() {   # the first word of each section's heading comment
    grep -E '^# (Ruby|Java|Yarn|RVM|Android|Google Cloud|iTerm2)' "$tc_home/.zshrc.local" \
        | sed -E 's/^# ([A-Za-z0-9]+).*/\1/' | tr '\n' ' '
}
tc_backups() { find "$tc_home/.config/tuidev/backups" -name '.zshrc.local.*' 2>/dev/null | wc -l | tr -d ' '; }

tc_reset
mkdir -p "$tc_home/.jenv/bin" "$tc_home/Library/Android/sdk/platform-tools"
tc_run >/dev/null || fail "toolchains migration failed"
[[ "$(tc_sections)" == "Java Android " ]] || fail "jenv + Android: sections '$(tc_sections)'"
grep -qF 'jenv init' "$tc_home/.zshrc.local" || fail "jenv init not carried"
grep -qxF "# >>> tuidev managed (tuidev-moved-toolchains) >>>" "$tc_home/.zshrc.local" || fail "no marked section"
grep -q 'LDFLAGS=' "$tc_home/.zshrc.local" && fail "an LDFLAGS line was written"
[[ "$(tc_backups)" == 0 ]] || fail "a new .zshrc.local was backed up"
grep -q tuidev-moved-toolchains "$TUIDEV_MANIFEST_FILE" 2>/dev/null && fail "moved section recorded for uninstall"
zsh_ok=false; command -v zsh >/dev/null 2>&1 && zsh_ok=true
if $zsh_ok; then zsh -n "$tc_home/.zshrc.local" || fail "moved section is not valid zsh"; fi
sum="$(cksum < "$tc_home/.zshrc.local")"
out="$(tc_run 2>&1)" || fail "toolchains migration not re-runnable"
[[ "$(cksum < "$tc_home/.zshrc.local")" == "$sum" && -z "$out" ]] || fail "rerun changed something: $out"
pass "toolchains migration: jenv + Android get exactly those two sections; a rerun changes nothing"

# The new shipped .zshrc plus that ~/.zshrc.local: java, adb on PATH where the
# old block put them (shims before the system dirs, the SDK after), and no
# Ruby build flags, even with Homebrew's Ruby installed.
if $zsh_ok; then
    printf '#!/bin/sh\n' > "$tc_home/.jenv/bin/jenv"; chmod +x "$tc_home/.jenv/bin/jenv"
    cp "$SCRIPT_DIR/../../configs/zsh/.zshrc" "$tc_home/.zshrc"
    # A machine's own /etc/zshenv can export ANDROID_HOME or JAVA_HOME (a CI
    # runner does), which env -i does not clear and which would stand in for the
    # SDK the migration carries. -d skips the other global files; this .zshenv
    # is read after /etc/zshenv and before .zshrc.
    printf 'unset ANDROID_HOME JAVA_HOME\n' > "$tc_home/.zshenv"
    # shellcheck disable=SC2016  # expanded by zsh
    zout="$(env -i HOME="$tc_home" ZDOTDIR="$tc_home" PATH=/usr/bin:/bin TERM=dumb \
        zsh -d -i -c 'print -l -- $path; print -- "ANDROID_HOME=$ANDROID_HOME"; env | grep -E "^(LDFLAGS|CPPFLAGS)="' \
        </dev/null 2>/dev/null)" || true
    tc_at() { printf '%s\n' "$zout" | grep -nxF -- "$1" | head -1 | cut -d: -f1; }
    shims="$(tc_at "$tc_home/.jenv/shims")"; usr="$(tc_at /usr/bin)"; adb="$(tc_at "$tc_home/Library/Android/sdk/platform-tools")"
    [[ -n "$shims" && -n "$usr" && -n "$adb" && -n "$(tc_at "$tc_home/.jenv/bin")" ]] \
        || fail "zsh PATH lacks the moved entries: $zout"
    (( shims < usr && usr < adb )) || fail "zsh PATH order: shims $shims, /usr/bin $usr, platform-tools $adb"
    printf '%s\n' "$zout" | grep -qxF "ANDROID_HOME=$tc_home/Library/Android/sdk" || fail "ANDROID_HOME not set: $zout"
    printf '%s\n' "$zout" | grep -qE '^(LDFLAGS|CPPFLAGS)=' && fail "Ruby build flags exported: $zout"
    pass "toolchains migration: the new .zshrc + .zshrc.local resolve jenv and the SDK, no LDFLAGS/CPPFLAGS"
else
    echo "SKIP: zsh not installed (toolchains PATH check)"
fi

# A user who runs `jenv init` in their own ~/.zshrc gets no second copy.
# shellcheck disable=SC2016
tc_reset 'eval "$(jenv init -)"'
mkdir -p "$tc_home/.jenv/bin" "$tc_home/Library/Android/sdk"
tc_run >/dev/null || fail "toolchains migration failed (own jenv)"
[[ "$(tc_sections)" == "Android " ]] || fail "own jenv init: sections '$(tc_sections)'"
pass "toolchains migration: a tool the user sets up is not duplicated"

# None of the tools: no file. A ~/.zshrc without the shipped block: no file.
tc_reset
tc_run >/dev/null || fail "toolchains migration failed (none)"
[[ ! -e "$tc_home/.zshrc.local" ]] || fail "a machine with no toolchains got a .zshrc.local"
tc_reset; mkdir -p "$tc_home/.jenv/bin"
printf '# not tuidev\n' > "$tc_home/.zshrc"
tc_run >/dev/null || fail "toolchains migration failed (no block)"
[[ ! -e "$tc_home/.zshrc.local" ]] || fail "a .zshrc without the shipped block got a .zshrc.local"
pass "toolchains migration: nothing to carry writes nothing"

# Dry run writes nothing; a real run on an existing file backs it up first and
# keeps the user's lines; through a symlink, the user's lines and the section
# both read back from ~/.zshrc.local.
tc_reset; mkdir -p "$tc_home/.rvm/bin" "$tc_home/tools/google-cloud-sdk"
: > "$tc_home/tools/google-cloud-sdk/path.zsh.inc"
printf 'export MINE=1\n' > "$tc_home/.zshrc.local"
DRY_RUN=true tc_run >/dev/null || fail "toolchains migration failed (dry run)"
[[ "$(cat "$tc_home/.zshrc.local")" == "export MINE=1" ]] || fail "dry run wrote .zshrc.local"
[[ ! -e "$tc_home/.config/tuidev/backups" ]] || fail "dry run made a backup"
tc_run >/dev/null || fail "toolchains migration failed (existing file)"
[[ "$(tc_backups)" == 1 ]] || fail "existing .zshrc.local not backed up"
[[ "$(cat "$tc_home/.config/tuidev/backups"/.zshrc.local.*)" == "export MINE=1" ]] || fail "backup content"
[[ "$(head -1 "$tc_home/.zshrc.local")" == "export MINE=1" ]] || fail "user's line lost"
[[ "$(tc_sections)" == "RVM Google " ]] || fail "rvm + gcloud: sections '$(tc_sections)'"
tc_reset; mkdir -p "$tc_home/.yarn" "$tmp/tc-dotfiles"
printf 'export MINE=1\n' > "$tmp/tc-dotfiles/zshrc.local"
ln -s "$tmp/tc-dotfiles/zshrc.local" "$tc_home/.zshrc.local"
tc_run >/dev/null || fail "toolchains migration failed (symlink)"
[[ "$(head -1 "$tc_home/.zshrc.local")" == "export MINE=1" && "$(tc_sections)" == "Yarn " ]] \
    || fail "symlinked .zshrc.local: $(cat "$tc_home/.zshrc.local")"
[[ "$(tc_backups)" == 1 ]] || fail "symlinked .zshrc.local not backed up"
[[ -L "$tc_home/.zshrc.local" ]] || fail "the migration replaced a symlinked .zshrc.local"
pass "toolchains migration: dry run writes nothing; an existing file is backed up and kept"

# 14m. The "Auto mode denied a tool call" banner leaves an edited
# ~/.claude/settings.json: the shipped command only, under PermissionDenied
# only, and never from an unmodified shipped copy (the pack replaces that).
if command -v jq >/dev/null 2>&1; then
    pd_mig="$SCRIPT_DIR/../migrations/202612021200_drop_permission_denied_banner.sh"
    pd_src="$SCRIPT_DIR/../../configs/claude"
    pd_home="$tmp/pd-home"
    pd_set="$pd_home/.claude/settings.json"
    # The matcher group as settings.json shipped it, to the byte.
    cat > "$tmp/pd-group.json" <<'JSON'
{
  "hooks": [
    {
      "type": "command",
      "command": "\"$HOME/.local/bin/notify.sh\" 'Claude Code' 'Auto mode denied a tool call' 'Auto mode'"
    }
  ]
}
JSON
    pd_run() { HOME="$pd_home" TUIDEV_STATE_DIR='' TUIDEV_BACKUP_DIR='' bash "${1:-$pd_mig}" 2>&1; }
    # pd_edit FILTER — today's shipped settings as a user edited them (a model
    # of their own), with FILTER applied; $g is the shipped group, $c its command.
    pd_edit() {
        jq --slurpfile gs "$tmp/pd-group.json" \
            '$gs[0] as $g | $g.hooks[0].command as $c | .model = "mine" | '"$1" "$pd_src/settings.json"
    }
    pd_fixture() { rm -rf "$pd_home"; mkdir -p "$pd_home/.claude"; pd_edit "$1" > "$pd_set"; }
    pd_backups() { find "$pd_home/.config/tuidev/backups" -name 'settings.json.*' 2>/dev/null | wc -l | tr -d ' '; }
    # shellcheck disable=SC2016  # jq's variables
    pd_mine='{"matcher": "Bash", "hooks": [{"type": "command", "command": "mine.sh"}]},
        {"hooks": [{"type": "command", "command": ($c + " # mine")}]}'
    # shellcheck disable=SC2016
    pd_elsewhere='.hooks.Stop += [$g]'

    # The shipped group goes; so does the shipped hook in a group shared with
    # one of the user's. A command the user changed stays, and so does the same
    # command under another event.
    # shellcheck disable=SC2016
    pd_fixture '.hooks.PermissionDenied = [$g,
        {"matcher": "Bash", "hooks": [{"type": "command", "command": $c, "timeout": 5}, {"type": "command", "command": "mine.sh"}]},
        {"hooks": [{"type": "command", "command": ($c + " # mine")}]}] | '"$pd_elsewhere"
    cp "$pd_set" "$tmp/pd-before.json"
    pd_edit ".hooks.PermissionDenied = [$pd_mine] | $pd_elsewhere" > "$tmp/pd-want.json"
    out="$(pd_run)" || fail "banner migration failed: $out"
    cmp -s "$pd_set" "$tmp/pd-want.json" || fail "banner migration: wrong result: $(diff "$pd_set" "$tmp/pd-want.json")"
    [[ "$out" == *"removed the 'Auto mode denied a tool call' notification hook"* ]] || fail "banner migration said nothing: $out"
    [[ "$(pd_backups)" == 1 ]] || fail "banner migration: settings.json not backed up once"
    cmp -s "$pd_home/.config/tuidev/backups"/settings.json.* "$tmp/pd-before.json" || fail "banner migration: backup content"
    out="$(pd_run)" || fail "banner migration not re-runnable"
    cmp -s "$pd_set" "$tmp/pd-want.json" && [[ -z "$out" && "$(pd_backups)" == 1 ]] || fail "banner migration: a rerun changed something: $out"
    pass "banner migration removes the shipped PermissionDenied hook only, with a backup, idempotently"

    # Alone in its list, it takes the list with it, through a symlinked
    # settings.json. Then the pack's merge with no base (additions only, the
    # case that kept the hook for good) has nothing to bring back.
    # shellcheck disable=SC2016
    pd_fixture '.hooks.PermissionDenied = [$g]'
    mkdir -p "$tmp/pd-dotfiles"
    mv "$pd_set" "$tmp/pd-dotfiles/settings.json"
    ln -s "$tmp/pd-dotfiles/settings.json" "$pd_set"
    pd_edit . > "$tmp/pd-want.json"
    pd_run >/dev/null || fail "banner migration failed (symlink)"
    [[ -L "$pd_set" ]] || fail "banner migration replaced a symlinked settings.json"
    cmp -s "$pd_set" "$tmp/pd-want.json" || fail "banner migration: an emptied PermissionDenied list was left behind"
    # shellcheck disable=SC2016  # the child shell's own arguments
    HOME="$pd_home" TUIDEV_STATE_DIR='' TUIDEV_BACKUP_DIR='' bash -c '. "$1/config_write.sh" \
        && install_config "$2" "$3/settings.json" --upgrade-shipped "$3/shipped.sha256" --shipped-name settings --merge-json' \
        _ "$SCRIPT_DIR" "$pd_set" "$pd_src" >/dev/null || fail "the settings merge after the banner migration failed"
    cmp -s "$pd_set" "$tmp/pd-want.json" || fail "the settings merge after the banner migration changed the file"
    pass "banner migration drops an emptied PermissionDenied list, through a symlink; the pack's merge keeps it gone"

    # An unmodified shipped copy is the pack's to replace: not edited here.
    # (A repo of its own, so the fixture can be a shipped version.)
    pd_repo="$tmp/pd-repo"
    mkdir -p "$pd_repo/scripts/migrations" "$pd_repo/configs/claude"
    ln -s "$SCRIPT_DIR" "$pd_repo/scripts/lib"
    cp "$pd_mig" "$pd_repo/scripts/migrations/"
    # shellcheck disable=SC2016
    pd_fixture '.hooks.PermissionDenied = [$g]'
    printf 'settings %s\n' "$(file_sha256 "$pd_set")" > "$pd_repo/configs/claude/shipped.sha256"
    cp "$pd_set" "$tmp/pd-before.json"
    out="$(pd_run "$pd_repo/scripts/migrations/$(basename "$pd_mig")")" || fail "banner migration failed (shipped copy)"
    cmp -s "$pd_set" "$tmp/pd-before.json" && [[ "$(pd_backups)" == 0 && "$out" == *"unmodified shipped copy"* ]] \
        || fail "banner migration edited an unmodified shipped copy: $out"
    # Dry run, a file without the hook, invalid JSON, no file: nothing written.
    out="$(DRY_RUN=true pd_run)" || fail "banner migration failed (dry run)"
    cmp -s "$pd_set" "$tmp/pd-before.json" && [[ "$(pd_backups)" == 0 && "$out" == *"DRY RUN"* ]] \
        || fail "banner migration: a dry run wrote something: $out"
    pd_fixture .
    cp "$pd_set" "$tmp/pd-before.json"
    out="$(pd_run)" || fail "banner migration failed (no hook)"
    cmp -s "$pd_set" "$tmp/pd-before.json" && [[ -z "$out" && "$(pd_backups)" == 0 ]] || fail "banner migration touched a file without the hook: $out"
    printf '{ // mine\n  "hooks": { "PermissionDenied": [%s] }\n}\n' "$(cat "$tmp/pd-group.json")" > "$pd_set"
    cp "$pd_set" "$tmp/pd-before.json"
    out="$(pd_run)" || fail "banner migration failed (invalid JSON)"
    cmp -s "$pd_set" "$tmp/pd-before.json" && [[ "$(pd_backups)" == 0 && "$out" == *"not valid JSON"* ]] \
        || fail "banner migration: invalid JSON was rewritten or not reported: $out"
    rm -rf "$pd_home"; mkdir -p "$pd_home"
    out="$(pd_run)" || fail "banner migration failed (no settings.json)"
    [[ -z "$out" && ! -e "$pd_home/.claude" ]] || fail "banner migration wrote without a settings.json: $out"
    pass "banner migration leaves alone a shipped copy, a dry run, a file without the hook, invalid JSON and no file"
else
    echo "SKIP: banner migration tests (jq not installed)"
fi

# 14n. push.followTags leaves the global git config only where the manifest
# says tuidev set it and the file still says `true`; the record goes either way.
if command -v git >/dev/null 2>&1; then
    ft_mig="$SCRIPT_DIR/../migrations/202612041200_unset_push_followtags.sh"
    ft_home="$tmp/ft-home"
    ft_manifest="$ft_home/.config/tuidev/manifest"
    ft_env() { env -u GIT_CONFIG_GLOBAL -u XDG_CONFIG_HOME HOME="$ft_home" GIT_CONFIG_NOSYSTEM=1 "$@"; }
    ft_run() { ft_env TUIDEV_STATE_DIR='' TUIDEV_MANIFEST_FILE='' bash "$ft_mig" 2>&1; }
    ft_git() { ft_env git config --global "$@"; }
    ft_get() { ft_git --get push.followTags 2>/dev/null || true; }
    # ft_fixture VALUE RECORDED — a global config with push.followTags VALUE
    # ("" leaves it unset) beside another key tuidev set, and a manifest that
    # records both (RECORDED=yes) or only the other one.
    ft_fixture() {
        rm -rf "$ft_home"; mkdir -p "$ft_home/.config/tuidev"
        ft_git fetch.prune true
        [[ -z "$1" ]] || ft_git push.followTags "$1"
        printf '# manifest\ngitconfig fetch.prune true\n' > "$ft_manifest"
        [[ "$2" != yes ]] || printf 'gitconfig push.followTags true\n' >> "$ft_manifest"
        printf 'file %s/.local/bin/notify.sh\n' "$ft_home" >> "$ft_manifest"
    }
    ft_recorded() { grep -qx 'gitconfig push.followTags true' "$ft_manifest"; }

    # Recorded and still true: unset, said, the record dropped, nothing else.
    ft_fixture true yes
    out="$(DRY_RUN=true ft_run)" || fail "followTags migration failed (dry run)"
    [[ "$(ft_get)" == true && "$out" == *"DRY RUN"*"would unset git push.followTags"* ]] || fail "followTags migration: a dry run unset the key or said nothing: $out"
    ft_recorded || fail "followTags migration: a dry run dropped the record"
    out="$(ft_run)" || fail "followTags migration failed: $out"
    [[ "$(ft_get)" == "" ]] || fail "followTags migration left tuidev's push.followTags set"
    [[ "$out" == *"unset git push.followTags"* && "$out" == *"git config --global push.followTags true"* ]] \
        || fail "followTags migration did not say what it did and how to get it back: $out"
    ft_recorded && fail "followTags migration kept the record of a key it unset"
    [[ "$(ft_git --get fetch.prune)" == true ]] || fail "followTags migration touched another key"
    [[ "$(grep -c '' "$ft_manifest")" == 3 && "$(grep -cx 'gitconfig fetch.prune true' "$ft_manifest")" == 1 ]] \
        || fail "followTags migration changed other manifest records: $(cat "$ft_manifest")"
    before="$(cat "$ft_home/.gitconfig" "$ft_manifest")"
    out="$(ft_run)" || fail "followTags migration not re-runnable"
    [[ -z "$out" && "$(cat "$ft_home/.gitconfig" "$ft_manifest")" == "$before" ]] || fail "followTags migration: a rerun changed something: $out"
    pass "followTags migration unsets the key tuidev set, says how to get it back, drops the record, idempotently"

    # A value the user changed stays (the record goes: the key is theirs).
    ft_fixture false yes
    out="$(ft_run)" || fail "followTags migration failed (changed value)"
    [[ "$(ft_get)" == false && "$out" == *"left as it is"* ]] || fail "followTags migration touched a value the user changed: $out"
    ft_recorded && fail "followTags migration kept the record of a key the user took over"
    # A true the user set themselves (no record) stays, silently: with the
    # record gone, so does one set after the migration ran.
    ft_fixture true no
    before="$(cat "$ft_home/.gitconfig" "$ft_manifest")"
    out="$(ft_run)" || fail "followTags migration failed (no record)"
    [[ -z "$out" && "$(cat "$ft_home/.gitconfig" "$ft_manifest")" == "$before" ]] || fail "followTags migration unset a key tuidev never set: $out"
    # The same without a manifest at all.
    rm -f "$ft_manifest"
    out="$(ft_run)" || fail "followTags migration failed (no manifest)"
    [[ -z "$out" && "$(ft_get)" == true && ! -e "$ft_manifest" ]] || fail "followTags migration acted without a manifest: $out"
    # Recorded, and the true comes from an [include]d file: --unset could not
    # reach it, and the global file itself has no line of tuidev's.
    ft_fixture "" yes
    ft_env git config --file "$ft_home/.gitconfig.inc" push.followTags true
    ft_git include.path "$ft_home/.gitconfig.inc"
    out="$(ft_run)" || fail "followTags migration failed (included value)"
    [[ "$(ft_env git config --global --includes --get push.followTags)" == true && "$out" == *"left as it is"* ]] \
        || fail "followTags migration touched an [include]d value: $out"
    pass "followTags migration leaves a changed value, an unrecorded one, an [include]d one and a machine without a manifest alone"

    # Several values, all tuidev's `true` (a plain --unset fails on those):
    # every line goes, and the record with them. A `false` among them makes
    # the key the user's: it stays, and so does nothing of the record.
    ft_fixture true yes
    ft_git --add push.followTags true
    out="$(ft_run)" || fail "followTags migration failed (two values): $out"
    [[ -z "$(ft_env git config --global --no-includes --get-all push.followTags)" && "$out" == *"unset git push.followTags"* ]] \
        || fail "followTags migration left a multi-valued true: $out / $(cat "$ft_home/.gitconfig")"
    ft_recorded && fail "followTags migration kept the record after unsetting both values"
    ft_fixture true yes
    ft_git --add push.followTags false
    out="$(ft_run)" || fail "followTags migration failed (true and false): $out"
    [[ "$(ft_env git config --global --no-includes --get-all push.followTags | paste -sd, -)" == true,false && "$out" == *"left as it is"* ]] \
        || fail "followTags migration touched a key with a value of the user's: $out"
    pass "followTags migration: several values that are all tuidev's go (--unset-all); one of the user's among them keeps them all"

    # The XDG file (~/.config/git/config) beside ~/.gitconfig: git config
    # --global reads only ~/.gitconfig then, so each file is read on its own.
    ft_xdg="$ft_home/.config/git/config"
    ft_fixture "" yes
    mkdir -p "$(dirname "$ft_xdg")"; ft_env git config --file "$ft_xdg" push.followTags true
    out="$(ft_run)" || fail "followTags migration failed (XDG file): $out"
    [[ -z "$(ft_env git config --file "$ft_xdg" --get-all push.followTags)" && "$out" == *"unset git push.followTags in ~/.config/git/config"* ]] \
        || fail "followTags migration missed the key in the XDG file beside ~/.gitconfig: $out"
    { [[ "$(ft_git --get fetch.prune)" == true ]] && ! ft_recorded; } || fail "followTags migration (XDG file): another key changed, or the record stayed"
    # In both files: both go. A false in one keeps that one.
    ft_fixture true yes; mkdir -p "$(dirname "$ft_xdg")"; ft_env git config --file "$ft_xdg" push.followTags true
    out="$(ft_run)" || fail "followTags migration failed (both files): $out"
    [[ -z "$(ft_get)" && -z "$(ft_env git config --file "$ft_xdg" --get-all push.followTags)" ]] || fail "followTags migration (both files): $out"
    ft_fixture true yes; mkdir -p "$(dirname "$ft_xdg")"; ft_env git config --file "$ft_xdg" push.followTags false
    out="$(ft_run)" || fail "followTags migration failed (true and an XDG false): $out"
    [[ -z "$(ft_get)" && "$(ft_env git config --file "$ft_xdg" --get push.followTags)" == false && "$out" == *"~/.config/git/config is not only what tuidev set"* ]] \
        || fail "followTags migration (a false in the XDG file): $out"
    pass "followTags migration: the key in ~/.config/git/config is found beside ~/.gitconfig, each file under the same rule"

    # A failed unset says the command and keeps the record (the migration
    # does not run again; uninstall still knows tuidev set the key). Root
    # writes anyway, so not as root.
    if [[ "$(id -u)" != 0 ]]; then
        ft_fixture "" yes
        mkdir -p "$(dirname "$ft_xdg")"; ft_env git config --file "$ft_xdg" push.followTags true
        chmod 555 "$(dirname "$ft_xdg")"
        out="$(ft_run)" || { chmod 755 "$(dirname "$ft_xdg")"; fail "followTags migration failed (a file it cannot write): $out"; }
        chmod 755 "$(dirname "$ft_xdg")"
        [[ "$out" == *"could not unset git push.followTags in ~/.config/git/config: do it yourself with git config --file ~/.config/git/config --unset-all push.followTags"* ]] \
            || fail "followTags migration: a failed unset does not give the command: $out"
        ft_recorded || fail "followTags migration dropped the record of a key it could not unset"
        [[ "$out" != *"a rerun"* ]] || fail "followTags migration still promises a rerun: $out"
        pass "followTags migration: a failed unset gives the command and keeps the record"
    fi
else
    echo "SKIP: followTags migration tests (git not installed)"
fi

# 14o. rebase.updateRefs leaves the global git config only where the manifest
# says tuidev set it and the file still says `true`; the record goes either way.
if command -v git >/dev/null 2>&1; then
    ur_mig="$SCRIPT_DIR/../migrations/202612041300_unset_rebase_updaterefs.sh"
    ur_home="$tmp/ur-home"
    ur_manifest="$ur_home/.config/tuidev/manifest"
    ur_env() { env -u GIT_CONFIG_GLOBAL -u XDG_CONFIG_HOME HOME="$ur_home" GIT_CONFIG_NOSYSTEM=1 "$@"; }
    ur_run() { ur_env TUIDEV_STATE_DIR='' TUIDEV_MANIFEST_FILE='' bash "$ur_mig" 2>&1; }
    ur_git() { ur_env git config --global "$@"; }
    ur_get() { ur_git --get rebase.updateRefs 2>/dev/null || true; }
    # ur_fixture VALUE RECORDED — a global config with rebase.updateRefs VALUE
    # ("" leaves it unset) beside another key tuidev set, and a manifest that
    # records both (RECORDED=yes) or only the other one.
    ur_fixture() {
        rm -rf "$ur_home"; mkdir -p "$ur_home/.config/tuidev"
        ur_git fetch.prune true
        [[ -z "$1" ]] || ur_git rebase.updateRefs "$1"
        printf '# manifest\ngitconfig fetch.prune true\n' > "$ur_manifest"
        [[ "$2" != yes ]] || printf 'gitconfig rebase.updateRefs true\n' >> "$ur_manifest"
        printf 'file %s/.local/bin/notify.sh\n' "$ur_home" >> "$ur_manifest"
    }
    ur_recorded() { grep -qx 'gitconfig rebase.updateRefs true' "$ur_manifest"; }

    # Recorded and still true: unset, said, the record dropped, nothing else.
    ur_fixture true yes
    out="$(DRY_RUN=true ur_run)" || fail "updateRefs migration failed (dry run)"
    [[ "$(ur_get)" == true && "$out" == *"DRY RUN"*"would unset git rebase.updateRefs"* ]] || fail "updateRefs migration: a dry run unset the key or said nothing: $out"
    ur_recorded || fail "updateRefs migration: a dry run dropped the record"
    out="$(ur_run)" || fail "updateRefs migration failed: $out"
    [[ "$(ur_get)" == "" ]] || fail "updateRefs migration left tuidev's rebase.updateRefs set"
    [[ "$out" == *"unset git rebase.updateRefs"* && "$out" == *"git config --global rebase.updateRefs true"* ]] \
        || fail "updateRefs migration did not say what it did and how to get it back: $out"
    ur_recorded && fail "updateRefs migration kept the record of a key it unset"
    [[ "$(ur_git --get fetch.prune)" == true ]] || fail "updateRefs migration touched another key"
    [[ "$(grep -c '' "$ur_manifest")" == 3 && "$(grep -cx 'gitconfig fetch.prune true' "$ur_manifest")" == 1 ]] \
        || fail "updateRefs migration changed other manifest records: $(cat "$ur_manifest")"
    before="$(cat "$ur_home/.gitconfig" "$ur_manifest")"
    out="$(ur_run)" || fail "updateRefs migration not re-runnable"
    [[ -z "$out" && "$(cat "$ur_home/.gitconfig" "$ur_manifest")" == "$before" ]] || fail "updateRefs migration: a rerun changed something: $out"
    pass "updateRefs migration unsets the key tuidev set, says how to get it back, drops the record, idempotently"

    # A value the user changed stays (the record goes: the key is theirs).
    ur_fixture false yes
    out="$(ur_run)" || fail "updateRefs migration failed (changed value)"
    [[ "$(ur_get)" == false && "$out" == *"left as it is"* ]] || fail "updateRefs migration touched a value the user changed: $out"
    ur_recorded && fail "updateRefs migration kept the record of a key the user took over"
    # A true the user set themselves (no record) stays, silently: with the
    # record gone, so does one set after the migration ran.
    ur_fixture true no
    before="$(cat "$ur_home/.gitconfig" "$ur_manifest")"
    out="$(ur_run)" || fail "updateRefs migration failed (no record)"
    [[ -z "$out" && "$(cat "$ur_home/.gitconfig" "$ur_manifest")" == "$before" ]] || fail "updateRefs migration unset a key tuidev never set: $out"
    # The same without a manifest at all.
    rm -f "$ur_manifest"
    out="$(ur_run)" || fail "updateRefs migration failed (no manifest)"
    [[ -z "$out" && "$(ur_get)" == true && ! -e "$ur_manifest" ]] || fail "updateRefs migration acted without a manifest: $out"
    # Recorded, and the true comes from an [include]d file: --unset could not
    # reach it, and the global file itself has no line of tuidev's.
    ur_fixture "" yes
    ur_env git config --file "$ur_home/.gitconfig.inc" rebase.updateRefs true
    ur_git include.path "$ur_home/.gitconfig.inc"
    out="$(ur_run)" || fail "updateRefs migration failed (included value)"
    [[ "$(ur_env git config --global --includes --get rebase.updateRefs)" == true && "$out" == *"left as it is"* ]] \
        || fail "updateRefs migration touched an [include]d value: $out"
    pass "updateRefs migration leaves a changed value, an unrecorded one, an [include]d one and a machine without a manifest alone"
else
    echo "SKIP: updateRefs migration tests (git not installed)"
fi

# ---------------------------------------------------------------------------
# manifest.sh
# ---------------------------------------------------------------------------

# 15. Recording is off until a caller opts in.
tuidev_manifest_record formula ripgrep
[[ ! -f "$TUIDEV_MANIFEST_FILE" ]] || fail "recorded while disabled"
tuidev_manifest_present && fail "manifest should not exist yet"
pass "recording is opt-in"

# 16. DRY_RUN never writes, even when enabled.
tuidev_manifest_enable
DRY_RUN=true tuidev_manifest_record formula ripgrep
[[ ! -f "$TUIDEV_MANIFEST_FILE" ]] || fail "recorded under DRY_RUN"
pass "DRY_RUN records nothing"

# 17. Records land, deduplicate, and read back by kind.
tuidev_manifest_record profile desktop
tuidev_manifest_record formula ripgrep
tuidev_manifest_record formula ripgrep
tuidev_manifest_record formula fd
tuidev_manifest_record cask ghostty
tuidev_manifest_record block tuidev-zshrc "$fake_home/.zshrc"
tuidev_manifest_record dir "$fake_home/.config/nvim"
tuidev_manifest_present || fail "manifest should exist"
got="$(tuidev_manifest_values formula | tr '\n' ' ')"
[[ "$got" == "ripgrep fd " ]] || fail "formula values: '$got'"
[[ "$(tuidev_manifest_values profile)" == "desktop" ]] || fail "profile value"
[[ "$(tuidev_manifest_values cask)" == "ghostty" ]] || fail "cask value"
[[ "$(grep -c . "$TUIDEV_MANIFEST_FILE")" == 9 ]] \
    || fail "line count (3 header + 6 unique records): $(grep -c . "$TUIDEV_MANIFEST_FILE")"
pass "records append, deduplicate, and read back by kind"

# 18. `block` records survive a path containing spaces.
spaced="$tmp/dir with spaces/.zshrc"
tuidev_manifest_record block tuidev-zshrc "$spaced"
record="$(tuidev_manifest_values block | tail -1)"
[[ "${record%% *}" == "tuidev-zshrc" ]] || fail "block id: '${record%% *}'"
[[ "${record#* }" == "$spaced" ]] || fail "block path: '${record#* }'"
pass "block records round-trip paths with spaces"

# 19. tuidev_manifest_has, and comment lines are never returned as values.
tuidev_manifest_has formula ripgrep || fail "has(formula ripgrep) should be true"
tuidev_manifest_has formula nope && fail "has(formula nope) should be false"
tuidev_manifest_values '#' | grep -q . && fail "comments returned as records"
pass "tuidev_manifest_has + comments ignored"

# 20. Reading an absent manifest is empty and quiet, not an error.
[[ -z "$(tuidev_manifest_values formula "$tmp/nonexistent")" ]] || fail "absent file"
pass "absent manifest reads as empty"

echo ""
echo "All migration + manifest lib tests passed."
