#!/bin/bash
# shellcheck disable=SC2015,SC2034  # "A && B || fail" fails on either, as meant; FIX_TTY and DRY_RUN are read by the libs
# Unit tests for scripts/lib/perf.sh, the performance audit.
# Run: bash scripts/lib/test_perf.sh  -> exit 0 on pass.
#
# Everything runs against a throwaway HOME, and the system commands the audit
# reads (mdfind, tmutil, pmset, defaults, pnpm, go, df, ps, sysctl) are stubs
# on PATH, so the real Spotlight index, Time Machine, process table and
# ~/.gitconfig are never touched.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

export HOME="$tmp/home" TUIDEV_NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL TUIDEV_PERF_DIRS TUIDEV_PERF_INDEX_MIN TUIDEV_PERF_HOTSPOT_MIN \
    BUN_INSTALL_CACHE_DIR CARGO_HOME PNPM_HOME npm_config_store_dir XDG_DATA_HOME XDG_STATE_HOME \
    GOPATH GOCACHE GOMODCACHE GOENV npm_config_cache \
    FNM_DIR NVM_DIR RUSTUP_HOME PYENV_ROOT MISE_DATA_DIR YARN_CACHE_FOLDER DENO_DIR \
    PLAYWRIGHT_BROWSERS_PATH CYPRESS_CACHE_FOLDER \
    TUIDEV_REPO PERF_INTERACTIVE_TIER2 PERF_ASSUME_YES
mkdir -p "$HOME" "$tmp/bin" "$tmp/state"
TUIDEV_STATE_DIR="$HOME/.config/tuidev"
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"

# Stubs. Each reads its answers from $tmp/state, so a test sets a file and
# runs the audit again. Their bodies are single-quoted on purpose: they expand
# when the stub runs.
# shellcheck disable=SC2016,SC2329
{
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
# pnpm and go are never run to read (both write when asked): the stores are
# their default folders. A call is recorded, and test 1 checks there is none.
stub pnpm    'echo "pnpm $*" >> "'"$tmp"'/state/calls"'
stub go      'echo "go $*" >> "'"$tmp"'/state/calls"'
stub uv      'exit 1'
stub npm     'exit 1'
stub mdfind  'dir="$2"
  if [[ "$3" != -count ]]; then for c in "$dir"/*/; do c="${c%/}"; f="'"$tmp"'/state/changed.$(basename "$c")"; [[ -f "$f" ]] && awk -v n="$(cat "$f")" -v c="$c" "BEGIN { for (i = 0; i < n; i++) print c \"/f\" i }"; done; exit 0; fi
  k=indexed; case "$4" in *"ContentChangeDate >= \$time.now(-"*) k=changed ;; *"kMDItemFSName == '\''*'\''"*) k=raw ;; esac; f="'"$tmp"'/state/$k.$(basename "$dir")"; [[ -f "$f" ]] && cat "$f" || echo 0'
stub mdutil  'echo "/:"; echo "	Indexing enabled."'
stub tmutil  'case "$1" in
  destinationinfo) cat "'"$tmp"'/state/tm.dest" 2>/dev/null || echo "tmutil: No destinations configured." ;;
  isexcluded) if grep -qxF "$2" "'"$tmp"'/state/tm.excluded" 2>/dev/null; then echo "[Excluded]  $2"; else echo "[Included]  $2"; fi ;;
  addexclusion) echo "$2" >> "'"$tmp"'/state/tm.excluded" ;;
  listlocalsnapshots) echo "Snapshots for disk /:"; cat "'"$tmp"'/state/snapshots" 2>/dev/null || true ;;
esac'
stub pmset   'if [[ "$2" == batt ]]; then echo "Now drawing from '"'"'AC Power'"'"'"; else echo " powermode            $(cat "'"$tmp"'/state/powermode" 2>/dev/null || echo 0)"; fi'
stub defaults '[[ "$3" == "FXICloudDriveDocuments" ]] && cat "'"$tmp"'/state/icloud" 2>/dev/null || echo 0'
stub df      'case "$2" in *pnpm*) dev="$(cat "'"$tmp"'/state/pnpm.dev" 2>/dev/null || echo /dev/disk1)";; *) dev=/dev/disk1;; esac; printf "Filesystem 1024-blocks Used Available Capacity Mounted\n%s %s /\n" "$dev" "$(cat "'"$tmp"'/state/df" 2>/dev/null || echo "1000000000 500000000 500000000 50%")"'
# The measured checks: ps's TIME and COMM, sysctl's boot time, memory and
# swap. The defaults are a healthy machine, 10 hours after boot.
ps_default='cat "'"$tmp"'/state/ps" 2>/dev/null || printf "     TIME COMM\n  6:00.00 /System/Library/Metadata.framework/Support/mds_stores\n  0:36.00 /System/Library/FSEvents.framework/Support/fseventsd\n"'
stub ps      "$ps_default"
stub sysctl  'case "$2" in
  kern.boottime) echo "{ sec = $(( $(date +%s) - $(cat "'"$tmp"'/state/uptime" 2>/dev/null || echo 36000) )), usec = 0 } Thu Nov 12 09:30:51 2026" ;;
  hw.memsize) echo 17179869184 ;;
  vm.swapusage) echo "total = 2048.00M  used = $(cat "'"$tmp"'/state/swap" 2>/dev/null || echo 512.00M)  free = 1536.00M  (encrypted)" ;;
  kern.memorystatus_vm_pressure_level) cat "'"$tmp"'/state/pressure" 2>/dev/null || echo 1 ;;
esac'
# The clock: the audit's uptime is now minus a boot time the sysctl stub also
# derives from now, so two reads a second apart (a harness under load) turn
# "1800 s" into 1801 and 400.0% into 399.8%. Seconds since the epoch are fixed;
# every other use of date is the real one.
stub date    'if [[ "$*" == "+%s" ]]; then echo 1800000000; else exec "'"$(command -v date)"'" "$@"; fi'
# id -u: an ordinary user, whoever runs the harness (as root the fixes do not
# go through sudo); $tmp/state/uid names another one.
stub id      'if [[ "$*" == "-u" ]]; then cat "'"$tmp"'/state/uid" 2>/dev/null || echo 501; else exec "'"$(command -v id)"'" "$@"; fi'
# tuidev: never the real one (with TUIDEV_REPO set it would run this
# machine's update). Each call is recorded; `update --configs` adds the
# shipped ulimit line to ~/.zshrc when $tmp/state/tuidev.adds exists.
stub tuidev  'echo "tuidev $*" >> "'"$tmp"'/state/tuidev.calls"
  if [[ "$1 $2" == "update --configs" && -f "'"$tmp"'/state/tuidev.adds" ]]; then echo "  ulimit -n 65536" >> "$HOME/.zshrc"; fi'
# Spotlight helper stub: defaults to unavailable (exit 3, testing fallback)
# unless $tmp/state/spotlight.avail == 1, so the real Spotlight Privacy list
# is never read or changed.
cat > "$tmp/bin/spotlight-helper" <<EOF
#!/bin/bash
set -euo pipefail
avail="$tmp/state/spotlight.avail"
list="$tmp/state/spotlight.excluded"
if [[ ! -f "\$avail" || "\$(cat "\$avail")" != "1" ]]; then
    exit 3
fi
canon() {
    local p="\$1"
    while [[ "\$p" == ?*/ ]]; do p="\${p%/}"; done
    if [[ -d "\$p" && ! -L "\$p" ]]; then (cd "\$p" && pwd -P) 2>/dev/null || printf '%s\n' "\$p"
    else printf '%s\n' "\$p"; fi
}
case "\${1:-}" in
    probe) exit 0 ;;
    list) [[ -f "\$list" ]] && cat "\$list" || true ;;
    add)
        c="\$(canon "\${2:-}")"; touch "\$list"
        if grep -Fxq "\$c" "\$list"; then echo "already excluded: \$c"
        else printf '%s\n' "\$c" >> "\$list"; echo "added: \$c"; fi ;;
    remove)
        c="\$(canon "\${2:-}")"; touch "\$list"
        if grep -Fxq "\$c" "\$list"; then
            grep -Fxv "\$c" "\$list" > "\$list.tmp" || true; mv "\$list.tmp" "\$list"
            echo "removed: \$c"
        else echo "not in the exclusion list: \$c"; fi ;;
    *) exit 2 ;;
esac
EOF
chmod +x "$tmp/bin/spotlight-helper"
export TUIDEV_SPOTLIGHT_HELPER="$tmp/bin/spotlight-helper"
}
export PATH="$tmp/bin:$PATH"

# shellcheck source=./ui.sh disable=SC1091
. "$SCRIPT_DIR/ui.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$SCRIPT_DIR/manifest.sh"
# shellcheck source=./gitconfig.sh disable=SC1091
. "$SCRIPT_DIR/gitconfig.sh"
# shellcheck source=./perf.sh disable=SC1091
. "$SCRIPT_DIR/perf.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
get() { git config --global --includes --get "$1" 2>/dev/null || true; }
out=""
audit() { perf_collect; out="$(perf_report "$@")"; }
# The four ways --fix runs (scripts/lib/fix.sh). at_terminal: a person, whose
# answers the test gives on stdin; with_yes: --fix --yes; no_terminal: --fix
# from a script; dry: --dry-run (DRY_RUN stays set until the next mode).
at_terminal() { DRY_RUN=false; FIX_TTY=true; fix_begin true false; }
with_yes()    { DRY_RUN=false; FIX_TTY=false; fix_begin true true; }
no_terminal() { DRY_RUN=false; FIX_TTY=false; fix_begin true false; }
dry()         { DRY_RUN=true; FIX_TTY=false; fix_begin true "${1:-false}"; }
# An agent CLI on PATH that records being started: it never may be here.
stub claude 'echo "claude $*" >> "'"$tmp"'/state/agent.calls"'
# shellcheck disable=SC2317,SC2329  # redefined on purpose, called by the lib
as_macos() { is_macos() { return 0; }; is_linux() { return 1; }; }
# shellcheck disable=SC2317,SC2329
as_linux() { is_macos() { return 1; }; is_linux() { return 0; }; }
# in_container yes|no — whether the Linux checks see a container, whatever
# this machine is (the test image is one; a CI runner is not).
# shellcheck disable=SC2317,SC2329  # redefined on purpose, called by the lib
in_container() { if [[ "$1" == yes ]]; then _perf_in_container() { return 0; }; else _perf_in_container() { return 1; }; fi; }

mkdir -p "$HOME/Library/pnpm/store/v11" "$HOME/go/pkg/mod" "$HOME/workspace" "$HOME/Documents"

# --- macOS ------------------------------------------------------------------
as_macos

# 1. A package store in the Spotlight index is flagged with its count and the
#    Settings path; a repos folder is a note, not a warning; neither has a fix
#    the tool runs, because macOS has no command for the list.
echo 270240 > "$tmp/state/indexed.store"
echo 98000 > "$tmp/state/indexed.workspace"
audit
[[ "$out" == *"Spotlight indexes 270240 files in ~/Library/pnpm/store"* ]] || fail "indexed store not flagged: $out"
[[ "$out" == *"Search Privacy > + > ~/Library/pnpm/store"* ]] || fail "no Settings path: $out"
[[ ! -s "$tmp/state/calls" ]] || fail "the audit ran pnpm or go: $(cat "$tmp/state/calls")"
[[ "$out" == *"ℹ Spotlight indexes 98000 files in ~/workspace"* ]] || fail "repos folder not a note: $out"
[[ "$out" != *"Spotlight indexes"*"go/pkg/mod"* ]] || fail "an unindexed store flagged: $out"
[[ "$out" == *"fix (NEVER automated: macOS has no command for the Search Privacy list, and its file is root's): System Settings > Spotlight > Search Privacy > + > ~/Library/pnpm/store"* ]] \
    || fail "Spotlight is not a NEVER fix with its reason: $out"
[[ "$out" != *"--fix does this): System Settings"* && "$out" != *"--fix asks at a terminal): System Settings"* ]] || fail "Spotlight offered as a fix --fix runs: $out"
# The folders to add, as absolute paths on their own lines, ready to paste.
[[ "$out" == *"Spotlight, by hand"*"System Settings > Spotlight > Search Privacy > +"*"Cmd-Shift-G"*$'\n'"      $HOME/Library/pnpm/store"$'\n'*"Only if you never search these with Spotlight (code, app data, toolchains):"$'\n'"      $HOME/workspace"$'\n'* ]] \
    || fail "no copy-paste list for Search Privacy: $out"
[[ -z "$(find "$HOME" -name .metadata_never_index 2>/dev/null)" ]] || fail "the audit placed a never-index marker"
# In the prompt for an agent the folders are written from ~, like every
# other path there.
findings="$(perf_findings)"
[[ "$findings" == *"Search Privacy"*$'\n'"  ~/Library/pnpm/store"* && "$findings" != *"$HOME/"* ]] \
    || fail "the findings name a Spotlight folder by its absolute path: $findings"
pass "Spotlight: an indexed store is a warning, a repos folder a note; the fix is NEVER automated and the folders are listed to paste"

# 2. Below the threshold, and once excluded, it reads as fine.
echo 12 > "$tmp/state/indexed.store"; rm "$tmp/state/indexed.workspace"
audit
[[ "$out" == *"✓ Spotlight: package stores and repo folders are out of the index"* ]] || fail "clean index not reported: $out"
pass "Spotlight: nothing indexed reads as fine"

# 3. TUIDEV_PERF_DIRS adds a folder of your own.
mkdir -p "$HOME/clients"; echo 5000 > "$tmp/state/indexed.clients"
TUIDEV_PERF_DIRS="$HOME/clients" audit
[[ "$out" == *"Spotlight indexes 5000 files in ~/clients"* ]] || fail "TUIDEV_PERF_DIRS ignored: $out"
rm "$tmp/state/indexed.clients"
pass "Spotlight: TUIDEV_PERF_DIRS is checked too"

# 4. Time Machine: silent with no destination; with one, each included store
#    is flagged and --fix excludes it.
audit
[[ "$out" != *"Time Machine"* ]] || fail "Time Machine reported with no destination: $out"
echo "Name : Backup" > "$tmp/state/tm.dest"
audit
[[ "$out" == *"Time Machine backs up ~/go/pkg/mod"* && "$out" == *"fix (SAFE, --fix does this): tmutil addexclusion $HOME/go/pkg/mod"* ]] \
    || fail "included store not flagged: $out"
[[ "$out" == *"how: tmutil destinationinfo, then tmutil isexcluded"* && "$out" == *"undo: tmutil removeexclusion $HOME/go/pkg/mod"* ]] \
    || fail "the check does not say how it measured, or the undo: $out"
dry; perf_apply > "$tmp/dry.txt"
[[ ! -f "$tmp/state/tm.excluded" && ! -f "$TUIDEV_STATE_DIR/disk.log" ]] || fail "DRY_RUN excluded a folder or logged"
grep -q "would log: .*	perf	tm	tmutil addexclusion" "$tmp/dry.txt" && grep -q "Dry run: nothing changed" "$tmp/dry.txt" \
    || fail "DRY_RUN did not print the log line: $(cat "$tmp/dry.txt")"
! grep -q "Time Machine skips" "$tmp/dry.txt" || fail "a dry run said a store is excluded: $(cat "$tmp/dry.txt")"
# Without a terminal and without --yes: the plan and the command to run; no
# question is asked (stdin holds a yes that must not be read) and nothing runs.
no_terminal; perf_apply > "$tmp/apply.txt" <<< "y"
[[ ! -f "$tmp/state/tm.excluded" && ! -f "$TUIDEV_STATE_DIR/disk.log" ]] || fail "--fix without a terminal or --yes changed something"
grep -q "Not a terminal and no --yes: nothing changed. Run 'tuidev perf --fix' in a terminal" "$tmp/apply.txt" || fail "no command to run: $(cat "$tmp/apply.txt")"
# At a terminal: the plan, with each undo, comes before the first fix's card;
# "a" is yes to that SAFE fix and to every SAFE fix after it.
at_terminal; perf_apply > "$tmp/apply.txt" <<< "a"
[[ "$(cat "$tmp/apply.txt")" == *"Plan: the fixes --fix offers"*"[SAFE] tmutil addexclusion"*"undo: tmutil removeexclusion"*"[SAFE] Time Machine backs up"*"Does:   tmutil addexclusion"*"Undo:   tmutil removeexclusion"* ]] \
    || fail "asked before the plan, or no card: $(cat "$tmp/apply.txt")"
grep -qxF "$HOME/go/pkg/mod" "$tmp/state/tm.excluded" && grep -qxF "$HOME/Library/pnpm/store" "$tmp/state/tm.excluded" \
    || fail "--fix with 'all' did not exclude every store: $(cat "$tmp/state/tm.excluded")"
grep -qE "^[0-9TZ:-]+	perf	tm	tmutil addexclusion $HOME/go/pkg/mod	0	-	-	tmutil removeexclusion $HOME/go/pkg/mod\$" "$TUIDEV_STATE_DIR/disk.log" \
    || fail "the change was not logged with its undo: $(cat "$TUIDEV_STATE_DIR/disk.log")"
# Afterwards the checks run again: each fix, and the count before and after.
[[ "$(cat "$tmp/apply.txt")" == *"3 of 3 applied"*"Measured again"*"no longer flagged: tmutil addexclusion $HOME/go/pkg/mod"*"To change: "*" before, "*" now"* ]] \
    || fail "no before and after: $(cat "$tmp/apply.txt")"
audit
[[ "$out" == *"✓ Time Machine: package stores and dev caches are excluded"* ]] || fail "excluded stores not fine: $out"
pass "Time Machine: only with a destination; --fix asks, 'all' covers the SAFE fixes, it is logged and measured again; no terminal or a dry run changes nothing"

# 5. Low Power Mode on the charger.
echo 1 > "$tmp/state/powermode"; audit
[[ "$out" == *"Low Power Mode is on while plugged in"* ]] || fail "low power mode not flagged: $out"
echo 0 > "$tmp/state/powermode"; audit
[[ "$out" == *"✓ Power: Low Power Mode is off"* ]] || fail "normal power not fine: $out"
pass "Low Power Mode on the charger is flagged"

# 6. Repos under a folder iCloud Drive syncs.
mkdir -p "$HOME/Documents/app/.git"; echo 1 > "$tmp/state/icloud"; audit
[[ "$out" == *"1 git repo(s) under ~/Documents, which iCloud Drive syncs"* ]] || fail "iCloud repo not flagged: $out"
mkdir -p "$HOME/Documents/code.nosync/app2/.git"; audit
[[ "$out" == *"1 git repo(s) under ~/Documents"* ]] || fail "a repo in a .nosync folder was counted: $out"
echo 0 > "$tmp/state/icloud"; audit
[[ "$out" != *"iCloud"* ]] || fail "iCloud flagged while sync is off: $out"
pass "a repo in an iCloud-synced folder is flagged, only while sync is on"

# 6b. A tool that fails (a sandbox, a folder macOS will not let us read) never
#     aborts the caller, which runs under set -euo pipefail.
stub mdfind 'exit 1'
audit
[[ "$out" != *"Spotlight indexes"* && "$out" != *"Spotlight: "* ]] || fail "a failing mdfind produced a Spotlight line: $out"
# shellcheck disable=SC2016
stub mdfind 'dir="$2"
  if [[ "$3" != -count ]]; then for c in "$dir"/*/; do c="${c%/}"; f="'"$tmp"'/state/changed.$(basename "$c")"; [[ -f "$f" ]] && awk -v n="$(cat "$f")" -v c="$c" "BEGIN { for (i = 0; i < n; i++) print c \"/f\" i }"; done; exit 0; fi
  k=indexed; case "$4" in *"ContentChangeDate >= \$time.now(-"*) k=changed ;; *"kMDItemFSName == '\''*'\''"*) k=raw ;; esac; f="'"$tmp"'/state/$k.$(basename "$dir")"; [[ -f "$f" ]] && cat "$f" || echo 0'
pass "a failing tool is skipped, not fatal"

# 6c. ps's CPU time, in every form it prints: macOS MM:SS.ss (minutes past
#     59 included), procps HH:MM:SS and DD-HH:MM:SS, bare seconds.
for c in "1:45.99=105" "123:45.67=7425" "0:00.06=0" "01:02:03=3723" "2-01:02:03=176523" "45.5=45"; do
    [[ "$(_perf_cpu_seconds "${c%%=*}")" == "${c#*=}" ]] || fail "ps time ${c%%=*} read as $(_perf_cpu_seconds "${c%%=*}")"
done
pass "the ps time parser reads every format"

# 6d. Measured on a healthy machine: the numbers, as fine.
audit
[[ "$out" == *"✓ Background daemons, share of one core since boot (10 h 0 m): Spotlight 1.0%, fseventsd 0.1%"* ]] \
    || fail "daemon CPU not reported: $out"
[[ "$out" == *"✓ Memory: pressure normal, 512 MB of swap in use, 16 GB RAM"* ]] || fail "memory not reported: $out"
[[ "$out" == *"✓ Disk: 50% free on the volume your home is on (477 GB of 954 GB)"* ]] || fail "free disk not reported: $out"
[[ "$out" != *"Endpoint security"* ]] || fail "an endpoint agent reported where none runs: $out"
[[ "$out" == *"'tuidev disk' lists what dev tools and agents left on disk"* ]] || fail "no pointer to tuidev disk: $out"
pass "measured: daemons, memory and disk report their numbers when fine"

# 6e. A daemon past 15% of a core is a warning with its fix, but not within
#     an hour of boot; a corporate endpoint agent (a path with spaces) is a note.
printf '     TIME COMM\n120:00.00 /System/Library/Metadata.framework/Support/mds_stores\n  1:00.00 /System/Library/FSEvents.framework/Support/fseventsd\n  9:00.00 /Library/Application Support/CrowdStrike/falcond\n' > "$tmp/state/ps"
audit
[[ "$out" == *"⚠ Spotlight has used 20.0% of a core since boot (10 h 0 m ago)"* && "$out" == *"#1-spotlight"* ]] \
    || fail "a busy Spotlight not flagged: $out"
[[ "$out" != *"Background daemons, share"* ]] || fail "the summary claimed all is fine: $out"
[[ "$out" == *"ℹ Endpoint security: CrowdStrike Falcon is running"* && "$out" == *"ask IT for exclusions"* && "$out" != *"disable"* ]] \
    || fail "endpoint agent not noted: $out"
echo 1800 > "$tmp/state/uptime"; audit
[[ "$out" != *"Spotlight has used"* && "$out" == *"✓ Background daemons, share of one core since boot (30 m): Spotlight 400.0%"* ]] \
    || fail "judged within an hour of boot: $out"
rm "$tmp/state/uptime" "$tmp/state/ps"
stub ps 'exit 1'; audit
[[ "$out" != *"Background daemons"* && "$out" != *"Endpoint"* ]] || fail "a denied ps produced a line: $out"
stub ps "$ps_default"   # not the real ps: its numbers are this machine's
mv "$tmp/bin/sysctl" "$tmp/sysctl.keep"; stub sysctl 'exit 1'
mv "$tmp/bin/df" "$tmp/df.keep"; stub df 'echo "df: denied" >&2; exit 1'
( set -euo pipefail; audit ) || fail "a denied sysctl or df aborted the audit"
audit
[[ "$out" != *"Background daemons"* && "$out" != *"Memory:"* && "$out" != *"Disk:"*"free"* ]] || fail "a denied sysctl or df produced a line: $out"
mv "$tmp/sysctl.keep" "$tmp/bin/sysctl"; mv "$tmp/df.keep" "$tmp/bin/df"
pass "measured: a busy daemon warns after the first hour; an endpoint agent is a note; a denied ps, sysctl or df is silent"

# 6f. Memory pressure and swap past a quarter of RAM; a nearly full disk with
#     local snapshots points at tuidev disk.
echo 4 > "$tmp/state/pressure"; audit
[[ "$out" == *"⚠ Memory: pressure is critical now"* && "$out" == *"agents mem"* ]] || fail "critical pressure not flagged: $out"
echo 1 > "$tmp/state/pressure"; echo 5120.00M > "$tmp/state/swap"; audit
[[ "$out" == *"ℹ Memory: 5.0 GB of swap in use, 16 GB RAM, a quarter of RAM or more"* ]] || fail "large swap not noted: $out"
rm "$tmp/state/pressure" "$tmp/state/swap"
echo "1000000000 950000000 50000000 95%" > "$tmp/state/df"
printf 'com.apple.TimeMachine.2026-11-12-101010.local\ncom.apple.TimeMachine.2026-11-12-111010.local\n' > "$tmp/state/snapshots"
audit
[[ "$out" == *"⚠ Disk: 5% free"*"2 local Time Machine snapshot(s)"*"Below 10% free"* && "$out" == *"fix: tuidev disk"* ]] \
    || fail "a full disk not flagged: $out"
rm "$tmp/state/df" "$tmp/state/snapshots"
pass "measured: memory pressure, large swap and a full disk are flagged with the command"

# --- shared -----------------------------------------------------------------

# 7. Open files: flagged until a shell profile raises the limit; a commented
#    line does not count.
audit
[[ "$out" == *"⚠ Open files"* ]] || fail "missing ulimit not flagged: $out"
echo '# ulimit -n 65536' > "$HOME/.zshrc"; audit
[[ "$out" == *"⚠ Open files"* ]] || fail "a commented ulimit counted: $out"
grep 'ulimit -n' "$SCRIPT_DIR/../../configs/zsh/.zshrc" | grep -v '^#' > "$HOME/.zshrc" || fail "the shipped .zshrc has no ulimit line"
audit
[[ "$out" == *"✓ Open files: your shell raises the limit (~/.zshrc)"* ]] || fail "the shipped ulimit line not recognized: $out"
pass "open files: the shipped .zshrc line satisfies the check"

# 7b. The open-files fix: only when ~/.zshrc has tuidev's block (an old one,
#     without the line), as 'tuidev update --configs' without --yes, at a
#     terminal only; then the profiles are read again. Without the block it
#     is advice. The audit never runs tuidev ('tuidev home' included).
: > "$tmp/state/tuidev.calls"
mv "$HOME/.zshrc" "$tmp/zshrc.keep"
audit
[[ "$out" == *"⚠ Open files"*"fix (NEVER automated: your shell profile is yours to edit): add 'ulimit -n 65536' to your shell profile"* && "$out" != *"tuidev update --configs"* ]] \
    || fail "open files offered a fix without tuidev's block: $out"
printf '# >>> tuidev managed (tuidev-zshrc) >>>\nexport A=1\n# <<< tuidev managed (tuidev-zshrc) <<<\n' > "$HOME/.zshrc"
audit
[[ "$out" == *"fix (CONFIRM, --fix asks at a terminal): tuidev update --configs   (refreshes the tuidev-zshrc block"* ]] || fail "open files fix not offered with the block: $out"
[[ ! -s "$tmp/state/tuidev.calls" ]] || fail "the audit ran tuidev: $(cat "$tmp/state/tuidev.calls")"
with_yes; out="$(perf_apply 2>&1)"
[[ ! -s "$tmp/state/tuidev.calls" && "$out" == *"skipped (CONFIRM): tuidev update --configs"*"(--yes does not cover it). Run 'tuidev perf --fix' in a terminal, without --yes."* ]] \
    || fail "--yes ran tuidev update --configs: $(cat "$tmp/state/tuidev.calls") $out"
at_terminal; out="$(perf_apply 2>&1 <<< "y")"
[[ "$(cat "$tmp/state/tuidev.calls")" == "tuidev update --configs" && "$out" == *"could not apply"* && "$out" == *"no shell profile raises the open-files limit yet"* ]] \
    || fail "a refresh that did not clear the finding was not said: $(cat "$tmp/state/tuidev.calls") $out"
: > "$tmp/state/tuidev.calls"; touch "$tmp/state/tuidev.adds"
audit; at_terminal; out="$(perf_apply 2>&1 <<< "y")"
[[ "$out" == *"Open files: ~/.zshrc now raises the limit"*"no longer flagged: tuidev update --configs"* ]] || fail "a refresh that cleared the finding: $out"
audit
[[ "$out" == *"✓ Open files: your shell raises the limit (~/.zshrc)"* ]] || fail "the finding did not clear: $out"
rm "$tmp/state/tuidev.adds"; mv "$tmp/zshrc.keep" "$HOME/.zshrc"; : > "$tmp/state/tuidev.calls"
pass "open files: fixed only through an existing tuidev block, at a terminal only, and checked again after"

# 7b2. Inside a tuidev update (--perf, the menu), which holds the update
#      lock: a 'tuidev update --configs' started from there would find the
#      lock taken by its own parent. It is advice for after the run, never
#      offered, and nothing says another update is running. (The tuidev stub
#      here takes the lock as the real one does.)
mv "$HOME/.zshrc" "$tmp/zshrc.keep"
printf '# >>> tuidev managed (tuidev-zshrc) >>>\nexport A=1\n# <<< tuidev managed (tuidev-zshrc) <<<\n' > "$HOME/.zshrc"
stub tuidev 'echo "tuidev $*" >> "'"$tmp"'/state/tuidev.calls"; TUIDEV_STATE_DIR="'"$TUIDEV_STATE_DIR"'" bash -c ". \"'"$SCRIPT_DIR"'/lock.sh\"; tuidev_update_lock"'
(
    # shellcheck source=./lock.sh disable=SC1091
    . "$SCRIPT_DIR/lock.sh"
    tuidev_update_lock >/dev/null || fail "the test could not take the update lock"
    audit
    [[ "$out" == *"⚠ Open files"*"fix: tuidev update --configs, once this update has finished"* && "$out" != *"CONFIRM, --fix asks at a terminal): tuidev update"* ]] \
        || fail "inside an update the configs refresh is still offered: $out"
    at_terminal; applied="$(perf_apply 2>&1 <<< "y")"
    [[ ! -s "$tmp/state/tuidev.calls" && "$applied" != *"another tuidev update is running"* ]] \
        || fail "inside an update the fix ran tuidev update --configs: $(cat "$tmp/state/tuidev.calls") $applied"
    tuidev_update_unlock
)
# shellcheck disable=SC2016  # expands when the stub runs
stub tuidev 'echo "tuidev $*" >> "'"$tmp"'/state/tuidev.calls"
  if [[ "$1 $2" == "update --configs" && -f "'"$tmp"'/state/tuidev.adds" ]]; then echo "  ulimit -n 65536" >> "$HOME/.zshrc"; fi'
mv "$tmp/zshrc.keep" "$HOME/.zshrc"; : > "$tmp/state/tuidev.calls"
pass "open files inside a tuidev update: advice for after the run, never started against the update's own lock"

# 7c. npm makes the cache folder it names whenever it runs, so it is asked
#     only when ~/.npm is there; the audit creates nothing.
# shellcheck disable=SC2016
stub npm 'echo "npm $*" >> "'"$tmp"'/state/npm.calls"; mkdir -p "$HOME/.npm"; echo "$HOME/.npm"'
rm -rf "$HOME/.npm"
audit
[[ ! -e "$HOME/.npm" && ! -s "$tmp/state/npm.calls" ]] || fail "the audit ran npm without ~/.npm, which creates it"
mkdir -p "$HOME/.npm"; audit
[[ "$(sort -u "$tmp/state/npm.calls")" == "npm config get cache" ]] || fail "npm not asked with ~/.npm there: $(cat "$tmp/state/npm.calls" 2>/dev/null)"
[[ "$(npm_config_cache="$HOME/elsewhere" perf_npm_cache)" == "$HOME/elsewhere" ]] || fail "npm_config_cache not taken as it is"
rm -rf "$HOME/.npm"; stub npm 'exit 1'
pass "npm is asked for its cache only when ~/.npm exists; the audit creates nothing"

# 8. git: untrackedCache is offered, applied through the git-defaults lib (so
#    it is recorded for uninstall), and a global fsmonitor is flagged.
git config --global --unset core.untrackedCache   # test 4's --fix set it too
audit
[[ "$out" == *"fix (SAFE, --fix does this): git config --global core.untrackedCache true"* ]] || fail "untrackedCache not offered: $out"
tuidev_manifest_enable
with_yes; perf_apply >/dev/null
[[ "$(get core.untrackedCache)" == true ]] || fail "--fix --yes did not set core.untrackedCache"
grep -q '^core.untrackedCache true$' <<<"$(tuidev_manifest_values gitconfig)" || fail "the fix was not recorded"
# A git that cannot write its global config (here: its folder is missing):
# the fix fails, is said and logged as failed, is not counted as applied,
# and nothing is recorded for uninstall.
git config --global --unset core.untrackedCache
m_before="$(tuidev_manifest_values gitconfig | grep -c . || true)"
export GIT_CONFIG_GLOBAL="$tmp/no-such-dir/gitconfig"
audit
with_yes; out="$(perf_apply 2>&1)"
unset GIT_CONFIG_GLOBAL
[[ "$out" == *"could not apply (exit "*"): git config --global core.untrackedCache true"* && "$out" != *" applied; each is in"* && "$out" == *"Nothing applied."* ]] \
    || fail "a git fix that failed was reported as applied: $out"
[[ "$out" != *"✓ git core.untrackedCache = true"* ]] || fail "a failed git fix printed a success line: $out"
grep -qE "	perf	git	git config --global core.untrackedCache true	[1-9][0-9]*	" "$TUIDEV_STATE_DIR/disk.log" || fail "the failed git fix was not logged with its exit: $(cat "$TUIDEV_STATE_DIR/disk.log")"
[[ "$(tuidev_manifest_values gitconfig | grep -c . || true)" == "$m_before" ]] || fail "a failed git fix was recorded for uninstall"
git config --global core.untrackedCache true
git config --global core.fsmonitor true; audit
[[ "$out" == *"core.fsmonitor is on globally"* && "$out" == *"✓ git: core.untrackedCache is set"* ]] || fail "fsmonitor not flagged: $out"
[[ "$out" == *"fix (CONFIRM, --fix asks at a terminal): git config --global --unset core.fsmonitor"* ]] || fail "unsetting a global fsmonitor is not CONFIRM: $out"
with_yes; out="$(perf_apply 2>&1)"
[[ "$(get core.fsmonitor)" == true && "$out" == *"skipped (CONFIRM): git config --global --unset core.fsmonitor"* ]] \
    || fail "--fix --yes undid a global core.fsmonitor the person set: $out"
at_terminal; perf_apply >/dev/null <<< "y"
[[ -z "$(get core.fsmonitor)" ]] || fail "a typed yes did not unset global core.fsmonitor"
pass "git: untrackedCache is set and recorded by --fix (SAFE); a global fsmonitor, a setting the person chose, is unset only on a typed yes (CONFIRM)"

# 9. No, an empty answer and quit apply nothing; the script without a
#    terminal and without --yes prints the plan and changes nothing; with
#    --dry-run it prints the command; with --fix --yes it applies the SAFE fix.
git config --global --unset core.untrackedCache; audit
for answer in "n" "" "q" "anything"; do
    at_terminal; out="$(perf_apply 2>&1 <<< "$answer")"
    [[ "$(get core.untrackedCache)" == "" ]] || fail "the answer '$answer' applied a fix"
done
at_terminal; out="$(perf_apply 2>&1 <<< "q")"
[[ "$out" == *"skipped: git config --global core.untrackedCache true: you quit"* ]] || fail "quit was not said: $out"
"$SCRIPT_DIR/../perf.sh" --fix < /dev/null > "$tmp/script.txt" 2>&1 || fail "perf.sh --fix failed: $(cat "$tmp/script.txt")"
grep -q "Plan: the fixes --fix offers" "$tmp/script.txt" && grep -q "Not a terminal and no --yes: nothing changed" "$tmp/script.txt" \
    || fail "perf.sh --fix without a terminal: $(cat "$tmp/script.txt")"
[[ "$(get core.untrackedCache)" == "" ]] || fail "perf.sh --fix without a terminal changed git"
"$SCRIPT_DIR/../perf.sh" --dry-run < /dev/null > "$tmp/script.txt" 2>&1 || fail "perf.sh --dry-run failed: $(cat "$tmp/script.txt")"
grep -q "Dry run: nothing changed" "$tmp/script.txt" && [[ "$(get core.untrackedCache)" == "" ]] \
    || fail "perf.sh --dry-run changed git, or did not say what it would do: $(cat "$tmp/script.txt")"
"$SCRIPT_DIR/../perf.sh" --fix --yes < /dev/null > "$tmp/script.txt" 2>&1 || fail "perf.sh --fix --yes failed: $(cat "$tmp/script.txt")"
[[ "$(get core.untrackedCache)" == true ]] || fail "perf.sh --fix --yes did not apply the SAFE fix: $(cat "$tmp/script.txt")"
grep -q "no longer flagged: git config --global core.untrackedCache true" "$tmp/script.txt" || fail "perf.sh --fix --yes did not measure again: $(cat "$tmp/script.txt")"
git config --global --unset core.untrackedCache
pass "no, an empty answer and quit apply nothing; without a terminal nothing runs without --yes; --dry-run changes nothing; --fix --yes applies the SAFE fix"

# 10. A store on another volume than home.
echo /dev/disk9 > "$tmp/state/pnpm.dev"; audit
[[ "$out" == *"~/Library/pnpm/store is on another volume"* ]] || fail "cross-volume store not flagged: $out"
rm "$tmp/state/pnpm.dev"
pass "a store on another volume is flagged"

# 11. --brief leaves out what is fine and says so when nothing is left.
git config --global core.untrackedCache true; audit --brief
[[ "$out" != *"✓ git"* && "$out" == *"Performance: nothing to change"* ]] || fail "--brief: $out"
[[ "$out" != *"Background daemons"* && "$out" != *"✓ Memory"* && "$out" != *"✓ Disk"* && "$out" != *"tuidev disk"* ]] \
    || fail "--brief printed a measured line that is fine: $out"
pass "--brief prints only what to change"

# --- Linux ------------------------------------------------------------------
as_linux
in_container no
export PERF_PROC="$tmp/proc" PERF_ETC="$tmp/etc"
mkdir -p "$PERF_PROC/sys/fs/inotify" "$PERF_ETC"

# 12. inotify: the kernel's 128 instances are flagged with the drop-in; raised
#     limits are fine. In a container the limits are the host's, so it is
#     advice with no drop-in and nothing for --fix. No macOS check runs.
echo 128 > "$PERF_PROC/sys/fs/inotify/max_user_instances"
echo 65536 > "$PERF_PROC/sys/fs/inotify/max_user_watches"
printf 'Filename Type Size Used Priority\n' > "$PERF_PROC/swaps"
printf '# PRUNENAMES=".git .bzr .hg .svn"\n' > "$PERF_ETC/updatedb.conf"
echo 270240 > "$tmp/state/indexed.store"
audit
[[ "$out" == *"inotify: 128 instances and 65536 watches"* && "$out" == *"sysctl.d/zz-tuidev-inotify.conf"* ]] || fail "inotify not flagged: $out"
# The drop-in needs sudo: the command is printed, and --fix has nothing to run.
[[ "$out" == *"fix (NEVER automated: it needs sudo, which tuidev never runs): printf "*"| sudo tee $PERF_ETC/sysctl.d/zz-tuidev-inotify.conf && sudo sysctl --system"* ]] \
    || fail "the inotify drop-in is not a NEVER fix with its command: $out"
with_yes; applied="$(perf_apply 2>&1)"
[[ "$applied" == *"Not automated (NEVER)"*"sudo tee"*"why: it needs sudo, which tuidev never runs"* && ! -e "$PERF_ETC/sysctl.d" ]] \
    || fail "--fix --yes on Linux did not list the sudo fix as never, or wrote the drop-in: $applied"
[[ "$out" == *"⚠ No swap"* ]] || fail "missing swap not flagged: $out"
[[ "$out" == *"ℹ locate: the nightly updatedb walks node_modules"* ]] || fail "updatedb not noted: $out"
[[ "$out" != *"Spotlight"* && "$out" != *"Time Machine"* ]] || fail "a macOS check ran on Linux: $out"
in_container yes; audit
[[ "$out" == *"inotify: 128 instances and 65536 watches"*"fix: in a container, raise fs.inotify limits on the host (sysctl)"* \
    && "$out" != *"zz-tuidev-inotify.conf"* && "$out" != *"it needs sudo"* ]] || fail "inotify in a container offers the drop-in: $out"
in_container no
echo 1048576 > "$PERF_PROC/sys/fs/inotify/max_user_watches"; audit
[[ "$out" == *"max_user_instances = 1024"* && "$out" != *"max_user_watches = "* ]] || fail "the drop-in would lower a raised watch limit: $out"
echo 1024 > "$PERF_PROC/sys/fs/inotify/max_user_instances"
echo 524288 > "$PERF_PROC/sys/fs/inotify/max_user_watches"
printf 'Filename Type Size Used Priority\n/dev/zram0 partition 1 0 100\n' > "$PERF_PROC/swaps"
printf 'PRUNENAMES=".git node_modules target"\n' > "$PERF_ETC/updatedb.conf"
audit
[[ "$out" == *"✓ inotify: 1024 instances, 524288 watches"* && "$out" == *"✓ Swap is present"* && "$out" == *"✓ locate: updatedb skips node_modules"* ]] \
    || fail "tuned Linux not fine: $out"
pass "Linux: inotify, swap and updatedb are checked, and no macOS check runs"

# 13. Linux measured: load against cores, swap in use, /tmp in RAM.
printf '0.50 6.10 3.00 2/300 1234\n' > "$PERF_PROC/loadavg"
printf 'processor\t: 0\nprocessor\t: 1\nprocessor\t: 2\nprocessor\t: 3\n' > "$PERF_PROC/cpuinfo"
printf 'MemTotal:        8000000 kB\nSwapTotal:       2000000 kB\nSwapFree:        1000000 kB\n' > "$PERF_PROC/meminfo"
printf '/dev/sda1 / ext4 rw 0 0\ntmpfs /tmp tmpfs rw,nosuid,nodev,size=4000000k 0 0\n' > "$PERF_PROC/mounts"
audit
[[ "$out" == *"⚠ Load: 6.10 over 5 minutes on 4 cores"* && "$out" == *"agents hogs"* ]] || fail "high load not flagged: $out"
[[ "$out" == *"✓ Swap is present: 977 MB of swap in use, 7.6 GB RAM"* ]] || fail "swap use not reported: $out"
[[ "$out" == *"✓ /tmp is tmpfs, in RAM (up to 3.8 GB)"* ]] || fail "tmpfs /tmp not reported: $out"
[[ "$out" == *"✓ Disk: 50% free"* && "$out" != *"Background daemons"* && "$out" != *"Memory: pressure"* ]] || fail "wrong platform's checks: $out"
printf '1.00 1.20 1.00 2/300 1234\n' > "$PERF_PROC/loadavg"
printf 'MemTotal:        8000000 kB\nSwapTotal:       4000000 kB\nSwapFree:        0 kB\n' > "$PERF_PROC/meminfo"
printf 'tmpfs /tmp tmpfs rw 0 0\n' > "$PERF_PROC/mounts"
audit
[[ "$out" == *"✓ Load: 1.20 over 5 minutes on 4 cores"* ]] || fail "normal load not fine: $out"
[[ "$out" == *"ℹ Swap is present: 3.8 GB of swap in use, 7.6 GB RAM, a quarter of RAM or more"* ]] || fail "heavy swap not noted: $out"
[[ "$out" == *"/tmp is tmpfs, in RAM (up to half the RAM)"* ]] || fail "tmpfs default size: $out"
pass "Linux measured: load, swap in use and a tmpfs /tmp"

# 14. iCloud repo path listing; a CONFIRM fix (thinning snapshots) and a NEVER
#     one (Low Power Mode, which needs sudo).
echo 1 > "$tmp/state/icloud"
echo 1 > "$tmp/state/powermode"
echo "1000000000 950000000 50000000 95%" > "$tmp/state/df"
printf 'com.apple.TimeMachine.2026-11-12-101010.local\n' > "$tmp/state/snapshots"
# shellcheck disable=SC2016
stub tmutil 'case "$1" in
  destinationinfo) echo "tmutil: No destinations configured." ;;
  listlocalsnapshots) echo "Snapshots for disk /:"; cat "'"$tmp"'/state/snapshots" 2>/dev/null || true ;;
  thinlocalsnapshots) echo "tmutil $*" >> "'"$tmp"'/state/calls" ;;
esac'
as_macos
audit
[[ "$out" == *"found: ~/Documents/app"* ]] || fail "iCloud repo paths not listed: $out"
[[ "$out" == *"fix (NEVER automated: it needs sudo, which tuidev never runs): sudo pmset -c lowpowermode 0"* ]] || fail "Low Power Mode is not a NEVER fix: $out"
[[ "$out" == *"fix (NEVER automated: moving your repos is yours to do): move them out of ~/Documents"* ]] || fail "moving repos is not a NEVER fix: $out"
: > "$tmp/state/calls"
[[ "$out" == *"fix (CONFIRM, --fix asks at a terminal): tmutil thinlocalsnapshots / 10000000000 4"$'\n'"    undo: none"* ]] || fail "snapshot thinning is not CONFIRM, or claims an undo: $out"
plan="$(perf_plan)"
[[ "$plan" == *"[CONFIRM] tmutil thinlocalsnapshots"*"cannot be restored"*"only copy of files changed or deleted since your last backup"*"undo: none"*"asks: only at a terminal; --yes never runs it"* ]] \
    || fail "the plan does not say snapshot thinning cannot be undone: $plan"
[[ "$plan" == *"Not automated (NEVER)"*"sudo pmset -c lowpowermode 0"*"why: it needs sudo, which tuidev never runs"*"undo: sudo pmset -c lowpowermode 1"* ]] \
    || fail "the plan does not list the sudo fix as never, with why: $plan"
# A NEVER fix has no function to run, whatever a check passes; and no perf
# fix function runs sudo.
for i in "${!PERF_TIER[@]}"; do
    [[ "${PERF_TIER[$i]}" != never || -z "${PERF_FIX_FN[$i]}" ]] || fail "a NEVER fix kept a function: ${PERF_FIX_FN[$i]}"
done
_perf_add warn "made up" "sudo rm -rf /" yes_would_run "" "" never "a test"
[[ -z "${PERF_FIX_FN[${#PERF_FIX_FN[@]} - 1]}" && -z "$(_perf_with_tier safe | grep -x "$(( ${#PERF_FIX_FN[@]} - 1 ))" || true)" ]] || fail "_perf_add kept a function for a NEVER fix"
! declare -F _perf_fix_power >/dev/null && ! declare -F _perf_fix_inotify >/dev/null || fail "a fix function that runs sudo is back"
! grep -qw sudo <<<"$(declare -f | grep -E '^_perf_fix_[a-z_]+ \(\)' -A 30)" || fail "a perf fix function mentions sudo"
audit
# sudo is recorded, so a run of it shows.
# shellcheck disable=SC2016  # expands when the stub runs
stub sudo 'echo "sudo $*" >> "'"$tmp"'/state/calls"'
# --yes: the CONFIRM fix is skipped with its line, the NEVER one is not run.
: > "$tmp/state/calls"
with_yes; out="$(perf_apply 2>&1 <<< "y")"
[[ ! -s "$tmp/state/calls" ]] || fail "--fix --yes ran a CONFIRM or NEVER fix: $(cat "$tmp/state/calls")"
[[ "$out" == *"skipped (CONFIRM): tmutil thinlocalsnapshots / 10000000000 4: it runs only after a yes typed at a terminal (--yes does not cover it). Run 'tuidev perf --fix' in a terminal, without --yes."* ]] \
    || fail "the skipped snapshot thinning was not said: $out"
# No terminal: nothing runs, nothing is read.
no_terminal; out="$(perf_apply 2>&1 <<< "y")"
[[ ! -s "$tmp/state/calls" && "$out" == *"Not a terminal and no --yes: nothing changed"* ]] || fail "--fix without a terminal ran something: $(cat "$tmp/state/calls") $out"
# A dry run shows what a terminal would be asked, or with --yes what --yes
# would skip; it runs nothing either way.
dry; out="$(perf_apply 2>&1)"
[[ ! -s "$tmp/state/calls" && "$out" == *"[DRY RUN] tmutil thinlocalsnapshots / 10000000000 4"*"Dry run: nothing changed"* ]] || fail "a dry run: $(cat "$tmp/state/calls") $out"
dry true; out="$(perf_apply 2>&1)"
[[ ! -s "$tmp/state/calls" && "$out" == *"skipped (CONFIRM): tmutil thinlocalsnapshots"*"(--yes does not cover it)"* && "$out" != *"[DRY RUN] tmutil thinlocalsnapshots"* ]] \
    || fail "a dry run with --yes: $(cat "$tmp/state/calls") $out"
# At a terminal "all" does not cover a CONFIRM fix; a typed yes runs it, and
# only it: sudo never runs.
at_terminal; out="$(perf_apply 2>&1 <<< "a")"
[[ ! -s "$tmp/state/calls" && "$out" == *"'all' covers SAFE fixes only"* ]] || fail "'all' ran a CONFIRM fix: $(cat "$tmp/state/calls") $out"
at_terminal; out="$(perf_apply 2>&1 <<< "y")"
[[ "$(cat "$tmp/state/calls")" == "tmutil thinlocalsnapshots / 10000000000 4" ]] || fail "a typed yes did not run exactly the CONFIRM fix: $(cat "$tmp/state/calls")"
[[ "$out" == *"[CONFIRM] Local Time Machine snapshots"*"Undo:   none"*"1 of 1 applied"* ]] || fail "the CONFIRM fix at a terminal: $out"
grep -q "	perf	snapshots	tmutil thinlocalsnapshots / 10000000000 4	0	-	-	none\$" "$TUIDEV_STATE_DIR/disk.log" || fail "the CONFIRM fix was not logged: $(cat "$TUIDEV_STATE_DIR/disk.log")"
pass "tiers: --yes and 'all' never run a CONFIRM fix, a typed yes does; what needs sudo is NEVER, with no function to run; a dry run runs nothing"

# 15. --agent: the findings go to a prompt file with the rules; the command
#     is printed and nothing is started without a terminal and a yes.
rm -f "$tmp/state/agent.calls"
# A token in a file the audit does read (for its ulimit line): never in the prompt.
printf 'export API_TOKEN=tok-zzz-not-in-any-prompt\n' > "$HOME/.zshrc.local"
audit; no_terminal
out="$(perf_handoff 2>&1 <<< "y")"
f="$(find "$TUIDEV_STATE_DIR/handoff" -name "perf-*.md" 2>/dev/null | head -n 1)"
[[ -n "$f" && "$(file_mode "$f")" == 600 ]] || fail "no prompt file, or not private: $f $out"
[[ "$out" == *"Prompt written: $f"*"claude \"\$(cat $f)\""* ]] || fail "the command to start the agent was not printed: $out"
[[ ! -e "$tmp/state/agent.calls" ]] || fail "an agent was started without a terminal: $(cat "$tmp/state/agent.calls")"
! grep -Eqi -- 'dangerously|bypass|skip-permissions|yolo|--permission-mode|--full-auto|(^| )-p( |$)| exec ' <<<"$out" || fail "the printed command has a flag: $out"
grep -q "Ask me before each deletion" "$f" && grep -q "No sudo" "$f" && grep -q "uncommitted" "$f" && grep -q "tool's own cleanup command" "$f" \
    || fail "the prompt lacks the safety rules: $(cat "$f")"
grep -q "\[NEVER\] Low Power Mode is on while plugged in" "$f" && grep -q "fix: sudo pmset -c lowpowermode 0" "$f" \
    && grep -q "\[CONFIRM\] Local Time Machine snapshots" "$f" && grep -q "not automated because: it needs sudo" "$f" \
    || fail "the prompt lacks the findings: $(cat "$f")"
! grep -q "tok-zzz" "$f" || fail "the prompt holds a file's contents"
rm -f "$HOME/.zshrc.local"; rm -rf "$TUIDEV_STATE_DIR/handoff"
dry; out="$(perf_handoff 2>&1)"; DRY_RUN=false
[[ ! -e "$TUIDEV_STATE_DIR/handoff" && "$out" == *"[DRY RUN] would write the prompt"* ]] || fail "a dry run wrote the prompt: $out"
echo 0 > "$tmp/state/icloud"; echo 0 > "$tmp/state/powermode"
rm "$tmp/state/df" "$tmp/state/snapshots"
pass "--agent: a private prompt file with the rules and the findings, the command printed without a flag, nothing started"

# 16. The count line names each tier, and only those with something in them.
git config --global --unset core.untrackedCache || true   # one SAFE warning
audit
[[ "$out" == *" to change: 1 SAFE via 'tuidev perf --fix'"*". Why: tuidev docs performance"* && "$out" != *"CONFIRM (asked"* ]] || fail "the count line: $out"
n="$PERF_NEVER_TOTAL"
echo 1 > "$tmp/state/powermode"; audit
[[ "$PERF_NEVER_TOTAL" == "$((n + 1))" && "$out" == *", $((n + 1)) by hand. Why"* ]] || fail "the by-hand count is missing: $out"
echo 0 > "$tmp/state/powermode"; git config --global core.untrackedCache true
pass "the count line: SAFE always, CONFIRM and by hand only above zero"

# 17. At a terminal (a pty from script(1), where there is one): a y typed
#     while the audit ran does not answer the offer to open System Settings.
cat > "$tmp/ahead.sh" <<EOF
export HOME="$HOME" TUIDEV_NO_COLOR=1 TUIDEV_STATE_DIR="$TUIDEV_STATE_DIR" PATH="$PATH"
. "$SCRIPT_DIR/ui.sh"; . "$SCRIPT_DIR/manifest.sh"; . "$SCRIPT_DIR/gitconfig.sh"; . "$SCRIPT_DIR/perf.sh"
if [[ -t 0 && -t 1 ]]; then touch "$tmp/tty.ok"; FIX_TTY=true; fi
fix_begin true false
sleep 1.5
if _perf_yesno "Open System Settings > Spotlight now?"; then touch "$tmp/ahead.yes"; fi
touch "$tmp/ahead.done"
EOF
rm -f "$tmp/tty.ok" "$tmp/ahead.yes" "$tmp/ahead.done"
if script -q /dev/null true >/dev/null 2>&1 < /dev/null; then
    { sleep 0.3; printf 'y\n'; sleep 3; } | script -q /dev/null bash "$tmp/ahead.sh" >/dev/null 2>&1 || true
else
    { sleep 0.3; printf 'y\n'; sleep 3; } | script -qec "bash '$tmp/ahead.sh'" /dev/null >/dev/null 2>&1 || true
fi
if [[ ! -e "$tmp/tty.ok" ]]; then
    pass "typed ahead: skipped, script(1) gives no pty here"
else
    [[ -e "$tmp/ahead.done" && ! -e "$tmp/ahead.yes" ]] || fail "a y typed during the audit answered the System Settings question"
    pass "typed ahead: a y typed during the audit does not open System Settings"
fi

# 18. tuidev update --perf offers the fixes whenever there is one to offer:
#     a CONFIRM fix alone (no SAFE one) is still asked about. update.sh's
#     run_perf_mode runs against stubs of the lib.
(
    eval "$(sed -n '/^run_perf_mode()/,/^}/p' "$SCRIPT_DIR/../update.sh")"
    declare -F run_perf_mode >/dev/null || fail "run_perf_mode is not in update.sh"
    # shellcheck disable=SC2317,SC2329  # stubs, called by run_perf_mode
    { print_section() { :; }; perf_report() { :; }; tuidev_manifest_enable() { :; }; fix_begin() { :; }
      perf_apply() { echo applied >> "$tmp/state/update-perf"; }; }
    NON_INTERACTIVE=false
    for totals in "0 0" "0 1" "1 0"; do
        # shellcheck disable=SC2317,SC2329
        perf_collect() { PERF_AUTO_TOTAL="${totals% *}"; PERF_CONFIRM_TOTAL="${totals#* }"; }
        rm -f "$tmp/state/update-perf"
        run_perf_mode < /dev/null > /dev/null
        if [[ "$totals" == "0 0" ]]; then
            [[ ! -e "$tmp/state/update-perf" ]] || fail "update --perf offered fixes with none to offer"
        else
            [[ -e "$tmp/state/update-perf" ]] || fail "update --perf did not offer the fixes (SAFE CONFIRM: $totals)"
        fi
    done
)
pass "update --perf: a CONFIRM fix alone is offered too; nothing is offered when there is no fix"

# 19. Spotlight: dev caches (DerivedData), worktree roots (~/worktrees),
#     dynamic ~ hotspot discovery (~/Android >= 10000, skipping .noindex and
#     Downloads), .noindex tip, and mdutil -s / reporting Indexing disabled.
as_macos
mkdir -p "$HOME/Library/Developer/Xcode/DerivedData" "$HOME/worktrees" "$HOME/Android" "$HOME/Scratch.noindex" "$HOME/Downloads"
echo 5000 > "$tmp/state/indexed.DerivedData"
echo 4000 > "$tmp/state/indexed.worktrees"
echo 25000 > "$tmp/state/indexed.Android"
echo 50000 > "$tmp/state/indexed.Scratch.noindex"
echo 50000 > "$tmp/state/indexed.Downloads"
stub mdutil 'echo "/:"; echo "	Indexing enabled."'
audit
[[ "$out" == *"Spotlight indexes 5000 files in ~/Library/Developer/Xcode/DerivedData, a dev cache no one searches"* ]] \
    || fail "DerivedData not flagged in Spotlight: $out"
[[ "$out" == *"Spotlight indexes 4000 files in ~/worktrees, a worktrees folder no one searches"* ]] \
    || fail "worktrees folder not flagged in Spotlight: $out"
[[ "$out" == *"Spotlight indexes 25000 files in ~/Android (hotspot in ~)"* ]] \
    || fail "unexpected ~ hotspot not discovered: $out"
[[ "$out" != *"Scratch.noindex"* && "$out" != *"Downloads"* ]] \
    || fail ".noindex or Downloads was flagged as a hotspot: $out"
[[ "$out" == *"ending in .noindex"* ]] || fail "missing .noindex tip in spotlight list: $out"
stub mdutil 'echo "/:"; echo "	Indexing disabled."'
audit
[[ "$out" == *"✓ Spotlight: indexing is disabled on /"* && "$out" != *"Spotlight indexes"* ]] \
    || fail "mdutil Indexing disabled not respected: $out"
stub mdutil 'echo "/:"; echo "	Indexing enabled."'
rm -rf "$HOME/Library/Developer/Xcode/DerivedData" "$HOME/worktrees" "$HOME/Android" "$HOME/Scratch.noindex" "$HOME/Downloads"
rm -f "$tmp/state/indexed.DerivedData" "$tmp/state/indexed.worktrees" "$tmp/state/indexed.Android" "$tmp/state/indexed.Scratch.noindex" "$tmp/state/indexed.Downloads"
pass "Spotlight: dev caches, worktrees, dynamic ~ hotspots (.noindex/Downloads skipped), .noindex tip, and mdutil disabled"

# 20. Spotlight guided walkthrough: opens System Settings, copies paths via
#     pbcopy, supports 'f' to reveal in Finder, and re-checks mdfind after.
echo 12000 > "$tmp/state/indexed.store"
# shellcheck disable=SC2016
stub open 'echo "open $*" >> "'"$tmp"'/state/guide.calls"'
# shellcheck disable=SC2016
stub pbcopy 'cat > "'"$tmp"'/state/clipboard"'
audit
at_terminal
: > "$tmp/state/guide.calls"; : > "$tmp/state/clipboard"
echo 0 > "$tmp/state/indexed.store"
out="$(_perf_spotlight_guide 2>&1 <<< $'y\ny\nf\n\n')"
grep -q "x-apple.systempreferences:com.apple.Spotlight-Settings.extension" "$tmp/state/guide.calls" \
    || fail "guide did not open Spotlight Settings: $(cat "$tmp/state/guide.calls")"
grep -q "open -R $HOME/Library/pnpm/store" "$tmp/state/guide.calls" \
    || fail "guide did not reveal folder in Finder on 'f': $(cat "$tmp/state/guide.calls")"
[[ "$(cat "$tmp/state/clipboard")" == "$HOME/Library/pnpm/store" ]] \
    || fail "guide did not copy path to clipboard: $(cat "$tmp/state/clipboard")"
[[ "$out" == *"Checking Spotlight index"*"~/Library/pnpm/store: 0 indexed"* ]] \
    || fail "guide did not re-check Spotlight index: $out"
rm -f "$tmp/state/indexed.store" "$tmp/state/guide.calls" "$tmp/state/clipboard"
pass "Spotlight guided walkthrough: Settings open, pbcopy, Finder reveal, and live re-check"

# 21. Active daemon CPU spike: flagged immediately even when since-boot average
#     is low; not in the first hour (the post-boot burst), not in the pass
#     that measures again after a fix, and never with advice to erase the index.
printf '%%CPU     TIME COMM\n85.0  0:30.00 /System/Library/Metadata.framework/Support/mds_stores\n 0.2  0:10.00 /System/Library/FSEvents.framework/Support/fseventsd\n' > "$tmp/state/ps"
echo 7200 > "$tmp/state/uptime"
audit
[[ "$out" == *"⚠ Spotlight is using 85.0% CPU right now (active spike"* ]] \
    || fail "active Spotlight CPU spike not flagged: $out"
[[ "$out" != *"mdutil -E"* ]] || fail "the spike advises erasing the index: $out"
_PERF_AGAIN=1 audit
[[ "$out" != *"active spike"* ]] || fail "a spike was judged in the pass that measures again: $out"
echo 1800 > "$tmp/state/uptime"
audit
[[ "$out" != *"active spike"* ]] || fail "a spike was judged in the first hour after boot: $out"
rm -f "$tmp/state/ps" "$tmp/state/uptime"
pass "daemons: an active CPU spike is flagged after the first hour, not when measuring again, without erase advice"

# 22. Time Machine covers extra dev caches, VM disks (including Apple container)
#     & worktrees; git reports feature.manyFiles.
mkdir -p "$HOME/worktrees" "$HOME/.orbstack" "$HOME/Library/Application Support/com.apple.container"
echo "Name : Backup" > "$tmp/state/tm.dest"
# shellcheck disable=SC2016
stub tmutil 'case "$1" in
  destinationinfo) cat "'"$tmp"'/state/tm.dest" ;;
  isexcluded) if grep -qxF "$2" "'"$tmp"'/state/tm.excluded" 2>/dev/null; then echo "[Excluded]  $2"; else echo "[Included]  $2"; fi ;;
  addexclusion) echo "$2" >> "'"$tmp"'/state/tm.excluded" ;;
esac'
git config --global feature.manyFiles true
audit
[[ "$out" == *"Time Machine backs up ~/worktrees"* && "$out" == *"Time Machine backs up ~/.orbstack"* && "$out" == *"Time Machine backs up ~/Library/Application Support/com.apple.container"* ]] \
    || fail "Time Machine did not flag worktrees, .orbstack, or Apple container: $out"
[[ "$out" == *"✓ git: core.untrackedCache and feature.manyFiles are set"* ]] \
    || fail "feature.manyFiles not reported in git ok line: $out"
git config --global --unset feature.manyFiles
rm -rf "$HOME/worktrees" "$HOME/.orbstack" "$HOME/Library/Application Support/com.apple.container" "$tmp/state/tm.dest"
pass "Time Machine covers worktrees and VM disks (including Apple container); git reports feature.manyFiles"

# 23. Time Machine tiers: a store or cache a command brings back is SAFE; a
#     worktrees folder and a VM disk hold work, so those are CONFIRM.
mkdir -p "$HOME/worktrees" "$HOME/.orbstack" "$HOME/.rustup" "$HOME/Library/Developer/CoreSimulator"
echo "Name : Backup" > "$tmp/state/tm.dest"
audit
[[ "$out" == *"Time Machine backs up ~/Library/Developer/CoreSimulator"* ]] || fail "simulators not checked for Time Machine: $out"
for i in "${!PERF_TITLE[@]}"; do
    case "${PERF_TITLE[$i]}" in
        "Time Machine backs up ~/worktrees"|"Time Machine backs up ~/.orbstack"|"Time Machine backs up ~/Library/Developer/CoreSimulator")
            [[ "${PERF_TIER[$i]}" == confirm ]] || fail "${PERF_TITLE[$i]}: tier ${PERF_TIER[$i]}, wanted confirm" ;;
        "Time Machine backs up ~/.rustup")
            [[ "${PERF_TIER[$i]}" == safe ]] || fail "${PERF_TITLE[$i]}: tier ${PERF_TIER[$i]}, wanted safe" ;;
    esac
done
[[ "$out" == *"Time Machine backs up ~/.rustup"* && "$out" == *"Time Machine backs up ~/worktrees"* ]] \
    || fail "Time Machine did not flag the toolchain and the worktrees folder: $out"
rm -rf "$HOME/worktrees" "$HOME/.orbstack" "$HOME/.rustup" "$HOME/Library/Developer/CoreSimulator" "$tmp/state/tm.dest"
mkdir -p "$HOME/Library/Caches/go-build" "$HOME/.cargo/git"
[[ "$(perf_store_dirs)" == *"/go-build"* && "$(perf_store_dirs)" == *"/.cargo/git"* ]] || fail "build caches are not in the store list: $(perf_store_dirs)"
[[ "$(perf_store_dirs links)" != *"/go-build"* && "$(perf_store_dirs links)" != *"/.cargo/git"* ]] \
    || fail "a build cache is asked about its volume: $(perf_store_dirs links)"
rm -rf "$HOME/Library/Caches/go-build" "$HOME/.cargo"
pass "Time Machine: caches are SAFE to exclude; worktrees, VM disks and simulators are CONFIRM; build caches skip the volume check"

# 24. Spotlight: app data in ~/Library/Application Support is found by what
#     changed in a week (1000+ files), however large a quiet folder is;
#     Apple's own folders are left alone; a quiet ~ hotspot says so.
mkdir -p "$HOME/Library/Application Support/Browser" "$HOME/Library/Application Support/Small" \
    "$HOME/Library/Application Support/com.apple.sharedfilelist" "$HOME/Library/Application Support/AddressBook" "$HOME/Android"
echo 80000 > "$tmp/state/indexed.Browser"; echo 3700 > "$tmp/state/changed.Browser"
echo 90000 > "$tmp/state/indexed.Small"; echo 900 > "$tmp/state/changed.Small"
echo 90000 > "$tmp/state/indexed.com.apple.sharedfilelist"; echo 5000 > "$tmp/state/changed.com.apple.sharedfilelist"
echo 90000 > "$tmp/state/indexed.AddressBook"; echo 5000 > "$tmp/state/changed.AddressBook"
echo 25000 > "$tmp/state/indexed.Android"
echo 5000 > "$tmp/state/indexed.store"; echo 12 > "$tmp/state/changed.store"
audit
[[ "$out" == *"Spotlight indexes 80000 files in ~/Library/Application Support/Browser (app data), 3700 changed in the last week"* ]] \
    || fail "app data hotspot, with its churn, not found: $out"
[[ "$out" != *"Application Support/Small"* && "$out" != *"com.apple.sharedfilelist"* && "$out" != *"AddressBook"* ]] \
    || fail "a quiet or an Apple app-data folder was flagged: $out"
[[ "$out" == *"~/Android (hotspot in ~), none changed in the last day (low priority)"* ]] \
    || fail "a quiet hotspot is not marked low priority: $out"
[[ "$out" == *"files in ~/Library/pnpm/store, a package store no one searches, 12 changed in the last day"* ]] \
    || fail "a store's churn is not shown: $out"
[[ " ${PERF_SPOTLIGHT_CODE[*]} " == *"Application Support/Browser "* ]] || fail "one busy app is not in the optional Search Privacy list"
[[ "$out" != *"exclude ~/Library/Application Support whole"* ]] || fail "the whole folder was suggested for one app: $out"
# Two busy apps: the list to paste names the parent, once, in their place.
mkdir -p "$HOME/Library/Application Support/Editor"
echo 30000 > "$tmp/state/indexed.Editor"; echo 2000 > "$tmp/state/changed.Editor"
audit
[[ "$out" == *"Application Support/Browser (app data)"* && "$out" == *"Application Support/Editor (app data)"* \
    && "$out" == *"one entry covers those 2 apps and any installed later: exclude ~/Library/Application Support whole"* ]] \
    || fail "two busy apps: the whole folder is not suggested: $out"
[[ "$out" == *$'\n'"      $HOME/Library/Application Support"$'\n'* && " ${PERF_SPOTLIGHT_CODE[*]} " != *"Application Support/Browser"* ]] \
    || fail "two busy apps: the list to paste does not name the parent in their place: $out"
rm -rf "$HOME/Library/Application Support" "$HOME/Android"
rm -f "$tmp/state/indexed."* "$tmp/state/changed."*
pass "Spotlight: app data chosen by a week's changes, the whole folder from two apps; Apple's folders skipped; quiet hotspots low priority"

# 25. Spotlight's other daemons (corespotlightd, spotlightknowledged) count
#     as Spotlight: 4 x 30 min in 10 h is 20% of a core.
printf '     TIME COMM\n 30:00.00 /S/L/Metadata.framework/Support/mds\n 30:00.00 /S/L/Metadata.framework/Support/mds_stores\n 30:00.00 /S/L/Metadata.framework/Support/corespotlightd\n 30:00.00 /usr/libexec/spotlightknowledged.updater\n' > "$tmp/state/ps"
audit
[[ "$out" == *"⚠ Spotlight has used 20.0% of a core since boot"* ]] || fail "corespotlightd and spotlightknowledged are not counted as Spotlight: $out"
rm -f "$tmp/state/ps"
pass "daemons: corespotlightd and spotlightknowledged count as Spotlight"

# 26. CoreServices Search Privacy API available: flagged store is CONFIRM
#     (skipped by --yes, applied at a terminal with readback, logged to
#     disk.log, and immediately clears on re-check even before mdfind drains).
rm -rf "$HOME/Library/Caches"
echo 1 > "$tmp/state/spotlight.avail"
: > "$tmp/state/spotlight.excluded"
_SPOTLIGHT_AVAIL=""
echo 270240 > "$tmp/state/indexed.store"
echo 98000 > "$tmp/state/indexed.workspace"
audit
[[ "$out" == *"fix (CONFIRM, --fix asks at a terminal): tuidev spotlight add"* ]] \
    || fail "Spotlight store not CONFIRM when API available: $out"
[[ "$out" == *"undo: tuidev spotlight remove"* ]] || fail "Spotlight undo missing when API available: $out"
[[ "$out" == *"tuidev perf --fix"* && "$out" == *"tuidev spotlight pick"* ]] \
    || fail "perf_spotlight_list missing CLI summary when API available: $out"
findings="$(perf_findings)"
[[ "$findings" == *"[CONFIRM] Spotlight indexes 270240 files in ~/Library/pnpm/store"* \
    && "$findings" == *"tuidev spotlight add PATH"* ]] \
    || fail "perf_findings missing CLI hints when API available: $findings"

# --dry-run previews CONFIRM Spotlight fix without mutating or logging.
rm -f "$TUIDEV_STATE_DIR/disk.log"
dry
out="$(perf_apply 2>&1)"
[[ "$out" == *"[DRY RUN] would run: tuidev spotlight add"* \
    && ! -s "$tmp/state/spotlight.excluded" && ! -e "$TUIDEV_STATE_DIR/disk.log" ]] \
    || fail "--dry-run failed to preview or mutated Spotlight state: $out"

# --yes must NOT apply CONFIRM Spotlight exclusions.
with_yes
out="$(perf_apply 2>&1)"
[[ "$out" == *"skipped (CONFIRM): tuidev spotlight add"* && ! -s "$tmp/state/spotlight.excluded" ]] \
    || fail "--yes ran or failed to skip CONFIRM Spotlight fix: $out"

# Terminal yes applies it, logs to disk.log, and _perf_measure_again clears it
# via the exclusion list even while mdfind still reports 270240.
at_terminal
out="$(perf_apply 2>&1 <<< $'y\nn\n')"
[[ "$out" == *"Spotlight skips ~/Library/pnpm/store (verified in Search Privacy)"* ]] \
    || fail "terminal perf_apply did not exclude Spotlight store: $out"
[[ "$out" == *"no longer flagged: tuidev spotlight add"* ]] \
    || fail "_perf_measure_again did not clear excluded folder via Search Privacy list: $out"
grep -q $'\tperf\tspotlight\ttuidev spotlight add ' "$TUIDEV_STATE_DIR/disk.log" \
    || fail "Spotlight fix not logged to disk.log"

# A child folder under an excluded parent is also treated as excluded.
mkdir -p "$HOME/Library/pnpm/store/subcache"
audit
[[ "$out" != *"Spotlight indexes"*"pnpm/store"* ]] || fail "excluded store still flagged: $out"

# Optional code/hotspot walkthrough in _perf_spotlight_guide excludes on 'y'.
out="$(_perf_spotlight_guide 2>&1 <<< $'y\ny\n')"
[[ "$out" == *"Spotlight skips ~/workspace (verified in Search Privacy)"* ]] \
    || fail "optional code walkthrough did not exclude ~/workspace: $out"
grep -Fxq "$(cd "$HOME/workspace" && pwd -P)" "$tmp/state/spotlight.excluded" \
    || fail "workspace not in excluded list after walkthrough"

# Agent data folders (.claude with raw mds_stores entries), cache roots
# (~/Library/Caches), and parent-covering deduplication (children skipped).
mkdir -p "$HOME/.claude/worktrees" "$HOME/Library/Caches/Homebrew"
echo 15000 > "$tmp/state/raw..claude"
echo 6000 > "$tmp/state/changed..claude"
audit
[[ "$out" == *"Spotlight tracks ~/Library/Caches in its metadata store (cache root, not in Search Privacy)"* ]] \
    || fail "cache root not flagged in API mode: $out"
[[ "$out" == *"Spotlight tracks 15000 files in ~/.claude, an agent data folder no one searches, 6000 changed in the last day"* ]] \
    || fail "agent dir raw count not flagged in API mode: $out"
[[ "$out" != *"Caches/Homebrew"* && "$out" != *".claude/worktrees"* ]] \
    || fail "child folders not deduplicated under cache root / agent dir: $out"
rm -rf "$HOME/.claude" "$HOME/Library/Caches"
rm -f "$tmp/state/raw..claude" "$tmp/state/changed..claude"
rm -f "$tmp/state/spotlight.avail" "$tmp/state/spotlight.excluded" "$tmp/state/indexed.store" "$tmp/state/indexed.workspace"
_SPOTLIGHT_AVAIL=""
pass "Spotlight API mode: CONFIRM fix, --yes skip, readback re-check, ancestor match, agent/cache discovery, and optional walkthrough"

echo ""
echo "All perf lib tests passed."
