#!/bin/bash
# shellcheck disable=SC2015  # "A && B || fail" fails on either
# Unit tests for scripts/lib/completions.sh (the zsh completion dirs compaudit
# calls insecure), scripts/fix_completions.sh, the installer's step, and the
# compaudit check in scripts/health_check.sh (its Fix line and --fix).
# Run: bash scripts/lib/test_fix_completions.sh  -> exit 0 on pass.
#
# zsh and sudo are stubs, so nothing depends on this machine: compaudit is
# the stub's list of paths ($FAKE_AUDIT), printed while one is group- or
# world-writable, or marked as another user's (PATH.notmine). sudo answers
# -n with $FAKE_SUDO (yes or no) and logs every call. Dirs and HOME are in a
# temp dir; nothing real is read or changed. Every Fix line a run prints must
# be one command line that runs as printed (fix_ok, at the end).
set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$LIB_DIR/../.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"; tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1
unset ZDOTDIR XDG_CONFIG_HOME XDG_CACHE_HOME HOMEBREW_PREFIX
mkdir -p "$HOME" "$TUIDEV_STATE_DIR"

STUBS="$tmp/stubs"; mkdir -p "$STUBS"
export FAKE_AUDIT="$tmp/audit" SUDO_LOG="$tmp/sudo.log" ZSH_ARGS="$tmp/zsh.args" FAKE_SUDO=no
cat > "$STUBS/zsh" <<'EOF'
#!/bin/sh
case "$*" in *compaudit*) ;; *) exit 0 ;; esac
printf '%s\n' "$*" >> "$ZSH_ARGS"
[ -f "$FAKE_AUDIT" ] || exit 0
found=0
while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$p.notmine" ] || [ -n "$(find "$p" -prune \( -perm -020 -o -perm -002 \) 2>/dev/null)" ]; then
        echo "$p"; found=1
    fi
done < "$FAKE_AUDIT"
[ "$found" = 0 ] || { echo "There are insecure directories:" >&2; exit 1; }
exit 0
EOF
cat > "$STUBS/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >> "$SUDO_LOG"
if [ "$1" = -n ]; then
    shift
    [ "$FAKE_SUDO" = yes ] || { echo "sudo: a password is required" >&2; exit 1; }
fi
[ "$FAKE_SUDO" = yes ] || exit 1
case "$1" in
    chown) shift 2; for p in "$@"; do rm -f "$p.notmine"; done; exit 0 ;;
esac
exec "$@"
EOF
chmod +x "$STUBS/zsh" "$STUBS/sudo"
export PATH="$STUBS:/usr/bin:/bin"

# shellcheck source=ui.sh disable=SC1091
. "$LIB_DIR/ui.sh"
# shellcheck source=completions.sh disable=SC1091
. "$LIB_DIR/completions.sh"

D="$tmp/dirs"
# mkd MODE PATH... — fresh dirs with MODE.
mkd() { local m="$1" p; shift; for p in "$@"; do rm -rf "$p"; mkdir -p "$p"; chmod "$m" "$p"; done; }
# mode PATH OCTAL — PATH's permission bits are OCTAL (a setgid bit a Linux
# temp dir passes down is not compared).
mode() { local m; m="$(file_mode "$1")"; [[ "${m: -3}" == "$2" ]]; }
audit() { printf '%s\n' "$@" > "$FAKE_AUDIT"; }
reset_logs() { : > "$SUDO_LOG"; : > "$ZSH_ARGS"; }

# --- Clean: nothing to say, nothing run ------------------------------------------
reset_logs; rm -f "$FAKE_AUDIT"
[[ -z "$(completions_audit)" ]] || fail "a clean compaudit reported something"
out="$(completions_repair 2>&1)" || fail "repair of a clean audit failed: $out"
[[ -z "$out" && ! -s "$SUDO_LOG" ]] || fail "repair of a clean audit said or ran something: $out $(cat "$SUDO_LOG")"
TUIDEV_TODOS=""; completions_install_step > "$tmp/step.out"
[[ ! -s "$tmp/step.out" && -z "$TUIDEV_TODOS" ]] || fail "the install step spoke on a clean audit: $(cat "$tmp/step.out")"
pass "a clean compaudit: no output, no sudo, no to-do"

# --- Yours: chmod go-w, nothing else touched ----------------------------------------
mkd 0775 "$D/share" "$D/untouched"; mkd 0777 "$D/share/site-functions"
audit "$D/share" "$D/share/site-functions"
completions_plan
[[ "$REPLY" == "chmod go-w $D/share $D/share/site-functions" && -z "$COMPL_ROOT_CMD" ]] \
    || fail "the plan for dirs of yours: '$REPLY' / root: '$COMPL_ROOT_CMD'"
out="$(DRY_RUN=true completions_repair 2>&1)" || fail "a dry run with only dirs of yours failed: $out"
[[ "$out" == *"[DRY RUN] chmod go-w $D/share $D/share/site-functions"* ]] || fail "the dry run did not print the chmod: $out"
mode "$D/share" 775 && mode "$D/share/site-functions" 777 || fail "--dry-run changed a mode"
out="$(completions_repair 2>&1)" || fail "the repair of dirs of yours failed: $out"
mode "$D/share" 755 && mode "$D/share/site-functions" 755 || fail "group/other write not removed: $(ls -ld "$D/share" "$D/share/site-functions")"
mode "$D/untouched" 775 || fail "a dir compaudit did not report was changed"
[[ ! -s "$SUDO_LOG" ]] || fail "sudo ran for dirs of yours: $(cat "$SUDO_LOG")"
[[ -z "$(completions_audit)" ]] || fail "compaudit still reports after the repair"
pass "dirs of yours: --dry-run changes nothing; the repair removes only group and other write, only where compaudit says, without sudo"

# --- The Homebrew dirs the .zshrc adds go to compaudit with zsh's fpath ----------
reset_logs
mkdir -p "$tmp/brew/share/zsh/site-functions" "$tmp/brew/share/zsh-completions"
HOMEBREW_PREFIX="$tmp/brew" completions_audit >/dev/null
grep -qF "$tmp/brew/share/zsh-completions $tmp/brew/share/zsh/site-functions" "$ZSH_ARGS" \
    || fail "the Homebrew completion dirs were not audited: $(cat "$ZSH_ARGS")"
reset_logs; completions_audit >/dev/null
! grep -q "brew" "$ZSH_ARGS" || fail "Homebrew dirs audited with no Homebrew: $(cat "$ZSH_ARGS")"
pass "the Homebrew completion dirs (HOMEBREW_PREFIX, else brew on PATH) are audited with zsh's own fpath"

# --- Not yours: sudo only when it can't hang, else the command named -------------
# A stand-in owner (the files are all this user's): PATH.root is root's,
# PATH.notmine another user's (otheruser). And a uid that is not root's, so
# sudo is asked.
_compl_owner() {
    REPLY=""
    [[ -e "$1" ]] || return 0
    if [[ -e "$1.notmine" ]]; then REPLY=other; elif [[ -e "$1.root" ]]; then REPLY=root; else REPLY=me; fi
}
_compl_owner_name() { echo otheruser; }
_compl_uid() { echo 4242; }

mkd 0775 "$D/rootdir"; : > "$D/rootdir.root"
audit "$D/rootdir"; reset_logs
rc=0; out="$(completions_repair < /dev/null 2>&1)" || rc=$?
[[ $rc -eq 1 ]] || fail "a root-owned dir without sudo: rc $rc: $out"
mode "$D/rootdir" 775 || fail "a root-owned dir was changed without sudo"
[[ "$out" == *"still insecure: $D/rootdir"$'\n'"ℹ Run: sudo chmod go-w $D/rootdir"* ]] || fail "the command for a root-owned dir is not named: $out"
[[ "$(cat "$SUDO_LOG")" == "sudo -n true" ]] || fail "sudo ran more than its -n probe: $(cat "$SUDO_LOG")"
# --no-sudo (tuidev check --fix): root's dirs are the caller's Fix line, so
# nothing here calls the repair of yours a failure.
rc=0; out="$(completions_repair --no-sudo < /dev/null 2>&1)" || rc=$?
[[ $rc -eq 1 && "$out" != *"still insecure"* ]] || fail "--no-sudo with only root's left: rc $rc: $out"
completions_repair < /dev/null >/dev/null 2>&1 || true
[[ "$COMPL_LEFT_CMD" == "sudo chmod go-w $D/rootdir" ]] || fail "COMPL_LEFT_CMD: $COMPL_LEFT_CMD"
TUIDEV_TODOS=""; completions_install_step < /dev/null > "$tmp/step.out" 2>&1
[[ "$TUIDEV_TODOS" == "Secure zsh's completion dirs (your shell skips them): sudo chmod go-w $D/rootdir" ]] \
    || fail "the install step's to-do: '$TUIDEV_TODOS' ($(cat "$tmp/step.out"))"
pass "a root-owned dir with no sudo that can't hang (a piped install): left as it is, the sudo command named (and a to-do at install)"

reset_logs
FAKE_SUDO=yes completions_repair --no-sudo < /dev/null >/dev/null 2>&1 && fail "--no-sudo repaired a root-owned dir"
[[ ! -s "$SUDO_LOG" ]] || fail "--no-sudo ran sudo: $(cat "$SUDO_LOG")"
mode "$D/rootdir" 775 || fail "--no-sudo changed a root-owned dir"
out="$(DRY_RUN=true completions_repair < /dev/null 2>&1)" || true
[[ "$out" == *"[DRY RUN] sudo chmod go-w $D/rootdir"* && ! -s "$SUDO_LOG" ]] || fail "a dry run asked sudo, or did not print it: $out $(cat "$SUDO_LOG")"
mode "$D/rootdir" 775 || fail "a dry run changed a root-owned dir"
FAKE_SUDO=yes completions_repair < /dev/null >/dev/null 2>&1 || fail "sudo -n available: the root-owned dir was left"
mode "$D/rootdir" 755 || fail "sudo -n available: mode not fixed"
grep -qxF "sudo -n chmod go-w $D/rootdir" "$SUDO_LOG" || fail "not run through sudo -n: $(cat "$SUDO_LOG")"
pass "--no-sudo and --dry-run never ask sudo; with sudo -n the root-owned dir is fixed"

# Another user's: never changed, by anyone, with or without sudo; no chown is
# ever run or named, and it is no failure: a note names it and its owner.
mkd 0755 "$D/theirs"; : > "$D/theirs.notmine"
mkd 0775 "$D/theirs-w"; : > "$D/theirs-w.notmine"
mkd 0775 "$D/mine-w"
audit "$D/mine-w" "$D/theirs" "$D/theirs-w"; reset_logs
completions_plan
[[ "$REPLY" == "chmod go-w $D/mine-w" && -z "$COMPL_ROOT_CMD" ]] || fail "the plan for yours and another's: '$REPLY' / root: '$COMPL_ROOT_CMD'"
out="$(completions_notes)"
[[ "$out" == *"completions in $D/theirs belong to otheruser, so your shell skips them (theirs to secure)"* \
    && "$out" == *"completions in $D/theirs-w belong to otheruser"* ]] || fail "the note for another user's dirs: $out"
rc=0; out="$(FAKE_SUDO=yes completions_repair < /dev/null 2>&1)" || rc=$?
[[ $rc -eq 0 ]] && mode "$D/mine-w" 755 && mode "$D/theirs-w" 775 && mode "$D/theirs" 755 && [[ -e "$D/theirs.notmine" && -e "$D/theirs-w.notmine" ]] \
    || fail "with sudo: yours fixed, another's left as it is, and nothing left of yours: rc $rc $out"
[[ ! -s "$SUDO_LOG" ]] || fail "sudo ran for another user's dirs: $(cat "$SUDO_LOG")"
completions_plan "$D/theirs"
out="$(HOMEBREW_PREFIX="$D" completions_notes)"
[[ "$out" == *"(theirs to secure, or use a Homebrew of your own)"* ]] || fail "a Homebrew dir of another's: $out"
TUIDEV_TODOS=""; FAKE_SUDO=yes completions_install_step < /dev/null > "$tmp/step.out" 2>&1
out="$(cat "$tmp/step.out")"
[[ "$out" == *"belong to otheruser"* && -z "$TUIDEV_TODOS" && "$out" != *">>> zsh completion dirs"* ]] \
    || fail "the install step with only another user's dirs: a note, no step, no to-do: $out / $TUIDEV_TODOS"
[[ ! -s "$SUDO_LOG" ]] || fail "the install step ran sudo for another user's dirs: $(cat "$SUDO_LOG")"
! grep -q 'chown' <<< "$(grep -hv '^[[:space:]]*#' "$LIB_DIR/completions.sh" "$REPO/scripts/fix_completions.sh")" || fail "chown is still in the completion repair's code"
pass "another user's paths: never changed (no chown, no chmod, no sudo), a note with their owner, no to-do"

# Guards: lines that are not absolute paths are ignored; /, $HOME, a sticky
# dir, a dir of yours or root's with no group or other write: each named,
# with why, and never acted on.
mkd 1777 "$D/sticky"; mkd 0755 "$D/tight"; mkd 0755 "$D/roottight"; : > "$D/roottight.root"
completions_plan "relative/dir" "There are insecure directories:" / "$HOME" "$D/sticky" "$D/tight" "$D/roottight" "$D/gone" "$D/tight/.."
[[ -z "$REPLY" ]] || fail "a guarded path got a command: $REPLY"
out="$(completions_notes)"
_compl_physical "$D"; dphys="$REPLY"
for want in "/: it is /, which tuidev never changes" "$HOME: it is your home directory" "$D/sticky: it is a sticky directory" \
            "$D/tight: it is yours, without group or other write" "$D/roottight: it is root's, without group or other write" \
            "$D/gone: it is gone" "$dphys: it is yours"; do
    [[ "$out" == *"$want"* ]] || fail "no '$want' in: $out"
done
[[ "$out" != *"relative"* && "$out" != *"There are"* && "$out" != *"/.."* ]] || fail "a line that is not an absolute path, or DIR/.., was named: $out"
audit "$D/sticky"
FAKE_SUDO=yes completions_repair < /dev/null >/dev/null 2>&1 || true
[[ -n "$(find "$D/sticky" -prune -perm -1000)" && -n "$(find "$D/sticky" -prune -perm -002)" ]] || fail "a sticky dir was changed: $(ls -ld "$D/sticky")"
TUIDEV_TODOS=""; completions_install_step < /dev/null > "$tmp/step.out" 2>&1
grep -q "$D/sticky: it is a sticky directory" "$tmp/step.out" && [[ "$TUIDEV_TODOS" == *"tuidev check lists them"* ]] \
    || fail "the install step with only a sticky dir: $(cat "$tmp/step.out") / $TUIDEV_TODOS"
rm -rf "$D/sticky"
pass "guards: not a path, /, \$HOME, a sticky dir, nothing to chmod: each named with why, never acted on"

# --- The completion dump: removed after a repair that changed something ---------
DUMPS="$HOME/.cache/zsh"; mkdir -p "$DUMPS"
dumps() { : > "$DUMPS/zcompdump-5.9"; : > "$DUMPS/zcompdump-5.9.zwc"; : > "$DUMPS/keep"; }
mkd 0775 "$D/d"; audit "$D/d"; dumps
DRY_RUN=true completions_repair >/dev/null 2>&1
[[ -e "$DUMPS/zcompdump-5.9" ]] || fail "a dry run removed the dump"
out="$(completions_repair 2>&1)" || fail "repair: $out"
[[ ! -e "$DUMPS/zcompdump-5.9" && ! -e "$DUMPS/zcompdump-5.9.zwc" && -e "$DUMPS/keep" ]] || fail "the dump was not removed (or more was): $(ls -a "$DUMPS")"
[[ "$out" == *"zsh's completion dump (~/.cache/zsh/zcompdump-*): removing it"* ]] || fail "the dump's removal is not said: $out"
dumps; mkd 0775 "$D/r"; : > "$D/r.root"; audit "$D/r"
completions_repair < /dev/null >/dev/null 2>&1 || true
[[ -e "$DUMPS/zcompdump-5.9" ]] || fail "a repair that changed nothing removed the dump"
XDG_CACHE_HOME="$tmp/xdg"; export XDG_CACHE_HOME; mkdir -p "$tmp/xdg/zsh"; : > "$tmp/xdg/zsh/zcompdump-5.9"
mkd 0775 "$D/d"; audit "$D/d"; completions_repair >/dev/null 2>&1
[[ ! -e "$tmp/xdg/zsh/zcompdump-5.9" && -e "$DUMPS/zcompdump-5.9" ]] || fail "XDG_CACHE_HOME's dump: $(ls "$tmp/xdg/zsh")"
unset XDG_CACHE_HOME; rm -rf "$D/r" "$D/r.root"
# shellcheck disable=SC2016  # the .zshrc's own text
grep -qF 'local dump="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump-${ZSH_VERSION}"' "$REPO/configs/zsh/.zshrc" \
    || fail "the shipped .zshrc keeps its dump elsewhere: completions_refresh_dump must follow it"
pass "the dump the .zshrc trusts for a day is removed after a repair that changed something (never on a dry run or a no-op)"

# --- The script, as a release install runs it ------------------------------------------
FS="$REPO/scripts/fix_completions.sh"
mkd 0775 "$D/s"; audit "$D/s"; reset_logs
rc=0; out="$(bash "$FS" --dry-run < /dev/null 2>&1)" || rc=$?
[[ $rc -eq 0 && "$out" == *"[DRY RUN] chmod go-w $D/s"* ]] && mode "$D/s" 775 || fail "fix_completions.sh --dry-run: rc $rc: $out"
mkdir -p "$DUMPS"; : > "$DUMPS/zcompdump-5.9"
rc=0; out="$(bash "$FS" < /dev/null 2>&1)" || rc=$?
[[ $rc -eq 0 && "$out" == *"zsh completion dirs pass compaudit: open a new terminal"* ]] && mode "$D/s" 755 || fail "fix_completions.sh: rc $rc: $out"
[[ ! -e "$DUMPS/zcompdump-5.9" ]] || fail "fix_completions.sh left the completion dump"
rc=0; out="$(bash "$FS" < /dev/null 2>&1)" || rc=$?
[[ $rc -eq 0 && "$out" == *"nothing to fix"* ]] || fail "fix_completions.sh on a clean audit: rc $rc: $out"
rc=0; bash "$FS" --bogus >/dev/null 2>&1 || rc=$?
[[ $rc -eq 2 ]] || fail "fix_completions.sh --bogus: rc $rc"
[[ ! -s "$SUDO_LOG" ]] || fail "fix_completions.sh ran sudo for dirs of yours: $(cat "$SUDO_LOG")"
pass "fix_completions.sh: --dry-run, the repair, a clean run, a bad argument"

# --- tuidev check: the Fix line, --fix ------------------------------------------------
hc() {
    local rc=0
    env -u XDG_STATE_HOME -u HOMEBREW_PREFIX "$BASH" "$REPO/scripts/health_check.sh" --profile minimal "$@" < /dev/null 2>&1 || rc=$?
    echo "rc=$rc"
}
mkd 0775 "$D/c"; audit "$D/c"; reset_logs
out="$(hc)"; printf '%s\n' "$out" >> "$tmp/fixes.out"
[[ "$out" == *"✗ zsh completion directories fail compaudit, so your shell skips them and some tab completions are missing (required)"$'\n'"ℹ Fix: chmod go-w $D/c"$'\n'"ℹ      or: tuidev check --fix"* ]] \
    || fail "tuidev check: no Fix line under the failure: $out"
mode "$D/c" 775 || fail "tuidev check (no --fix) changed a mode"
out="$(hc --fix --dry-run)"; printf '%s\n' "$out" >> "$tmp/fixes.out"
[[ "$out" == *"[DRY RUN] zsh completion dirs of yours: chmod go-w $D/c"* && "$out" == *"✗ zsh completion directories fail compaudit"* ]] \
    || fail "tuidev check --fix --dry-run: $out"
mode "$D/c" 775 || fail "tuidev check --fix --dry-run changed a mode"
mkdir -p "$DUMPS"; : > "$DUMPS/zcompdump-5.9"
out="$(hc --fix)"
[[ "$out" == *"--fix: zsh completion dirs of yours: chmod go-w $D/c"* && "$out" == *"✓ zsh completion directories pass compaudit"* ]] \
    || fail "tuidev check --fix did not repair and pass: $out"
[[ "$out" == *"open a new terminal to load the completions your shell skipped"* && ! -e "$DUMPS/zcompdump-5.9" ]] || fail "tuidev check --fix: the dump, or the new-terminal line: $out"
[[ "$out" != *"✗ zsh completion directories"* ]] || fail "tuidev check --fix still fails the probe: $out"
mode "$D/c" 755 || fail "tuidev check --fix: mode not fixed"
[[ ! -s "$SUDO_LOG" ]] || fail "tuidev check ran sudo: $(cat "$SUDO_LOG")"
out="$(hc)"
[[ "$out" == *"✓ zsh completion directories pass compaudit"* && "$out" != *"Fix: chmod"* ]] || fail "after --fix: $out"
pass "tuidev check: a Fix line under the failure; --fix --dry-run changes nothing; --fix repairs, probes again and passes, without sudo"

# Another user's dir only: tuidev check passes, with the note; mixed with one
# of yours: the failure and its Fix, plus the note. (health_check.sh runs the
# real _compl_owner: a stub find stands in for the other user.)
mkd 0775 "$D/o"; mkd 0775 "$D/m"
{ echo '#!/bin/sh'
  echo "case \"\$*\" in *\"$D/o -prune -user\"*) exit 0 ;; esac"
  echo 'exec /usr/bin/find "$@"'; } > "$STUBS/find"
chmod +x "$STUBS/find"
audit "$D/o"
out="$(hc)"; printf '%s\n' "$out" >> "$tmp/fixes.out"
[[ "$out" == *"✓ zsh completion directories pass compaudit, apart from another user's"* && "$out" == *"completions in $D/o belong to "*", so your shell skips them (theirs to secure)"* ]] \
    || fail "tuidev check, another user's dir only: $out"
[[ "$out" != *"✗ zsh completion directories"* && "$out" != *"chown"* ]] || fail "another user's dir counts as a failure, or names chown: $out"
base="$(sed -n 's/.*Required failed: *\([0-9]*\).*/\1/p' <<< "$out")"
hc --fix >/dev/null; mode "$D/o" 775 || fail "tuidev check --fix changed another user's dir"
audit "$D/o" "$D/m"
out="$(hc)"; printf '%s\n' "$out" >> "$tmp/fixes.out"
[[ "$out" == *"✗ zsh completion directories fail compaudit"*"ℹ Fix: chmod go-w $D/m"$'\n'*"completions in $D/o belong to "* && "$out" == *"Required failed:   $((base + 1))"* ]] \
    || fail "tuidev check, yours and another user's: $out"
rm -f "$STUBS/find"
pass "tuidev check: another user's dir passes with a note (no failure, no chown); beside one of yours, the failure keeps its Fix"

# Every Fix line printed above is one command line that runs as printed.
fix_ok() {
    local text n=0
    while IFS= read -r text; do
        n=$((n + 1))
        bash -n -c "$text" 2>/dev/null || fail "a Fix line is not a command: $text"
        [[ "$text" != *")" && "$text" != *"   ("* ]] || fail "a Fix line carries prose: $text"
    done < <(sed -n 's/^ℹ Fix: //p' "$1")
    [[ $n -gt 0 ]] || fail "no Fix lines to judge in $1"
}
fix_ok "$tmp/fixes.out"
pass "every Fix line is one command line that runs as printed"
