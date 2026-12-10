#!/bin/bash
# shellcheck disable=SC2015,SC2034  # "A && B || fail" fails on either; DRY_RUN is read by libs
# Unit tests for scripts/lib/spotlight.sh, scripts/spotlight.sh, and read-only
# validation of scripts/lib/spotlight.jxa.
# Run: bash scripts/lib/test_spotlight.sh  -> exit 0 on pass.
#
# Everything uses a throwaway HOME and TUIDEV_SPOTLIGHT_HELPER stub, so the
# real macOS Spotlight Search Privacy list is never read or changed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-spotlight-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/home" "$tmp/bin" "$tmp/state"
HOME="$(cd "$tmp/home" && pwd -P)"
export HOME TUIDEV_NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL TUIDEV_PERF_DIRS TUIDEV_PERF_INDEX_MIN TUIDEV_PERF_HOTSPOT_MIN \
    BUN_INSTALL_CACHE_DIR CARGO_HOME PNPM_HOME npm_config_store_dir XDG_DATA_HOME XDG_STATE_HOME \
    GOPATH GOCACHE GOMODCACHE GOENV npm_config_cache \
    FNM_DIR NVM_DIR RUSTUP_HOME PYENV_ROOT MISE_DATA_DIR YARN_CACHE_FOLDER DENO_DIR \
    PLAYWRIGHT_BROWSERS_PATH CYPRESS_CACHE_FOLDER
mkdir -p "$HOME/Library/pnpm/store" "$HOME/workspace"
TUIDEV_STATE_DIR="$HOME/.config/tuidev"
export TUIDEV_STATE_DIR
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"

# Stateful fake helper backed by $tmp/state/excluded. Set state/avail=0 to
# simulate exit 3 (unsupported / sandboxed).
cat > "$tmp/bin/spotlight-helper" <<EOF
#!/bin/bash
set -euo pipefail
state="$tmp/state"
list="\$state/excluded"
avail="\$state/avail"
if [[ -f "\$avail" && "\$(cat "\$avail")" == "0" ]]; then
    echo "spotlight: unsupported: CoreServices exclusion API not available" >&2
    exit 3
fi
canon() {
    local p="\$1"
    while [[ "\$p" == ?*/ ]]; do p="\${p%/}"; done
    if [[ -d "\$p" && ! -L "\$p" ]]; then
        (cd "\$p" && pwd -P) 2>/dev/null || printf '%s\n' "\$p"
    else
        printf '%s\n' "\$p"
    fi
}
cmd="\${1:-}"
case "\$cmd" in
    probe) exit 0 ;;
    list) [[ -f "\$list" ]] && cat "\$list" || true ;;
    add)
        p="\${2:-}"
        [[ -n "\$p" ]] || { echo "spotlight: path must not be empty" >&2; exit 1; }
        [[ -L "\${p%/}" ]] && { echo "spotlight: refusing symbolic link: \$p" >&2; exit 1; }
        [[ -d "\$p" ]] || { echo "spotlight: directory does not exist: \$p" >&2; exit 1; }
        c="\$(canon "\$p")"
        touch "\$list"
        if grep -Fxq "\$c" "\$list"; then
            echo "already excluded: \$c"
        else
            printf '%s\n' "\$c" >> "\$list"
            echo "added: \$c"
        fi ;;
    remove)
        p="\${2:-}"
        c="\$(canon "\$p")"
        touch "\$list"
        if grep -Fxq "\$c" "\$list"; then
            grep -Fxv "\$c" "\$list" > "\$list.tmp" || true
            mv "\$list.tmp" "\$list"
            echo "removed: \$c"
        else
            echo "not in the exclusion list: \$c"
        fi ;;
    *) echo "usage: helper <probe|list|add|remove>" >&2; exit 2 ;;
esac
EOF
chmod +x "$tmp/bin/spotlight-helper"
export TUIDEV_SPOTLIGHT_HELPER="$tmp/bin/spotlight-helper"

# Stubs for system commands used by `tuidev spotlight status`.
# shellcheck disable=SC2016
{
    stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
    stub pnpm   'exit 0'
    stub go     'exit 1'
    stub uv     'exit 1'
    stub npm    'exit 1'
    stub uname  'case "${1:-}" in ""|-s) echo "${FAKE_UNAME:-Darwin}" ;; *) exec /usr/bin/uname "$@" ;; esac'
    stub mdutil 'echo "/:"; echo "	Indexing enabled."'
    stub mdfind 'dir="$2"; k=indexed; case "$4" in *"ContentChangeDate >= \$time.now(-"*) k=changed ;; *"kMDItemFSName == '\''*'\''"*) k=raw ;; esac
      f="'"$tmp"'/state/$k.$(basename "$dir")"; [[ -f "$f" ]] && cat "$f" || echo 0'
    stub ps 'printf "%%CPU     TIME COMM\n 1.0  0:30.00 /System/Library/Metadata.framework/Support/mds_stores\n"'
    stub sysctl 'case "$2" in kern.boottime) echo "{ sec = $(( $(date +%s) - 36000 )), usec = 0 }" ;; esac'
    stub open 'echo "open $*" >> "'"$tmp"'/state/open.calls"'
}
export PATH="$tmp/bin:$PATH"

# shellcheck source=./ui.sh disable=SC1091
. "$SCRIPT_DIR/ui.sh"
# shellcheck source=./spotlight.sh disable=SC1091
. "$SCRIPT_DIR/spotlight.sh"

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1" >&2; exit 1; }

# 1. Library predicates: spotlight_available, add, list, parent exclusion match, remove.
is_macos() { return 0; }
is_linux() { return 1; }
_SPOTLIGHT_AVAIL=""
spotlight_available || fail "spotlight_available failed when helper available"
out="$(spotlight_add "$HOME/Library/pnpm/store")"
[[ "$out" == "added: "* ]] || fail "spotlight_add did not add: $out"
spotlight_is_excluded "$HOME/Library/pnpm/store" || fail "excluded store not reported as excluded"
mkdir -p "$HOME/Library/pnpm/store/v11"
by="$(spotlight_excluded_by "$HOME/Library/pnpm/store/v11")"
[[ "$by" == *"/Library/pnpm/store" ]] || fail "child directory not matched by excluded parent: $by"
out="$(spotlight_add "$HOME/Library/pnpm/store")"
[[ "$out" == "already excluded: "* ]] || fail "repeat add was not idempotent: $out"
out="$(spotlight_remove "$HOME/Library/pnpm/store")"
[[ "$out" == "removed: "* ]] || fail "spotlight_remove failed: $out"
! spotlight_is_excluded "$HOME/Library/pnpm/store" || fail "removed store still excluded"
pass "spotlight.sh: available, add, idempotency, ancestor match, and remove"

# 2. DRY_RUN previews without changing state.
DRY_RUN=true
out="$(spotlight_add "$HOME/workspace")"
[[ "$out" == *"[DRY RUN] would run: tuidev spotlight add"* ]] || fail "DRY_RUN add output unexpected: $out"
! spotlight_is_excluded "$HOME/workspace" || fail "DRY_RUN modified exclusion list"
DRY_RUN=false
pass "spotlight.sh: DRY_RUN makes no changes"

# 3. Unavailable API (exit 3) caches as unavailable.
echo 0 > "$tmp/state/avail"
_SPOTLIGHT_AVAIL=""
! spotlight_available || fail "spotlight_available returned 0 when helper returned 3"
rm -f "$tmp/state/avail"
_SPOTLIGHT_AVAIL=""
spotlight_available || fail "spotlight_available did not recover after clearing cache"
pass "spotlight.sh: exit 3 handled cleanly"

# 4. CLI: status, add, list, remove, disk.log, dry-run, and missing-on-disk marker.
echo 25000 > "$tmp/state/indexed.store"
echo 15 > "$tmp/state/changed.store"
echo 40000 > "$tmp/state/indexed.workspace"
mkdir -p "$HOME/gone-dir"
"$REPO_DIR/scripts/spotlight.sh" add "$HOME/gone-dir" >/dev/null
rmdir "$HOME/gone-dir"
out="$("$REPO_DIR/scripts/spotlight.sh" status)"
[[ "$out" == *"Indexing:   enabled on /"* ]] || fail "status missing indexing state: $out"
[[ "$out" == *"Privacy API: available"* ]] || fail "status missing API state: $out"
[[ "$out" == *"~/gone-dir [missing on disk]"* ]] || fail "status missing stale marker: $out"
[[ "$out" == *"~/Library/pnpm/store — 25000 files (package store, 15 changed in the last day)"* ]] \
    || fail "status missing recommended candidate: $out"
[[ "$out" == *"~/workspace — 40000 files (code folder)"* ]] || fail "status missing optional candidate: $out"
"$REPO_DIR/scripts/spotlight.sh" remove "$HOME/gone-dir" >/dev/null
rm -f "$TUIDEV_STATE_DIR/disk.log"

out="$("$REPO_DIR/scripts/spotlight.sh" add --dry-run "$HOME/Library/pnpm/store")"
[[ "$out" == *"[DRY RUN]"* && ! -e "$TUIDEV_STATE_DIR/disk.log" ]] || fail "CLI --dry-run wrote log or missed preview: $out"

out="$("$REPO_DIR/scripts/spotlight.sh" add "$HOME/Library/pnpm/store")"
[[ "$out" == *"Excluded ~/Library/pnpm/store (verified in Search Privacy)"* \
    && "$out" == *"undo: tuidev spotlight remove"* ]] || fail "CLI add output wrong: $out"
grep -q $'\tspotlight\tadd\t' "$TUIDEV_STATE_DIR/disk.log" || fail "CLI add not logged to disk.log"
list_out="$("$REPO_DIR/scripts/spotlight.sh" list)"
[[ "$list_out" == *"Library/pnpm/store" ]] || fail "CLI list missing store: $list_out"

# Once excluded, status no longer flags it as an unexcluded candidate.
out="$("$REPO_DIR/scripts/spotlight.sh" status)"
[[ "$out" != *"~/Library/pnpm/store — 25000 files"* ]] || fail "excluded store still listed as candidate: $out"

out="$("$REPO_DIR/scripts/spotlight.sh" remove "$HOME/Library/pnpm/store")"
[[ "$out" == *"Removed ~/Library/pnpm/store from Search Privacy"* ]] || fail "CLI remove output wrong: $out"
grep -q $'\tspotlight\tremove\t' "$TUIDEV_STATE_DIR/disk.log" || fail "CLI remove not logged to disk.log"

# Paths with spaces: add, list, child exclusion check, disk.log quoting, remove.
mkdir -p "$HOME/Library/Application Support/My App/Cache"
out="$("$REPO_DIR/scripts/spotlight.sh" add "$HOME/Library/Application Support/My App")"
[[ "$out" == *"Excluded ~/Library/Application Support/My App"* ]] || fail "CLI add with spaces failed: $out"
spotlight_is_excluded "$HOME/Library/Application Support/My App/Cache" || fail "child under spaced path not excluded"
grep -q 'My\\ App' "$TUIDEV_STATE_DIR/disk.log" || fail "spaced path not shell-quoted in disk.log"
out="$("$REPO_DIR/scripts/spotlight.sh" remove "$HOME/Library/Application Support/My App")"
[[ "$out" == *"Removed ~/Library/Application Support/My App"* ]] || fail "CLI remove with spaces failed: $out"
rm -rf "$HOME/Library/Application Support"
pass "spotlight CLI: status, list, add, remove, spaces, dry-run, and disk.log"

# 4b. Cache roots, agent dirs, agent desktop apps, parent deduplication, and --fix.
mkdir -p "$HOME/Library/Caches/Homebrew" "$HOME/.cache/pip" "$HOME/.claude/worktrees" "$HOME/.grok" "$HOME/Library/Application Support/Claude"
echo 15001 > "$tmp/state/raw..claude"
echo 6193 > "$tmp/state/changed..claude"
out="$("$REPO_DIR/scripts/spotlight.sh" status)"
[[ "$out" == *"~/Library/Caches — not excluded (cache root)"* ]] || fail "status missing Library/Caches: $out"
[[ "$out" == *"~/.cache — not excluded (cache root)"* ]] || fail "status missing ~/.cache: $out"
[[ "$out" == *"~/.claude — 15001 files (agent data, 6193 changed in the last day)"* ]] || fail "status missing ~/.claude raw count: $out"
[[ "$out" == *"~/.grok — not excluded (agent data)"* ]] || fail "status missing ~/.grok: $out"
[[ "$out" == *"~/Library/Application Support/Claude — not excluded (agent desktop app)"* ]] || fail "status missing Claude desktop app: $out"
[[ "$out" != *"Caches/Homebrew"* && "$out" != *".claude/worktrees"* ]] || fail "parent deduplication failed: $out"
[[ "$out" == *"tuidev spotlight --fix"* ]] || fail "status missing --fix next hint: $out"

# --fix --dry-run and non-TTY --fix change nothing.
out="$("$REPO_DIR/scripts/spotlight.sh" --fix --dry-run)"
[[ "$out" == *"[DRY RUN] would run: tuidev spotlight add"* && ! -s "$tmp/state/excluded" ]] \
    || fail "--fix --dry-run modified exclusions: $out"
out="$("$REPO_DIR/scripts/spotlight.sh" --fix </dev/null)"
[[ "$out" == *"Not a terminal and no --yes: nothing changed"* && ! -s "$tmp/state/excluded" ]] \
    || fail "non-TTY --fix modified exclusions: $out"

# --fix --yes excludes all present recommended folders (and skips optional workspace).
out="$("$REPO_DIR/scripts/spotlight.sh" --fix --yes)"
[[ "$out" == *"Excluded ~/Library/Caches"* && "$out" == *"Excluded ~/.claude"* && "$out" == *"Excluded ~/.grok"* ]] \
    || fail "--fix --yes missed recommended folders: $out"
! spotlight_is_excluded "$HOME/workspace" || fail "--fix --yes should not exclude optional code folder"
# A second --fix --yes finds nothing left to exclude.
out="$("$REPO_DIR/scripts/spotlight.sh" --fix --yes)"
[[ "$out" == *"All detected caches, package stores, worktrees, and agent folders are already excluded"* ]] \
    || fail "second --fix --yes not idempotent: $out"
rm -rf "$HOME/Library/Caches" "$HOME/.cache" "$HOME/.claude" "$HOME/.grok" "$HOME/Library/Application Support"
rm -f "$tmp/state/excluded" "$tmp/state/raw..claude" "$tmp/state/changed..claude"
pass "spotlight CLI: cache roots, agent dirs, desktop apps, parent deduplication, and --fix"

# 5. CLI fallback on exit 3 and Linux behavior.
echo 0 > "$tmp/state/avail"
out="$("$REPO_DIR/scripts/spotlight.sh" status)"
[[ "$out" == *"System Settings > Spotlight > Search Privacy"* ]] || fail "CLI status missing fallback on exit 3: $out"
rc=0
"$REPO_DIR/scripts/spotlight.sh" list >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] || fail "CLI list expected exit 3 when unavailable, got $rc"
rc=0
"$REPO_DIR/scripts/spotlight.sh" add "$HOME/workspace" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] || fail "CLI add expected exit 3 when unavailable, got $rc"
rc=0
"$REPO_DIR/scripts/spotlight.sh" pick </dev/null >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] || fail "CLI pick expected exit 3 when unavailable, got $rc"
rm -f "$tmp/state/avail"

out="$("$REPO_DIR/scripts/spotlight.sh" pick </dev/null)"
[[ "$out" == *"needs a terminal"* ]] || fail "CLI pick non-TTY message wrong: $out"

out="$(FAKE_UNAME=Linux "$REPO_DIR/scripts/spotlight.sh" status)"
[[ "$out" == *"tuidev perf"* && "$out" == *"docs/performance.md#6-indexers"* ]] || fail "Linux status message wrong: $out"
rc=0
FAKE_UNAME=Linux "$REPO_DIR/scripts/spotlight.sh" add "$HOME/workspace" >/dev/null 2>&1 || rc=$?
[[ "$rc" -ne 0 ]] || fail "Linux add should exit non-zero"
pass "spotlight CLI: exit 3 fallback and Linux behavior"

# 6. CLI argument validation and help.
help_out="$("$REPO_DIR/scripts/spotlight.sh" --help)"
[[ "$help_out" == *"tuidev spotlight"* ]] || fail "--help failed"
status_help="$("$REPO_DIR/scripts/spotlight.sh" status --help)"
[[ "$status_help" == *"tuidev spotlight"* ]] || fail "status --help failed"
list_help="$("$REPO_DIR/scripts/spotlight.sh" list --help)"
[[ "$list_help" == *"tuidev spotlight"* ]] || fail "list --help failed"
rc=0; "$REPO_DIR/scripts/spotlight.sh" bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || fail "unknown subcommand expected exit 2, got $rc"
rc=0; "$REPO_DIR/scripts/spotlight.sh" status --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || fail "status --bogus expected exit 2, got $rc"
rc=0; "$REPO_DIR/scripts/spotlight.sh" list extra >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || fail "list extra expected exit 2, got $rc"
rc=0; "$REPO_DIR/scripts/spotlight.sh" add >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || fail "add without path expected exit 2, got $rc"
pass "spotlight CLI: --help and exit 2 on bad args"

# 7. Real JXA script read-only error-path checks (never mutates live Spotlight).
if [[ "$(uname -s)" == Darwin ]] && command -v osascript >/dev/null 2>&1; then
    jxa="$REPO_DIR/scripts/lib/spotlight.jxa"
    rc=0; osascript -l JavaScript "$jxa" badcmd >/dev/null 2>&1 || rc=$?
    [[ "$rc" -eq 2 ]] || fail "spotlight.jxa badcmd expected 2, got $rc"
    rc=0; osascript -l JavaScript "$jxa" add >/dev/null 2>&1 || rc=$?
    [[ "$rc" -eq 2 ]] || fail "spotlight.jxa add no-arg expected 2, got $rc"
    # Validation checks below only read filesystem metadata if probe succeeds (unsandboxed);
    # in a sandbox where mds is blocked, probe returns 3 before path resolution.
    if osascript -l JavaScript "$jxa" probe >/dev/null 2>&1; then
        touch "$tmp/afile"
        ln -s "$HOME/workspace" "$tmp/alink"
        for bad in "/" "$tmp/missing" "$tmp/afile" "$tmp/alink" "$tmp/alink/"; do
            rc=0; osascript -l JavaScript "$jxa" add "$bad" >/dev/null 2>&1 || rc=$?
            [[ "$rc" -eq 1 ]] || fail "spotlight.jxa add '$bad' expected 1, got $rc"
        done
        pass "spotlight.jxa: real JXA arg and path validation (no live writes)"
    else
        rc=0; osascript -l JavaScript "$jxa" probe >/dev/null 2>&1 || rc=$?
        [[ "$rc" -eq 3 ]] || fail "spotlight.jxa sandboxed probe expected 3, got $rc"
        pass "spotlight.jxa: real JXA arg validation and sandboxed exit 3"
    fi
fi

echo ""
echo "All spotlight lib tests passed."
