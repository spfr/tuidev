#!/bin/bash
# Tests for install.sh's first-run question: `--choose` (asks, prints the flags,
# installs nothing), the menu on stderr and the flags alone on stdout, the
# no-terminal default, and that a choice made on a terminal gives the same
# dry-run plan as the same flags typed; and --help (the header as help).
# Run: bash scripts/lib/test_install_choose.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016  # `a && b || fail` checks

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
INSTALL="$REPO_DIR/install.sh"
SH="$BASH"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-choose.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home"
mkdir -p "$HOME"
unset TUIDEV_STATE_DIR TUIDEV_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CONFIG_HOME

if [[ "$(uname)" == Darwin ]]; then DEF="--profile full"; else DEF="--profile remote --pack ai-clis"; fi

# choose INPUT — run `install.sh --choose` with INPUT on stdin (no terminal).
# OUT is stdout, ERR is stderr, RC the exit status.
choose() {
    local rc=0
    printf '%s' "$1" | "$SH" "$INSTALL" --choose > "$tmp/out" 2> "$tmp/err" || rc=$?
    OUT="$(cat "$tmp/out")"; ERR="$(cat "$tmp/err")"; RC=$rc
}

# --- 1. every answer prints exactly its flags ------------------------------------
check() {  # check INPUT FLAGS
    choose "$1"
    [[ "$RC" == 0 ]] || fail "answer '$1': exit $RC"
    [[ "$OUT" == "$2" ]] || fail "answer '$1': stdout is '$OUT', want '$2'"
    [[ "$(wc -l < "$tmp/out" | tr -d ' ')" == 1 ]] || fail "answer '$1': stdout is not one line: $(cat "$tmp/out")"
    [[ "$ERR" == *"What should this machine get?"* && "$ERR" == *"1)"* && "$ERR" == *"4)"* && "$ERR" == *"Existing apps & configs are detected and kept"* ]] \
        || fail "answer '$1': no menu or detection note on stderr: $ERR"
    [[ "$OUT" != *"What should"* ]] || fail "the menu leaked to stdout"
}
check $'1\n' "--profile full"
check $'2\n' "--profile desktop --pack ai-clis"
check $'3\n' "--profile remote --pack ai-clis"
check $'4\n' "--profile minimal"
check $'\n'  "$DEF"
check '2'    "--profile desktop --pack ai-clis"   # an answer with no newline at EOF still counts
pass "--choose: 1-4 print their flags alone on stdout, the menu is on stderr, Enter takes the OS default ($DEF)"

# --- 2. no answer is a refusal -----------------------------------------------------
for input in $'q\n' $'Q\n' '' $'9\n' $'0\n' $'full\n' $'--profile full\n' $'$(id)\n' $'1;2\n'; do
    choose "$input"
    [[ "$RC" == 1 && -z "$OUT" ]] || fail "answer '$input': exit $RC, stdout '$OUT' (want exit 1 and nothing on stdout)"
    [[ "$ERR" == *"What should this machine get?"* ]] || fail "answer '$input': no menu"
done
pass "--choose: q, EOF and invalid answers exit 1 with nothing on stdout"

# --- 2b. details (?), customization (1+, 5), existing install (6), --list-packs ---
check $'?\n1\n' "--profile full"
[[ "$ERR" == *"Built-in packs"* && "$ERR" == *"Optional packs"* ]] || fail "? did not show pack catalog: $ERR"

choose $'1+\nnvim hunk\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --pack nvim --pack hunk" ]] \
    || fail "1+ with pack names: rc=$RC out='$OUT'"

choose $'1+\nherdr\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr" ]] \
    || fail "1+ toggling off herdr: rc=$RC out='$OUT'"

choose $'1+\nremote cooling\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without remote --without cooling" ]] \
    || fail "1+ toggling off remote and cooling: rc=$RC out='$OUT'"

choose $'1+\n-herdr +nvim\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr --pack nvim" ]] \
    || fail "1+ explicit -/+ operators: rc=$RC out='$OUT'"

out="$("$SH" "$INSTALL" --profile full --without herdr --dry-run < /dev/null 2>&1)" || fail "--without herdr dry-run failed"
[[ "$out" == *"--without: herdr"* && "$out" != *"Pack: herdr"* ]] || fail "--without herdr still ran herdr: $out"
for bad_wo in "--without core" "--without bogus"; do
    rc=0
    # shellcheck disable=SC2086
    "$SH" "$INSTALL" --profile full $bad_wo --dry-run < /dev/null >/dev/null 2>&1 || rc=$?
    [[ "$rc" != 0 ]] || fail "$bad_wo should fail"
done
pass "--without flag and interactive toggle-off (1+ herdr / remote cooling / -herdr +nvim) work cleanly"

choose $'5\n2\n1\n'
[[ "$RC" == 0 && "$OUT" == "--profile desktop --pack ai-clis --pack "* ]] \
    || fail "5 (custom) with base 2 and pick 1: rc=$RC out='$OUT'"

# Existing install shows current profile and enables option 6 (add packs only).
mkdir -p "$HOME/.config/tuidev"
printf 'profile=full\ncore=true\nremote=true\nsandbox=true\nui=true\nextras=true\nextra_packs=ai-clis orchestration monitoring cooling herdr tmux fnm release-age ci\n' > "$HOME/.config/tuidev/profile"
choose $'6\nnvim\n'
[[ "$RC" == 0 && "$OUT" == "--pack nvim" && "$ERR" == *"Already installed here:"* && "$ERR" == *"6) Add optional packs"* ]] \
    || fail "option 6 on existing install: rc=$RC out='$OUT' err='$ERR'"
rm -rf "$HOME/.config/tuidev"

list_out="$("$SH" "$INSTALL" --list-packs)" || fail "--list-packs exited non-zero"
[[ "$list_out" == *"Profiles"* && "$list_out" == *"--core"* && "$list_out" == *"ai-clis"* && "$list_out" == *"herdr-core"* ]] \
    || fail "--list-packs output incomplete: $list_out"
pass "--choose: ? shows catalog, 1+/5 customize packs, 6 adds to existing install, --list-packs works"

# --- 3. --choose installs nothing ---------------------------------------------------
choose $'1\n'
[[ -z "$(find "$HOME" -type f 2>/dev/null | head -1)" ]] || fail "--choose wrote into HOME: $(find "$HOME" -type f | head -3)"
pass "--choose writes nothing under HOME"

# --- 4. no terminal: the old default, and never the menu ------------------------------
rc=0; "$SH" "$INSTALL" --dry-run < /dev/null > "$tmp/out" 2> "$tmp/err" || rc=$?
[[ "$rc" == 0 ]] || fail "--dry-run with no terminal: exit $rc: $(tail -3 "$tmp/err")"
if [[ "$(uname)" == Darwin ]]; then want=desktop; else want=minimal; fi
grep -q "defaulting to --profile $want" "$tmp/out" && grep -q "^.*profile:  $want" "$tmp/out" || fail "the non-interactive default is not $want: $(head -5 "$tmp/out")"
grep -q "What should this machine get" "$tmp/out" "$tmp/err" && fail "the menu was printed with no terminal"
rc=0; printf '2\n' | "$SH" "$INSTALL" --dry-run > "$tmp/out" 2> "$tmp/err" || rc=$?
grep -q "defaulting to --profile $want" "$tmp/out" && ! grep -q "What should this machine get" "$tmp/out" "$tmp/err" \
    || fail "a pipe on stdin was asked the question: $(head -5 "$tmp/out")"
pass "no terminal: --dry-run takes the old default ($want) and prints no menu, even with input piped"

# Flags that name something never ask (checked through a pty below as well).
# --- 5. a terminal asks; the answer gives the plan the same flags give -----------------
with_tty() {  # CMD... ; $TTY_INPUT is typed into the pty (which is also stdin)
    python3 -I -c '
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
os.write(fd, os.environ.get("TTY_INPUT", "").encode())
buf = b""
while True:
    try:
        d = os.read(fd, 4096)
        if not d: break
        buf += d
    except OSError: break
_, st = os.waitpid(pid, 0)
sys.stdout.write(buf.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(st))
' "$@"
}

# plan FILE — the lines that say what would be installed.
plan() { tr -d '\r' < "$1" | sed $'s/\033\\[[0-9;]*m//g' | grep -E '(profile:|packs:|--pack:) ' | sed -E 's/^[^a-z-]*//' | tr -s ' '; }

if ! command -v python3 >/dev/null 2>&1 || ! TTY_INPUT='' with_tty "$SH" -c '[[ -t 0 ]]' >/dev/null 2>&1; then
    echo "SKIP: no python3 pty to give install.sh a terminal (the interactive checks)"
else
    pair() {  # pair ANSWER FLAGS... — a terminal answering ANSWER plans what FLAGS plan
        local answer="$1"; shift
        TTY_INPUT="$answer" with_tty "$SH" "$INSTALL" --dry-run > "$tmp/tty.out" 2>&1 \
            || fail "terminal answer '$answer': $(tail -3 "$tmp/tty.out")"
        grep -q "What should this machine get" "$tmp/tty.out" || fail "terminal answer '$answer': no question asked"
        grep -q "defaulting to" "$tmp/tty.out" && fail "terminal answer '$answer': fell to the default"
        "$SH" "$INSTALL" "$@" --dry-run < /dev/null > "$tmp/flag.out" 2>&1 || fail "explicit flags '$*': $(tail -3 "$tmp/flag.out")"
        [[ -n "$(plan "$tmp/tty.out")" ]] || fail "terminal answer '$answer': no plan lines: $(head -20 "$tmp/tty.out")"
        [[ "$(plan "$tmp/tty.out")" == "$(plan "$tmp/flag.out")" ]] \
            || fail "terminal answer '$answer' plans:
$(plan "$tmp/tty.out")
but '$*' plans:
$(plan "$tmp/flag.out")"
    }
    pair $'1\n' --profile full
    pair $'2\n' --profile desktop --pack ai-clis
    pair $'3\n' --profile remote --pack ai-clis
    pair $'4\n' --profile minimal
    # shellcheck disable=SC2086  # DEF is a flag list on purpose
    pair $'\n' $DEF
    pass "on a terminal the answer plans exactly what the same flags plan (profile, packs, --pack lines)"

    # q quits with nothing planned, exit 0.
    rc=0; TTY_INPUT=$'q\n' with_tty "$SH" "$INSTALL" --dry-run > "$tmp/tty.out" 2>&1 || rc=$?
    [[ "$rc" == 0 ]] || fail "q on a terminal: exit $rc"
    grep -q "nothing installed" "$tmp/tty.out" && ! grep -q "dry-run:" "$tmp/tty.out" || fail "q on a terminal went on: $(cat "$tmp/tty.out")"
    # Invalid input re-prompts on a terminal, then q quits with nothing planned.
    rc=0; TTY_INPUT=$'what\nq\n' with_tty "$SH" "$INSTALL" --dry-run > "$tmp/tty.out" 2>&1 || rc=$?
    [[ "$rc" == 0 ]] && grep -q "Invalid choice" "$tmp/tty.out" && grep -q "nothing installed" "$tmp/tty.out" && ! grep -q "dry-run:" "$tmp/tty.out" \
        || fail "invalid then q on a terminal: rc=$rc $(cat "$tmp/tty.out")"
    pass "on a terminal, invalid input re-prompts and q installs nothing"

    # Flags that name what to install are never second-guessed, terminal or not.
    for flags in "--core" "--profile minimal" "--pack tmux" "--extras"; do
        # shellcheck disable=SC2086
        TTY_INPUT='' with_tty "$SH" "$INSTALL" $flags --dry-run > "$tmp/tty.out" 2>&1 || fail "flags '$flags' on a terminal: $(tail -3 "$tmp/tty.out")"
        grep -q "What should this machine get" "$tmp/tty.out" && fail "'$flags' was asked the question"
    done
    pass "any profile or pack flag skips the question, even on a terminal"
fi

# --- --help: the header as help, for a clone and for the one-line install -----------
# No `# ` markers or `# ====` rules; `tuidev install` through the CLI or from a
# release (no .git), `./install.sh` run directly in a clone.
help_ok() { ! grep -qE '^#|====' <<<"$1" && [[ "$1" == *"--pack NAME"* && "$1" == *"preview the changes"* ]]; }
rel="$tmp/rel"; mkdir -p "$rel"; cp -R "$REPO_DIR/scripts" "$REPO_DIR/install.sh" "$rel/"
out="$("$SH" "$rel/install.sh" --help)" || fail "--help in a release"
help_ok "$out" && [[ "$out" == *"tuidev install [--profile"* && "$out" != *"./install.sh"* ]] || fail "--help in a release: $out"
if [[ -e "$REPO_DIR/.git" ]]; then
    out="$("$SH" "$INSTALL" --help)" || fail "--help in a clone"
    help_ok "$out" && [[ "$out" == *"./install.sh [--profile"* ]] || fail "--help run directly in a clone: $out"
fi
out="$(TUIDEV_VIA_CLI=1 "$SH" "$INSTALL" --help)" || fail "--help through tuidev"
help_ok "$out" && [[ "$out" == *"tuidev install [--profile"* && "$out" != *"./install.sh"* ]] || fail "--help through tuidev install: $out"
pass "--help: the header without comment markers; tuidev install through the CLI or a release, ./install.sh in a clone"

echo ""
echo "All install --choose tests passed."
