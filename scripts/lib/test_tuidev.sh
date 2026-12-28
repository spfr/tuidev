#!/bin/bash
# Tests for bin/tuidev: how it finds tuidev's files, the version comparison,
# the once-a-day update check (against a stub curl), the one notification per
# release, whatsnew, the palette rows, and `update` in its modes including
# --ask and --rollback. Nothing is fetched: curl, update.sh and notify.sh are
# stubs, and HOME is a throwaway directory.
# Run: bash scripts/lib/test_tuidev.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016  # `a && b || fail` checks; stub code in single quotes on purpose

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
TUIDEV="$REPO_DIR/bin/tuidev"
SH="$BASH"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-cli.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home"
export TUIDEV_STATE_DIR="$HOME/.config/tuidev" XDG_CACHE_HOME="$HOME/.cache" TUIDEV_HOME="$HOME/.local/share/tuidev"
export TUIDEV_RELEASE_URL="https://example.invalid/releases"
export TUIDEV_NOW=1000000
unset TUIDEV_REPO TUIDEV_UPDATE_CHECK XDG_CONFIG_HOME XDG_DATA_HOME HERDR_ENV
CACHE="$XDG_CACHE_HOME/tuidev"
BIN="$tmp/bin"
mkdir -p "$HOME/.local/bin" "$BIN"
CALLS="$tmp/calls"        # one line per curl / notify / update.sh call

# A curl that prints $CURL_OUT (the redirect URL -w would print) or fails.
cat > "$BIN/curl" <<'EOF'
#!/bin/bash
echo "curl $*" >> "$CALLS"
[[ -z "${CURL_SLEEP:-}" ]] || sleep "$CURL_SLEEP"
[[ "${CURL_RC:-0}" == 0 ]] || exit "$CURL_RC"
printf '%s' "${CURL_OUT:-}"
EOF
chmod +x "$BIN/curl"
export CALLS
# Only the stubs and the system basics: no real agents, herdr, secret or fzf.
export PATH="$BIN:/usr/bin:/bin"
tuidev() { "$SH" "$TUIDEV" "$@"; }

# fixture DIR VERSION — a tuidev tree: an installer, a VERSION, a CHANGELOG, a
# themes dir and an update.sh that records its arguments.
fixture() {
    mkdir -p "$1/scripts" "$1/configs/themes/night"
    printf '%s\n' "$2" > "$1/VERSION"
    printf '#!/bin/bash\necho "install.sh $*" >> "$CALLS"\n' > "$1/install.sh"
    printf '#!/bin/bash\necho "update.sh $*" >> "$CALLS"\n' > "$1/scripts/update.sh"
    chmod +x "$1/install.sh" "$1/scripts/update.sh"
}
calls() { cat "$CALLS" 2>/dev/null || true; }
reset() {
    rm -rf "$HOME/.config" "$HOME/.cache" "$HOME/.local/share" "$HOME/.local/bin/notify.sh"
    mkdir -p "$HOME/.local/bin" "$TUIDEV_STATE_DIR"; : > "$CALLS"
    unset TUIDEV_REPO TUIDEV_UPDATE_CHECK CURL_RC CURL_OUT
    export TUIDEV_NOW=1000000
}
cache() { cat "$CACHE/latest" 2>/dev/null || echo none; }
setcache() { mkdir -p "$CACHE"; printf '%s\n' "$1" > "$CACHE/latest"; }
TAG="https://example.invalid/releases/tag"

# --- 1. where tuidev's files are ---------------------------------------------------
reset
fixture "$tmp/clone" 3.0.0; fixture "$tmp/profrepo" 3.1.0; fixture "$tmp/rel/versions/3.2.0" 3.2.0
mkdir -p "$TUIDEV_HOME"; ln -s "$tmp/rel/versions/3.2.0" "$TUIDEV_HOME/current"

out="$(tuidev home 2>&1)" && [[ "$out" == "$tmp/rel/versions/3.2.0" || "$out" == "$TUIDEV_HOME/current" ]] || fail "current: $out"
printf 'profile=x\nrepo=%s\n' "$tmp/profrepo" > "$TUIDEV_STATE_DIR/profile"
[[ "$(tuidev home)" == "$tmp/profrepo" ]] || fail "repo= in the profile: $(tuidev home)"
[[ "$(TUIDEV_REPO="$tmp/clone" tuidev home)" == "$tmp/clone" ]] || fail "TUIDEV_REPO beats the profile"
# A recorded path that is not (any more) a tuidev tree falls to the unpacked release.
printf 'repo=%s\n' "$tmp/gone" > "$TUIDEV_STATE_DIR/profile"
[[ "$(tuidev home)" == "$TUIDEV_HOME/current" ]] || fail "stale repo=: $(tuidev home)"
[[ "$(TUIDEV_REPO="$tmp/gone" tuidev home)" == "$TUIDEV_HOME/current" ]] || fail "stale TUIDEV_REPO"
rm "$TUIDEV_HOME/current"
rc=0; err="$(tuidev home 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"not on this machine any more"* && "$err" == *"get.sh"* ]] || fail "no repo at all: rc=$rc $err"
rc=0; tuidev update >/dev/null 2>&1 || rc=$?; [[ "$rc" == 1 ]] || fail "update with no repo: rc=$rc"
pass "repo discovery: TUIDEV_REPO, repo= in the profile, TUIDEV_HOME/current, then a clear error"

# --- 2. version ----------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.0.0
[[ "$(TUIDEV_REPO="$tmp/clone" tuidev version)" == "tuidev 3.0.0" ]] || fail "version from TUIDEV_REPO"
[[ "$(tuidev version)" == "tuidev unknown" ]] || fail "version with nothing: $(tuidev version)"
echo 2.5.1 > "$TUIDEV_STATE_DIR/version"
[[ "$(tuidev version)" == "tuidev 2.5.1" && "$(tuidev --version)" == "tuidev 2.5.1" && "$(tuidev -V)" == "tuidev 2.5.1" ]] || fail "version from the state file"
echo garbage > "$TUIDEV_STATE_DIR/version"; printf 'repo=%s\n' "$tmp/clone" > "$TUIDEV_STATE_DIR/profile"
[[ "$(tuidev version)" == "tuidev 3.0.0" ]] || fail "a bad state version falls to the repo's VERSION: $(tuidev version)"
# What was last applied (the state file) beats the files' own VERSION; TUIDEV_REPO unset reads no VERSION of its own.
echo 2.5.1 > "$TUIDEV_STATE_DIR/version"
[[ "$(TUIDEV_REPO="$tmp/clone" tuidev version)" == "tuidev 2.5.1" ]] || fail "the state version beats TUIDEV_REPO's VERSION: $(TUIDEV_REPO="$tmp/clone" tuidev version)"
[[ "$(tuidev version)" == "tuidev 2.5.1" ]] || fail "TUIDEV_REPO unset: the state version: $(tuidev version)"
echo garbage > "$TUIDEV_STATE_DIR/version"
[[ "$(TUIDEV_REPO="$tmp/clone" tuidev version)" == "tuidev 3.0.0" ]] || fail "a bad state version falls to TUIDEV_REPO's VERSION"
pass "version: the state file, then TUIDEV_REPO's VERSION, then the recorded repo; garbage ignored"

# --- 3. which is newer: numbers, not text ------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
check() {  # check INSTALLED CACHED WANT-substring
    echo "$1" > "$tmp/clone/VERSION"; setcache "$2 99999999 $TUIDEV_NOW"
    out="$(tuidev latest)"; [[ "$out" == *"$3"* ]] || fail "installed $1, latest $2: wanted '$3', got '$out'"
}
check 3.9.0 3.10.0 "3.10.0 is out; you have 3.9.0"
check 3.10.0 3.9.0 "is up to date"
check 3.9.0 3.9.0 "is up to date"
check 3.9.1 3.9.0 "is up to date"
check 3.9.0 3.9.1 "3.9.1 is out"
check 3.9.0 4.0.0 "4.0.0 is out"
check 3.23.0 3.100.0 "3.100.0 is out"
check 3.9.0 3.08.0 "is up to date"
setcache "- 0 0"; out="$(tuidev latest)"; [[ "$out" == *"no release checked yet"* ]] || fail "no cache: $out"
[[ -z "$(calls)" ]] || fail "plain latest made a request: $(calls)"
setcache "3.9.0 99999999 $(( TUIDEV_NOW - 7200 ))"; out="$(tuidev latest)"; [[ "$out" == *"checked 2h ago"* ]] || fail "age: $out"
pass "latest compares numbers: 3.10.0 > 3.9.0, equal and older are up to date, and plain latest asks nothing"

# --- 4. the check itself ---------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
CURL_OUT="$TAG/v3.25.0" tuidev latest --refresh >/dev/null
[[ "$(cache)" == "3.25.0 1086400 1000000" ]] || fail "success books a day: $(cache)"
[[ "$(calls)" == "curl -q -fsS -o /dev/null -w %{redirect_url} --connect-timeout 10 --max-time 20 $TUIDEV_RELEASE_URL/latest" ]] || fail "the request: $(calls)"
for bad in "$TAG/nightly" "" "$TAG/v3.25" "https://example.invalid/releases/" "$TAG/v3.25.0-rc1"; do
    reset; setcache "3.20.0 5 4"; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
    err="$(CURL_OUT="$bad" tuidev latest --refresh 2>&1 >/dev/null)" || true
    [[ "$err" == *"could not reach"* ]] || fail "garbage redirect '$bad' not reported: $err"
    [[ "$(cache)" == "3.20.0 1003600 4" ]] || fail "garbage redirect '$bad': a retry in an hour, the old answer kept: $(cache)"
done
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
err="$(CURL_RC=6 tuidev latest --refresh 2>&1 >/dev/null)" || true
[[ "$err" == *"could not reach"* && "$(cache)" == "- 1003600 0" ]] || fail "curl failure: $err / $(cache)"
pass "refresh: a good tag books a day, garbage or a failed request books an hour and keeps the old answer"

# --if-due: silent, and no request before NEXT.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
setcache "3.20.0 1000500 900000"
out="$(CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due)"
[[ -z "$out" && -z "$(calls)" && "$(cache)" == "3.20.0 1000500 900000" ]] || fail "--if-due before NEXT: out='$out' calls='$(calls)' cache=$(cache)"
TUIDEV_NOW=1000500 CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due > "$tmp/o"
[[ ! -s "$tmp/o" && "$(cache)" == "3.30.0 1086900 1000500" && "$(calls | wc -l | tr -d ' ')" == 1 ]] || fail "--if-due at NEXT: $(cache) $(calls)"
# A failed due check is silent too, and books the retry.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
out="$(CURL_RC=7 tuidev latest --if-due 2>&1)"; [[ -z "$out" && "$(cache)" == "- 1003600 0" ]] || fail "--if-due failing: '$out' $(cache)"
# Two refreshes in a row: the second finds the next check booked (the cache is written before the request).
out="$(tuidev latest --if-due 2>&1)"; [[ "$(calls | wc -l | tr -d ' ')" == 1 ]] || fail "a booked retry still asked again: $(calls)"
pass "--if-due: silent, no request before NEXT, one request after, a failure is booked"

# A cache dir that cannot be written: --if-due asks nothing, --refresh still asks.
if [[ "$(id -u)" == 0 ]]; then
    echo "SKIP: running as root, a chmod 500 cache dir stays writable"
else
    reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
    mkdir -p "$CACHE"; chmod 500 "$CACHE"
    out="$(CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due 2>&1)"
    [[ -z "$out" && -z "$(calls)" ]] || fail "--if-due with an unwritable cache asked: '$out' $(calls)"
    out="$(CURL_OUT="$TAG/v3.30.0" tuidev latest --refresh 2>&1)" || true
    [[ "$(calls | wc -l | tr -d ' ')" == 1 ]] || fail "--refresh with an unwritable cache must still ask: $(calls)"
    chmod 700 "$CACHE"
    pass "an unwritable cache dir: --if-due makes no request, a forced --refresh does"
fi

# One check at a time: a lock file holding when it was taken, stale after 120 s.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
for _ in 1 2 3 4 5 6; do CURL_SLEEP=1 CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1 & done; wait
[[ "$(calls | wc -l | tr -d ' ')" == 1 && "$(cache)" == "3.30.0 1086400 1000000" && ! -e "$CACHE/lock" ]] \
    || fail "six concurrent --if-due: $(calls) / $(cache) / lock: $(ls "$CACHE")"
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
mkdir -p "$CACHE"; echo "$TUIDEV_NOW" > "$CACHE/lock"
CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
[[ -z "$(calls)" && -f "$CACHE/lock" ]] || fail "a fresh lock held by someone else: asked ($(calls)) or removed it"
echo "$(( TUIDEV_NOW - 100 ))" > "$CACHE/lock"
CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
[[ -z "$(calls)" ]] || fail "a lock 100 s old is not stale: $(calls)"
echo "$(( TUIDEV_NOW - 121 ))" > "$CACHE/lock"
CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
[[ "$(calls | wc -l | tr -d ' ')" == 1 && ! -e "$CACHE/lock" && "$(cache)" == "3.30.0 1086400 1000000" ]] || fail "a stale lock was not taken over: $(calls) / $(cache)"
pass "the check lock: six concurrent --if-due make one request; a fresh lock means none; a stale one is taken over"

# Taking over a stale lock: claimed in place (lock.claim beside it), never
# removed first, so it is free for nobody else meanwhile. A claim another
# check holds means this one takes nothing and leaves the lock as it is.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
mkdir -p "$CACHE"; echo "$(( TUIDEV_NOW - 500 ))" > "$CACHE/lock"; echo "$TUIDEV_NOW" > "$CACHE/lock.claim"
CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
[[ -z "$(calls)" && -f "$CACHE/lock.claim" && "$(cat "$CACHE/lock")" == "$(( TUIDEV_NOW - 500 ))" ]] \
    || fail "a stale lock another check is claiming was taken or changed: $(calls) / $(ls -A "$CACHE" 2>&1)"
# A claim whose owner died as well: cleared with its lock once ten times as
# old, and the check after that asks.
echo "$(( TUIDEV_NOW - 1300 ))" > "$CACHE/lock"
CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
[[ -z "$(calls)" && ! -e "$CACHE/lock" && ! -e "$CACHE/lock.claim" ]] || fail "a dead claim's lock was not cleared: $(calls) / $(ls -A "$CACHE")"
CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
[[ "$(calls | wc -l | tr -d ' ')" == 1 && ! -e "$CACHE/lock" ]] || fail "the check after a cleared lock did not ask once: $(calls)"
# Eight checks that find the same stale lock: one request.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
mkdir -p "$CACHE"; echo "$(( TUIDEV_NOW - 500 ))" > "$CACHE/lock"
for _ in 1 2 3 4 5 6 7 8; do CURL_SLEEP=1 CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1 & done; wait
[[ "$(calls | wc -l | tr -d ' ')" == 1 && ! -e "$CACHE/lock" && -z "$(find "$CACHE" -name 'lock.*')" ]] \
    || fail "eight checks taking over one stale lock: $(calls) / $(ls -A "$CACHE")"
# A lock with no time in it belongs to a check between making it and writing
# it: never taken over, however long that takes. One left like that for two
# minutes (the file's own time) is removed, and the next check asks. The
# directory 3.23 and 3.24.0 kept there is treated the same way.
for old in file dir; do
    reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
    mkdir -p "$CACHE"
    if [[ "$old" == file ]]; then : > "$CACHE/lock"; else mkdir "$CACHE/lock"; echo "$(( TUIDEV_NOW - 500 ))" > "$CACHE/lock/at"; fi
    CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
    [[ -z "$(calls)" && -e "$CACHE/lock" ]] || fail "a fresh lock ($old) with no time was taken or removed: $(calls) / $(ls -A "$CACHE")"
    touch -t 202001010000 "$CACHE/lock"
    CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
    [[ -z "$(calls)" && ! -e "$CACHE/lock" ]] || fail "an old lock ($old) with no time was not removed: $(calls) / $(ls -A "$CACHE")"
    CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null 2>&1
    [[ "$(calls | wc -l | tr -d ' ')" == 1 && ! -e "$CACHE/lock" ]] || fail "the check after it ($old) did not ask once: $(calls)"
done
pass "a stale lock: one of several takes it over, in place; another's claim is left alone and a dead one cleared; one with no time, or 3.24.0's directory, is left to its holder and removed once it is old"

# --newer: silent, 0 newer known, 1 the latest is installed, 2 unknown.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
setcache "3.10.0 99999999 1"; rc=0; out="$(tuidev latest --newer 2>&1)" || rc=$?
[[ "$rc" == 0 && -z "$out" ]] || fail "--newer with a newer release: rc=$rc '$out'"
setcache "3.9.0 99999999 1"; rc=0; out="$(tuidev latest --newer 2>&1)" || rc=$?
[[ "$rc" == 1 && -z "$out" ]] || fail "--newer with the latest installed: rc=$rc '$out'"
setcache "3.8.0 99999999 1"; rc=0; tuidev latest --newer >/dev/null 2>&1 || rc=$?
[[ "$rc" == 1 ]] || fail "--newer with an older latest: rc=$rc"
setcache "- 0 0"; rc=0; out="$(tuidev latest --newer 2>&1)" || rc=$?
[[ "$rc" == 2 && -z "$out" && -z "$(calls)" ]] || fail "--newer with no release known: rc=$rc '$out' $(calls)"
setcache "3.9.0 99999999 1"; echo 'garbage' > "$tmp/clone/VERSION"; rc=0; tuidev latest --newer >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "--newer with no installed version known: rc=$rc"
echo 3.9.0 > "$tmp/clone/VERSION"
rc=0; out="$(CURL_OUT="$TAG/v3.30.0" tuidev latest --refresh --newer 2>&1)" || rc=$?
[[ "$rc" == 0 && -z "$out" && "$(cache)" == "3.30.0 1086400 1000000" ]] || fail "--refresh --newer: rc=$rc '$out' $(cache)"
# Offline with a warm cache that says 3.9.0 is the latest: 3, not 1 (the cache says nothing about now).
setcache "3.9.0 99999999 1"; rc=0; CURL_RC=6 tuidev latest --refresh --newer >/dev/null 2>&1 || rc=$?
[[ "$rc" == 3 ]] || fail "--refresh --newer offline with a warm cache: rc=$rc (want 3)"
setcache "3.9.0 99999999 1"; rc=0; CURL_OUT="$TAG/v3.9.0" tuidev latest --refresh --newer >/dev/null 2>&1 || rc=$?
[[ "$rc" == 1 ]] || fail "--refresh --newer answered, the latest installed: rc=$rc"
setcache "3.9.0 99999999 1"; echo off > "$TUIDEV_STATE_DIR/update-check"; rc=0
CURL_OUT="$TAG/v3.9.0" tuidev latest --refresh --newer >/dev/null 2>&1 || rc=$?
rm -f "$TUIDEV_STATE_DIR/update-check"
[[ "$rc" == 3 ]] || fail "--refresh --newer with the check off asked nothing, so knows nothing: rc=$rc"
pass "latest --newer: silent; exit 0 newer known, 1 the latest is installed, 2 unknown, 3 a --refresh had no answer"

# off / on / TUIDEV_UPDATE_CHECK=0
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
out="$(tuidev latest off)"; [[ "$out" == *"update check is off"* && "$(cat "$TUIDEV_STATE_DIR/update-check")" == off ]] || fail "latest off: $out"
CURL_OUT="$TAG/v3.30.0" tuidev latest --refresh >/dev/null; CURL_OUT="$TAG/v3.30.0" tuidev latest --if-due >/dev/null
[[ -z "$(calls)" && "$(cache)" == "- 1086400 0" ]] || fail "off still asked: $(calls) / $(cache)"
out="$(tuidev latest)"; [[ "$out" == *"check is off"* ]] || fail "off is not mentioned: $out"
out="$(tuidev latest on)"; [[ "$out" == *"is on"* && ! -e "$TUIDEV_STATE_DIR/update-check" ]] || fail "latest on: $out"
CURL_OUT="$TAG/v3.30.0" tuidev latest --refresh >/dev/null; [[ "$(cache)" == "3.30.0 1086400 1000000" ]] || fail "on: $(cache)"
: > "$CALLS"; rm -rf "$CACHE"
TUIDEV_UPDATE_CHECK=0 CURL_OUT="$TAG/v3.30.0" tuidev latest --refresh >/dev/null
[[ -z "$(calls)" ]] || fail "TUIDEV_UPDATE_CHECK=0 asked: $(calls)"
pass "off, on and TUIDEV_UPDATE_CHECK=0: no request while off"

rc=0; tuidev latest --bogus >/dev/null 2>&1 || rc=$?; [[ "$rc" == 2 ]] || fail "latest --bogus: rc=$rc"

# --- 5. one notification per release ---------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
printf '#!/bin/bash\necho "notify.sh $*" >> "$CALLS"\n' > "$HOME/.local/bin/notify.sh"; chmod +x "$HOME/.local/bin/notify.sh"
setcache "3.9.0 99999999 1"; tuidev latest --notify
[[ -z "$(calls)" ]] || fail "notified with nothing new: $(calls)"
setcache "3.10.0 99999999 1"; tuidev latest --notify; tuidev latest --notify; tuidev latest --notify
[[ "$(calls | wc -l | tr -d ' ')" == 1 && "$(calls)" == *"notify.sh tuidev 3.10.0 is out (you have 3.9.0)"* ]] || fail "one notify for 3.10.0: $(calls)"
[[ -f "$CACHE/notified.3.10.0" ]] || fail "notified marker"
setcache "3.11.0 99999999 1"; tuidev latest --notify
[[ "$(calls | wc -l | tr -d ' ')" == 2 ]] || fail "a newer release notifies again: $(calls)"
[[ -f "$CACHE/notified.3.11.0" && ! -e "$CACHE/notified.3.10.0" ]] || fail "the older record stays, or the new one is missing: $(ls "$CACHE")"
# A check that still held the older answer does not undo the newer record.
setcache "3.10.0 99999999 1"; tuidev latest --notify; setcache "3.11.0 99999999 1"; tuidev latest --notify
[[ "$(calls | wc -l | tr -d ' ')" == 3 && -f "$CACHE/notified.3.11.0" ]] || fail "an older answer removed the newer record: $(calls) / $(ls "$CACHE")"
# 3.23.0 recorded it in a file: what it told you is not told again, and the file goes.
rm -rf "$CACHE"/notified.*; : > "$CALLS"; echo 3.11.0 > "$CACHE/notified"; tuidev latest --notify
[[ -z "$(calls)" && -f "$CACHE/notified.3.11.0" && ! -e "$CACHE/notified" ]] || fail "3.23.0's record: $(calls) / $(ls "$CACHE")"
# 3.24.0 recorded it as a directory: not told again, and a newer release's record replaces it.
rm -rf "$CACHE"/notified.*; mkdir "$CACHE/notified.3.11.0"; tuidev latest --notify
[[ -z "$(calls)" ]] || fail "3.24.0's record was told again: $(calls)"
setcache "3.11.1 99999999 1"; tuidev latest --notify
[[ "$(calls | wc -l | tr -d ' ')" == 1 && -f "$CACHE/notified.3.11.1" && ! -e "$CACHE/notified.3.11.0" ]] || fail "3.24.0's record was not replaced: $(calls) / $(ls "$CACHE")"
rm "$HOME/.local/bin/notify.sh"; setcache "3.12.0 99999999 1"; tuidev latest --notify
[[ -f "$CACHE/notified.3.12.0" ]] || fail "no notify.sh: still marked"
pass "--notify: once per release version, never for what is installed, quiet without notify.sh"

# Concurrent notifies call notify.sh once; a cache that cannot record it shows nothing.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
printf '#!/bin/bash\nsleep 1\necho "notify.sh $*" >> "$CALLS"\n' > "$HOME/.local/bin/notify.sh"; chmod +x "$HOME/.local/bin/notify.sh"
setcache "3.10.0 99999999 1"
for _ in 1 2 3 4 5 6; do tuidev latest --notify >/dev/null 2>&1 & done; wait
[[ "$(calls | wc -l | tr -d ' ')" == 1 && -f "$CACHE/notified.3.10.0" && "$(find "$CACHE" -name 'notified*' | wc -l | tr -d ' ')" == 1 ]] \
    || fail "three concurrent --notify: $(calls) / $(ls "$CACHE")"
if [[ "$(id -u)" != 0 ]]; then
    : > "$CALLS"; rm -f "$CACHE/notified.3.10.0"; chmod 500 "$CACHE"
    tuidev latest --notify >/dev/null 2>&1
    chmod 700 "$CACHE"
    [[ -z "$(calls)" ]] || fail "--notify with a cache that cannot record it showed something: $(calls)"
fi
rm -f "$HOME/.local/bin/notify.sh"
pass "--notify: concurrent runs notify once; with an unwritable cache nothing is shown"

# --- 6. whatsnew ------------------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.10.0; export TUIDEV_REPO="$tmp/clone"
cat > "$tmp/clone/CHANGELOG.md" <<'EOF'
# Changelog

Preamble that is no section.

## [Unreleased]

- an unreleased thing

## [3.10.0] - 2026-11-01

- ten

## [3.9.0] - 2026-10-01

- nine

## [3.1.0] - 2026-09-01

- one

## [3.0.0] - 2026-08-01

- zero
EOF
out="$(tuidev whatsnew)"
[[ "$out" == *"- ten"* && "$out" != *"nine"* && "$out" != *"unreleased"* && "$out" != *"Preamble"* ]] || fail "whatsnew: $out"
out="$(tuidev whatsnew 3.1.0)"
[[ "$out" == *"- ten"* && "$out" == *"- nine"* && "$out" != *"- one"* && "$out" != *"unreleased"* ]] || fail "whatsnew 3.1.0: $out"
out="$(tuidev whatsnew v3.9.0)"
[[ "$out" == *"- ten"* && "$out" != *"nine"* ]] || fail "whatsnew v3.9.0 (10 > 9): $out"
out="$(tuidev whatsnew 0.1.0)"; [[ "$out" == *"- zero"* && "$out" != *unreleased* ]] || fail "whatsnew from the start: $out"
out="$(tuidev whatsnew 3.10.0)"; [[ -z "$out" ]] || fail "whatsnew from the latest should be empty: $out"
rc=0; tuidev whatsnew nine >/dev/null 2>&1 || rc=$?; [[ "$rc" == 2 ]] || fail "whatsnew with a bad FROM: rc=$rc"
rm "$tmp/clone/CHANGELOG.md"; rc=0; err="$(tuidev whatsnew 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"no CHANGELOG.md"* ]] || fail "no changelog: $rc $err"
pass "whatsnew: the newest section, or all after FROM, numeric order, [Unreleased] skipped"

# --- 7. the palette ----------------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
setcache "3.9.0 99999999 1"
rows="$(tuidev palette --list)"
bad="$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 || $3 !~ /^[01]$/ || $4 == "" { print }')"
[[ -n "$rows" && -z "$bad" ]] || fail "palette rows that are not TITLE<TAB>WHAT<TAB>0|1<TAB>COMMAND: $bad"
[[ "$rows" != *"Update tuidev to"* ]] || fail "an update row with nothing newer"
[[ "$(printf '%s\n' "$rows" | head -1)" == "Check for a new release"$'\t'*$'\t'1$'\t'"tuidev update --ask" ]] \
    || fail "with nothing newer known, the first row asks now and offers the update: $(printf '%s\n' "$rows" | head -1)"
[[ "$rows" == *"Preview an update"*"tuidev update --check"* ]] || fail "the preview row: $rows"
[[ "$rows" == *"Theme: night"* && "$rows" == *"Health check"* ]] || fail "repo rows missing: $rows"
setcache "3.10.0 99999999 1"
rows="$(tuidev palette --list)"
bad="$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 { print }')"; [[ -z "$bad" ]] || fail "rows with an update: $bad"
[[ "$(printf '%s\n' "$rows" | head -1)" == "Update tuidev to 3.10.0"$'\t'*$'\t'1$'\t'"tuidev update --ask" ]] || fail "the update row is first: $(printf '%s\n' "$rows" | head -1)"
printf '#!/bin/bash\n' > "$BIN/agents"; chmod +x "$BIN/agents"
rows="$(tuidev palette --list)"; bad="$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 { print }')"
[[ -z "$bad" && "$rows" == *"Who needs me"* ]] || fail "rows with agents: $bad"
rm "$BIN/agents"
# The phone rows: only with herdr-core installed and an agents that knows `hc`,
# and listing them never runs herdr-core (a client command starts a core).
printf '#!/bin/bash\n# _AGENTS_MODULES="config hc hcmirror"\n' > "$BIN/agents"; chmod +x "$BIN/agents"
rows="$(tuidev palette --list)"; [[ "$rows" != *"Phone:"* ]] || fail "phone rows without herdr-core"
printf '#!/bin/bash\necho ran >> "%s/core.ran"\n' "$tmp" > "$BIN/herdr-core"; chmod +x "$BIN/herdr-core"
rows="$(tuidev palette --list)"
bad="$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 { print }')"
[[ -z "$bad" && "$(printf '%s\n' "$rows" | grep -c '^Phone: ')" == 3 ]] || fail "phone rows: $(printf '%s\n' "$rows" | grep '^Phone:')"
[[ "$rows" == *"Phone: status"$'\t'*$'\t'1$'\t'"agents hc; agents hc ls"$'\n'* && "$rows" == *"Phone: mirrors"$'\t'*$'\t'1$'\t'"agents hc mirror"$'\n'* \
   && "$rows" == *"Phone: start an agent here"$'\t'*$'\t'0$'\t'"agents hc run claude"$'\n'* ]] || fail "phone row commands: $(printf '%s\n' "$rows" | grep '^Phone:')"
[[ ! -e "$tmp/core.ran" ]] || fail "listing the palette ran herdr-core"
printf '#!/bin/bash\n' > "$BIN/agents"
rows="$(tuidev palette --list)"; [[ "$rows" != *"Phone:"* ]] || fail "phone rows with an agents that has no hc"
rm -f "$BIN/agents" "$BIN/herdr-core" "$tmp/core.ran"
# Theme rows only for names like a theme's: a stray directory adds none.
for odd in "Bad Name" "-x" ".hidden" 'a;b' 'Caps' "it's"; do mkdir -p "$tmp/clone/configs/themes/$odd"; done
mkdir -p "$tmp/clone/configs/themes/dark-2_x"
rows="$(tuidev palette --list)"
[[ "$(printf '%s\n' "$rows" | grep -c '^Theme: ')" == 2 && "$rows" == *"Theme: night"* && "$rows" == *"Theme: dark-2_x"* ]] || fail "theme rows: $(printf '%s\n' "$rows" | grep '^Theme: ')"
# The Cheatsheet command survives a repo path with a space and a quote.
weird="$tmp/it's a repo"; fixture "$weird" 3.9.0; mkdir -p "$weird/docs"; : > "$weird/docs/CHEATSHEET.md"
printf '#!/bin/bash\nprintf "%%s" "$1" > "%s/pager.arg"\n' "$tmp" > "$BIN/rec"; chmod +x "$BIN/rec"
rows="$(PAGER=rec TUIDEV_REPO="$weird" tuidev palette --list)"
row="$(printf '%s\n' "$rows" | grep '^Cheatsheet')"; cmd="${row##*$'\t'}"
printf '#!/bin/bash\nexec "%s" "%s" "$@"\n' "$SH" "$TUIDEV" > "$BIN/tuidev"; chmod +x "$BIN/tuidev"
PAGER=rec bash -c "$cmd" || fail "the Cheatsheet command does not run: $cmd"
[[ "$(cat "$tmp/pager.arg")" == "$weird/docs/CHEATSHEET.md" ]] || fail "the pager got '$(cat "$tmp/pager.arg")'"
# tuidev md: a file or stdin to the pager, options in $PAGER kept; glow only at a terminal.
printf '#!/bin/bash\necho GLOW\n' > "$BIN/glow"; chmod +x "$BIN/glow"
printf '# t\n' > "$tmp/t.md"
[[ "$(PAGER='head -n 1' tuidev md "$tmp/t.md")" == "# t" ]] || fail "md FILE: $(PAGER='head -n 1' tuidev md "$tmp/t.md")"
[[ "$(printf 'a\nb\n' | PAGER='head -n 1' tuidev md)" == "a" ]] || fail "md from stdin"
if tuidev md "$tmp/none.md" 2>/dev/null; then fail "md read a missing file"; fi
rm -f "$BIN/glow" "$tmp/t.md"
rm -rf "$weird" "$BIN/rec" "$BIN/tuidev"
# ~/.local/bin is searched even when PATH lacks it (a Herdr server started by launchd),
# and under a minimal system PATH palette --list also finds Homebrew tools without
# breaking custom/isolated PATH behavior.
printf '#!/bin/bash\n' > "$HOME/.local/bin/agents"; chmod +x "$HOME/.local/bin/agents"
rows="$(tuidev palette --list)"; [[ "$rows" == *"Who needs me"* ]] || fail "palette did not look in ~/.local/bin"
rows_min="$(PATH=/usr/bin:/bin:/usr/sbin:/sbin tuidev palette --list)"; [[ "$rows_min" == *"Who needs me"* ]] || fail "palette minimal PATH missed ~/.local/bin"
if [[ -x /opt/homebrew/bin/fzf ]]; then
    out_fzf="$(FZF_DEFAULT_OPTS="--filter=nonexistent_xyz" PATH=/usr/bin:/bin:/usr/sbin:/sbin "$SH" "$TUIDEV" palette </dev/null 2>&1)" \
        || fail "palette minimal PATH failed with fzf: $out_fzf"
    [[ "$out_fzf" != *"Number (enter quits):"* ]] || fail "palette minimal PATH did not find /opt/homebrew/bin/fzf"
fi
rm -f "$HOME/.local/bin/agents"
pass "palette: theme rows only for safe names, a quoted Cheatsheet command, ~/.local/bin and minimal PATH enrichment"
# No repo and nothing else on PATH: nothing to show.
reset; rc=0; err="$(tuidev palette --list 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"nothing to show"* ]] || fail "empty palette: $rc $err"
pass "palette --list: four tab-separated fields per row, the update row only when one is out"

# --- 7b. docs -------------------------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
mkdir -p "$tmp/clone/docs"; : > "$tmp/clone/README.md"
: > "$tmp/clone/docs/profiles.md"; : > "$tmp/clone/docs/QUICK_START_GUIDE.md"
printf '#!/bin/bash\nprintf "%%s" "$1" > "%s/pager.arg"\n' "$tmp" > "$BIN/rec"; chmod +x "$BIN/rec"
out="$(tuidev docs)"
[[ "$out" == "Available docs"* && "$out" == *"readme "* && "$out" == *"profiles "*"docs/profiles.md"* ]] || fail "docs list: $out"
# One column: every description starts where the longest topic ends.
cols="$(printf '%s\n' "$out" | sed 1d | awk '{ print index($0, $2) }' | sort -u | wc -l | tr -d ' ')"
[[ "$cols" == 1 ]] || fail "docs list columns do not line up: $out"
rm -f "$tmp/pager.arg"; PAGER=rec tuidev docs profiles
[[ "$(cat "$tmp/pager.arg")" == "$tmp/clone/docs/profiles.md" ]] || fail "docs profiles: $(cat "$tmp/pager.arg")"
PAGER=rec tuidev docs quick_start_guide
[[ "$(cat "$tmp/pager.arg")" == "$tmp/clone/docs/QUICK_START_GUIDE.md" ]] || fail "docs quick_start_guide: $(cat "$tmp/pager.arg")"
PAGER=rec tuidev docs readme
[[ "$(cat "$tmp/pager.arg")" == "$tmp/clone/README.md" ]] || fail "docs readme: $(cat "$tmp/pager.arg")"
rc=0; err="$(tuidev docs nonesuch 2>&1)" || rc=$?
[[ "$rc" == 2 && "$err" == *"unknown topic 'nonesuch'"* ]] || fail "docs unknown topic: $rc $err"
rc=0; err="$(tuidev docs ../README 2>&1)" || rc=$?
[[ "$rc" == 2 && "$err" == *"unknown topic"* ]] || fail "docs ../ topic: $rc $err"
for h in -h --help; do
    rc=0; out="$(tuidev docs "$h" 2>&1)" || rc=$?
    [[ "$rc" == 0 && "$out" == "usage: tuidev docs"* ]] || fail "docs $h: $rc $out"
done
rows="$(tuidev palette --list)"
row="$(printf '%s\n' "$rows" | grep '^Docs'$'\t')"
[[ -n "$row" && "${row##*$'\t'}" == "tuidev docs" ]] || fail "palette docs row: $row"
bad="$(printf '%s\n' "$rows" | awk -F'\t' 'NF != 4 { print }')"; [[ -z "$bad" ]] || fail "rows with the docs row: $bad"
pass "docs: list, a topic, readme, unknown and ../ exit 2, --help, the palette row"

# --- 7c. every palette row runs a real command ------------------------------------------------------
# With every optional tool "installed" (stubs), each row's command words must resolve: a `tuidev` word
# to a branch of main()'s dispatch, an `agents` word to cli.sh's command table and, where a row names
# one, its sub-command to a branch of that command's function (an option to a mention in lib/agents),
# a `secret` word to a branch of bin/secret.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"; setcache "3.10.0 99999999 1"
printf '#!/bin/bash\n# _AGENTS_MODULES="config hc hcmirror"\n' > "$BIN/agents"
printf '#!/bin/bash\n' > "$BIN/herdr-core"; printf '#!/bin/bash\n' > "$BIN/herdr"; printf '#!/bin/bash\n' > "$BIN/secret"
chmod +x "$BIN/agents" "$BIN/herdr-core" "$BIN/herdr" "$BIN/secret"
rows="$(tuidev palette --list)"
rm -f "$BIN/agents" "$BIN/herdr-core" "$BIN/herdr" "$BIN/secret"
tuidev_words="$(awk '/^main\(\) \{/,/^}/' "$TUIDEV" | sed -n 's/^        \([-a-zA-Z_|]*\)) .*/\1/p' | tr '|' '\n')"
agents_words="$(sed -n '/^        triage)/,/^    esac/p' "$REPO_DIR/lib/agents/cli.sh" | sed -n 's/^        \([-a-zA-Z_|]*\)) .*/\1/p' | tr '|' '\n')"
# fn_has_branch FN WORD — does FN's body (in lib/agents) have a case branch WORD, alone or in an alternation?
# The body goes through a variable: with pipefail, a grep -q that leaves early can kill awk and fail the pipe.
fn_has_branch() {
    local body
    body="$(awk -v fn="$1" '$0 ~ "^" fn "\\(\\) \\{" { on = 1 } on { print } on && /^}/ { exit }' "$REPO_DIR"/lib/agents/*.sh)"
    grep -Eq "^ +([^)\"]*\\|)?$2(\\|[^)]*)?\\)" <<< "$body"
}
# row_ok COMMAND — print what does not resolve and return 1; COMMAND may chain with ; and |
row_ok() {
    local seg w1 w2 w3 bad=0 fnname
    while IFS= read -r seg; do
        read -r w1 w2 w3 _ <<< "$seg"
        case "$w1" in
            tuidev) grep -Fxq -- "$w2" <<< "$tuidev_words" || { echo "tuidev $w2: not in main()'s dispatch"; bad=1; } ;;
            agents)
                [[ -n "$w2" ]] || continue
                grep -Fxq -- "$w2" <<< "$agents_words" || { echo "agents $w2: not in cli.sh's command table"; bad=1; continue; }
                [[ -n "$w3" ]] || continue
                if [[ "$w3" == -* ]]; then
                    grep -rqF -- "$w3" "$REPO_DIR/lib/agents" || { echo "agents $w2 $w3: option not found in lib/agents"; bad=1; }
                else
                    fnname="agents_${w2//-/_}"
                    fn_has_branch "$fnname" "$w3" || { echo "agents $w2 $w3: no branch in $fnname"; bad=1; }
                fi ;;
            secret) grep -Eq "^ +(.*\\|)?$w2(\\|.*)?\\)" "$REPO_DIR/bin/secret" || { echo "secret $w2: no branch in bin/secret"; bad=1; } ;;
            herdr|herdr-core) ;;
            *) echo "unknown program '$w1'"; bad=1 ;;
        esac
    done < <(printf '%s\n' "$1" | tr '|;' '\n')
    return "$bad"
}
# The checker itself must fail on what does not exist.
for nope in "agents frobnicate" "agents mem nonesuch" "tuidev frobnicate" "agents mem; tuidev nonesuch" "secret nonesuch"; do
    if row_ok "$nope" >/dev/null; then fail "row_ok accepted '$nope'"; fi
done
row_ok "agents mem mutes; agents cool cool | tuidev md" >/dev/null || fail "row_ok refused good commands"
[[ -n "$rows" ]] || fail "no palette rows"
bad=""
while IFS=$'\t' read -r title _ _ cmd; do
    out="$(row_ok "$cmd")" || bad="$bad"$'\n'"$title ($cmd): $out"
done <<< "$rows"
[[ -z "$bad" ]] || fail "palette rows that run no real command:$bad"
for want in "Memory" "Memory: muted programs" "Settings in effect" "Settings: edit" "Memory audit" "Tune: all three audits" "Remote status"; do
    [[ "$rows" == "$want"$'\t'* || "$rows" == *$'\n'"$want"$'\t'* ]] || fail "palette row '$want' missing"
done
[[ "$rows" == *$'\t'"agents mem mutes"$'\n'* && "$rows" == *$'\t'"agents config --edit"$'\n'* && "$rows" == *$'\t'"tuidev mem"$'\n'* \
   && "$rows" == *$'\t'"tuidev tune"$'\n'* && "$rows" == *$'\t'"tuidev remote-status"$'\n'* ]] || fail "palette commands: $rows"
[[ "$(uname -s)" != Darwin || ( "$rows" == *$'\t'"agents bar guide"$'\n'* && "$rows" == *$'\t'"tuidev spotlight"$'\n'* && "$rows" == *$'\t'"tuidev spotlight --fix"$'\n'* && "$rows" == *$'\t'"tuidev spotlight pick"$'\n'* ) ]] \
    || fail "macOS palette rows (menu bar guide / spotlight) missing"
# No agents: no agents row.
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
rows="$(tuidev palette --list)"
[[ "$rows" != *$'\t'"agents "* && "$rows" != *$'\t'"agents"$'\n'* ]] || fail "agents rows without agents: $rows"
pass "palette: every row's command resolves to a real tuidev, agents (and its sub-command) or secret command; agents rows only with agents"

# --- 7d. remote-status ----------------------------------------------------------------------------------
# Stubs for uname, launchctl, nc, tailscale, tmux, systemctl and sudo. A sudo that is ever called fails the test.
reset; unset TUIDEV_REPO
SUDOLOG="$tmp/sudo.called"; rm -f "$SUDOLOG"; export SUDOLOG
printf '#!/bin/bash\necho "$*" >> "$SUDOLOG"\nexit 1\n' > "$BIN/sudo"
printf '#!/bin/bash\n[[ -z "${FAKE_OS:-}" ]] || { echo "$FAKE_OS"; exit 0; }\nexec /usr/bin/uname "$@"\n' > "$BIN/uname"
printf '#!/bin/bash\n[[ "$1 $2" == "print-disabled system" ]] || exit 1\nprintf "%%s" "${LAUNCHD_OUT:-}"\n' > "$BIN/launchctl"
printf '#!/bin/bash\nexit "${NC_RC:-1}"\n' > "$BIN/nc"
printf '#!/bin/bash\nfor a in "$@"; do [[ "$a" != "${SYSTEMD_ACTIVE:-none}" ]] || exit 0; done\nexit 3\n' > "$BIN/systemctl"
cat > "$BIN/tailscale" <<'TS'
#!/bin/bash
case "$1" in
    ip) [[ -z "${TS_IP:-}" ]] || echo "$TS_IP" ;;
    status) printf '{\n  "Self": {\n    "Online": %s\n  }\n}\n' "${TS_ONLINE:-false}" ;;
esac
TS
printf '#!/bin/bash\n[[ -n "${TMUX_OUT:-}" ]] || exit 1\nprintf "%%s\\n" "$TMUX_OUT"\n' > "$BIN/tmux"
chmod +x "$BIN/sudo" "$BIN/uname" "$BIN/launchctl" "$BIN/nc" "$BIN/systemctl" "$BIN/tailscale" "$BIN/tmux"
rs() { tuidev remote-status "$@"; }
sshd_on='		"com.openssh.sshd" => enabled'; sshd_off='		"com.openssh.sshd" => disabled'
export FAKE_OS=Darwin
out="$(LAUNCHD_OUT="$sshd_on" NC_RC=0 TS_IP=100.64.0.1 TS_ONLINE=true TMUX_OUT="main: 2 windows" rs)"
[[ "$out" == "Remote Access Status"* && "$out" == *"SSH Server:"* ]] || fail "remote-status header: $out"
[[ "$out" == *"Remote Login: On (launchd; port 22 answers)"* ]] || fail "macOS ssh on: $out"
[[ "$out" == *"  IP: 100.64.0.1"* && "$out" == *"  Online: true"* ]] || fail "tailscale: $out"
[[ "$out" == *"tmux Sessions:"$'\n'"  main: 2 windows"* ]] || fail "tmux sessions: $out"
[[ "$out" != *"needs sudo"* ]] || fail "needs sudo with a known state: $out"
out="$(LAUNCHD_OUT="$sshd_off" NC_RC=1 rs)"
[[ "$out" == *"Remote Login: Off (launchd; port 22 does not answer)"* ]] || fail "macOS ssh off: $out"
[[ "$out" == *"  IP: not connected"* && "$out" == *"  Online: false"* && "$out" == *"no active sessions"* ]] || fail "tailscale down / no tmux sessions: $out"
out="$(LAUNCHD_OUT="" NC_RC=0 rs)"; [[ "$out" == *"Remote Login: On (port 22 answers on this machine)"* && "$out" != *"needs sudo"* ]] || fail "no launchd entry, port answers: $out"
out="$(LAUNCHD_OUT="" NC_RC=1 rs)"
[[ "$out" == *"Remote Login: unknown"*"needs sudo: sudo systemsetup -getremotelogin"* ]] || fail "unknown state names the sudo command: $out"
# Without launchctl or nc on PATH it still answers (bash's /dev/tcp) and never fails.
rm -f "$BIN/launchctl" "$BIN/nc"
rc=0; out="$(rs)" || rc=$?; [[ "$rc" == 0 && "$out" == *"SSH Server:"* ]] || fail "no launchctl/nc: rc=$rc $out"
# Linux
export FAKE_OS=Linux
out="$(SYSTEMD_ACTIVE=sshd rs)"; [[ "$out" == *"SSH: running"* ]] || fail "linux sshd active: $out"
out="$(SYSTEMD_ACTIVE=ssh rs)"; [[ "$out" == *"SSH: running"* ]] || fail "linux ssh active: $out"
out="$(rs)"; [[ "$out" == *"SSH: not running"* ]] || fail "linux ssh down: $out"
# With the stand-ins gone the machine's own tools answer, so each "absent" line is checked only where the tool is absent.
rm -f "$BIN/systemctl"; out="$(rs)"
command -v systemctl >/dev/null 2>&1 || [[ "$out" == *"SSH: unknown (no systemctl)"* ]] || fail "linux without systemctl: $out"
# Tools absent
rm -f "$BIN/tailscale" "$BIN/tmux"
rc=0; out="$(rs)" || rc=$?; [[ "$rc" == 0 ]] || fail "absent tailscale/tmux: rc=$rc $out"
command -v tailscale >/dev/null 2>&1 || [[ "$out" == *"Not installed"* ]] || fail "absent tailscale: $out"
command -v tmux >/dev/null 2>&1 || [[ "$out" == *"tmux not installed"* ]] || fail "absent tmux: $out"
# --help and unknown arguments
rc=0; out="$(rs --help 2>&1)" || rc=$?; [[ "$rc" == 0 && "$out" == "usage: tuidev remote-status"* ]] || fail "--help: $rc $out"
rc=0; out="$(rs -h 2>&1)" || rc=$?; [[ "$rc" == 0 && "$out" == "usage: tuidev remote-status"* ]] || fail "-h: $rc $out"
rc=0; err="$(rs --bogus 2>&1)" || rc=$?; [[ "$rc" == 2 && "$err" == *"unknown argument '--bogus'"* ]] || fail "unknown argument: $rc $err"
[[ ! -e "$SUDOLOG" ]] || fail "remote-status called sudo: $(cat "$SUDOLOG")"
out="$(tuidev help)"; [[ "$out" == *"tuidev remote-status"* ]] || fail "usage does not list remote-status"
unset FAKE_OS; rm -f "$BIN/sudo" "$BIN/uname" "$BIN/launchctl" "$BIN/nc" "$BIN/systemctl" "$BIN/tailscale" "$BIN/tmux"
pass "remote-status: macOS from launchd and the port, Linux from systemctl, Tailscale, tmux; no sudo, --help, exit 2 on an unknown argument"

# --- 8. update ----------------------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
tuidev update; [[ "$(calls)" == "update.sh --self" ]] || fail "update: $(calls)"
: > "$CALLS"; tuidev update --check; [[ "$(calls)" == "update.sh --check" ]] || fail "update --check: $(calls)"
: > "$CALLS"; tuidev update --packages --yes; [[ "$(calls)" == "update.sh --packages --yes" ]] || fail "update --packages --yes: $(calls)"
# --yes and --dry-run alone still mean tuidev itself, never update.sh's menu.
: > "$CALLS"; tuidev update --yes; [[ "$(calls)" == "update.sh --self --yes" ]] || fail "update --yes: $(calls)"
: > "$CALLS"; tuidev update --dry-run -y; [[ "$(calls)" == "update.sh --self --dry-run -y" ]] || fail "update --dry-run -y: $(calls)"
: > "$CALLS"; tuidev install --profile minimal --dry-run; [[ "$(calls)" == "install.sh --profile minimal --dry-run" ]] || fail "install: $(calls)"

# --ask
: > "$CALLS"; setcache "3.9.0 99999999 1"
out="$(CURL_OUT="$TAG/v3.9.0" tuidev update --ask </dev/null)"
[[ "$out" == *"is the latest release"* && "$(calls)" == curl* && "$(calls)" != *update.sh* ]] || fail "--ask with nothing newer: $out / $(calls)"
: > "$CALLS"
out="$(CURL_OUT="$TAG/v3.10.0" tuidev update --ask <<< n)"
[[ "$out" == *"tuidev 3.10.0 is out; you have 3.9.0."* && "$out" == *"Update now? [y/N]"* && "$out" == *"Not updated"* ]] || fail "--ask n: $out"
[[ "$(calls)" != *update.sh* ]] || fail "--ask n ran update.sh: $(calls)"
: > "$CALLS"; out="$(CURL_OUT="$TAG/v3.10.0" tuidev update --ask </dev/null)"
[[ "$out" == *"Not updated"* && "$(calls)" != *update.sh* ]] || fail "--ask with no answer must not update: $out"
: > "$CALLS"; CURL_OUT="$TAG/v3.10.0" tuidev update --ask <<< y >/dev/null
[[ "$(calls)" == *"update.sh --self" ]] || fail "--ask y: $(calls)"
: > "$CALLS"; out="$(CURL_OUT="$TAG/v3.10.0" tuidev update --ask <<< yes)"
[[ "$(calls)" != *update.sh* ]] || fail "--ask 'yes' is not y/Y: $(calls)"
# the check failing: the known answer is used
: > "$CALLS"; setcache "3.10.0 99999999 1"
out="$(CURL_RC=7 tuidev update --ask <<< n 2>&1)"
[[ "$out" == *"could not reach"* && "$out" == *"3.10.0 is out"* ]] || fail "--ask offline: $out"
# Non-login SSH `tuidev update` enriches minimal PATHs while leaving custom PATHs alone.
printf '#!/bin/bash\nprintf "%%s\\n" "$PATH" > "%s/update.path"\n' "$tmp" > "$tmp/clone/scripts/update.sh"
chmod +x "$tmp/clone/scripts/update.sh"
PATH=/usr/bin:/bin:/usr/sbin:/sbin "$SH" "$TUIDEV" update >/dev/null
up_p="$(cat "$tmp/update.path")"
[[ "$up_p" == "$HOME/.local/bin:"*"/usr/bin:/bin:/usr/sbin:/sbin" ]] || fail "update minimal PATH: $up_p"
[[ ! -d /opt/homebrew/bin || ":$up_p:" == *":/opt/homebrew/bin:"* ]] || fail "update minimal PATH missed /opt/homebrew/bin: $up_p"
PATH="/custom/bin:/usr/bin:/bin" "$SH" "$TUIDEV" update >/dev/null
up_p="$(cat "$tmp/update.path")"
[[ "$up_p" == "/custom/bin:/usr/bin:/bin" ]] || fail "update altered custom PATH: $up_p"
rm -f "$tmp/update.path"
fixture "$tmp/clone" 3.9.0
pass "update: no args is --self, flags pass through, --ask asks and only y updates, minimal PATH enriched"

# --rollback
reset
mk_rel() { fixture "$TUIDEV_HOME/versions/$1" "$1"; printf '#!/bin/bash\n' > "$TUIDEV_HOME/versions/$1/get.sh"; }
mk_rel 1.0.0; mk_rel 1.1.0
ln -s versions/1.1.0 "$TUIDEV_HOME/current"; echo 1.0.0 > "$TUIDEV_HOME/previous"
printf 'repo=%s\n' "$TUIDEV_HOME/current" > "$TUIDEV_STATE_DIR/profile"
REAL_LN="$(command -v ln)"
printf '#!/bin/bash\necho "ln $*" >> "$CALLS"\nexec "%s" "$@"\n' "$REAL_LN" > "$BIN/ln"; chmod +x "$BIN/ln"
out="$(tuidev update --rollback)"
rm -f "$BIN/ln"
[[ "$out" == *"back on 1.0.0"* && "$(readlink "$TUIDEV_HOME/current")" == versions/1.0.0 && "$(cat "$TUIDEV_HOME/previous")" == 1.1.0 ]] || fail "rollback: $out / $(readlink "$TUIDEV_HOME/current") / $(cat "$TUIDEV_HOME/previous")"
# current moves with one rename onto it (get.sh's way), never ln -sfn.
[[ "$(calls)" == "ln -s versions/1.0.0 $TUIDEV_HOME/.current."*$'\n'"update.sh --configs --yes" ]] || fail "rollback: ln -s beside current, then configs: $(calls)"
[[ -z "$(find "$TUIDEV_HOME" -name '.current.*')" ]] || fail "rollback left its temp link"
: > "$CALLS"; out="$(tuidev update --rollback)"
[[ "$(readlink "$TUIDEV_HOME/current")" == versions/1.1.0 ]] || fail "rolling back twice goes forward again"
# no earlier release kept
# An update that is running: current is not moved under it.
was="$(readlink "$TUIDEV_HOME/current")"; mkdir -p "$TUIDEV_STATE_DIR"; echo "$$ -" > "$TUIDEV_STATE_DIR/update.lock"; rc=0
err="$(tuidev update --rollback 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"another tuidev update is running (pid $$)"* && "$(readlink "$TUIDEV_HOME/current")" == "$was" ]] || fail "rollback during an update: rc=$rc $err"
rm -f "$TUIDEV_STATE_DIR/update.lock"
rm "$TUIDEV_HOME/previous"; rc=0; err="$(tuidev update --rollback 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"no earlier release"* && "$(readlink "$TUIDEV_HOME/current")" == versions/1.1.0 ]] || fail "no previous: $rc $err"
echo 0.9.0 > "$TUIDEV_HOME/previous"; rc=0; err="$(tuidev update --rollback 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"no earlier release"* ]] || fail "previous not on disk: $rc $err"
echo '../../x' > "$TUIDEV_HOME/previous"; rc=0; err="$(tuidev update --rollback 2>&1)" || rc=$?
[[ "$rc" == 1 && "$(readlink "$TUIDEV_HOME/current")" == versions/1.1.0 ]] || fail "a hostile previous was followed: $rc $err"
# The home it lives in comes from the recorded path, not from TUIDEV_HOME in the environment.
reset
A="$tmp/homeA"; rm -rf "$A" "$tmp/other"
for v in 1.0.0 1.1.0; do fixture "$A/versions/$v" "$v"; printf '#!/bin/bash\n' > "$A/versions/$v/get.sh"; done
ln -s versions/1.1.0 "$A/current"; echo 1.0.0 > "$A/previous"; echo 9.9.9 > "$TUIDEV_STATE_DIR/version"
printf 'repo=%s\n' "$A/current" > "$TUIDEV_STATE_DIR/profile"
out="$(TUIDEV_HOME="$tmp/other" tuidev update --rollback)"
[[ "$(readlink "$A/current")" == versions/1.0.0 && "$(cat "$A/previous")" == 1.1.0 && ! -e "$tmp/other" ]] \
    || fail "rollback with another TUIDEV_HOME: $(readlink "$A/current") prev=$(cat "$A/previous") other=$(ls "$tmp/other" 2>&1)"
[[ "$(calls)" == "update.sh --configs --yes" ]] || fail "rollback re-applies configs: $(calls)"
rm -rf "$A"
# a git clone refuses
reset; fixture "$tmp/clone" 3.9.0; mkdir "$tmp/clone/.git"; : > "$tmp/clone/get.sh"; export TUIDEV_REPO="$tmp/clone"
rc=0; err="$(tuidev update --rollback 2>&1)" || rc=$?
[[ "$rc" == 1 && "$err" == *"--rollback is for an install made with get.sh"* ]] || fail "rollback in a clone: $rc $err"
pass "update --rollback: moves current back and re-applies configs; refused in a clone, without a previous, or with a bad one"

# --- 9. the rest of the commands ------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
printf '#!/bin/bash\necho "uninstall.sh $*" >> "$CALLS"\n' > "$tmp/clone/uninstall.sh"; chmod +x "$tmp/clone/uninstall.sh"
tuidev uninstall --all; [[ "$(calls)" == "uninstall.sh --all" ]] || fail "uninstall: $(calls)"
rc=0; err="$(tuidev frobnicate 2>&1)" || rc=$?
[[ "$rc" == 2 && "$err" == *"unknown command 'frobnicate'"* && "$err" == *"tuidev version | home"* ]] || fail "unknown command: rc=$rc $err"
out="$(tuidev help)"; last="$(printf '%s\n' "$out" | tail -1)"
[[ "$out" == "tuidev: one command"* && "$last" == *"tuidev version | home"* ]] || fail "usage should end at the command list, not mid-sentence; last line: '$last'"
[[ "$(tuidev </dev/null)" == "$out" ]] || fail "no args and no terminal prints the usage"
pass "uninstall passes through, unknown commands exit 2, usage is the command list"

# --- 10. each command's --help names the command you typed, not a script path ----------
# The real scripts: what `tuidev X --help` prints is what a first-time user reads.
reset; export TUIDEV_REPO="$REPO_DIR"
for c in perf spotlight disk mem tune check update; do
    rc=0; out="$(tuidev "$c" --help 2>&1 </dev/null)" || rc=$?
    [[ "$rc" == 0 && "$out" == *"tuidev $c"* ]] || fail "tuidev $c --help: rc=$rc, no 'tuidev $c' in: $out"
    [[ "$out" != *"./scripts/"* && "$out" != *"Usage: $c.sh"* && "$out" != *"health_check.sh ["* && "$out" != *"update.sh [OPTIONS]"* ]] \
        || fail "tuidev $c --help names a script path: $out"
done
out="$(tuidev update --help)"
[[ "$out" == *"With no mode, tuidev update updates tuidev itself (--self)"* && "$out" == *"--rollback"* && "$out" == *"--ask"* \
    && "$out" != *"default is an interactive menu"* ]] || fail "update --help: the default and tuidev's own modes: $out"
pass "perf, spotlight, disk, mem, tune, check and update --help name the tuidev command; update's says what no mode does"

# --- 11. bundles, add, remove --------------------------------------------------------------------
reset; fixture "$tmp/clone" 3.9.0; export TUIDEV_REPO="$tmp/clone"
printf '#!/bin/bash\necho "remove.sh $*" >> "$CALLS"\n' > "$tmp/clone/scripts/remove.sh"
chmod +x "$tmp/clone/scripts/remove.sh"

out="$(tuidev bundles)"
[[ "$out" == *"care"* && "$out" == *"guard"* && "$out" == *"server"* && "$out" == *"shell"* && "$out" == *"fleet"* ]] || fail "bundles list: $out"
[[ "$out" != *"[active]"* ]] || fail "bundles marked active without profile: $out"
printf 'profile=custom\nbundles=care fleet\n' > "$TUIDEV_STATE_DIR/profile"
out="$(tuidev bundles)"
[[ "$out" == *"care"*"[active]"* && "$out" == *"fleet"*"[active]"* ]] || fail "active bundles not marked: $out"
[[ "$(printf '%s\n' "$out" | grep -c '\[active\]')" == 2 ]] || fail "wrong active bundle count: $out"
rc=0; out="$(tuidev bundles --help 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"usage: tuidev bundles"* ]] || fail "bundles --help: rc=$rc $out"
rc=0; tuidev bundles --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "bundles --bogus: rc=$rc"

rc=0; tuidev add >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "add with no args should exit 2, got $rc"
rc=0; out="$(tuidev add --help 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"usage: tuidev add"* ]] || fail "add --help: rc=$rc $out"

: > "$CALLS"; tuidev add care --dry-run
[[ "$(calls)" == "install.sh --bundle care --dry-run" ]] || fail "add care: $(calls)"
: > "$CALLS"; tuidev add core ui --yes
[[ "$(calls)" == "install.sh --core --ui --yes" ]] || fail "add core ui: $(calls)"
: > "$CALLS"; tuidev add tmux --without cooling -y
[[ "$(calls)" == "install.sh --pack tmux --without cooling -y" ]] || fail "add tmux --without: $(calls)"
: > "$CALLS"; tuidev add guard monitoring --no-check
[[ "$(calls)" == "install.sh --bundle guard --pack monitoring --no-check" ]] || fail "add guard monitoring: $(calls)"

: > "$CALLS"; tuidev remove care --dry-run --force
[[ "$(calls)" == "remove.sh care --dry-run --force" ]] || fail "remove: $(calls)"

rows="$(tuidev palette --list)"
for want in "Bundles: list installed and available" "Add a bundle or pack" "Remove a bundle or pack"; do
    [[ "$rows" == "$want"$'\t'* || "$rows" == *$'\n'"$want"$'\t'* ]] || fail "palette row '$want' missing"
done
pass "bundles, add, remove: listing, active markers, flag translation, passthrough, palette rows"

echo ""
echo "All tuidev CLI tests passed."
