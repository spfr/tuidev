#!/bin/bash
# scripts/lib/release.sh - install one asset of a GitHub release, checked
# against the sha256 digest the release itself lists.
#
# Source after ui.sh. Idempotent; safe to source multiple times.
#
#   . "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
#   . "$(dirname "${BASH_SOURCE[0]}")/release.sh"
#
# Exposes:
#   release_json REPO TAG                the release's API record (TAG: latest or vX.Y.Z)
#   release_asset_field JSON ASSET KEY   one field of one asset (digest, browser_download_url)
#   release_install REPO TAG ASSET DEST  download, verify, and put ASSET at DEST
#
# The GitHub API lists a `digest` (sha256:HEX) for every release asset. An
# asset without one, or a download that doesn't match it, is refused and DEST
# is left as it was. The download lands in a temp file beside DEST and
# replaces it in one rename, so a process running the old DEST keeps its inode
# and a failed download never leaves half a binary. Nothing is piped into a
# shell. An interrupt (Ctrl-C, SIGTERM, SIGHUP) mid-download removes the temp
# file and then acts as it would have: the caller's own trap runs, or the
# shell dies of the signal. Needs curl and jq. Under DRY_RUN it only says what
# it would fetch: no network, no writes. On success RELEASE_TAG holds the tag
# it installed; on failure RELEASE_ERROR holds why, in one line, which it
# also prints as a warning unless RELEASE_QUIET is set (a caller that puts the
# reason in its own warning, so it is said once). Under TUIDEV_CONFIGS_ONLY=1
# (tuidev check --fix re-applying configs) it downloads nothing, says so in
# an info line, leaves DEST as it was, sets RELEASE_SKIPPED=true and returns
# 0: a skip, not a failure. A caller that goes on to use DEST checks
# RELEASE_SKIPPED first.

if [[ -n "${_TUIDEV_RELEASE_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_RELEASE_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"

# shellcheck disable=SC2034  # read by callers
RELEASE_TAG=""
# shellcheck disable=SC2034  # read by callers
RELEASE_ERROR=""
# shellcheck disable=SC2034  # read by callers
RELEASE_SKIPPED=false

# _release_fail MSG — keep MSG as the reason, and print it as the warning it
# is, unless RELEASE_QUIET is set: then the caller prints it, once.
_release_fail() {
    # shellcheck disable=SC2034  # read by callers
    RELEASE_ERROR="$1"
    [[ -n "${RELEASE_QUIET:-}" ]] || print_warning "$1"
}

# _release_bounded SECS CMD...: CMD's stdout, abandoned after SECS seconds
# (timeout, else gtimeout, else a background watchdog). The output goes through
# a 0600 temp file, not a pipe, so a child the kill leaves behind cannot hold
# the caller's command substitution open; the file is removed as soon as it is
# read. Fails when CMD fails or times out.
_release_bounded() {
    local secs="$1" f pid wd rc=0; shift
    f="$(umask 077; mktemp "${TMPDIR:-/tmp}/tuidev-rel-out.XXXXXX")" || return 1
    if command_exists timeout; then
        timeout "$secs" "$@" > "$f" 2>/dev/null < /dev/null || rc=$?
    elif command_exists gtimeout; then
        gtimeout "$secs" "$@" > "$f" 2>/dev/null < /dev/null || rc=$?
    else
        "$@" > "$f" 2>/dev/null < /dev/null &
        pid=$!
        # The watchdog's own sleep goes with it when the command ends first.
        (
            sleep "$secs" &
            sp=$!
            trap 'kill "$sp" 2>/dev/null; exit 0' TERM
            wait "$sp"
            kill "$pid" 2>/dev/null
        ) > /dev/null 2>&1 &
        wd=$!
        { wait "$pid" || rc=$?; } 2> /dev/null
        { kill "$wd" || true; } > /dev/null 2>&1
        { wait "$wd" || true; } > /dev/null 2>&1
    fi
    [[ $rc -eq 0 ]] && cat "$f"
    rm -f "$f"
    return "$rc"
}

# _release_token: a GitHub token for github.com, or nothing. GH_TOKEN and
# GITHUB_TOKEN first, then the gh CLI's (host-pinned, so an Enterprise token is
# never sent to api.github.com, and bounded: a locked keyring must not hang
# the install). A gh that fails or times out means no token. A token with
# anything beyond the characters GitHub's use is dropped, so it cannot break
# the curl config line it is written into. xtrace is off while the token is
# handled, so `bash -x` never prints it.
_release_token() {
    local xt="" token ok='^[A-Za-z0-9_.~+/=-]+$'
    case $- in *x*) xt=1 ;; esac
    { set +x; } 2>/dev/null
    token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
    if [[ -z "$token" ]] && command_exists gh; then
        token="$(_release_bounded "${TUIDEV_GH_TOKEN_TIMEOUT:-5}" gh auth token --hostname github.com || true)"
    fi
    [[ "$token" =~ $ok ]] && printf '%s' "$token"
    [[ -z "$xt" ]] || set -x
    return 0
}

# release_json REPO TAG [TOKEN]: TOKEN defaults to _release_token's; pass an
# empty one to go unauthenticated. The token reaches curl on stdin (its
# config), never in argv where `ps` shows it. A call made with a token that
# curl reports as HTTP 401 or 403 is tried once more without it (a stale token
# must not turn a call that works anonymously into a 401); a timeout, a 5xx or
# a 404 is not retried. On failure curl's own message goes to stderr, then one
# `tuidev-auth:` line when a token was in play: `token-used` (no retry) or
# `token-rejected-401|403` (the anonymous retry failed too).
release_json() {
    local url="https://api.github.com/repos/$1/releases/latest" token="" xt="" errf="" rc=0 code=""
    [[ "$2" == latest ]] || url="https://api.github.com/repos/$1/releases/tags/$2"
    case $- in *x*) xt=1 ;; esac
    { set +x; } 2>/dev/null
    if [[ $# -ge 3 ]]; then token="$3"; else token="$(_release_token)"; fi
    if [[ -n "$token" ]]; then
        errf="$(umask 077; mktemp "${TMPDIR:-/tmp}/tuidev-rel-err.XXXXXX")" || errf=/dev/null
        printf 'header = "Authorization: Bearer %s"\n' "$token" |
            curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 \
                -H 'Accept: application/vnd.github+json' -K - "$url" 2> "$errf" || rc=$?
        token=""
        if [[ $rc -eq 0 ]]; then
            [[ "$errf" == /dev/null ]] || rm -f "$errf"
            [[ -z "$xt" ]] || set -x
            return 0
        fi
        code="$(grep -o 'returned error: 40[13]' "$errf" 2>/dev/null | head -n 1)" || code=""
        code="${code##* }"
        if [[ -z "$code" ]]; then cat "$errf" >&2 2>/dev/null || true; fi
        [[ "$errf" == /dev/null ]] || rm -f "$errf"
        if [[ -z "$code" ]]; then
            echo "tuidev-auth: token-used" >&2
            [[ -z "$xt" ]] || set -x
            return "$rc"
        fi
        rc=0
        curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 \
            -H 'Accept: application/vnd.github+json' "$url" < /dev/null || rc=$?
        [[ $rc -eq 0 ]] || echo "tuidev-auth: token-rejected-$code" >&2
        [[ -z "$xt" ]] || set -x
        return "$rc"
    fi
    [[ -z "$xt" ]] || set -x
    curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 \
        -H 'Accept: application/vnd.github+json' "$url" < /dev/null
}

release_asset_field() {
    printf '%s' "$1" | jq -r --arg a "$2" --arg k "$3" \
        'first(.assets[]? | select(.name == $a) | .[$k] // empty) // empty' 2>/dev/null
}

# The temp file a download is writing, and the traps it displaced (bash 3.2
# also reports the shell's traps to `trap -p` in a command substitution).
_RELEASE_TMP=""
_RELEASE_TRAP_INT="" _RELEASE_TRAP_TERM="" _RELEASE_TRAP_HUP=""
_RELEASE_TRAPPED=false

_release_traps_set() {
    _RELEASE_TRAP_INT="$(trap -p INT)"
    _RELEASE_TRAP_TERM="$(trap -p TERM)"
    _RELEASE_TRAP_HUP="$(trap -p HUP)"
    _RELEASE_TRAPPED=true
    trap '_release_interrupted INT' INT
    trap '_release_interrupted TERM' TERM
    trap '_release_interrupted HUP' HUP
}

# Once only: after an interrupt, the caller's traps are already back.
_release_traps_restore() {
    local t
    [[ "$_RELEASE_TRAPPED" == true ]] || return 0
    _RELEASE_TRAPPED=false
    trap - INT TERM HUP
    for t in "$_RELEASE_TRAP_INT" "$_RELEASE_TRAP_TERM" "$_RELEASE_TRAP_HUP"; do
        [[ -z "$t" ]] || eval "$t"
    done
    _RELEASE_TRAP_INT="" _RELEASE_TRAP_TERM="" _RELEASE_TRAP_HUP="" _RELEASE_TMP=""
}

# Clean up, put the displaced traps back, then do what the signal would have
# done without us: run the caller's trap for it, or re-raise it on this very
# (sub)shell so it dies of it. (Re-raising doesn't reach a caller's trap: bash
# 3.2 drops a signal that arrives while its own trap runs.) bash 3.2 has no
# BASHPID; a child exec'd from a command substitution reports the shell that
# ran it as its parent.
_release_interrupted() {
    local sig="$1" saved
    [[ -z "$_RELEASE_TMP" ]] || rm -f "$_RELEASE_TMP" "$_RELEASE_TMP.err"
    eval "saved=\"\${_RELEASE_TRAP_$sig}\""
    _release_traps_restore
    if [[ -n "$saved" ]]; then
        eval "set -- $saved"   # trap -- 'ACTION' SIGNAME
        eval "$3"              # in this function's scope: its locals shadow
    else
        kill -s "$sig" "${BASHPID:-$(exec sh -c 'echo "$PPID"')}"
    fi
}

# Download URL to PART, check it against WANT, and rename it onto DEST.
# curl's own message (offline, a proxy, a timeout) is the reason given.
_release_fetch() {
    local asset="$1" url="$2" want="$3" part="$4" dest="$5" got err
    if ! curl -fsSL --retry 2 --connect-timeout 10 --max-time 300 -o "$part" "$url" 2> "$part.err"; then
        err="$(grep -v '^[[:space:]]*$' "$part.err" 2>/dev/null | head -n 1)" || err=""
        rm -f "$part" "$part.err"
        _release_fail "download of $asset failed${err:+: $err}"
        return 1
    fi
    rm -f "$part.err"
    got="$(file_sha256 "$part")"
    if [[ "$got" != "$want" ]]; then
        rm -f "$part"
        _release_fail "$asset checksum mismatch (expected $want, got ${got:-none}); nothing installed"
        return 1
    fi
    # shellcheck disable=SC2154  # repo: release_install's local
    if ! release_attest "$repo" "$part" "$want" "$asset"; then
        rm -f "$part"
        return 1
    fi
    if ! chmod 755 "$part" || ! mv -f "$part" "$dest"; then
        rm -f "$part"
        _release_fail "could not put $asset in place at $dest"
        return 1
    fi
}

# release_attest REPO FILE SHA256 NAME — where it can be checked, that FILE was
# built by REPO's own workflow. The digest only says it is the file the same API
# lists; a GitHub attestation says who built it. Needs a logged-in gh, and not
# every release has one, so only an attestation that exists and fails refuses.
release_attest() {
    local repo="$1" file="$2" sha="$3" name="$4"
    command_exists gh && gh auth status >/dev/null 2>&1 || return 0
    if gh attestation verify "$file" --repo "$repo" >/dev/null 2>&1; then
        print_success "$name: built by $repo (attestation verified)"
        return 0
    fi
    if gh api "repos/$repo/attestations/sha256:$sha" >/dev/null 2>&1; then
        _release_fail "$name: its attestation does not verify for $repo; not trusting it"
        return 1
    fi
    return 0
}

release_install() {
    local repo="$1" tag="$2" asset="$3" dest="$4" json want url part rc=0
    RELEASE_TAG="" RELEASE_ERROR="" RELEASE_SKIPPED=false
    if [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]]; then
        # shellcheck disable=SC2034  # read by callers
        RELEASE_SKIPPED=true
        print_info "$asset ($tag): not downloaded by a configs-only run (tuidev check --fix)"
        return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${YELLOW}[DRY RUN]${NC} download $asset ($tag) from github.com/$repo, check its sha256, install as $dest"
        return 0
    fi
    if ! command_exists curl || ! command_exists jq; then
        _release_fail "downloading $asset needs curl and jq"
        return 1
    fi
    if [[ -L "$dest" && -d "$dest" ]]; then
        _release_fail "$dest links to a directory; not replacing it"
        return 1
    fi
    local api_err="" errf auth=""
    if ! errf="$(umask 077; mktemp "${TMPDIR:-/tmp}/tuidev-rel-err.XXXXXX")"; then
        _release_fail "could not create a temp file for the GitHub API check"
        return 1
    fi
    if ! json="$(release_json "$repo" "$tag" 2> "$errf")"; then
        api_err="$(cat "$errf" 2>/dev/null || true)"
        rm -f "$errf"
        auth="$(printf '%s\n' "$api_err" | sed -n 's/^tuidev-auth: //p' | tail -n 1)"
        api_err="$(printf '%s\n' "$api_err" | grep -v '^tuidev-auth: ' || true)"
        if [[ "$auth" == token-rejected-401 && "$api_err" == *"returned error: 403"* ]]; then
            _release_fail "GitHub token was rejected (HTTP 401), and the anonymous retry hit the rate limit (HTTP 403) reading $repo $tag — fix or unset GH_TOKEN/GITHUB_TOKEN, or retry later"
        elif [[ "$auth" == token-rejected-403 && "$api_err" == *"returned error: 403"* ]]; then
            _release_fail "GitHub API refused (HTTP 403) reading $repo $tag, with and without the token — retry later"
        elif [[ "$api_err" == *"returned error: 403"* ]]; then
            if [[ -n "$auth" ]]; then
                _release_fail "GitHub API refused (HTTP 403) reading $repo $tag, even with a token — retry later"
            else
                _release_fail "GitHub API rate limit (HTTP 403) reading $repo $tag — run 'gh auth login' or retry later"
            fi
        else
            _release_fail "could not read release $tag of $repo from the GitHub API${api_err:+ (${api_err%%$'\n'*})}"
        fi
        return 1
    fi
    rm -f "$errf"
    want="$(release_asset_field "$json" "$asset" digest)"
    want="$(printf '%s' "${want#sha256:}" | tr 'A-F' 'a-f')"
    if ! [[ "$want" =~ ^[0-9a-f]{64}$ ]]; then
        _release_fail "$repo $tag lists no sha256 digest for $asset; refusing to install it unverified"
        return 1
    fi
    url="$(release_asset_field "$json" "$asset" browser_download_url)"
    case "$url" in
        "https://github.com/$repo/releases/download/"*) ;;
        *) _release_fail "unexpected download URL for $asset: ${url:-none}"; return 1 ;;
    esac

    if ! mkdir -p "$(dirname "$dest")"; then
        _release_fail "could not create $(dirname "$dest")"
        return 1
    fi
    _release_traps_set
    if part="$(mktemp "$(dirname "$dest")/.${asset}.XXXXXX")"; then
        _RELEASE_TMP="$part"
        _release_fetch "$asset" "$url" "$want" "$part" "$dest" || rc=$?
    else
        # shellcheck disable=SC2034  # read by callers
        RELEASE_ERROR="could not create a temp file in $(dirname "$dest")"
        rc=1
    fi
    _release_traps_restore
    [[ $rc -eq 0 ]] || return "$rc"
    # shellcheck disable=SC2034  # read by callers
    RELEASE_TAG="$(printf '%s' "$json" | jq -r '.tag_name // empty' 2>/dev/null)"
    return 0
}
