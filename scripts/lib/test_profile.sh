#!/bin/bash
# Unit tests for scripts/lib/profile.sh (v4).
# Run: bash scripts/lib/test_profile.sh  -> exit 0 on pass (also /bin/bash).

set -e
unset XDG_CONFIG_HOME TUIDEV_REPO

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./profile.sh disable=SC1091
. "$SCRIPT_DIR/profile.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# 1. Missing file returns 1 and resets all globals.
load_tuidev_profile "$tmp/nope" && fail "missing file should return 1"
[[ "$TUIDEV_PROFILE_VERSION" == "" ]] || fail "version should be empty"
[[ "$TUIDEV_BUNDLES" == "" && ${#TUIDEV_BUNDLES_ARR[@]} -eq 0 ]] || fail "bundles should be empty"
[[ "$TUIDEV_PACKS" == "" && ${#TUIDEV_PACKS_ARR[@]} -eq 0 ]] || fail "packs should be empty"
[[ "$TUIDEV_EXCLUDED_PACKS" == "" && ${#TUIDEV_EXCLUDED_PACKS_ARR[@]} -eq 0 ]] || fail "excluded should be empty"
[[ "$TUIDEV_PROFILE_SUGGEST_KEY" == "" ]] || fail "suggest_key should be empty"
[[ "$TUIDEV_PROFILE_FOUND" == false ]] || fail "found should be false"
pass "missing file returns 1 + resets globals"

# 2. Full v4 manifest.
cat > "$tmp/v4" <<'EOF'
version=4
bundles=care guard
packs=monitoring cooling sandbox secret ai-clis release-age ci
excluded_packs=cooling
suggest_key=tab
installed_at=2026-12-28T00:00:00Z
repo=/tmp/fake-repo
EOF
load_tuidev_profile "$tmp/v4" || fail "should return 0 on valid file"
[[ "$TUIDEV_PROFILE_VERSION" == "4" ]] || fail "version: $TUIDEV_PROFILE_VERSION"
[[ "$TUIDEV_BUNDLES" == "care guard" ]] || fail "bundles: '$TUIDEV_BUNDLES'"
[[ "${TUIDEV_BUNDLES_ARR[0]}" == "care" && "${TUIDEV_BUNDLES_ARR[1]}" == "guard" ]] || fail "bundles arr"
[[ "$TUIDEV_PACKS" == "monitoring cooling sandbox secret ai-clis release-age ci" ]] || fail "packs: '$TUIDEV_PACKS'"
[[ "${#TUIDEV_PACKS_ARR[@]}" == 7 ]] || fail "packs arr len: ${#TUIDEV_PACKS_ARR[@]}"
[[ "$TUIDEV_EXCLUDED_PACKS" == "cooling" && "${TUIDEV_EXCLUDED_PACKS_ARR[0]}" == "cooling" ]] || fail "excluded_packs"
[[ "$TUIDEV_PROFILE_SUGGEST_KEY" == "tab" ]] || fail "suggest_key: $TUIDEV_PROFILE_SUGGEST_KEY"
[[ "$TUIDEV_PROFILE_INSTALLED_AT" == "2026-12-28T00:00:00Z" ]] || fail "installed_at"
[[ "$TUIDEV_PROFILE_REPO" == "/tmp/fake-repo" ]] || fail "repo"
[[ -z "${TUIDEV_REPO:-}" ]] || fail "non-existent repo= must not be exported"
pass "v4 manifest parsed"

# 3. repo= exports TUIDEV_REPO only when unset and directory exists.
printf 'version=4\nrepo=%s\n' "$tmp" > "$tmp/repo-ok"
load_tuidev_profile "$tmp/repo-ok"
[[ "$TUIDEV_REPO" == "$tmp" ]] || fail "existing repo= path exported: '${TUIDEV_REPO:-}'"
TUIDEV_REPO=/somewhere/else
load_tuidev_profile "$tmp/repo-ok"
[[ "$TUIDEV_REPO" == /somewhere/else ]] || fail "already-set TUIDEV_REPO overwritten"
unset TUIDEV_REPO
pass "repo= exports TUIDEV_REPO only when unset and path exists"

# 4. Comma-separated packs, comments, blanks, quoted values.
cat > "$tmp/commas" <<'EOF'
# comment
version="4"  # inline comment

bundles='care,shell'
packs=monitoring,core,ui
EOF
load_tuidev_profile "$tmp/commas"
[[ "$TUIDEV_PROFILE_VERSION" == "4" ]] || fail "quoted version"
[[ "$TUIDEV_BUNDLES" == "care shell" && "${#TUIDEV_BUNDLES_ARR[@]}" == 2 ]] || fail "comma bundles"
[[ "${#TUIDEV_PACKS_ARR[@]}" == 3 && "${TUIDEV_PACKS_ARR[2]}" == "ui" ]] || fail "comma packs"
pass "comma-separated lists, comments, blanks, and quotes handled"

# 5. tuidev_active_packs, tuidev_has_pack, and tuidev_is_excluded.
load_tuidev_profile "$tmp/v4"
got="$(tuidev_active_packs | tr '\n' ' ')"
[[ "$got" == "monitoring sandbox secret ai-clis release-age ci " ]] || fail "active_packs: '$got'"
tuidev_has_pack monitoring || fail "monitoring should be active"
tuidev_has_pack cooling && fail "excluded cooling must not be active"
tuidev_has_pack tmux && fail "absent tmux must not be active"
tuidev_is_excluded cooling || fail "cooling should be excluded"
tuidev_is_excluded monitoring && fail "monitoring should not be excluded"
tuidev_is_excluded "" && fail "empty string should not be excluded"
pass "tuidev_active_packs, tuidev_has_pack, tuidev_is_excluded"

# 6. All 13 packs and 4 bundles match the v4 contract.
[[ "${TUIDEV_VALID_PACKS[*]}" == "monitoring cooling sandbox secret ai-clis release-age ci sandbox-container remote tmux core ui fnm" ]] \
    || fail "TUIDEV_VALID_PACKS mismatch: ${TUIDEV_VALID_PACKS[*]}"
[[ "${#TUIDEV_VALID_PACKS[@]}" == 13 ]] || fail "expected 13 packs"
[[ "${TUIDEV_VALID_BUNDLES[*]}" == "care guard server shell" ]] || fail "TUIDEV_VALID_BUNDLES mismatch"
[[ "${TUIDEV_PRIMARY_BUNDLES[*]}" == "care guard server shell" ]] || fail "TUIDEV_PRIMARY_BUNDLES mismatch"

for p in "${TUIDEV_VALID_PACKS[@]}"; do
    tuidev_is_valid_pack "$p" || fail "$p should be valid"
    tuidev_is_excludable_pack "$p" || fail "$p should be excludable"
    [[ -n "$(tuidev_pack_summary "$p")" ]] || fail "missing summary for $p"
    [[ -n "$(tuidev_pack_tag "$p")" ]] || fail "missing tag for $p"
    [[ -n "$(tuidev_pack_blurb "$p")" ]] || fail "missing blurb for $p"
done
tuidev_is_valid_pack herdr && fail "herdr was dropped"
tuidev_is_valid_pack extras && fail "extras was dropped"
tuidev_is_excludable_pack bogus && fail "bogus should not be excludable"
[[ "$(tuidev_pack_tag secret)" == "security" ]] || fail "secret tag"
pass "13 packs validated with summaries, tags, and blurbs"

# 7. Bundle metadata, packs, and flags.
for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
    tuidev_is_valid_bundle "$b" || fail "$b should be valid"
    [[ -n "$(tuidev_bundle_summary "$b")" ]] || fail "missing summary for bundle $b"
    [[ -n "$(tuidev_bundle_packs "$b")" ]] || fail "missing packs for bundle $b"
    [[ -n "$(tuidev_bundle_flags "$b")" ]] || fail "missing flags for bundle $b"
done
tuidev_is_valid_bundle fleet && fail "fleet was dropped"
[[ "$(tuidev_bundle_packs care | tr '\n' ' ')" == "monitoring cooling " ]] || fail "care packs"
[[ "$(tuidev_bundle_packs guard | tr '\n' ' ')" == "sandbox secret ai-clis release-age ci " ]] || fail "guard packs"
[[ "$(tuidev_bundle_packs server | tr '\n' ' ')" == "remote sandbox tmux monitoring " ]] || fail "server packs"
[[ "$(tuidev_bundle_packs shell | tr '\n' ' ')" == "core ui fnm " ]] || fail "shell packs"
[[ "$(tuidev_bundle_flags care)" == "--pack monitoring --pack cooling" ]] || fail "care flags"
[[ "$(tuidev_bundle_flags guard)" == "--pack sandbox --pack secret --pack ai-clis --pack release-age --pack ci" ]] || fail "guard flags"
[[ "$(tuidev_bundle_flags server)" == "--pack remote --pack sandbox --pack tmux --pack monitoring" ]] || fail "server flags"
[[ "$(tuidev_bundle_flags shell)" == "--pack core --pack ui --pack fnm" ]] || fail "shell flags"
pass "4 bundles match v4 contract"

# 8. tuidev_profile_write round-trips cleanly and omits empty optional fields.
load_tuidev_profile "$tmp/v4"
TUIDEV_PACKS="core ui fnm"
TUIDEV_BUNDLES=""
TUIDEV_EXCLUDED_PACKS=""
TUIDEV_PROFILE_SUGGEST_KEY=""
tuidev_profile_write "$tmp/written" >/dev/null
grep -qx 'version=4' "$tmp/written" || fail "missing version=4"
grep -qx 'packs=core ui fnm' "$tmp/written" || fail "missing packs="
! grep -q '^bundles=' "$tmp/written" || fail "empty bundles= should be omitted"
! grep -q '^excluded_packs=' "$tmp/written" || fail "empty excluded_packs= should be omitted"
! grep -q '^suggest_key=' "$tmp/written" || fail "empty suggest_key= should be omitted"
DRY_RUN=true tuidev_profile_write "$tmp/dry" >/dev/null
[[ ! -e "$tmp/dry" ]] || fail "DRY_RUN wrote file"
pass "tuidev_profile_write round-trip and DRY_RUN"

# 9. Surgical add/remove for packs and bundles.
printf '# keep me\nversion=4\npacks=ai-clis,tmux\nunknown=kept\n' > "$tmp/edit"
tuidev_profile_add_pack fnm "$tmp/edit" || fail "add fnm"
grep -qx 'packs=ai-clis tmux fnm' "$tmp/edit" || fail "add fnm line"
tuidev_profile_add_pack fnm "$tmp/edit" && fail "duplicate add fnm should return 1"
tuidev_profile_remove_pack tmux "$tmp/edit" || fail "remove tmux"
grep -qx 'packs=ai-clis fnm' "$tmp/edit" || fail "remove tmux line"
tuidev_profile_remove_pack core "$tmp/edit" && fail "remove absent should return 1"
tuidev_profile_add_bundle care "$tmp/edit" || fail "add bundle care"
grep -qx 'bundles=care' "$tmp/edit" || fail "add bundle care line"
tuidev_profile_add_bundle care "$tmp/edit" && fail "duplicate add bundle should return 1"
tuidev_profile_add_bundle guard "$tmp/edit" || fail "add bundle guard"
grep -qx 'bundles=care guard' "$tmp/edit" || fail "add bundle guard line"
tuidev_profile_remove_bundle care "$tmp/edit" || fail "remove bundle care"
grep -qx 'bundles=guard' "$tmp/edit" || fail "remove bundle care line"
tuidev_profile_remove_bundle shell "$tmp/edit" && fail "remove absent bundle should return 1"
tuidev_profile_remove_bundle guard "$tmp/edit" || fail "remove last bundle"
! grep -q '^bundles=' "$tmp/edit" || fail "last bundle removed should omit bundles="
grep -qx '# keep me' "$tmp/edit" || fail "dropped comment"
grep -qx 'unknown=kept' "$tmp/edit" || fail "dropped unknown key"
set +e; tuidev_profile_add_pack x "$tmp/missing"; rc=$?; set -e
[[ $rc == 2 ]] || fail "missing profile should return 2, got $rc"
set +e; tuidev_profile_add_bundle care "$tmp/missing"; rc=$?; set -e
[[ $rc == 2 ]] || fail "missing profile for add_bundle should return 2, got $rc"
pass "surgical add/remove for packs and bundles"

# 10. suggest_key validation and round-trip.
tuidev_is_valid_suggest_key right || fail "right valid"
tuidev_is_valid_suggest_key tab || fail "tab valid"
for v in "" Tab TAB left "tab right" bogus; do
    tuidev_is_valid_suggest_key "$v" && fail "'$v' should be invalid"
done
printf 'version=4\npacks=core\nsuggest_key=bogus\n' > "$tmp/sk"
load_tuidev_profile "$tmp/sk"
[[ -z "$TUIDEV_PROFILE_SUGGEST_KEY" ]] || fail "invalid suggest_key should reset"
tuidev_profile_write "$tmp/sk-out" >/dev/null
! grep -q '^suggest_key=' "$tmp/sk-out" || fail "invalid suggest_key written back"
pass "suggest_key validation"

echo ""
echo "All profile-lib tests passed."
