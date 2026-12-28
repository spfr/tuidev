#!/bin/bash
# Unit tests for scripts/lib/profile.sh.
# Run: bash scripts/lib/test_profile.sh  -> exit 0 on pass.

set -e
unset XDG_CONFIG_HOME TUIDEV_REPO

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./profile.sh disable=SC1091
. "$SCRIPT_DIR/profile.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# 1. Missing file returns 1 and resets all globals
load_tuidev_profile "$tmp/nope" && fail "missing file should return 1"
[[ "$TUIDEV_PROFILE_NAME" == "" ]] || fail "name should be empty"
[[ "$TUIDEV_PACK_CORE" == false ]] || fail "core should be false"
[[ "$TUIDEV_PROFILE_FOUND" == false ]] || fail "found should be false"
pass "missing file returns 1 + resets globals"

# 2. Full desktop manifest
cat > "$tmp/desktop" <<'EOF'
profile=desktop
core=true
remote=false
sandbox=true
ui=true
extras=false
extra_packs=herdr tmux
installed_at=2026-04-14T12:00:00Z
repo=/tmp/fake-repo
EOF
load_tuidev_profile "$tmp/desktop" || fail "should return 0 on valid file"
[[ "$TUIDEV_PROFILE_NAME" == "desktop" ]] || fail "profile name: $TUIDEV_PROFILE_NAME"
[[ "$TUIDEV_PACK_CORE" == true ]]    || fail "core"
[[ "$TUIDEV_PACK_REMOTE" == false ]] || fail "remote"
[[ "$TUIDEV_PACK_SANDBOX" == true ]] || fail "sandbox"
[[ "$TUIDEV_PACK_UI" == true ]]      || fail "ui"
[[ "$TUIDEV_PACK_EXTRAS" == false ]] || fail "extras"
[[ "$TUIDEV_EXTRA_PACKS" == "herdr tmux" ]] || fail "extra_packs: '$TUIDEV_EXTRA_PACKS'"
[[ "${TUIDEV_EXTRA_PACKS_ARR[0]}" == "herdr" ]] || fail "arr[0]"
[[ "${TUIDEV_EXTRA_PACKS_ARR[1]}" == "tmux" ]] || fail "arr[1]"
[[ "$TUIDEV_PROFILE_INSTALLED_AT" == "2026-04-14T12:00:00Z" ]] || fail "installed_at"
[[ "$TUIDEV_PROFILE_REPO" == "/tmp/fake-repo" ]] || fail "repo"
[[ -z "${TUIDEV_REPO:-}" ]] || fail "a repo= path that doesn't exist must not be exported: $TUIDEV_REPO"
pass "desktop manifest parsed"

# repo= fills an unset TUIDEV_REPO only, so install.sh's own root wins over a
# moved checkout's old path.
printf 'profile=desktop\nrepo=%s\n' "$tmp" > "$tmp/repo-ok"
load_tuidev_profile "$tmp/repo-ok"
[[ "$TUIDEV_REPO" == "$tmp" ]] || fail "existing repo= path exported: '${TUIDEV_REPO:-}'"
TUIDEV_REPO=/somewhere/else
load_tuidev_profile "$tmp/repo-ok"
[[ "$TUIDEV_REPO" == /somewhere/else ]] || fail "an already-set TUIDEV_REPO was overwritten"
unset TUIDEV_REPO
pass "repo= exports TUIDEV_REPO only when unset and the path exists"

# 3. Comma-separated extra_packs
cat > "$tmp/commas" <<'EOF'
profile=desktop
core=true
extra_packs=herdr,tmux,monitoring
EOF
load_tuidev_profile "$tmp/commas"
[[ "${#TUIDEV_EXTRA_PACKS_ARR[@]}" == 3 ]] || fail "comma-separated: got ${#TUIDEV_EXTRA_PACKS_ARR[@]}"
[[ "${TUIDEV_EXTRA_PACKS_ARR[2]}" == "monitoring" ]] || fail "comma[2]"
pass "comma-separated extra_packs"

# 4. Comments and blanks ignored
cat > "$tmp/comments" <<'EOF'
# this is a comment
profile=minimal  # trailing comment

core=true
EOF
load_tuidev_profile "$tmp/comments"
[[ "$TUIDEV_PROFILE_NAME" == "minimal" ]] || fail "comments: '$TUIDEV_PROFILE_NAME'"
[[ "$TUIDEV_PACK_CORE" == true ]] || fail "core after comments"
pass "comments + blanks ignored"

# 5. Quoted values unwrapped
cat > "$tmp/quoted" <<'EOF'
profile="remote"
repo='/path/with spaces/ok'
EOF
load_tuidev_profile "$tmp/quoted"
[[ "$TUIDEV_PROFILE_NAME" == "remote" ]] || fail "quoted profile: '$TUIDEV_PROFILE_NAME'"
[[ "$TUIDEV_PROFILE_REPO" == "/path/with spaces/ok" ]] || fail "quoted repo: '$TUIDEV_PROFILE_REPO'"
pass "quoted values unwrapped"

# 6. tuidev_active_packs returns expected set
load_tuidev_profile "$tmp/desktop"
got="$(tuidev_active_packs | tr '\n' ' ')"
[[ "$got" == "core sandbox ui herdr tmux " ]] || fail "active_packs: '$got'"
pass "tuidev_active_packs"

# 6b. The remote profile implies --pack tmux, once, even when extra_packs predates it.
printf 'profile=remote\ncore=true\nremote=true\nextra_packs=herdr\n' > "$tmp/remote"
load_tuidev_profile "$tmp/remote"
got="$(tuidev_active_packs | tr '\n' ' ')"
[[ "$got" == "core remote herdr tmux " ]] || fail "remote active_packs: '$got'"
printf 'profile=remote\nextra_packs=tmux herdr\n' > "$tmp/remote"
load_tuidev_profile "$tmp/remote"
[[ "$(tuidev_extra_packs | tr '\n' ' ')" == "tmux herdr " ]] || fail "remote tmux listed twice"
load_tuidev_profile "$tmp/comments"
[[ -z "$(tuidev_extra_packs)" ]] || fail "minimal should have no optional packs"
[[ "$(tuidev_extra_packs remote)" == "tmux" ]] || fail "PROFILE argument"
pass "tuidev_extra_packs: remote implies tmux"

# 7. Valid profile check
tuidev_is_valid_profile "desktop" || fail "desktop should be valid"
tuidev_is_valid_profile "nonsense" && fail "nonsense should be invalid"
pass "tuidev_is_valid_profile"

# 8. Legacy key:value syntax tolerated
cat > "$tmp/legacy" <<'EOF'
profile: desktop
core: true
EOF
load_tuidev_profile "$tmp/legacy"
[[ "$TUIDEV_PROFILE_NAME" == "desktop" ]] || fail "legacy profile: '$TUIDEV_PROFILE_NAME'"
[[ "$TUIDEV_PACK_CORE" == true ]] || fail "legacy core"
pass "legacy key:value tolerated"

# 9. tuidev_is_valid_pack
tuidev_is_valid_pack sandbox-container || fail "sandbox-container should be valid"
tuidev_is_valid_pack core && fail "core is a built-in pack, not a --pack name"
pass "tuidev_is_valid_pack"

# 10. tuidev_profile_write round-trips what load_tuidev_profile reads
load_tuidev_profile "$tmp/desktop"
TUIDEV_EXTRA_PACKS="herdr tmux fnm"
tuidev_profile_write "$tmp/written" >/dev/null
load_tuidev_profile "$tmp/written"
[[ "$TUIDEV_PROFILE_NAME" == desktop && "$TUIDEV_PACK_UI" == true && "$TUIDEV_PACK_REMOTE" == false ]] \
    || fail "write round-trip flags"
[[ "$TUIDEV_EXTRA_PACKS" == "herdr tmux fnm" ]] || fail "write round-trip packs: '$TUIDEV_EXTRA_PACKS'"
[[ "$TUIDEV_PROFILE_REPO" == "/tmp/fake-repo" ]] || fail "write round-trip repo"
DRY_RUN=true tuidev_profile_write "$tmp/dry" >/dev/null
[[ ! -e "$tmp/dry" ]] || fail "write under DRY_RUN created a file"
pass "tuidev_profile_write round-trip + dry-run"

# 11. add/remove edit only extra_packs; every other line survives verbatim
printf '# keep me\nprofile=remote\nextra_packs=ai-clis,herdr\nunknown=kept\n' > "$tmp/edit"
tuidev_profile_add_pack hunk "$tmp/edit" || fail "add should report a change"
grep -qx 'extra_packs=ai-clis herdr hunk' "$tmp/edit" || fail "add: $(grep extra_packs "$tmp/edit")"
tuidev_profile_add_pack hunk "$tmp/edit" && fail "second add should report no change"
tuidev_profile_remove_pack herdr "$tmp/edit" || fail "remove should report a change"
grep -qx 'extra_packs=ai-clis hunk' "$tmp/edit" || fail "remove: $(grep extra_packs "$tmp/edit")"
tuidev_profile_remove_pack zellij "$tmp/edit" && fail "removing an absent pack should report no change"
grep -qx '# keep me' "$tmp/edit"   || fail "add/remove dropped a comment line"
grep -qx 'unknown=kept' "$tmp/edit" || fail "add/remove dropped an unknown key"
[[ "$(grep -c '^extra_packs=' "$tmp/edit")" == 1 ]] || fail "duplicate extra_packs lines"
set +e; tuidev_profile_add_pack x "$tmp/missing"; rc=$?; set -e
[[ $rc == 2 ]] || fail "missing profile should return 2, got $rc"
pass "tuidev_profile_add_pack / remove_pack are surgical"

# 12. Bundles: valid lists, map helpers, bundles= round-trip (omitted when empty),
#     and surgical add/remove.
[[ "${TUIDEV_VALID_BUNDLES[*]}" == "care guard server shell fleet" ]] \
    || fail "TUIDEV_VALID_BUNDLES: '${TUIDEV_VALID_BUNDLES[*]}'"
[[ "${TUIDEV_PRIMARY_BUNDLES[*]}" == "care guard server shell" ]] \
    || fail "TUIDEV_PRIMARY_BUNDLES: '${TUIDEV_PRIMARY_BUNDLES[*]}'"
for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
    tuidev_is_valid_bundle "$b" || fail "$b should be a valid bundle"
    [[ -n "$(tuidev_bundle_summary "$b")" ]] || fail "missing summary for bundle $b"
    [[ -n "$(tuidev_bundle_packs "$b")" ]] || fail "missing packs for bundle $b"
    [[ -n "$(tuidev_bundle_flags "$b")" ]] || fail "missing flags for bundle $b"
done
tuidev_is_valid_bundle bogus && fail "bogus should not be a valid bundle"
[[ "$(tuidev_bundle_packs care | tr '\n' ' ')" == "monitoring cooling " ]] || fail "care packs"
[[ "$(tuidev_bundle_packs guard | tr '\n' ' ')" == "sandbox secret ai-clis release-age ci " ]] || fail "guard packs"
[[ "$(tuidev_bundle_packs server | tr '\n' ' ')" == "remote sandbox tmux monitoring " ]] || fail "server packs"
[[ "$(tuidev_bundle_packs shell | tr '\n' ' ')" == "core ui " ]] || fail "shell packs"
[[ "$(tuidev_bundle_packs fleet | tr '\n' ' ')" == "monitoring herdr herdr-core orchestration " ]] || fail "fleet packs"
[[ "$(tuidev_bundle_flags care)" == "--pack monitoring --pack cooling" ]] || fail "care flags"
[[ "$(tuidev_bundle_flags guard)" == "--sandbox --pack secret --pack ai-clis --pack release-age --pack ci" ]] || fail "guard flags"
[[ "$(tuidev_bundle_flags server)" == "--remote --sandbox --pack tmux --pack monitoring" ]] || fail "server flags"
[[ "$(tuidev_bundle_flags shell)" == "--core --ui" ]] || fail "shell flags"
[[ "$(tuidev_bundle_flags fleet)" == "--pack monitoring --pack herdr --pack herdr-core --pack orchestration" ]] || fail "fleet flags"

# Empty bundles= is omitted on write.
load_tuidev_profile "$tmp/desktop"
[[ -z "$TUIDEV_BUNDLES" && ${#TUIDEV_BUNDLES_ARR[@]} -eq 0 ]] || fail "bundles should reset to empty"
tuidev_profile_write "$tmp/no-bundles" >/dev/null
! grep -q '^bundles=' "$tmp/no-bundles" || fail "empty bundles= should be omitted"

# Round-trip bundles= (space- and comma-separated).
printf 'profile=custom\ncore=false\nbundles=care,guard\nextra_packs=monitoring cooling\n' > "$tmp/bundles"
load_tuidev_profile "$tmp/bundles"
[[ "$TUIDEV_BUNDLES" == "care guard" && "${#TUIDEV_BUNDLES_ARR[@]}" == 2 ]] || fail "bundles parse: '$TUIDEV_BUNDLES'"
tuidev_profile_write "$tmp/bundles-written" >/dev/null
grep -qx 'bundles=care guard' "$tmp/bundles-written" || fail "bundles not written back"
load_tuidev_profile "$tmp/bundles-written"
[[ "$TUIDEV_BUNDLES" == "care guard" ]] || fail "bundles round-trip"

# Surgical add/remove (omits bundles= line when the last bundle is removed).
printf '# keep me\nprofile=custom\ncore=false\nunknown=kept\n' > "$tmp/bedit"
tuidev_profile_add_bundle care "$tmp/bedit" || fail "add bundle care"
grep -qx 'bundles=care' "$tmp/bedit" || fail "add bundle care line"
tuidev_profile_add_bundle care "$tmp/bedit" && fail "duplicate add bundle should return 1"
tuidev_profile_add_bundle guard "$tmp/bedit" || fail "add bundle guard"
grep -qx 'bundles=care guard' "$tmp/bedit" || fail "add bundle guard line"
tuidev_profile_remove_bundle care "$tmp/bedit" || fail "remove bundle care"
grep -qx 'bundles=guard' "$tmp/bedit" || fail "remove bundle care line"
tuidev_profile_remove_bundle fleet "$tmp/bedit" && fail "removing absent bundle should return 1"
tuidev_profile_remove_bundle guard "$tmp/bedit" || fail "remove last bundle guard"
! grep -q '^bundles=' "$tmp/bedit" || fail "removing last bundle should omit bundles="
grep -qx '# keep me' "$tmp/bedit" || fail "bundle edit dropped comment"
grep -qx 'unknown=kept' "$tmp/bedit" || fail "bundle edit dropped unknown key"
set +e; tuidev_profile_add_bundle care "$tmp/missing"; rc=$?; set -e
[[ $rc == 2 ]] || fail "missing profile for add_bundle should return 2, got $rc"
pass "bundles: arrays, helpers, round-trip (omitted when empty), surgical add/remove"

# secret pack registration.
tuidev_is_valid_pack secret || fail "secret should be a valid pack"
[[ "$(tuidev_pack_tag secret)" == "security" ]] || fail "secret tag should be security"
[[ -n "$(tuidev_pack_summary secret)" && -n "$(tuidev_pack_blurb secret)" ]] || fail "secret summary/blurb missing"
pass "secret pack is registered with security tag, summary, and blurb"

# --profile full names packs that exist, once each, and includes fnm.
tuidev_is_valid_profile full || fail "full is not a valid profile"
seen=" "
for p in $TUIDEV_FULL_PACKS; do
    tuidev_is_valid_pack "$p" || fail "full names an unknown pack: $p"
    case "$seen" in *" $p "*) fail "full names $p twice" ;; esac
    seen+="$p "
done
for p in "${TUIDEV_VALID_PACKS[@]}"; do
    case " $TUIDEV_FULL_PACKS " in *" $p "*) ;; *) fail "full should include every pack, and leaves out $p" ;; esac
done
pass "--profile full: every registered pack (herdr and herdr-core included), each once"

# Every profile and pack has a plain-English summary.
for p in "${TUIDEV_VALID_PROFILES[@]}"; do
    [[ -n "$(tuidev_profile_summary "$p")" ]] || fail "missing tuidev_profile_summary for profile: $p"
done
for p in core remote sandbox ui extras "${TUIDEV_VALID_PACKS[@]}"; do
    [[ -n "$(tuidev_pack_summary "$p")" ]] || fail "missing tuidev_pack_summary for pack: $p"
done
pass "every profile and pack has a summary description"

# tuidev_profile_missing_packs detects packs added to full since an older install.
cat > "$tmp/old-full" <<'EOF'
profile=full
core=true
remote=false
sandbox=true
ui=true
extras=true
extra_packs=ai-clis orchestration monitoring cooling herdr tmux release-age ci
EOF
load_tuidev_profile "$tmp/old-full"
missing="$(tuidev_profile_missing_packs | tr '\n' ' ')"
[[ "$missing" == *"remote"* && "$missing" == *"fnm"* ]] \
    || fail "expected remote and fnm missing from old full profile, got: '$missing'"
cat > "$tmp/new-full" <<EOF
profile=full
core=true
remote=true
sandbox=true
ui=true
extras=true
extra_packs=$TUIDEV_FULL_PACKS
EOF
load_tuidev_profile "$tmp/new-full"
missing="$(tuidev_profile_missing_packs)"
[[ -z "$missing" ]] || fail "complete full profile should report no missing packs, got: '$missing'"
pass "tuidev_profile_missing_packs flags packs newly added to full and stays quiet when complete"

# excluded_packs round-trip, tuidev_profile_missing_packs skips excluded, and pack tags/blurbs.
cat > "$tmp/excl" <<EOF
profile=full
core=true
remote=true
sandbox=true
ui=true
extras=true
extra_packs=$(printf ' %s ' "$TUIDEV_FULL_PACKS" | sed 's/ herdr / /; s/^ //; s/ $//')
excluded_packs=herdr
EOF
load_tuidev_profile "$tmp/excl"
[[ "$TUIDEV_EXCLUDED_PACKS" == "herdr" && "${TUIDEV_EXCLUDED_PACKS_ARR[0]}" == "herdr" ]] || fail "excluded_packs load"
missing="$(tuidev_profile_missing_packs)"
[[ -z "$missing" ]] || fail "excluded pack should not be reported missing, got: '$missing'"
tuidev_profile_write "$tmp/excl-written" >/dev/null
grep -qx 'excluded_packs=herdr' "$tmp/excl-written" || fail "excluded_packs not written back"
if ! tuidev_is_excludable_pack herdr || ! tuidev_is_excludable_pack remote; then
    fail "herdr/remote should be excludable"
fi
if tuidev_is_excludable_pack core || tuidev_is_excludable_pack bogus; then
    fail "core/bogus should not be excludable"
fi
for p in core remote sandbox ui extras "${TUIDEV_VALID_PACKS[@]}"; do
    [[ -n "$(tuidev_pack_tag "$p")" && -n "$(tuidev_pack_blurb "$p")" ]] || fail "missing tag/blurb for $p"
done
pass "excluded_packs round-trip, missing-pack skip, excludable check, and pack tags/blurbs"

# Every list derived from the profile leaves excluded packs out: remote's
# implied tmux, an excluded pack still in extra_packs, an excluded built-in.
cat > "$tmp/excl-remote" <<'EOF'
profile=remote
core=true
remote=true
sandbox=true
ui=false
extras=false
extra_packs=ai-clis
excluded_packs=tmux
EOF
load_tuidev_profile "$tmp/excl-remote"
[[ "$(tuidev_extra_packs | tr '\n' ' ')" == "ai-clis " ]] || fail "remote --without tmux still derives tmux: $(tuidev_extra_packs | tr '\n' ' ')"
[[ "$(tuidev_active_packs | tr '\n' ' ')" == "core remote sandbox ai-clis " ]] || fail "active packs with tmux excluded: $(tuidev_active_packs | tr '\n' ' ')"
cat > "$tmp/excl-full" <<'EOF'
profile=full
core=true
remote=true
sandbox=true
ui=true
extras=true
extra_packs=herdr tmux
excluded_packs=ui herdr
EOF
load_tuidev_profile "$tmp/excl-full"
[[ "$(tuidev_active_packs | tr '\n' ' ')" == "core remote sandbox extras tmux " ]] || fail "excluded ui/herdr listed: $(tuidev_active_packs | tr '\n' ' ')"
if ! tuidev_is_excluded ui || ! tuidev_is_excluded herdr || tuidev_is_excluded tmux || tuidev_is_excluded ""; then
    fail "tuidev_is_excluded"
fi
[[ "$(tuidev_pack_blurb herdr-core)" == *"monitoring pack"* ]] || fail "herdr-core blurb names the wrong dependency: $(tuidev_pack_blurb herdr-core)"
pass "tuidev_extra_packs / tuidev_active_packs skip excluded packs (remote's tmux too)"

# suggest_key (--suggest-key): right or tab is read and written back in its
# place; no line or an unknown value reads as none (right, the default) and
# writes no line; a missing file and the next load reset it; an edit of
# extra_packs keeps the line.
if ! tuidev_is_valid_suggest_key right || ! tuidev_is_valid_suggest_key tab; then fail "right/tab should be valid suggest keys"; fi
for v in "" Tab TAB left "tab right" bogus; do
    if tuidev_is_valid_suggest_key "$v"; then fail "'$v' should not be a valid suggest key"; fi
done
for v in tab right; do
    printf 'profile=desktop\ncore=true\nextra_packs=tmux\nexcluded_packs=herdr\nsuggest_key=%s\nrepo=/tmp/fake-repo\n' "$v" > "$tmp/sk"
    load_tuidev_profile "$tmp/sk"
    [[ "$TUIDEV_PROFILE_SUGGEST_KEY" == "$v" ]] || fail "suggest_key=$v read as '$TUIDEV_PROFILE_SUGGEST_KEY'"
    tuidev_profile_write "$tmp/sk-written" >/dev/null
    [[ "$(grep -n '^suggest_key=' "$tmp/sk-written")" == "9:suggest_key=$v" ]] \
        || fail "suggest_key=$v not written back after excluded_packs: $(cat "$tmp/sk-written")"
done
tuidev_profile_remove_pack tmux "$tmp/sk" || fail "remove should report a change"
tuidev_profile_add_pack hunk "$tmp/sk" || fail "add should report a change"
grep -qx 'suggest_key=right' "$tmp/sk" || fail "an extra_packs edit dropped suggest_key: $(cat "$tmp/sk")"
for v in bogus TAB ""; do
    printf 'profile=desktop\ncore=true\nsuggest_key=%s\n' "$v" > "$tmp/sk"
    load_tuidev_profile "$tmp/sk"
    [[ -z "$TUIDEV_PROFILE_SUGGEST_KEY" ]] || fail "suggest_key='$v' should read as none, got '$TUIDEV_PROFILE_SUGGEST_KEY'"
    tuidev_profile_write "$tmp/sk-written" >/dev/null
    ! grep -q '^suggest_key=' "$tmp/sk-written" || fail "an unknown suggest_key was written back: $(cat "$tmp/sk-written")"
done
printf 'profile=desktop\nsuggest_key=tab\n' > "$tmp/sk"; load_tuidev_profile "$tmp/sk"
load_tuidev_profile "$tmp/desktop"
[[ -z "$TUIDEV_PROFILE_SUGGEST_KEY" ]] || fail "a profile without suggest_key kept the last one loaded"
TUIDEV_PROFILE_SUGGEST_KEY=tab
load_tuidev_profile "$tmp/does-not-exist" && fail "a missing profile loaded"
[[ -z "$TUIDEV_PROFILE_SUGGEST_KEY" ]] || fail "a missing profile left suggest_key set"
pass "suggest_key: right/tab round-trip in place, unknown or absent reads as none and writes no line, pack edits keep it"

echo ""
echo "All profile-lib tests passed."
