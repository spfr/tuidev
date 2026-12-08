#!/bin/bash
# shellcheck disable=SC2015,SC2030,SC2031  # SC2015: `A && B || fail` fails when either check fails; SC2030/31: PATH is set in subshells on purpose
# Unit tests for scripts/lib/release.sh and scripts/lib/herdr.sh, and the
# migration to Herdr's release binary. curl, ps, uname, sysctl, launchctl,
# plutil, systemctl and herdr itself are stubs: no network, no real server,
# and the real HOME is never touched.
# Run: bash scripts/lib/test_herdr.sh  -> exit 0 on pass.
set -eo pipefail
unset XDG_CONFIG_HOME XDG_STATE_HOME HERDR_SOCKET_PATH HERDR_SESSION HERDR_ENV HERDR_INSTALL_DIR HOMEBREW_PREFIX TUIDEV_HERDR_VERSION

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The real herdr check at the end reads these, from before the stubs.
REAL_PATH="$PATH" REAL_HOME="$HOME"
MIGRATION="$LIB_DIR/../migrations/202610161843_herdr_direct_install.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

if ! command -v jq >/dev/null 2>&1; then
    echo "SKIP: jq not installed (release.sh reads the release record with it)"
    exit 0
fi

export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME/.local/bin" "$TUIDEV_STATE_DIR" "$tmp/bin" "$tmp/fix"
log="$tmp/calls.log"; : > "$log"

stub() {  # stub NAME BODY: logs "NAME args", then runs BODY
    printf '#!/bin/bash\necho "%s $*" >> "%s"\n%s\n' "$1" "$log" "$2" > "$tmp/bin/$1"
    chmod +x "$tmp/bin/$1"
}
ln -s "$(command -v jq)" "$tmp/bin/jq"
# shellcheck disable=SC2016  # stub bodies expand in the stub
stub uname 'case "$1" in -m) echo "${STUB_ARCH:-arm64}" ;; *) echo "${STUB_OS:-Darwin}" ;; esac'
# shellcheck disable=SC2016
stub sysctl 'echo "${STUB_ARM64:-0}"'
# The release record and the asset: curl serves them from the fixtures.
# shellcheck disable=SC2016
stub curl 'out="" url=""
while [[ $# -gt 0 ]]; do case "$1" in -o) out="$2"; shift 2 ;; https://*) url="$1"; shift ;; *) shift ;; esac; done
case "$url" in
    https://api.github.com/*) cat "'"$tmp"'/fix/release.json" ;;
    https://github.com/*) cp "'"$tmp"'/fix/asset" "$out"
        if [[ -n "${STUB_CURL_INT:-}" ]]; then kill -INT "$PPID"; exit 130; fi ;;
    *) exit 22 ;;
esac'
# shellcheck disable=SC2016
stub ps 'printf "%s\n" "${STUB_PS:-}"'
# No real lsof: with no /proc entry the lib would ask it about a pid of this machine.
stub lsof ':'
# shellcheck disable=SC2016
stub launchctl 'printf "%s\n" "${STUB_LAUNCHCTL:-}"'
# plutil -extract KEYPATH raw|xml1 -o - FILE, for the plists these tests
# write (one level of dict): raw prints a boolean, or a dictionary's keys
# one per line as plutil does; KEY.SUB looks inside KEY's dictionary.
# shellcheck disable=SC2016
stub plutil 'key="$2"; f="${!#}"; flat="$(tr -d " \t\n" < "$f")"
if [[ "$key" == *.* ]]; then
    case "$flat" in *"<key>${key%%.*}</key><dict>"*) ;; *) exit 1 ;; esac
    flat="${flat#*"<key>${key%%.*}</key><dict>"}"; flat="${flat%%"</dict>"*}"; key="${key#*.}"
fi
case "$flat" in
    *"<key>$key</key><true/>"*) v=true ;;
    *"<key>$key</key><false/>"*) v=false ;;
    *"<key>$key</key><dict>"*) d="${flat#*"<key>$key</key><dict>"}"; d="${d%%"</dict>"*}"
        v="$(printf "%s" "$d" | grep -o "<key>[^<]*</key>" | sed "s/<[^>]*>//g")" ;;
    *) exit 1 ;;
esac
[[ "$3" == xml1 ]] && v="<plist>$v</plist>"
printf "%s\n" "$v"'
# systemctl --user: list-units prints STUB_UNITS; `show -p PROP --value UNIT`
# reads $tmp/units/UNIT/PROP (else systemd's default); `reload UNIT` exits
# with $tmp/units/UNIT/reload_rc (else 0). STUB_NO_SYSTEMD: no user manager.
# shellcheck disable=SC2016
stub systemctl '[[ -n "${STUB_NO_SYSTEMD:-}" ]] && { echo "Failed to connect to bus" >&2; exit 1; }
u="'"$tmp"'/units"
case "$2" in
    list-units) [[ -n "${STUB_UNITS:-}" ]] && printf "%s\n" "$STUB_UNITS" ;;
    show) if [[ -f "$u/$6/$4" ]]; then cat "$u/$6/$4"
          else case "$4" in KillMode) echo control-group ;; Restart) echo on-failure ;; NotifyAccess) echo none ;; MainPID) echo 0 ;; esac; fi ;;
    reload) exit "$(cat "$u/$3/reload_rc" 2>/dev/null || echo 0)" ;;
esac'
export PATH="$tmp/bin:/usr/bin:/bin"

printf 'herdr 0.9.6 release binary\n' > "$tmp/fix/asset"
good="$(shasum -a 256 "$tmp/fix/asset" 2>/dev/null | cut -d' ' -f1 || sha256sum "$tmp/fix/asset" | cut -d' ' -f1)"
release_fixture() {  # release_fixture DIGEST [URL]
    local url="${2:-https://github.com/herdrdev/herdr/releases/download/v0.9.6/herdr-macos-aarch64}"
    cat > "$tmp/fix/release.json" <<EOF
{"tag_name": "v0.9.6", "assets": [
  {"name": "herdr-linux-x86_64", "digest": "sha256:$(printf '0%.0s' {1..64})", "browser_download_url": "https://github.com/herdrdev/herdr/releases/download/v0.9.6/herdr-linux-x86_64"},
  {"name": "herdr-macos-aarch64", "digest": $1, "browser_download_url": "$url"},
  {"name": "herdr-linux-aarch64", "digest": $1, "browser_download_url": "https://github.com/herdrdev/herdr/releases/download/v0.9.6/herdr-linux-aarch64"}
]}
EOF
}

# shellcheck source=./ui.sh disable=SC1091
. "$LIB_DIR/ui.sh"
# shellcheck source=./herdr.sh disable=SC1091
. "$LIB_DIR/herdr.sh"
DEST="$HOME/.local/bin/herdr"

# --- herdr_asset ------------------------------------------------------------
[[ "$(herdr_asset Darwin arm64)" == herdr-macos-aarch64 ]] || fail "Darwin arm64"
[[ "$(herdr_asset Darwin x86_64)" == herdr-macos-x86_64 ]] || fail "Darwin x86_64"
[[ "$(herdr_asset Linux aarch64)" == herdr-linux-aarch64 ]] || fail "Linux aarch64"
[[ "$(herdr_asset Linux amd64)" == herdr-linux-x86_64 ]] || fail "Linux amd64"
herdr_asset FreeBSD x86_64 >/dev/null && fail "FreeBSD has no asset"
herdr_asset Linux riscv64 >/dev/null && fail "riscv64 has no asset"
[[ "$(STUB_OS=Darwin STUB_ARCH=x86_64 STUB_ARM64=1 herdr_asset)" == herdr-macos-aarch64 ]] \
    || fail "a shell under Rosetta on Apple silicon should get the native build"
[[ "$(STUB_OS=Linux STUB_ARCH=x86_64 herdr_asset)" == herdr-linux-x86_64 ]] || fail "uname on Linux"
pass "herdr_asset maps OS and architecture to the release asset (and sees through Rosetta)"

# --- release_install --------------------------------------------------------
release_fixture "\"sha256:$good\""
: > "$log"
DRY_RUN=true release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null || fail "dry run failed"
[[ -e "$DEST" ]] && fail "dry run wrote $DEST"
grep -q '^curl' "$log" && fail "dry run reached the network"
pass "dry run: no download, nothing written"

release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null || fail "install failed"
cmp -s "$DEST" "$tmp/fix/asset" || fail "installed binary differs from the asset"
[[ -x "$DEST" && ! -L "$DEST" ]] || fail "not an executable file"
[[ "$RELEASE_TAG" == v0.9.6 ]] || fail "RELEASE_TAG: $RELEASE_TAG"
grep -q 'curl .*api.github.com/repos/herdrdev/herdr/releases/latest' "$log" || fail "latest not asked of the API"
pass "verified download replaces DEST and reports the tag"

printf 'previous\n' > "$DEST"
release_fixture "\"sha256:$(printf 'a%.0s' {1..64})\""
out="$(release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1)" && fail "a checksum mismatch was accepted"
[[ "$out" == *"checksum mismatch"* ]] || fail "mismatch message: $out"
[[ "$(cat "$DEST")" == previous ]] || fail "a mismatch touched DEST"
[[ -z "$(find "$HOME/.local/bin" -name '.herdr-*')" ]] || fail "a mismatch left its temp file"
pass "digest mismatch refused, DEST untouched, temp file removed"

release_fixture null
out="$(release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1)" && fail "an asset without a digest was installed"
[[ "$out" == *"refusing to install it unverified"* ]] || fail "no-digest message: $out"
release_fixture "\"sha256:$good\"" "https://example.com/herdr"
release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null 2>&1 && fail "a download outside the release was accepted"
[[ "$(cat "$DEST")" == previous ]] || fail "a refused install touched DEST"
: > "$log"
release_fixture "\"sha256:$good\""
release_install herdrdev/herdr v0.9.6 herdr-macos-aarch64 "$DEST" >/dev/null || fail "pinned install"
grep -q 'releases/tags/v0.9.6' "$log" || fail "a pinned tag should ask for that tag"
pass "no digest or a foreign URL refused; a pinned tag asks for that release"

# TUIDEV_CONFIGS_ONLY=1 (tuidev check --fix): no download, DEST as it was, a
# skip (status 0, RELEASE_SKIPPED, no error), said in an info line; and
# herdr_install_direct records nothing for it.
printf 'previous\n' > "$DEST"; : > "$log"
out="$(TUIDEV_CONFIGS_ONLY=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1; echo "rc=$? skipped=$RELEASE_SKIPPED error=$RELEASE_ERROR")"
[[ "$out" == *"not downloaded by a configs-only run"* && "$out" == *"rc=0 skipped=true error=" ]] || fail "configs only: $out"
[[ "$out" != *"⚠"* ]] || fail "configs only: a warning: $out"
! grep -q '^curl' "$log" && [[ "$(cat "$DEST")" == previous ]] || fail "configs only: downloaded or touched DEST: $(cat "$log")"
rm -f "$DEST"; tuidev_manifest_enable
TUIDEV_CONFIGS_ONLY=1 RELEASE_QUIET=1 herdr_install_direct >/dev/null 2>&1 && fail "configs only: herdr_install_direct said it installed"
[[ ! -e "$DEST" ]] || fail "configs only: herdr_install_direct wrote $DEST"
if grep -q "tool $DEST" "$TUIDEV_MANIFEST_FILE" 2>/dev/null; then fail "configs only: recorded a herdr that is not there"; fi
tuidev_manifest_disable
pass "configs only: release_install downloads nothing and skips quietly; herdr_install_direct records nothing"

# The token path: Bearer auth goes to curl through its stdin config, never
# argv; gh is asked for github.com only, bounded; a refused token is dropped.
# curl logs its argv (the stub's own line) and its stdin config.
# shellcheck disable=SC2016
stub curl 'cfg=""
for a in "$@"; do [[ "$a" == -K ]] && cfg="$(cat)"; done
printf "%s\n" "$cfg" >> "'"$tmp"'/fix/curl_stdin"
if [[ -n "${STUB_CURL_403:-}" ]]; then echo "curl: (22) The requested URL returned error: 403" >&2; exit 22; fi
if [[ -n "${STUB_CURL_404:-}" ]]; then echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; fi
if [[ -n "${STUB_CURL_401_403:-}" ]]; then
    if [[ "$cfg" == *Authorization* ]]; then echo "curl: (22) The requested URL returned error: 401" >&2; else echo "curl: (22) The requested URL returned error: 403" >&2; fi
    exit 22
fi
if [[ -n "${STUB_CURL_28:-}" ]]; then echo "curl: (28) Operation timed out" >&2; exit 28; fi
if [[ -n "${STUB_CURL_401:-}" && "$cfg" == *Authorization* ]]; then echo "curl: (22) The requested URL returned error: 401" >&2; exit 22; fi
out="" url=""
while [[ $# -gt 0 ]]; do case "$1" in -o) out="$2"; shift 2 ;; https://*) url="$1"; shift ;; *) shift ;; esac; done
case "$url" in
    https://api.github.com/*) cat "'"$tmp"'/fix/release.json" ;;
    https://github.com/*) cp "'"$tmp"'/fix/asset" "$out" ;;
esac'
# shellcheck disable=SC2016
stub gh 'case "${STUB_GH:-token}" in token) echo tok_from_gh ;; out) exit 1 ;; hang) exec sleep 30 ;; esac'
reset_auth() { : > "$log"; : > "$tmp/fix/curl_stdin"; }
export TUIDEV_GH_TOKEN_TIMEOUT=1
release_fixture '"sha256:'"$good"'"'

reset_auth; STUB_GH=out release_json herdrdev/herdr latest >/dev/null || fail "gh logged out: call failed"
! grep -q Authorization "$tmp/fix/curl_stdin" && ! grep -q Authorization "$log" || fail "no token must send no Authorization"
pass "no token: no Authorization header"

reset_auth; GH_TOKEN="tok_test_123" release_json herdrdev/herdr latest >/dev/null || fail "GH_TOKEN release_json"
grep -q 'Authorization: Bearer tok_test_123' "$tmp/fix/curl_stdin" || fail "GH_TOKEN not sent in curl's stdin config"
grep -q 'tok_test_123' "$log" && fail "token leaked into curl's argv: $(cat "$log")"
grep -q '^curl .*-K -' "$log" || fail "curl was not given its config on stdin"
grep -q '^gh' "$log" && fail "gh asked although GH_TOKEN was set"
pass "token from env goes through curl's stdin config, not argv"

reset_auth; release_json herdrdev/herdr latest >/dev/null || fail "gh token release_json"
grep -q 'Authorization: Bearer tok_from_gh' "$tmp/fix/curl_stdin" || fail "gh's token not used"
grep -qx 'gh auth token --hostname github.com' "$log" || fail "gh not pinned to github.com: $(cat "$log")"
grep -q 'tok_from_gh' "$log" && fail "gh's token leaked into curl's argv"
pass "gh token is asked for --hostname github.com"

reset_auth; GH_TOKEN=$'bad"tok\nx' release_json herdrdev/herdr latest >/dev/null || fail "odd token: call failed"
grep -q Authorization "$tmp/fix/curl_stdin" && fail "a token with a quote or newline was written into the config"
pass "a token that could break the curl config line is dropped"

reset_auth; start="$(date +%s)"
STUB_GH=hang release_json herdrdev/herdr latest >/dev/null || fail "hanging gh: call failed"
(( $(date +%s) - start < 10 )) || fail "hanging gh was not bounded"
grep -q Authorization "$tmp/fix/curl_stdin" && fail "token sent after gh timed out"
pass "a gh that hangs is cut off and the call goes unauthenticated"

reset_auth
GH_TOKEN=stale STUB_CURL_401=1 release_json herdrdev/herdr latest >/dev/null || fail "401 with token was not retried without it"
[[ "$(grep -c '^curl' "$log")" == 2 ]] || fail "expected one retry: $(cat "$log")"
pass "a refused token is retried once without it"

reset_auth
GH_TOKEN=tok STUB_CURL_404=1 release_json herdrdev/herdr latest >/dev/null 2>&1 && fail "404 succeeded"
[[ "$(grep -c '^curl' "$log")" == 1 ]] || fail "a 404 must not be retried: $(cat "$log")"
reset_auth
GH_TOKEN=tok STUB_CURL_28=1 release_json herdrdev/herdr latest >/dev/null 2>&1 && fail "timeout succeeded"
[[ "$(grep -c '^curl' "$log")" == 1 ]] || fail "a timeout must not be retried: $(cat "$log")"
pass "a 404 or a curl timeout with a token is not retried without it"

reset_auth
out="$(GH_TOKEN=stale STUB_CURL_401_403=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1 || true)"
[[ "$out" == *"rejected (HTTP 401)"* && "$out" == *"rate limit (HTTP 403)"* && "$out" != *"even with a token"* ]] || fail "401-then-403 message: $out"
[[ "$(grep -c '^curl' "$log")" == 2 ]] || fail "401 then 403: expected exactly one anonymous retry: $(cat "$log")"
pass "a rejected token then an anonymous rate limit is reported as both"

# bash -x must never print the token: not from GH_TOKEN, not from gh.
reset_auth
GH_TOKEN="tok_secret_env_9" bash -c '. "$1"; set -x; release_json herdrdev/herdr latest >/dev/null; release_install herdrdev/herdr latest herdr-macos-aarch64 "$2" >/dev/null' _ "$LIB_DIR/release.sh" "$DEST" 2> "$tmp/xtrace.err" || fail "xtrace run (env token) failed"
grep -q tok_secret_env_9 "$tmp/xtrace.err" && fail "GH_TOKEN appeared in bash -x output"
grep -q 'set +x\|Authorization' "$tmp/xtrace.err" && fail "xtrace shows the config line"
reset_auth
bash -c '. "$1"; set -x; release_json herdrdev/herdr latest >/dev/null' _ "$LIB_DIR/release.sh" 2> "$tmp/xtrace.err" || fail "xtrace run (gh token) failed"
grep -q tok_from_gh "$tmp/xtrace.err" && fail "gh's token appeared in bash -x output"
grep -q Authorization "$tmp/fix/curl_stdin" || fail "the xtrace run did not use the token at all"
pass "bash -x never prints the token (GH_TOKEN or gh's)"

# The watchdog fallback: no timeout or gtimeout on the machine.
wdtmp="$tmp/wd"; mkdir -p "$wdtmp"
start="$(date +%s)"
(
    # shellcheck source=release.sh disable=SC1091
    . "$LIB_DIR/release.sh"
    # shellcheck disable=SC2329,SC2317
    command_exists() { case "$1" in timeout|gtimeout) return 1 ;; esac; command -v "$1" >/dev/null 2>&1; }
    TMPDIR="$wdtmp"
    rc=0; _release_bounded 2.5 sleep 60 >/dev/null || rc=$?
    [[ $rc -ne 0 ]] || exit 11
    out="$(_release_bounded 5 echo fine)" || exit 12
    [[ "$out" == fine ]] || exit 13
) || fail "watchdog fallback exited $?"
(( $(date +%s) - start < 9 )) || fail "watchdog did not cut a hanging command near its bound"
[[ -z "$(find "$wdtmp" -name 'tuidev-rel-out.*')" ]] || fail "watchdog path left a temp file"
sleep 0.5
# shellcheck disable=SC2009
grep -qx 'sleep 2.5' <<< "$(ps -ax -o command=)" && fail "the watchdog left its sleep running"
pass "without timeout(1) a watchdog cuts a hanging command off, leaves no temp file and no sleep"

# _herdr_timeout without timeout(1) or gtimeout: a stub herdr that sleeps is
# cut off (status 124, in time, its output pipe closed), a quick one passes its
# output and status through, and nothing is left behind.
nt="$tmp/notimeout"; mkdir -p "$nt"
for t in bash sleep kill pkill sh cat rm date env dirname; do p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$nt/$t"; done
# shellcheck disable=SC2016
printf '#!/bin/bash\nexec sleep 60\n' > "$nt/herdr-hang"
# shellcheck disable=SC2016
printf '#!/bin/bash\necho "hi $1"; exit 3\n' > "$nt/herdr-quick"; chmod +x "$nt/herdr-hang" "$nt/herdr-quick"
start="$(date +%s)"
(
    # shellcheck source=herdr.sh disable=SC1091
    . "$LIB_DIR/herdr.sh"
    PATH="$nt"; TMPDIR="$tmp"
    command -v timeout >/dev/null 2>&1 && exit 20
    command -v gtimeout >/dev/null 2>&1 && exit 21
    rc=0; out="$(_herdr_timeout 2 "$nt/herdr-hang" status)" || rc=$?
    [[ $rc -eq 124 ]] || exit 11
    rc=0; out="$(_herdr_timeout 5 "$nt/herdr-quick" x)" || rc=$?
    [[ $rc -eq 3 && "$out" == "hi x" ]] || exit 12
) || fail "_herdr_timeout without timeout(1) exited $?"
(( $(date +%s) - start < 9 )) || fail "_herdr_timeout did not cut a hanging herdr off near its bound"
[[ -z "$(find "$tmp" -maxdepth 1 -name 'tuidev-timeout.*')" ]] || fail "_herdr_timeout left a marker file"
sleep 0.5
# shellcheck disable=SC2009
grep -qE '^sleep (60|2)$' <<< "$(ps -ax -o command=)" && fail "_herdr_timeout left a sleep running"
pass "_herdr_timeout without timeout(1): a hanging herdr is cut off (124), a quick one passes through, nothing is left running"

reset_auth
out="$(STUB_GH=out STUB_CURL_403=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1 || true)"
[[ "$out" == *"HTTP 403"* && "$out" == *"gh auth login"* ]] || fail "403 rate-limit guidance missing: $out"
out="$(GH_TOKEN=tok STUB_CURL_403=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1 || true)"
[[ "$out" == *"HTTP 403"* && "$out" != *"gh auth login"* ]] || fail "advised gh auth login to a user with a token: $out"
out="$(STUB_GH=out STUB_CURL_403='' release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" 2>&1 || true)"
[[ "$out" != *"HTTP 403"* ]] || fail "a plain failure was called a 403: $out"
rm -f "$tmp/bin/gh"; unset TUIDEV_GH_TOKEN_TIMEOUT
# Restore default curl stub for remaining tests. STUB_CURL_28: the API times
# out; STUB_CURL_DL_FAIL: the asset's host can't be resolved (offline).
# shellcheck disable=SC2016
stub curl 'out="" url=""
while [[ $# -gt 0 ]]; do case "$1" in -o) out="$2"; shift 2 ;; https://*) url="$1"; shift ;; *) shift ;; esac; done
case "$url" in
    https://api.github.com/*)
        if [[ -n "${STUB_CURL_28:-}" ]]; then echo "curl: (28) Operation timed out" >&2; exit 28; fi
        cat "'"$tmp"'/fix/release.json" ;;
    https://github.com/*)
        if [[ -n "${STUB_CURL_DL_FAIL:-}" ]]; then echo "curl: (6) Could not resolve host: github.com" >&2; exit 6; fi
        cp "'"$tmp"'/fix/asset" "$out"
        if [[ -n "${STUB_CURL_INT:-}" ]]; then kill -INT "$PPID"; exit 130; fi ;;
    *) exit 22 ;;
esac'
pass "release_install prints HTTP 403 guidance only when no token was in use"

# Ctrl-C mid-download: the temp file goes, DEST stays, and the shell still
# dies of the signal (no trap of its own) or runs its own trap (one set).
# A job started with SIGINT ignored (a CI or fleet runner) can't trap or
# receive it, so the case only runs where SIGINT is deliverable.
if [[ "$(trap -p INT)" == *"''"* ]]; then
    echo "SKIP: SIGINT is ignored in this environment; interrupted-download case not run"
else
    printf 'previous\n' > "$DEST"
    rc=0; ( STUB_CURL_INT=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null 2>&1; echo survived ) > "$tmp/int.out" || rc=$?
    [[ $rc -eq 130 ]] || fail "an interrupted download should end the shell by SIGINT (status $rc)"
    grep -q survived "$tmp/int.out" && fail "the shell carried on after Ctrl-C"
    [[ -z "$(find "$HOME/.local/bin" -name '.herdr-*')" ]] || fail "an interrupted download left its temp file"
    [[ "$(cat "$DEST")" == previous ]] || fail "an interrupted download touched DEST"
    : > "$tmp/trap.out"; export TRAP_LOG="$tmp/trap.out"
    out="$(trap 'echo caller-trap >> "$TRAP_LOG"' INT
        STUB_CURL_INT=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null 2>&1 || echo "rc=$?"
        trap -p INT)"
    [[ "$(cat "$tmp/trap.out")" == caller-trap ]] || fail "the caller's INT trap did not run: $(cat "$tmp/trap.out")"
    [[ "$out" == "rc=1"*"trap -- 'echo caller-trap"* ]] || fail "the caller's INT trap should be back: $out"
    [[ -z "$(find "$HOME/.local/bin" -name '.herdr-*')" ]] || fail "temp file left under a caller trap"
    out="$(trap 'echo t' TERM; release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null; trap -p TERM; trap -p INT)"
    [[ "$out" == "trap -- 'echo t' SIGTERM" ]] || fail "traps not restored after a download: $out"
    pass "an interrupted download removes its temp file, leaves DEST, and re-raises the signal; the caller's traps come back"
fi

# --- herdr_server_pids ------------------------------------------------------
STUB_PS="  700 herdr server
  701 /Users/NAME/.local/bin/herdr --session work server
  702 herdr server --session=work
  703 herdr server stop
  704 herdr --session work server stop
  705 herdr server --handoff-import /tmp/h.sock tok
  706 /opt/server/bin/herdr
  707 herdr
  708 vim herdr server
  709 herdr --session server" 
export STUB_PS
[[ "$(herdr_server_pids | tr '\n' ' ')" == "700 701 702 705 " ]] || fail "server pids: $(herdr_server_pids | tr '\n' ' ')"
unset STUB_PS
pass "herdr_server_pids finds plain, --session and handoff servers; not clients, stop commands or a path named server"

# --- herdr_install_kind -----------------------------------------------------
keg="$tmp/brew/Cellar/herdr/0.9.5/bin"; mkdir -p "$keg" "$tmp/brew/bin" "$tmp/other"
printf 'brew herdr\n' > "$keg/herdr"; chmod +x "$keg/herdr"
ln -s ../Cellar/herdr/0.9.5/bin/herdr "$tmp/brew/bin/herdr"
rm -f "$DEST"
[[ "$(herdr_install_kind)" == none ]] || fail "none: $(herdr_install_kind)"
[[ "$(PATH="$tmp/brew/bin:$PATH" herdr_install_kind)" == brew ]] || fail "Homebrew's herdr on PATH is brew"
ln -s "$tmp/brew/bin/herdr" "$DEST"
[[ "$(herdr_install_kind)" == brew ]] || fail "a link into the keg is brew: $(herdr_install_kind)"
rm -f "$DEST"; printf 'x\n' > "$tmp/other/herdr"; ln -s "$tmp/other/herdr" "$DEST"
[[ "$(herdr_install_kind)" == other ]] || fail "a link elsewhere is other"
rm -f "$DEST"; cp "$tmp/fix/asset" "$DEST"
[[ "$(herdr_install_kind)" == direct ]] || fail "a file is direct"
herdr_is_brew_binary /opt/homebrew/bin/herdr || fail "/opt/homebrew/bin/herdr names Homebrew's, linked or not"
pass "herdr_install_kind tells direct, brew, other and none apart"

# --- herdr_ensure_direct ----------------------------------------------------
rm -f "$DEST"; ln -s "$tmp/brew/bin/herdr" "$DEST"
tuidev_manifest_enable
out="$(DRY_RUN=true herdr_ensure_direct 2>&1)" || fail "dry ensure: $out"
[[ -L "$DEST" ]] || fail "dry run replaced the link"
[[ -f "$TUIDEV_MANIFEST_FILE" ]] && grep -q herdr "$TUIDEV_MANIFEST_FILE" && fail "dry run recorded"
herdr_ensure_direct >/dev/null || fail "ensure over the Homebrew link"
[[ -f "$DEST" && ! -L "$DEST" ]] && cmp -s "$DEST" "$tmp/fix/asset" || fail "the link was not replaced by the release binary"
[[ -x "$keg/herdr" ]] || fail "Homebrew's binary must stay"
grep -qx "tool $DEST" "$TUIDEV_MANIFEST_FILE" || fail "binary not recorded in the manifest as a tool"
grep -qx "file $DEST" "$TUIDEV_MANIFEST_FILE" && fail "binary recorded as a file (uninstall would remove it unasked)"
tuidev_manifest_disable
: > "$log"
out="$(herdr_ensure_direct)" || fail "ensure on a direct install"
[[ "$out" == *"release binary at"* ]] && ! grep -q '^curl' "$log" || fail "a direct install was downloaded again"
pass "ensure replaces the Homebrew link (Homebrew's keg kept), records it, and leaves a direct install alone"

# --- herdr_self_update ------------------------------------------------------
# The direct binary logs its arguments and whether stdin is closed.
cat > "$DEST" <<EOF
#!/bin/bash
if read -r -t 1 _; then s=open; else s=closed; fi
echo "herdr \$* stdin=\$s" >> "$log"
EOF
chmod +x "$DEST"
server="  700 herdr server"
: > "$log"; STUB_PS="$server" herdr_self_update >/dev/null
grep -qx 'herdr update --handoff stdin=closed' "$log" || fail "server running: $(cat "$log")"
: > "$log"; STUB_PS="  701 herdr" herdr_self_update >/dev/null
grep -qx 'herdr update stdin=closed' "$log" || fail "no server (a client only): $(cat "$log")"
: > "$log"; HERDR_ENV=1 STUB_PS="$server" herdr_self_update >/dev/null
grep -q '^herdr' "$log" && fail "ran inside a Herdr pane"
: > "$log"; out="$(DRY_RUN=true STUB_PS="$server" herdr_self_update)"
[[ "$out" == *"$DEST update --handoff"* ]] && ! grep -q '^herdr' "$log" || fail "dry run: $out"
pass "self update: --handoff with a server, plain without, never inside Herdr, stdin closed, dry run prints"

# A server launchd runs with KeepAlive true: no handoff until the plist allows it.
mkdir -p "$HOME/Library/LaunchAgents"
plist="$HOME/Library/LaunchAgents/com.example.herdr.plist"
cat > "$plist" <<'EOF'
<plist version="1.0"><dict>
  <key>Label</key><string>com.example.herdr</string>
  <key>KeepAlive</key>
  <true/>
  <key>ProgramArguments</key><array><string>/bin/zsh</string><string>-lc</string><string>exec herdr server</string></array>
</dict></plist>
EOF
: > "$log"; out="$(STUB_PS="$server" STUB_LAUNCHCTL=$'700\t0\tcom.example.herdr' herdr_self_update 2>&1)"
grep -qx 'herdr update stdin=closed' "$log" || fail "KeepAlive job: expected plain update: $(cat "$log")"
[[ "$out" == *"launchd job com.example.herdr"*"AbandonProcessGroup"* ]] || fail "KeepAlive job message: $out"
sed -i.bak 's#<true/>#<dict><key>SuccessfulExit</key><false/></dict><key>AbandonProcessGroup</key><true/>#' "$plist" && rm -f "$plist.bak"
STUB_LAUNCHCTL=$'700\t0\tcom.example.herdr' herdr_handoff_blocker 700 >/dev/null \
    && fail "a job with SuccessfulExit false and AbandonProcessGroup is safe"
herdr_handoff_blocker 700 >/dev/null && fail "a server launchd doesn't run is not supervised"
pass "a launchd job with KeepAlive true blocks the handoff; SuccessfulExit false + AbandonProcessGroup allow it"

# Any other KeepAlive dictionary restarts a job that exits (SuccessfulExit
# true: a clean exit, the old server's in a handoff): it blocks, and the
# note says so. KeepAlive false, or none, is safe with AbandonProcessGroup.
safe_plist="$(cat "$plist")"
keepalive() {  # keepalive XML: the plist's KeepAlive value, AbandonProcessGroup true
    printf '<plist version="1.0"><dict>\n  <key>Label</key><string>com.example.herdr</string>\n%s  <key>AbandonProcessGroup</key><true/>\n  <key>ProgramArguments</key><array><string>%s</string><string>server</string></array>\n</dict></plist>\n' \
        "${1:+  <key>KeepAlive</key>$1
}" "$DEST" > "$plist"
}
for ka in '<dict><key>SuccessfulExit</key><true/></dict>' '<dict><key>Crashed</key><true/></dict>' \
          '<dict><key>Crashed</key><true/><key>SuccessfulExit</key><true/></dict>' '<true/>'; do
    keepalive "$ka"
    STUB_LAUNCHCTL=$'700\t0\tcom.example.herdr' herdr_handoff_blocker 700 >/dev/null || fail "KeepAlive $ka is not safe for a handoff"
    [[ "$(herdr_service_note "$plist" 2>&1)" == *"before a live handoff, set KeepAlive"* ]] || fail "no note for KeepAlive $ka"
done
for ka in '<dict><key>SuccessfulExit</key><false/></dict>' '<dict><key>Crashed</key><true/><key>SuccessfulExit</key><false/></dict>' '<false/>' ''; do
    keepalive "$ka"
    STUB_LAUNCHCTL=$'700\t0\tcom.example.herdr' herdr_handoff_blocker 700 >/dev/null && fail "KeepAlive '$ka' with AbandonProcessGroup is safe"
    [[ "$(herdr_service_note "$plist" 2>&1)" != *"before a live handoff"* ]] || fail "a note for the safe KeepAlive '$ka'"
done
printf '%s\n' "$safe_plist" > "$plist"
pass "a launchd KeepAlive dictionary is safe only with SuccessfulExit false; false or no KeepAlive is; the note agrees"

# --- systemd user units: the unit's reload hands over ------------------------
# Any systemd unit blocks `herdr update --handoff`: KillMode=control-group (the
# default) stops the new server and its panes once the old one exits, and
# KillMode=process leaves the new server unsupervised.
mkdir -p "$tmp/proc/700" "$tmp/units"; export _HERDR_PROC="$tmp/proc"
printf '0::/user.slice/user-1000.slice/user@1000.service/app.slice/herdr.service\n' > "$tmp/proc/700/cgroup"
unit_set() {  # unit_set UNIT PROP VALUE: what `systemctl show -p PROP` reports
    mkdir -p "$tmp/units/$1"; printf '%s\n' "$3" > "$tmp/units/$1/$2"
}
handoff_reload='{ path=/home/NAME/.local/bin/herdr-handoff ; argv[]=/home/NAME/.local/bin/herdr-handoff herdr.service ; ignore_errors=no ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=(null) ; status=0/0 }'
why="$(STUB_OS=Linux herdr_handoff_blocker 700)" || fail "control-group KillMode should block"
[[ "$why" == *"herdr.service"*"ExecReload"*"herdr-handoff"*"NotifyAccess=exec"* && "$why" != *"add KillMode=process"* ]] \
    || fail "systemd message: $why"
unit_set herdr.service KillMode process
STUB_OS=Linux herdr_handoff_blocker 700 >/dev/null || fail "KillMode=process must block too (systemd loses the new server)"
unit_set herdr.service ExecReload "$handoff_reload"; unit_set herdr.service NotifyAccess all
why="$(STUB_OS=Linux herdr_handoff_blocker 700)" || fail "a unit with a handoff reload should block herdr update --handoff"
[[ "$why" == *"systemctl --user reload herdr.service"* ]] || fail "handoff-reload message: $why"
printf '0::/user.slice/user-1000.slice/session-3.scope\n' > "$tmp/proc/700/cgroup"
STUB_OS=Linux herdr_handoff_blocker 700 >/dev/null && fail "a server in a login session is not supervised"
pass "every systemd unit blocks herdr update --handoff (KillMode=process too); a login-session server doesn't"

# What counts as a reload that hands over: a program named herdr-handoff, with
# NotifyAccess=all so systemd takes the new MAINPID.
# shellcheck disable=SC2016  # literal $ for the stub or the unit
for r in '{ path=/bin/kill ; argv[]=/bin/kill -HUP $MAINPID ; }' '{ path=/opt/herdr-handoff-old ; argv[]=/opt/herdr-handoff-old ; }' ''; do
    unit_set x.service ExecReload "$r"; unit_set x.service NotifyAccess all
    [[ "$(_herdr_unit_reload x.service)" == none ]] || fail "ExecReload '$r' is no handoff reload"
done
unit_set x.service ExecReload '{ path=/usr/local/bin/herdr-handoff ; argv[]=herdr-handoff %n ; }'
[[ "$(_herdr_unit_reload x.service)" == handoff ]] || fail "herdr-handoff with NotifyAccess=all"
unit_set x.service NotifyAccess exec
[[ "$(_herdr_unit_reload x.service)" == handoff ]] || fail "herdr-handoff with NotifyAccess=exec (the reload process itself notifies)"
unit_set x.service NotifyAccess main
[[ "$(_herdr_unit_reload x.service)" == nonotify ]] || fail "herdr-handoff without NotifyAccess=all"
pass "a handoff reload is an ExecReload running herdr-handoff, with NotifyAccess=exec or all"

# The upgrade: the release binary first (no herdr update at all), then a
# reload of each unit that hands over; the others are skipped with a hint.
herdr_bin() {  # herdr_bin VERSION: the direct binary, logging every other call
# shellcheck disable=SC2016  # literal $ for the stub or the unit
    printf '#!/bin/bash\n[[ "$1" == --version ]] && { echo "herdr %s"; exit 0; }\necho "herdr $*" >> "%s"\n' "$1" "$log" > "$DEST"
    chmod +x "$DEST"
}
printf '0::/user.slice/user-1000.slice/user@1000.service/app.slice/herdr.service\n' > "$tmp/proc/700/cgroup"
units=$'herdr.service loaded active running Herdr agent runtime\nherdr-session@work.service loaded active running Herdr session work'
sysd() { STUB_OS=Linux STUB_UNITS="$units" STUB_PS="$server
  702 herdr --session solo server" "$@"; }
release_fixture "\"sha256:$good\""
herdr_bin 0.9.5
: > "$log"; out="$(sysd herdr_self_update 2>&1)" || fail "systemd update: $out"
cmp -s "$DEST" "$tmp/fix/asset" || fail "the release binary was not put in place: $out"
grep -qx 'systemctl --user reload herdr.service' "$log" || fail "herdr.service not reloaded: $(cat "$log")"
grep -q 'reload herdr-session@work' "$log" && fail "a unit without a handoff reload was reloaded"
grep -q '^herdr update' "$log" && fail "ran herdr update on a systemd host: $(cat "$log")"
[[ "$(grep -c 'reload herdr.service' "$log")" == 1 ]] || fail "herdr.service (listed and in a cgroup) reloaded twice"
[[ "$out" == *"herdr.service handed over"* ]] || fail "no success line: $out"
[[ "$out" == *"herdr-session@work.service keeps the old binary"*"ExecReload"*"herdr-handoff"*"MAINPID"* ]] || fail "no hint for the unit without a reload: $out"
[[ "$out" == *"server 702 runs outside systemd"* ]] || fail "no note for the server outside systemd: $out"
pass "systemd: release binary installed, the handoff unit reloaded, the other skipped with a hint, never herdr update"

# A failed reload warns with the journal command and goes on to the next unit.
unit_set herdr-session@work.service ExecReload "$handoff_reload"; unit_set herdr-session@work.service NotifyAccess all
unit_set herdr.service reload_rc 1
herdr_bin 0.9.5
: > "$log"; out="$(sysd herdr_self_update 2>&1)" || fail "a failed reload aborted: $out"
grep -qx 'systemctl --user reload herdr-session@work.service' "$log" || fail "stopped after the failed reload: $(cat "$log")"
[[ "$out" == *"reload herdr.service failed (status 1)"*"journalctl --user -u herdr.service"* ]] || fail "failed-reload warning: $out"
[[ "$out" == *"herdr-session@work.service handed over"* ]] || fail "second unit: $out"
grep -q '^herdr update' "$log" && fail "fell back to herdr update after a failed reload"
rm -f "$tmp/units/herdr.service/reload_rc"
pass "systemd: a failed reload warns (journalctl hint) and the next unit still reloads"

# Up to date: nothing downloaded, nothing reloaded, unless a unit's server
# still runs a replaced binary (an earlier reload failed).
herdr_bin 0.9.6
: > "$log"; out="$(sysd herdr_self_update 2>&1)"
grep -q 'curl .*releases/download' "$log" && fail "downloaded the release already installed"
grep -q 'reload' "$log" && fail "reloaded with nothing new: $(cat "$log")"
unit_set herdr.service MainPID 700; ln -sfn "$DEST (deleted)" "$tmp/proc/700/exe"
: > "$log"; out="$(sysd herdr_self_update 2>&1)"
grep -qx 'systemctl --user reload herdr.service' "$log" && ! grep -q 'reload herdr-session' "$log" || fail "stale server not reloaded alone: $(cat "$log")"
rm -f "$tmp/proc/700/exe"
pass "systemd: up to date means no download and no reload, except for a server on a replaced binary"

# NotifyAccess missing: not reloaded. Inside a pane, or a dry run: no change.
unit_set herdr.service NotifyAccess main; herdr_bin 0.9.5
: > "$log"; out="$(sysd herdr_self_update 2>&1)"
grep -q 'reload herdr.service' "$log" && fail "reloaded without NotifyAccess=all"
[[ "$out" == *"NotifyAccess=exec"* ]] || fail "no NotifyAccess warning: $out"
unit_set herdr.service NotifyAccess all; herdr_bin 0.9.5
: > "$log"; out="$(HERDR_ENV=1 sysd herdr_self_update 2>&1)"
grep -q 'reload\|^herdr\|^curl' "$log" && fail "acted inside a Herdr pane: $(cat "$log")"
[[ "$out" == *"tuidev update --packages from a plain shell"* ]] || fail "pane message: $out"
: > "$log"; out="$(DRY_RUN=true sysd herdr_self_update 2>&1)"
[[ "$out" == *"[DRY RUN] systemctl --user reload herdr.service"* && "$out" != *"$DEST update"* ]] || fail "dry run: $out"
grep -q 'reload\|^herdr update\|^curl' "$log" && fail "dry run changed something: $(cat "$log")"
pass "systemd: no reload without NotifyAccess=all, nothing inside a pane, a dry run only prints"

# No systemd (no units, or no user manager): herdr update --handoff as before.
printf '0::/user.slice/user-1000.slice/session-3.scope\n' > "$tmp/proc/700/cgroup"
: > "$log"; STUB_OS=Linux STUB_PS="$server" herdr_self_update >/dev/null 2>&1
grep -qx 'herdr update --handoff' "$log" || fail "no units: $(cat "$log")"
: > "$log"; STUB_NO_SYSTEMD=1 STUB_OS=Linux STUB_PS="$server" herdr_self_update >/dev/null 2>&1
grep -qx 'herdr update --handoff' "$log" && ! grep -q 'reload' "$log" || fail "no user manager: $(cat "$log")"
pass "no systemd units: herdr update --handoff as before"

# The service note: a unit file without a handoff reload gets the hint; one
# with it in a drop-in doesn't, and neither is told to add KillMode=process.
svc="$HOME/.config/systemd/user/herdr.service"; mkdir -p "$(dirname "$svc")"
# shellcheck disable=SC2016  # literal $ for the stub or the unit
printf '[Service]\nExecStart=/bin/bash -lc '"'"'exec "$HOME/.local/bin/herdr" server'"'"'\nRestart=on-failure\n' > "$svc"
out="$(herdr_service_note "$svc" 2>&1)"
[[ "$out" == *"never herdr update --handoff"*"herdr-handoff"* && "$out" != *KillMode* ]] || fail "unit note: $out"
mkdir -p "$svc.d"; printf '[Service]\nNotifyAccess=all\nExecReload=%%h/.local/bin/herdr-handoff %%n\n' > "$svc.d/handoff.conf"
[[ "$(herdr_service_note "$svc" 2>&1)" != *"herdr-handoff"* ]] || fail "a note despite the handoff drop-in"
rm -rf "$HOME/.config/systemd"
pass "herdr_service_note: hint for a unit without a handoff reload (drop-ins read), never KillMode=process"

# --- the migration ----------------------------------------------------------
run_migration() { HOMEBREW_PREFIX="$tmp/brew" STUB_PS="$server" bash "$MIGRATION" 2>&1; }
rm -f "$DEST" "$TUIDEV_MANIFEST_FILE"; ln -s "$tmp/brew/bin/herdr" "$DEST"
printf 'profile=desktop\nextra_packs=tmux\n' > "$TUIDEV_STATE_DIR/profile"
run_migration >/dev/null || fail "migration without the pack"
[[ -L "$DEST" ]] || fail "acted without the herdr pack"
printf 'profile=desktop\nextra_packs=tmux herdr\n' > "$TUIDEV_STATE_DIR/profile"
before="$(cat "$plist")"
: > "$log"; out="$(DRY_RUN=true run_migration)" || fail "dry migration: $out"
[[ -L "$DEST" && ! -f "$TUIDEV_MANIFEST_FILE" ]] && ! grep -q '^curl' "$log" || fail "dry migration changed something"
out="$(run_migration)" || fail "migration: $out"
[[ -f "$DEST" && ! -L "$DEST" ]] || fail "migration did not install the release binary"
grep -qx "tool $DEST" "$TUIDEV_MANIFEST_FILE" || fail "migration did not record the binary"
[[ "$(cat "$plist")" == "$before" ]] || fail "migration edited the user's LaunchAgent"
[[ "$out" == *"brew uninstall herdr"* ]] || fail "no cutover hint: $out"
grep -q '^brew\|^launchctl .*\(unload\|bootout\|load\)' "$log" && fail "migration ran brew or changed launchd: $(cat "$log")"
: > "$log"; out="$(run_migration)" || fail "second run: $out"
grep -q '^curl' "$log" && fail "second run downloaded again"
pass "migration: only with the pack, dry run changes nothing, installs and records once, never edits the plist, runs no brew or launchctl load"

rm -rf "$tmp/brew/Cellar/herdr"
: > "$log"; out="$(run_migration)"
[[ -z "$out" ]] && ! grep -q '^curl' "$log" || fail "nothing left to do should be silent: $out"
pass "migration is a no-op once the direct install is in place and Homebrew's is gone"

# --- update.sh --packages ---------------------------------------------------
# No package manager on this PATH: Herdr still updates, by itself, never brew.
export TUIDEV_REPO="$tmp/repo"; git init -q "$TUIDEV_REPO"
cat > "$DEST" <<EOF2
#!/bin/bash
case "\$1" in --version) echo "herdr 0.9.6" ;; *) echo "herdr \$*" >> "$log" ;; esac
EOF2
chmod +x "$DEST"
: > "$log"; out="$(STUB_PS="$server" STUB_OS=Linux bash "$LIB_DIR/../update.sh" --check < /dev/null 2>&1)" || fail "update --check: $out"
[[ "$out" == *"herdr"*"0.9.6, release binary"* ]] && ! grep -q '^herdr update' "$log" || fail "--check: $out"
: > "$log"; out="$(STUB_PS="$server" STUB_OS=Linux bash "$LIB_DIR/../update.sh" --packages --yes < /dev/null 2>&1)" || fail "update --packages: $out"
grep -qx 'herdr update --handoff' "$log" || fail "--packages did not hand off: $(cat "$log") $out"
grep -q '^brew' "$log" && fail "--packages ran brew"
pass "update.sh: --check reports the release binary, --packages runs herdr update --handoff"

# On a host whose server a systemd unit runs: --check says so; --packages
# installs the release binary and reloads, never herdr update.
printf '0::/user.slice/user-1000.slice/user@1000.service/app.slice/herdr.service\n' > "$tmp/proc/700/cgroup"
sed -i.bak 's/0\.9\.6/0.9.5/' "$DEST" && rm -f "$DEST.bak"
: > "$log"; out="$(STUB_PS="$server" STUB_OS=Linux bash "$LIB_DIR/../update.sh" --check < /dev/null 2>&1)" || fail "update --check (systemd): $out"
[[ "$out" == *"systemctl --user reload"* ]] && ! grep -q 'reload\|^herdr update' "$log" || fail "--check (systemd): $out"
: > "$log"; out="$(STUB_PS="$server" STUB_OS=Linux bash "$LIB_DIR/../update.sh" --packages --yes < /dev/null 2>&1)" || fail "update --packages (systemd): $out"
grep -qx 'systemctl --user reload herdr.service' "$log" && ! grep -q '^herdr update' "$log" || fail "--packages (systemd): $(cat "$log") $out"
printf '0::/user.slice/user-1000.slice/session-3.scope\n' > "$tmp/proc/700/cgroup"
pass "update.sh on a systemd host: --check names the reload, --packages installs and reloads, never herdr update"

# A Homebrew herdr: --check names the switch, --packages makes it (retryable).
mkdir -p "$keg"; printf 'brew herdr\n' > "$keg/herdr"; chmod +x "$keg/herdr"
rm -f "$DEST"; ln -s "$tmp/brew/bin/herdr" "$DEST"
: > "$log"; out="$(HOMEBREW_PREFIX="$tmp/brew" STUB_OS=Linux bash "$LIB_DIR/../update.sh" --check < /dev/null 2>&1)" || fail "update --check (brew): $out"
[[ "$out" == *"--packages installs the release binary"* && -L "$DEST" ]] && ! grep -q '^curl' "$log" || fail "--check on Homebrew's herdr: $out"
[[ "$out" == *"--migrations"* ]] && fail "--check points at --migrations, which can't retry: $out"
release_fixture "\"sha256:$(printf 'a%.0s' {1..64})\""
out="$(HOMEBREW_PREFIX="$tmp/brew" bash "$LIB_DIR/../update.sh" --packages --yes < /dev/null 2>&1)" || fail "update --packages (failed download): $out"
[[ -L "$DEST" && "$out" == *"checksum mismatch"*"tries again"* ]] || fail "a failed switch: $out"
release_fixture "\"sha256:$good\""
out="$(HOMEBREW_PREFIX="$tmp/brew" bash "$LIB_DIR/../update.sh" --packages --yes < /dev/null 2>&1)" || fail "update --packages (brew): $out"
[[ -f "$DEST" && ! -L "$DEST" ]] && cmp -s "$DEST" "$tmp/fix/asset" || fail "--packages did not switch to the release binary: $out"
grep -qx "tool $DEST" "$TUIDEV_MANIFEST_FILE" || fail "--packages did not record the binary"
[[ "$out" == *"brew uninstall herdr"* ]] && ! grep -q '^brew' "$log" || fail "switch: no cutover hint, or ran brew: $out"
pass "update.sh: Homebrew's herdr is switched by --packages (a failed download retried next run); --check says so"

# A broken binary can't abort update.sh.
printf '#!/bin/sh\nexit 1\n' > "$DEST"; chmod +x "$DEST"
out="$(STUB_OS=Linux bash "$LIB_DIR/../update.sh" --check < /dev/null 2>&1)" || fail "a broken herdr aborted update --check: $out"
[[ "$out" == *"herdr"*"(unknown, release binary"* ]] || fail "broken binary: $out"
pass "update.sh survives a herdr that fails --version"

# --- health_check.sh: HERDR_LOG_WARN_MB -------------------------------------
eval "$(sed -n '/^check_herdr_logs() {/,/^}/p' "$LIB_DIR/../health_check.sh")"
mkdir -p "$tmp/herdrcfg"; head -c 2097152 /dev/zero > "$tmp/herdrcfg/herdr-server.log"
for bad in 50MB abc ""; do
    out="$(set -u; OPT_WARN=0; HERDR_CONFIG_DIR="$tmp/herdrcfg" HERDR_LOG_WARN_MB="$bad" check_herdr_logs 2>&1; echo "end $OPT_WARN")" \
        || fail "HERDR_LOG_WARN_MB=$bad aborted: $out"
    [[ "$out" == "end 0" ]] || fail "HERDR_LOG_WARN_MB=$bad should fall back to 50: $out"
done
out="$(OPT_WARN=0; HERDR_CONFIG_DIR="$tmp/herdrcfg" HERDR_LOG_WARN_MB=1 check_herdr_logs 2>&1; echo "end $OPT_WARN")"
[[ "$out" == *"herdr-server.log 2M"*"end 1" ]] || fail "a 2 MB log over a 1 MB bar: $out"
pass "check_herdr_logs: a bad HERDR_LOG_WARN_MB falls back to 50 instead of aborting"

# --- health_check.sh: outdated integrations ---------------------------------
# Only a plain name goes into the suggested command: never shell syntax, never
# a word the shell would glob.
eval "$(sed -n '/^check_herdr_upgrade() {/,/^}/p' "$LIB_DIR/../health_check.sh")"
mkdir -p "$tmp/hc/bin" "$tmp/hc/cwd"; : > "$tmp/hc/cwd/GLOBBED"
cat > "$tmp/hc/bin/herdr" <<'EOF2'
#!/bin/bash
[[ "$1 $2" == "integration status" ]] && printf '%s\n' "claude: outdated" "pi (experimental): outdated" '$(touch x): outdated' "*: outdated" "codex: current"
exit 0
EOF2
chmod +x "$tmp/hc/bin/herdr"
out="$(cd "$tmp/hc/cwd" && OPT_WARN=0 PATH="$tmp/hc/bin:$PATH" HERDR_CONFIG_DIR="$tmp/hc" check_herdr_upgrade 2>&1)"
[[ "$out" == *"herdr integrations outdated: claude pi (run: herdr integration install claude; herdr integration install pi)"* \
    && "$out" != *"\$("* && "$out" != *GLOBBED* ]] || fail "outdated integration names: $out"
pass "check_herdr_upgrade: only plain integration names reach the suggested command"

# A stale server a systemd unit runs: the hint is the unit's reload, not
# herdr update --handoff.
# shellcheck disable=SC2016  # literal $ for the stub or the unit
printf '#!/bin/bash\n[[ "$1" == status ]] && echo "server_binary_stale: yes"\nexit 0\n' > "$tmp/hc/bin/herdr"
printf '0::/user.slice/user-1000.slice/user@1000.service/app.slice/herdr.service\n' > "$tmp/proc/700/cgroup"
out="$(OPT_WARN=0 STUB_OS=Linux STUB_PS="$server" PATH="$tmp/hc/bin:$PATH" HERDR_CONFIG_DIR="$tmp/hc" check_herdr_upgrade 2>&1)"
[[ "$out" == *"no herdr update --handoff: the server is systemd unit herdr.service, which hands it over itself: systemctl --user reload herdr.service"* ]] \
    || fail "stale server under systemd: $out"
printf '0::/user.slice/user-1000.slice/session-3.scope\n' > "$tmp/proc/700/cgroup"
out="$(OPT_WARN=0 STUB_OS=Linux STUB_PS="$server" PATH="$tmp/hc/bin:$PATH" HERDR_CONFIG_DIR="$tmp/hc" check_herdr_upgrade 2>&1)"
[[ "$out" == *"herdr update --handoff moves it live, panes and all; tuidev check --fix runs it"* ]] || fail "stale server outside systemd: $out"
out="$(OPT_WARN=0 HERDR_ENV=1 STUB_OS=Linux STUB_PS="$server" PATH="$tmp/hc/bin:$PATH" HERDR_CONFIG_DIR="$tmp/hc" check_herdr_upgrade 2>&1)"
[[ "$out" == *"no herdr update --handoff: this shell runs inside a Herdr pane, where herdr update refuses: detach (Ctrl+b q), then run herdr update --handoff (or tuidev check --fix) from a plain shell"* ]] \
    || fail "stale server, checked from inside Herdr: $out"
pass "check_herdr_upgrade: a stale server systemd runs points at the unit's reload, one checked from inside Herdr at a plain shell, others at herdr update --handoff and --fix"

# --fix hands a stale server over (herdr update --handoff, stdin closed) when
# that is safe, and asks again; from inside Herdr, or with a supervisor that
# would restart the server, it runs nothing. The release binary is the stub
# (HERDR_INSTALL_DIR), stale until its handoff ran.
eval "$(sed -n '/^run_fix() {/,/^}/p; /^fix_quiet() {/,/^}/p; /^fix_herdr_handoff() {/,/^}/p' "$LIB_DIR/../health_check.sh")"
cat > "$tmp/hc/bin/herdr" <<EOF2
#!/bin/bash
echo "herdr \$* stdin=\$([[ -t 0 ]] && echo tty || echo closed)" >> "$log"
case "\$1 \${2:-}" in
    "update --handoff") : > "$tmp/hc/handed" ;;
    "status ") [[ -e "$tmp/hc/handed" ]] && echo "server_binary_stale: no" || echo "server_binary_stale: yes" ;;
esac
exit 0
EOF2
chmod +x "$tmp/hc/bin/herdr"
hc_fix() { ( FIX=true FIX_DONE=" " DRY_RUN="${1:-false}" OPT_WARN=0 STUB_OS=Linux STUB_PS="$server" PATH="$tmp/hc/bin:$PATH" HERDR_INSTALL_DIR="$tmp/hc/bin" \
    HERDR_CONFIG_DIR="$tmp/hc" check_herdr_upgrade 2>&1 ); }
rm -f "$tmp/hc/handed"; : > "$log"
out="$(hc_fix true)"
[[ "$out" == *"[DRY RUN] herdr update --handoff"* && ! -e "$tmp/hc/handed" ]] || fail "--fix --dry-run handed over: $out"
out="$(hc_fix)"
grep -qx "herdr update --handoff stdin=closed" "$log" || fail "--fix did not run herdr update --handoff with stdin closed: $(cat "$log")"
[[ "$out" == *"--fix: herdr update --handoff"* && "$out" == *"herdr server handed over to the new binary"* && "$out" != *"older binary"* ]] || fail "--fix handoff: $out"
rm -f "$tmp/hc/handed"; : > "$log"
out="$(HERDR_ENV=1 hc_fix)"
! grep -q "update --handoff" "$log" && [[ "$out" == *"older binary than the client (no herdr update --handoff: this shell runs inside a Herdr pane"* ]] || fail "--fix from inside Herdr: $out"
printf '0::/user.slice/user-1000.slice/user@1000.service/app.slice/herdr.service\n' > "$tmp/proc/700/cgroup"
out="$(hc_fix)"
! grep -q "update --handoff" "$log" && [[ "$out" == *"no herdr update --handoff: the server is systemd unit herdr.service"* ]] || fail "--fix with a systemd unit: $out"
printf '0::/user.slice/user-1000.slice/session-3.scope\n' > "$tmp/proc/700/cgroup"
pass "check_herdr_upgrade --fix: herdr update --handoff (stdin closed) only where safe, then asks again; never from inside Herdr or past a supervisor"

# --fix's handoff may install a newer release (Herdr's own updater picks the
# file): a binary that changed is checked as herdr_self_update checks one
# (release_attest, through gh); one that did not change asks gh nothing.
# The stub herdr rewrites itself on update --handoff when HERDR_NEW is set; gh
# is logged in, and its attestation verifies unless GH_BAD is set.
cp "$tmp/hc/bin/herdr" "$tmp/hc/herdr.orig"
cat > "$tmp/hc/bin/herdr" <<EOF2
#!/bin/bash
echo "herdr \$* stdin=\$([[ -t 0 ]] && echo tty || echo closed)" >> "$log"
if [[ "\$1 \${2:-}" == "update --handoff" && -n "\${HERDR_NEW:-}" ]]; then echo "# new release" >> "\$0"; fi
exit 0
EOF2
chmod +x "$tmp/hc/bin/herdr"
mkdir -p "$tmp/gh"
cat > "$tmp/gh/gh" <<EOF2
#!/bin/bash
echo "gh \$*" >> "$log"
case "\$1 \${2:-}" in
    "auth status") exit 0 ;;
    "attestation verify") [[ -z "\${GH_BAD:-}" ]] ;;
    *) exit 0 ;;   # gh api: the release has an attestation
esac
EOF2
chmod +x "$tmp/gh/gh"
hh() { ( STUB_OS=Linux STUB_PS="$server" PATH="$tmp/gh:$tmp/hc/bin:$PATH" HERDR_INSTALL_DIR="$tmp/hc/bin" fix_herdr_handoff 2>&1; echo "rc=$?" ); }
rm -f "$tmp/hc/handed"; : > "$log"
out="$(hh)"
[[ "$out" == *"rc=0" ]] && grep -qx "herdr update --handoff stdin=closed" "$log" && ! grep -q '^gh' "$log" || fail "an unchanged binary: $out $(cat "$log")"
rm -f "$tmp/hc/handed"; : > "$log"
out="$(HERDR_NEW=1 hh)"
grep -qx "gh attestation verify $tmp/hc/bin/herdr --repo herdrdev/herdr" "$log" && [[ "$out" == *"built by herdrdev/herdr (attestation verified)"*"rc=0" ]] \
    || fail "a new release: not attested: $out $(cat "$log")"
rm -f "$tmp/hc/handed"; : > "$log"
out="$(GH_BAD=1 HERDR_NEW=1 hh)"
[[ "$out" == *"its attestation does not verify for herdrdev/herdr"* && "$out" == *"did not verify; reinstall it with: tuidev install --pack herdr"*"rc=1" ]] \
    || fail "a new release that does not verify: $out $(cat "$log")"
cp "$tmp/hc/herdr.orig" "$tmp/hc/bin/herdr"; rm -f "$tmp/hc/handed"
pass "fix_herdr_handoff: a release its herdr update --handoff installed is attested as an update's is; a failed check fails the repair"

# After tuidev update put a new herdr in place: a server still on the old
# binary is named, with exactly what moves it.
rm -f "$tmp/hc/handed"
out="$(STUB_OS=Linux STUB_PS="$server" HERDR_INSTALL_DIR="$tmp/hc/bin" herdr_stale_server_note 2>&1)"
[[ "$out" == *"the running server still uses the old binary. To move it live, panes and all, run: herdr update --handoff (tuidev check --fix runs it too)"* ]] || fail "stale note: $out"
out="$(HERDR_ENV=1 STUB_OS=Linux STUB_PS="$server" HERDR_INSTALL_DIR="$tmp/hc/bin" herdr_stale_server_note 2>&1)"
[[ "$out" == *"no handoff runs from here: this shell runs inside a Herdr pane"*"from a plain shell"* ]] || fail "stale note inside Herdr: $out"
: > "$tmp/hc/handed"
out="$(STUB_OS=Linux STUB_PS="$server" HERDR_INSTALL_DIR="$tmp/hc/bin" herdr_stale_server_note 2>&1)"; [[ -z "$out" ]] || fail "a current server noted: $out"
out="$(DRY_RUN=true STUB_OS=Linux STUB_PS="$server" HERDR_INSTALL_DIR="$tmp/hc/bin" herdr_stale_server_note 2>&1)"; [[ -z "$out" ]] || fail "a dry run asked herdr: $out"
pass "herdr_stale_server_note: after an update, a server on the old binary is named with herdr update --handoff, or why not from here"

# --- uninstall.sh -----------------------------------------------------------
# The binary is a tool: never removed in the helpers step, only when asked,
# and never while a server runs from it (or can't be told apart from it).
cp "$tmp/fix/asset" "$DEST"
uninstall() {  # uninstall MANIFEST-RECORDS [ARGS...] (stdin: the answers)
    local records="$1"; shift
    mkdir -p "$TUIDEV_STATE_DIR"; printf '%s\n' "$records" > "$TUIDEV_MANIFEST_FILE"
    STUB_OS=Linux bash "$LIB_DIR/../../uninstall.sh" "$@" 2>&1
}
printf '#!/bin/sh\n' > "$HOME/.local/bin/notify.sh"
out="$(printf 'ynnn' | uninstall "file $DEST
file $HOME/.local/bin/notify.sh")" || fail "uninstall (legacy record, declined): $out"
[[ ! -e "$HOME/.local/bin/notify.sh" ]] || fail "helpers step skipped notify.sh"
[[ -f "$DEST" && "$out" == *"kept $DEST (rm $DEST removes it)"* ]] || fail "a legacy file record removed herdr unasked: $out"
pass "uninstall: a herdr recorded as a file (older installs) is a tool too; declining keeps it and prints rm"

mkdir -p "$tmp/proc/700"; ln -sfn "$DEST" "$tmp/proc/700/exe"
out="$(STUB_PS="$server" uninstall "tool $DEST" --all < /dev/null)" || fail "uninstall (server running): $out"
[[ -f "$DEST" && "$out" == *"a Herdr server runs from it"*"rm $DEST"* ]] || fail "removed the binary a server runs: $out"
rm -f "$tmp/proc/700/exe"
out="$(STUB_PS="$server" uninstall "tool $DEST" --all < /dev/null)" || fail "uninstall (server, exe unknown): $out"
[[ -f "$DEST" ]] || fail "removed the binary while a server's binary was unknown"
ln -sfn "$keg/herdr" "$tmp/proc/700/exe"
out="$(STUB_PS="$server" uninstall "tool $DEST" --dry-run --all < /dev/null)" || fail "uninstall --dry-run: $out"
[[ -f "$DEST" && "$out" == *"rm -f $DEST"* ]] || fail "dry run: $out"
out="$(STUB_PS="$server" uninstall "tool $DEST" --all < /dev/null)" || fail "uninstall (server on another binary): $out"
[[ ! -e "$DEST" && -x "$keg/herdr" ]] || fail "uninstall --all kept an unused binary, or touched Homebrew's: $out"
pass "uninstall: removes the binary only when asked and no server runs from it (or can't tell); prints rm otherwise"

# --- release_install: the reason a caller's to-do carries --------------------
release_fixture "\"sha256:$good\""
rm -f "$DEST"
RELEASE_ERROR=""
STUB_CURL_DL_FAIL=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" > "$tmp/rel.out" 2>&1 && fail "a failed download succeeded"
[[ "$RELEASE_ERROR" == "download of herdr-macos-aarch64 failed: curl: (6) Could not resolve host: github.com" ]] || fail "RELEASE_ERROR after a failed download: $RELEASE_ERROR"
grep -q "download of herdr-macos-aarch64 failed: curl: (6) Could not resolve host" "$tmp/rel.out" || fail "the warning has no reason: $(cat "$tmp/rel.out")"
[[ ! -e "$DEST" && -z "$(find "$HOME/.local/bin" -name '.herdr-*')" ]] || fail "a failed download left files: $(ls -a "$HOME/.local/bin")"
STUB_CURL_28=1 release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null 2>&1 && fail "an API timeout succeeded"
[[ "$RELEASE_ERROR" == *"GitHub API (curl: (28) Operation timed out)" ]] || fail "RELEASE_ERROR after an API timeout: $RELEASE_ERROR"
release_install herdrdev/herdr latest herdr-macos-aarch64 "$DEST" >/dev/null 2>&1 || fail "install after failures"
[[ -z "$RELEASE_ERROR" ]] || fail "a success kept the last reason: $RELEASE_ERROR"
pass "release_install keeps the reason it printed (curl's own message for a download) in RELEASE_ERROR, and clears it on success"

# --- the herdr pack: what a failed install says, and leaves to do ------------
# pack ARGS... — the herdr pack's function in a subshell, then its to-dos.
pack() (
    # shellcheck source=../install/packs/herdr.sh disable=SC1091
    . "$LIB_DIR/../install/packs/herdr.sh" >/dev/null 2>&1
    set +e
    "$@"
    print_todos
)
HCONF="$HOME/.config/herdr/config.toml"
rm -rf "$DEST" "$HOME/.config/herdr" "$HOME/.local/lib/tuidev"
out="$(STUB_CURL_DL_FAIL=1 pack herdr_install 2>&1)"
[[ "$out" == *"⚠ herdr not installed: download of herdr-macos-aarch64 failed: curl: (6) Could not resolve host: github.com (continuing"* ]] || fail "no reason for a failed download: $out"
[[ "$(grep -c 'Could not resolve host' <<< "$out")" == 1 ]] || fail "the reason is said more than once: $out"
[[ "$out" == *"To do by hand:"$'\n'"  1. Install herdr: tuidev install --pack herdr" ]] || fail "the to-do: $out"
[[ "$out" == *"ℹ Try again: tuidev install --pack herdr"$'\n'"ℹ Or by hand: download herdr-macos-aarch64 from https://github.com/herdrdev/herdr/releases,"* ]] \
    || fail "the by-hand recipe goes on info lines: $out"
[[ "$out" != *"herdr pack complete"* ]] || fail "a pack that installed nothing claims it is complete: $out"
[[ ! -e "$DEST" && ! -e "$HCONF" ]] || fail "a failed install wrote herdr or its config"
release_fixture "\"sha256:$(printf 'b%.0s' {1..64})\""
out="$(pack herdr_install 2>&1)"
[[ "$out" == *"herdr not installed: herdr-macos-aarch64 checksum mismatch"* && "$(grep -c 'checksum mismatch' <<< "$out")" == 1 ]] \
    || fail "a checksum mismatch, said once: $out"
release_fixture "\"sha256:$good\""
out="$(STUB_OS=FreeBSD pack herdr_install 2>&1)"
[[ "$out" == *"herdr not installed: herdr publishes no release binary for FreeBSD arm64"* \
    && "$out" == *"Install herdr another way (https://herdr.dev), then: tuidev install --pack herdr"* \
    && "$(grep -c 'no release binary for FreeBSD' <<< "$out")" == 1 ]] \
    || fail "an unsupported platform: $out"
[[ "$out" != *"github.com/herdrdev/herdr/releases"* ]] || fail "an unsupported platform was sent to download a binary that does not exist: $out"
pass "the herdr pack: a failed download, checksum or platform says why once, on its warning, and its to-do names the command"

# Homebrew's herdr is still there when the release binary can't be: the rest
# of the pack runs with it (config, plugin, keys), and the to-do says to switch.
keg2="$tmp/brew2/Cellar/herdr/0.9.4/bin"; mkdir -p "$keg2"
cat > "$keg2/herdr" <<STUB
#!/bin/bash
echo "keg-herdr \$*" >> "$log"
case "\$1 \$2" in
    "plugin list") [[ ! -e "$tmp/linked" ]] || echo "- tuidev.link (tuidev link) enabled" ;;
    "plugin link") if [[ -n "\${STUB_LINK_FAIL:-}" ]]; then echo "error: plugin manifest invalid" >&2; echo "  at line 3" >&2; exit 1; fi
                   : > "$tmp/linked" ;;
    "plugin unlink") rm -f "$tmp/linked" ;;
esac
exit 0
STUB
chmod +x "$keg2/herdr"
rm -f "$DEST"; ln -s "$keg2/herdr" "$DEST"; : > "$log"
out="$(STUB_CURL_DL_FAIL=1 pack herdr_install 2>&1)"
[[ "$out" == *"Homebrew's herdr stays for now; its release binary could not be installed: download of herdr-macos-aarch64 failed"* ]] || fail "brew fallback: $out"
[[ "$out" == *"Switch herdr to its release binary: tuidev install --pack herdr"* && "$(grep -c 'Could not resolve host' <<< "$out")" == 1 ]] || fail "brew fallback to-do, the reason once: $out"
grep -q '^keg-herdr plugin link ' "$log" || fail "the plugin was not linked with Homebrew's herdr: $(cat "$log")"
grep -q 'tuidev\.link\.palette' "$HCONF" || fail "the palette key was not written with Homebrew's herdr"
pass "the herdr pack: with Homebrew's herdr in place, a failed download still links the plugin and binds the palette"

# The plugin link fails: its reason, no keys, and a to-do that binds them too.
rm -rf "$HOME/.config/herdr" "$HOME/.local/lib/tuidev" "$tmp/linked"
out="$(STUB_CURL_DL_FAIL=1 STUB_LINK_FAIL=1 pack herdr_install 2>&1)"
[[ "$out" == *"⚠ could not link the tuidev.link plugin, so the palette key, prefix+a (ctrl+b a), is not bound: error: plugin manifest invalid (continuing)"* ]] || fail "link failure reason: $out"
[[ "$out" == *"ℹ   herdr plugin link "*" said that. An older herdr may not read this plugin: compare herdr --version"* ]] || fail "link failure: what to look at: $out"
[[ "$out" == *"Link the tuidev.link plugin, once herdr plugin link no longer fails as it did: tuidev install --pack herdr, from a normal pane, not a tuidev popup (prefix+a, prefix+u)"* ]] \
    || fail "link failure to-do: $out"
[[ "$out" == *"ℹ herdr pack done, with the follow-ups above (listed again at the end)"* && "$out" != *"herdr pack complete"* ]] || fail "a pack with to-dos claims it is complete: $out"
! grep -q 'tuidev-keys' "$HCONF" 2>/dev/null || fail "keys written for a plugin that is not linked"
# The keys block can't be written (its markers don't pair up): said, with a to-do.
printf '%s\n' '# >>> tuidev managed (tuidev-keys) >>>' 'x = 1' >> "$HCONF"
out="$(STUB_CURL_DL_FAIL=1 pack herdr_install 2>&1)"
[[ "$out" == *"the palette key, prefix+a (ctrl+b a), was not written to $HCONF"* && "$out" == *"Bind the palette key in Herdr: fix the tuidev-keys markers"* ]] \
    || fail "an unwritable keys block: $out"
rm -rf "$HOME/.config/herdr" "$HOME/.local/lib/tuidev" "$tmp/linked" "$DEST"
# Started from a tuidev popup (TUIDEV_PLUGIN_PANE): no link, which would close
# it; the to-do says where to run the pack instead.
rm -rf "$HOME/.config/herdr" "$HOME/.local/lib/tuidev" "$tmp/linked"; ln -s "$keg2/herdr" "$DEST"
out="$(STUB_CURL_DL_FAIL=1 TUIDEV_PLUGIN_PANE=1 pack herdr_install 2>&1)"
[[ "$out" == *"from here would close this popup"* && "$out" == *"Link the tuidev.link plugin: tuidev install --pack herdr, from a normal pane, not a tuidev popup (prefix+a, prefix+u)"* ]] \
    || fail "from a popup: $out"
[[ "$out" != *"update --configs"* ]] || fail "from a popup: another command for the same thing: $out"
rm -rf "$HOME/.config/herdr" "$HOME/.local/lib/tuidev" "$tmp/linked" "$DEST"
pass "the herdr pack: a failed link keeps herdr's first line and says what to look at; one command, one phrase for where to run it"

# herdr_path_note: the release binary in place, its directory not on PATH.
cp "$tmp/fix/asset" "$DEST"; chmod +x "$DEST"
out="$(herdr_path_note; print_todos)"
[[ "$out" == *"herdr is at $DEST, but $HOME/.local/bin is not on this PATH; add this line to your shell's startup file: export PATH=\"\$HOME/.local/bin:\$PATH\""* \
    && "$out" == *"Put $HOME/.local/bin on your PATH, so a shell finds herdr"* ]] || fail "off-PATH note: $out"
# tuidev's ~/.zshrc block puts ~/.local/bin on PATH: a new terminal, no to-do.
# shellcheck disable=SC2016  # the .zshrc's own text
{ echo '# >>> tuidev managed (tuidev-zshrc) >>>'; echo 'path=("$HOME/.local/bin" $path)'; echo '# <<< tuidev managed (tuidev-zshrc) <<<'; } > "$HOME/.zshrc"
out="$(herdr_path_note; print_todos)"
[[ "$out" == *"tuidev's ~/.zshrc block puts it there: open a new terminal"* && "$out" != *"To do"* ]] || fail "off-PATH with the .zshrc block: $out"
out="$(HERDR_INSTALL_DIR="$HOME/opt" herdr_path_by_zshrc && echo yes || true)"; [[ -z "$out" ]] || fail "a HERDR_INSTALL_DIR of your own is not what the block adds"
rm -f "$HOME/.zshrc"
out="$(PATH="$HOME/.local/bin:$PATH" herdr_path_note)"; [[ -z "$out" ]] || fail "the release binary on PATH: $out"
rm -f "$DEST"; out="$(herdr_path_note)"; [[ -z "$out" ]] || fail "no herdr at all is not a PATH problem: $out"
pass "herdr_path_note: the release binary off PATH is said, with the export line"

# --- agent detection overrides ----------------------------------------------
# A fake herdr reads the shipped captures the way the real one does: from the
# manifests on disk, as XDG_CONFIG_HOME points it. The remote alone misses the
# blocked ones unless STUB_REMOTE_COVERS; an override reads them as blocked
# (STUB_REJECT: Herdr rejects it and uses the remote); a neg_* capture is
# never blocked. STUB_NO_HERDR: no herdr that runs.
# shellcheck source=./config_write.sh disable=SC1091
. "$LIB_DIR/config_write.sh"
DETECT_SRC="$LIB_DIR/../../configs/herdr/agent-detection"
OVR="$HOME/.config/herdr/agent-detection/agy.toml"
REMOTE="$HOME/.local/state/herdr/agent-detection/remote/agy.toml"
mkdir -p "${REMOTE%/*}"
remote_at() {  # remote_at VERSION [EXTRA-RULE-ID]
    printf 'id = "agy"\nversion = "%s"\nmin_engine_version = 1\n\n[[rules]]\nid = "permission_prompt"\nstate = "blocked"\n' "$1" > "$REMOTE"
    [[ -z "${2:-}" ]] || printf '\n[[rules]]\nid = "%s"\nstate = "blocked"\n' "$2" >> "$REMOTE"
}
cat > "$DEST" <<STUB
#!/bin/bash
[[ -z "\${STUB_NO_HERDR:-}" ]] || exit 127
echo "herdr \$*" >> "$log"
[[ "\$1" != --session ]] || { s="\$2"; shift 2; [[ " \${STUB_RELOAD_FAIL:-} " != *" \$s "* ]] || exit 1; }
case "\$1 \$2" in
    "session list") [[ -n "\${STUB_SESSIONS:-}" ]] || exit 1
        printf '{"sessions":[%s]}\n' "\$STUB_SESSIONS" ;;
    "server reload-agent-manifests") exit "\${STUB_RELOAD_RC:-0}" ;;
    "agent explain")
        f="\$4"; o="\${XDG_CONFIG_HOME:-\$HOME/.config}/herdr/agent-detection/agy.toml"
        src="remote:$REMOTE"; state=idle
        [[ ! -f "\$o" || -n "\${STUB_REJECT:-}" ]] || src="\$o"
        case "\${f##*/}" in
            neg_*) [[ -z "\${STUB_NEG_BLOCKED:-}" || "\$src" == remote:* ]] || state=blocked ;;
            *) [[ "\$src" != remote:* && -z "\${STUB_REMOTE_COVERS:-}" ]] && state=blocked
               [[ -z "\${STUB_REMOTE_COVERS:-}" ]] || state=blocked ;;
        esac
        printf '{"agent":"agy","state":"%s","manifest_source":"%s"}\n' "\$state" "\$src" ;;
esac
STUB
chmod +x "$DEST"
detect() { herdr_detection_sync "$DEST" "$DETECT_SRC" 2>&1; }
reset_detect() { rm -rf "$HOME/.config/herdr" "$TUIDEV_STATE_DIR/herdr-detection"; : > "$log"; }

# The shipped rules and captures: one id per rule, a rule never split by a
# blank line (the render takes one paragraph per rule), captures of both kinds.
n_fix="$(find "$DETECT_SRC/fixtures/agy" -name '*.txt' | wc -l | tr -d ' ')"
[[ "$n_fix" -ge 6 && -n "$(find "$DETECT_SRC/fixtures/agy" -name 'neg_*.txt')" ]] || fail "the agy captures are missing: $n_fix"
ids="$(grep -E '^id = ' "$DETECT_SRC/agy.rules.toml")"
[[ -z "$(sort <<< "$ids" | uniq -d)" && "$(grep -c '^\[\[rules\]\]' "$DETECT_SRC/agy.rules.toml")" == "$(wc -l <<< "$ids" | tr -d ' ')" ]] \
    || fail "agy.rules.toml: one id per rule, none twice: $ids"
split="$(awk 'BEGIN { RS = "" } /(^|\n)[a-z_]+ *=/ && !/\[\[rules\]\]/ { print }' "$DETECT_SRC/agy.rules.toml")"
[[ -z "$split" ]] || fail "agy.rules.toml: a rule split by a blank line: $split"
pass "herdr detection: the shipped agy rules, one per paragraph, and captures of both kinds"

# No herdr to ask: the override is written blind, marked as tuidev's.
reset_detect; remote_at 2026.10.05.1
out="$(STUB_NO_HERDR=1 detect)"
herdr_detection_managed "$OVR" || fail "no override written, or not marked: $out"
[[ "$(herdr_detection_built_from "$OVR")" == 2026.10.05.1 && "$(herdr_manifest_version "$OVR")" == 2026.10.05.1 ]] || fail "built from: $(head -n 8 "$OVR")"
grep -q 'id = "permission_prompt"' "$OVR" && grep -q 'id = "subagent_approval_banner"' "$OVR" && grep -q 'id = "dialog_navigate_footer_statusline"' "$OVR" \
    || fail "the override is not the remote plus tuidev's rules: $(cat "$OVR")"
! grep -q 'Rules tuidev adds' "$OVR" || fail "the rules file's header went into the override"
if command -v python3 >/dev/null 2>&1 && python3 -c 'import tomllib' 2>/dev/null; then
    python3 -I -c 'import sys, tomllib; d = tomllib.load(open(sys.argv[1], "rb")); assert d["id"] == "agy" and len(d["rules"]) == 4' "$OVR" \
        || fail "the override is not valid TOML with 4 rules"
fi
pass "herdr detection: with no herdr to ask, the override is the cached remote plus tuidev's rules, marked and versioned"

# A herdr to ask, no server: checked on disk, written, nothing reloaded.
reset_detect
out="$(detect)"
herdr_detection_managed "$OVR" || fail "not written when the remote misses the screens: $out"
grep -q "agent explain --file .*/neg_" "$log" || fail "the override was not read back: $(cat "$log")"
! grep -q 'reload-agent-manifests' "$log" || fail "reloaded with no server: $(cat "$log")"
# A server: a new remote is rebuilt and loaded; a rule id the remote already
# has is the remote's.
remote_at 2026.11.01.1 dialog_navigate_footer; : > "$log"
out="$(STUB_PS="$server" detect)"
[[ "$(herdr_detection_built_from "$OVR")" == 2026.11.01.1 ]] || fail "not rebuilt on the new remote: $out"
[[ "$(grep -c 'id = "dialog_navigate_footer"' "$OVR")" == 1 ]] || fail "a rule id the remote has went in twice: $(cat "$OVR")"
grep -q 'reload-agent-manifests' "$log" || fail "a changed override was not loaded: $(cat "$log")"
[[ "$out" != *"read wrong"* ]] || fail "the captures read wrong: $out"
: > "$log"; out="$(STUB_PS="$server" detect)"
! grep -q 'reload-agent-manifests' "$log" || fail "an unchanged override was reloaded: $out"
# The reload fails: said, with the command.
remote_at 2026.11.02.1
out="$(STUB_PS="$server" STUB_RELOAD_RC=1 detect)"
[[ "$out" == *"session default did not reload its agy detection manifest; run herdr --session default server reload-agent-manifests"* ]] || fail "a failed reload: $out"
# Every running session is reloaded by name; a stopped one is not; the one
# that fails is named.
sessions='{"name":"default","running":true},{"name":"work","running":true},{"name":"old","running":false}'
remote_at 2026.11.02.2; : > "$log"
out="$(STUB_PS="$server" STUB_SESSIONS="$sessions" STUB_RELOAD_FAIL=work detect)"
grep -qx 'herdr --session default server reload-agent-manifests' "$log" && grep -qx 'herdr --session work server reload-agent-manifests' "$log" \
    || fail "not every running session reloaded: $(cat "$log")"
! grep -q -- '--session old' "$log" || fail "a stopped session was reloaded: $(cat "$log")"
[[ "$out" == *"session work did not reload"* && "$out" != *"session default did not"* ]] || fail "the failed session is not the one named: $out"
# Herdr rejects the rendered file: not installed over the working one.
remote_at 2026.11.03.1; cp "$OVR" "$tmp/prev"
out="$(STUB_REJECT=1 detect)"
cmp -s "$OVR" "$tmp/prev" && [[ "$out" == *"Herdr does not load tuidev's agy override"* ]] || fail "a rejected override: $out"
pass "herdr detection: checked on disk before it goes in, loaded only when it changed and a server runs; a failed reload or a rejected file is said"

# The remote catches up: the override and its manifest record go, and stay gone.
TUIDEV_MANIFEST_ENABLED=1 detect >/dev/null
tuidev_manifest_has file "$OVR" || fail "the override is not recorded"
out="$(STUB_REMOTE_COVERS=1 detect)"
[[ ! -e "$OVR" && "$out" == *"Herdr's own agy manifest (2026.11.03.1) reads every blocked agy screen"* ]] || fail "not dropped once the remote covers: $out"
! tuidev_manifest_has file "$OVR" || fail "the record of a removed override stays"
out="$(STUB_REMOTE_COVERS=1 detect)"; [[ ! -e "$OVR" ]] || fail "written again after the remote covered: $out"
out="$(STUB_NO_HERDR=1 detect)"; [[ ! -e "$OVR" ]] || fail "written again with no herdr to ask, at the covered version: $out"
# Written blind at a new version, then dropped at that same version once a
# herdr can say the remote covers it.
remote_at 2026.12.01.1
out="$(STUB_NO_HERDR=1 detect)"; herdr_detection_managed "$OVR" || fail "a new remote with no herdr to ask: $out"
out="$(STUB_REMOTE_COVERS=1 detect)"; [[ ! -e "$OVR" ]] || fail "a blind override is never dropped at its own version: $out"
out="$(detect)"; herdr_detection_managed "$OVR" || fail "the remote misses them again, and no override comes back: $out"
pass "herdr detection: dropped (record too) while the remote alone reads the blocked screens, back when it doesn't"

# tuidev's rules read a neg_* screen as blocked: the file is not updated.
remote_at 2026.12.02.1; cp "$OVR" "$tmp/prev"
out="$(STUB_NEG_BLOCKED=1 detect)"
cmp -s "$OVR" "$tmp/prev" && [[ "$out" == *"read a screen that needs no one as blocked, so the override is not updated"*"neg_"* ]] || fail "an override that blocks a neg_ capture went in: $out"
out="$(detect)"; [[ "$(herdr_detection_built_from "$OVR")" == 2026.12.02.1 ]] || fail "not rebuilt once the rules read right: $out"
remote_at 2026.12.01.1; detect >/dev/null
# A remote that no longer covers forgets the earlier "covered".
STUB_REMOTE_COVERS=1 detect >/dev/null; [[ -f "$TUIDEV_STATE_DIR/herdr-detection/agy.covered" ]] || fail "no covered record"
detect >/dev/null; [[ ! -f "$TUIDEV_STATE_DIR/herdr-detection/agy.covered" ]] || fail "a covered record outlived a remote that misses the screens"
# Missing: a remote fetched, no override, never found covered (a first install).
rm -f "$OVR"
[[ "$(herdr_detection_missing "$DETECT_SRC")" == agy ]] || fail "missing: $(herdr_detection_missing "$DETECT_SRC")"
detect >/dev/null; [[ -z "$(herdr_detection_missing "$DETECT_SRC")" ]] || fail "still missing after a sync"
rm -f "$REMOTE"; out="$(rm -f "$OVR"; detect)"
[[ "$out" == *"Herdr has not fetched its agy detection manifest yet"* && -z "$(herdr_detection_missing "$DETECT_SRC")" ]] || fail "no remote: $out"
remote_at 2026.12.01.1; detect >/dev/null
pass "herdr detection: rules that block a screen needing no one are not put in; a stale \"covered\" is forgotten; a missing override is listed"

# XDG_CONFIG_HOME and XDG_STATE_HOME move both folders, as they do Herdr's.
xdg="$tmp/xdg"; mkdir -p "$xdg/state/herdr/agent-detection/remote"; cp "$REMOTE" "$xdg/state/herdr/agent-detection/remote/agy.toml"
out="$(XDG_CONFIG_HOME="$xdg/config" XDG_STATE_HOME="$xdg/state" STUB_NO_HERDR=1 detect)"
herdr_detection_managed "$xdg/config/herdr/agent-detection/agy.toml" || fail "XDG: not written under XDG_CONFIG_HOME: $out"
rm -rf "$xdg"
pass "herdr detection: every running session reloads by name; XDG folders are Herdr's"

# Stale: tuidev check names it once Herdr has a newer remote.
[[ -z "$(herdr_detection_stale)" ]] || fail "stale right after a sync: $(herdr_detection_stale)"
remote_at 2026.12.03.1
[[ "$(herdr_detection_stale)" == "agy 2026.12.01.1 2026.12.03.1" ]] || fail "stale: $(herdr_detection_stale)"
pass "herdr detection: an override behind Herdr's remote is listed as stale"

# tuidev check names it, with --fix as the fix; --fix rebuilds it (the same
# sync), --fix --dry-run says so and writes nothing.
eval "$(sed -n '/^check_herdr_detection() {/,/^}/p; /^fix_herdr_detect() {/,/^}/p; /^print_fix() {/,/^}/p' "$LIB_DIR/../health_check.sh")"; export TUIDEV_REACH_SHOWN=true
hc_detect() { ( FIX="${1:-false}" DRY_RUN="${2:-false}" FIX_DONE=" " OPT_WARN=0 REPO_DIR="$LIB_DIR/../.." BRIEF=false FIX_SEEN=$'\n' check_herdr_detection 2>&1 ); }
out="$(hc_detect)"
[[ "$out" == *"tuidev's agy override is built on remote manifest 2026.12.01.1, and Herdr now has 2026.12.03.1"*"Fix: tuidev check --fix"* ]] || fail "check, stale: $out"
out="$(hc_detect true true)"
[[ "$out" == *"[DRY RUN] Herdr agent detection"* && "$(herdr_detection_built_from "$OVR")" == 2026.12.01.1 ]] || fail "--fix --dry-run: $out"
out="$(hc_detect true)"
[[ "$(herdr_detection_built_from "$OVR")" == 2026.12.03.1 && "$out" == *"follow Herdr's remote manifests again"* && "$out" != *"⚠"* ]] || fail "--fix did not rebuild: $out"
rm -f "$OVR"; out="$(hc_detect)"
[[ "$out" == *"Herdr has fetched its agy manifest, and tuidev's agy rules are not in yet"* ]] || fail "check, missing: $out"
out="$(hc_detect true)"; herdr_detection_managed "$OVR" || fail "--fix did not add the missing override: $out"
pass "tuidev check: a stale or missing override names --fix, which runs the sync (nothing under --dry-run)"

# scripts/herdr_detection.sh, what the sampler runs: the same sync, only for
# an install with the herdr pack, and never beside a running update.
HD="$LIB_DIR/../herdr_detection.sh"
remote_at 2026.12.04.1
printf 'profile=custom\ncore=true\nremote=false\nsandbox=false\nui=false\nextras=false\nextra_packs=tmux\n' > "$TUIDEV_STATE_DIR/profile"
bash "$HD" >/dev/null 2>&1 || fail "herdr_detection.sh failed"
[[ "$(herdr_detection_built_from "$OVR")" == 2026.12.03.1 ]] || fail "synced for an install without the herdr pack"
printf 'profile=custom\ncore=true\nremote=false\nsandbox=false\nui=false\nextras=false\nextra_packs=herdr\n' > "$TUIDEV_STATE_DIR/profile"
printf '%s %s\n' "$$" "$(LC_ALL=C ps -o lstart= -p $$ | awk 'NF { $1 = $1; print; exit }')" > "$TUIDEV_STATE_DIR/update.lock"
rc=0; bash "$HD" >/dev/null 2>&1 || rc=$?
[[ $rc -eq 75 ]] || fail "herdr_detection.sh with the lock held exited $rc, not 75"
[[ "$(herdr_detection_built_from "$OVR")" == 2026.12.03.1 ]] || fail "synced while an update held the lock"
rm -f "$TUIDEV_STATE_DIR/update.lock"
bash "$HD" --dry-run >/dev/null 2>&1; [[ "$(herdr_detection_built_from "$OVR")" == 2026.12.03.1 ]] || fail "--dry-run wrote"
bash "$HD" >/dev/null 2>&1 || fail "herdr_detection.sh failed"
[[ "$(herdr_detection_built_from "$OVR")" == 2026.12.04.1 && ! -e "$TUIDEV_STATE_DIR/update.lock" ]] || fail "herdr_detection.sh did not rebuild, or left its lock"
grep -qx "file $OVR" "$TUIDEV_MANIFEST_FILE" || fail "herdr_detection.sh did not record the override"
rm -f "$TUIDEV_STATE_DIR/profile"
pass "herdr_detection.sh: the pack's sync alone, recorded in the manifest; nothing without the herdr pack (exit 0), beside a running update (exit 75), or under --dry-run"

# A hand-written override is never touched, by the sync or uninstall.
printf 'id = "agy"\nversion = "mine"\n' > "$OVR"; cp "$OVR" "$tmp/own"
out="$(detect)"
cmp -s "$OVR" "$tmp/own" && [[ "$out" == *"is your own agy detection override"* ]] || fail "a hand-written override was touched: $out"
herdr_detection_remove_all "$DEST"; cmp -s "$OVR" "$tmp/own" || fail "uninstall removed a hand-written override"
# Dry run: nothing written.
reset_detect
out="$(DRY_RUN=true detect)"; [[ ! -e "$OVR" && ! -d "$TUIDEV_STATE_DIR/herdr-detection" ]] || fail "a dry run wrote: $out"
# Uninstall removes tuidev's, and reloads a running server.
detect >/dev/null; herdr_detection_managed "$OVR" || fail "no override to remove"
: > "$log"; STUB_PS="$server" herdr_detection_remove_all "$DEST"
[[ ! -e "$OVR" ]] && grep -q 'reload-agent-manifests' "$log" || fail "uninstall left tuidev's override, or did not reload"
rm -rf "$HOME/.config/herdr" "$HOME/.local/state/herdr" "$TUIDEV_STATE_DIR/herdr-detection"
pass "herdr detection: a hand-written override is the user's; dry runs write nothing; uninstall removes tuidev's"

# The real herdr, when this machine has one and its cached remote agy
# manifest: the shipped rules on that remote read every capture as expected.
# Read-only: explain reads the files on disk (a scratch XDG_CONFIG_HOME), no
# server involved.
real_herdr="$(PATH="$REAL_PATH" command -v herdr 2>/dev/null)" || real_herdr=""
real_remote="$REAL_HOME/.local/state/herdr/agent-detection/remote/agy.toml"
if [[ -n "$real_herdr" && -f "$real_remote" ]]; then
    mkdir -p "$tmp/real/herdr/agent-detection"
    herdr_detection_render "$real_remote" "$DETECT_SRC/agy.rules.toml" > "$tmp/real/herdr/agent-detection/agy.toml"
    rc=0; out="$(HOME="$REAL_HOME" PATH="$REAL_PATH" herdr_detection_fixtures "$real_herdr" agy "$DETECT_SRC/fixtures/agy" all "$tmp/real")" || rc=$?
    [[ $rc -eq 0 ]] || fail "real herdr ($("$real_herdr" --version 2>/dev/null)): status $rc: $out"
    pass "herdr detection (real $("$real_herdr" --version 2>/dev/null), remote $(herdr_manifest_version "$real_remote")): every shipped agy capture reads as expected"
else
    echo "SKIP: herdr detection on the real herdr: no herdr, or no cached remote agy manifest"
fi
