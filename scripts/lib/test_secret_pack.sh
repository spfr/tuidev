#!/bin/bash
# Unit tests for scripts/install/packs/secret.sh.
# Run: bash scripts/lib/test_secret_pack.sh  -> exit 0 on pass (also under /bin/bash).

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PACK="$REPO_DIR/scripts/install/packs/secret.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-secret-pack.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home"
export TUIDEV_STATE_DIR="$tmp/state"
mkdir -p "$HOME" "$TUIDEV_STATE_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME

# 1. Sourcing defines secret_install and secret_check without side effects.
# shellcheck source=../install/packs/secret.sh disable=SC1091
. "$PACK"
declare -F secret_install >/dev/null || fail "secret_install not defined"
declare -F secret_check >/dev/null || fail "secret_check not defined"
[[ ! -e "$HOME/.local/bin/secret" ]] || fail "sourcing secret.sh must not install anything"
pass "sourcing defines secret_install and secret_check without side effects"

# 2. secret_check returns 1 when secret is absent from PATH.
if PATH="/usr/bin:/bin" secret_check; then
    fail "secret_check should fail when secret is not on PATH"
fi
pass "secret_check returns 1 when absent"

# 3. DRY_RUN installs nothing.
DRY_RUN=true secret_install >/dev/null
[[ ! -e "$HOME/.local/bin/secret" ]] || fail "DRY_RUN must not create ~/.local/bin/secret"
pass "DRY_RUN writes nothing"

# 4. Real install copies bin/secret with mode 0755 and records manifest entry.
export DRY_RUN=false
tuidev_manifest_enable
secret_install >/dev/null
[[ -f "$HOME/.local/bin/secret" && -x "$HOME/.local/bin/secret" ]] || fail "$HOME/.local/bin/secret not installed or not executable"
cmp -s "$REPO_DIR/bin/secret" "$HOME/.local/bin/secret" || fail "installed secret differs from bin/secret"
mode="$(file_mode "$HOME/.local/bin/secret")"
[[ "$mode" == "755" || "$mode" == "0755" ]] || fail "expected mode 755, got $mode"
tuidev_manifest_has file "$HOME/.local/bin/secret" || fail "manifest missing file record for ~/.local/bin/secret"
pass "secret_install installs bin/secret (0755) and records it in manifest"

# 5. secret_check returns 0 when ~/.local/bin is on PATH.
PATH="$HOME/.local/bin:/usr/bin:/bin" secret_check || fail "secret_check should succeed when secret is on PATH"
pass "secret_check returns 0 when present"

# 6. Idempotent re-run succeeds without modifying content.
secret_install >/dev/null
cmp -s "$REPO_DIR/bin/secret" "$HOME/.local/bin/secret" || fail "re-run altered secret"
pass "secret_install is idempotent"

# 7. Missing bin/secret warns and returns 0 (never exits).
fake="$tmp/fake-repo"
mkdir -p "$fake/scripts/install/packs" "$fake/scripts/lib"
cp "$REPO_DIR/scripts/install/packs/secret.sh" "$fake/scripts/install/packs/"
cp "$REPO_DIR/scripts/lib/"*.sh "$fake/scripts/lib/"
out="$(HOME="$tmp/home2" bash "$fake/scripts/install/packs/secret.sh" 2>&1)" || fail "missing bin/secret must return 0"
[[ "$out" == *"bin/secret is missing"* && ! -e "$tmp/home2/.local/bin/secret" ]] || fail "missing bin/secret output: $out"
pass "missing bin/secret warns and returns 0"

echo ""
echo "All secret pack tests passed."
