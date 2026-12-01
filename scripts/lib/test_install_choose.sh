#!/bin/bash
# Tests for install.sh's first-run question: `--choose` (asks, prints the flags,
# installs nothing), the menu on stderr and the flags alone on stdout, the
# no-terminal default, and that a choice made on a terminal gives the same
# dry-run plan as the same flags typed; and --help (the header as help).
# Run: bash scripts/lib/test_install_choose.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016,SC2034  # `a && b || fail` checks; install.sh state set for its functions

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
rc=0; out="$("$SH" "$INSTALL" --profile full --without core --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"--without core: core is always installed"* && "$out" != *"Running pack"* ]] \
    || fail "--without core: rc=$rc $out"
rc=0; out="$("$SH" "$INSTALL" --profile full --without bogus --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"unknown --without pack: bogus (valid: remote sandbox ui extras ai-clis"* && "$out" != *"Running pack"* ]] \
    || fail "--without bogus: rc=$rc $out"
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
# A number too long for $(( )) wraps (2^64+1 is 1): it is an unknown
# selection, never item 1.
BIG=18446744073709551617
choose $'6\n'"$BIG"$'\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Ignoring unknown selection: $BIG"* ]] || fail "option 6 took $BIG as a number: rc=$RC out='$OUT'"
choose $'6\n0001\n'
[[ "$RC" == 1 && "$ERR" == *"Ignoring unknown selection: 0001"* ]] || fail "option 6 took a 4-digit number: rc=$RC out='$OUT'"
rm -rf "$HOME/.config/tuidev"

list_out="$("$SH" "$INSTALL" --list-packs)" || fail "--list-packs exited non-zero"
[[ "$list_out" == *"Profiles"* && "$list_out" == *"--core"* && "$list_out" == *"ai-clis"* && "$list_out" == *"herdr-core"* ]] \
    || fail "--list-packs output incomplete: $list_out"
pass "--choose: ? shows catalog, 1+/5 customize packs, 6 adds to existing install, --list-packs works"

# --- 2c. wizard input: unknown names, globs, the command line's --without --------------
choose $'1+\nbogus\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Unknown selection: bogus (nothing toggled"* ]] \
    || fail "an answer of unknown names only, with no terminal, must refuse: rc=$RC out='$OUT' err='$(tail -2 <<<"$ERR")'"
choose $'1+\nnvim bogus\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --pack nvim" && "$ERR" == *"Ignoring unknown selection: bogus"* ]] \
    || fail "a known and an unknown name: rc=$RC out='$OUT'"
choose $'1+\n18446744073709551617\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Unknown selection: 18446744073709551617 (nothing toggled"* ]] \
    || fail "the wizard took a 20-digit number as item 1: rc=$RC out='$OUT'"
choose $'1+\n? 18446744073709551617\n'
[[ "$ERR" == *"Unknown pack: 18446744073709551617"* ]] || fail "'? NUMBER' took a 20-digit number as item 1: $(tail -3 <<<"$ERR")"
choose $'1+\n3\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr" ]] || fail "a short number no longer toggles: rc=$RC out='$OUT'"
mkdir -p "$tmp/globdir"; : > "$tmp/globdir/herdr"
for g in '*' '?erdr'; do
    rc=0; out="$(cd "$tmp/globdir" && printf '1+\n%s\n' "$g" | "$SH" "$INSTALL" --choose 2>&1 >/dev/null)" || rc=$?
    [[ "$rc" == 1 && "$out" == *"Unknown selection: $g "* ]] || fail "'$g' was globbed against the current directory: rc=$rc $(tail -2 <<<"$out")"
done
[[ "$ERR" == *"does not uninstall"* && "$ERR" == *"-NAME off, +NAME on"* ]] || fail "the wizard does not explain unchecking or -/+NAME"
pass "wizard: unknown names alone refuse with no terminal, mixed ones are named and ignored, '*' and '?x' are not globbed"

wo_choose() {  # wo_choose INPUT FLAGS... — --choose with extra command-line flags
    local rc=0 input="$1"; shift
    printf '%s' "$input" | "$SH" "$INSTALL" --choose "$@" > "$tmp/out" 2> "$tmp/err" || rc=$?
    OUT="$(cat "$tmp/out")"; ERR="$(cat "$tmp/err")"; RC=$rc
}
wo_choose $'1\n' --without herdr
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr" ]] || fail "a preset loses the command line's --without: '$OUT'"
wo_choose $'1+\n\n' --without herdr --without nvim
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr --without nvim" ]] || fail "the wizard does not start without them: '$OUT'"
wo_choose $'1+\nherdr\n' --without herdr
[[ "$RC" == 0 && "$OUT" == "--profile full" ]] || fail "re-checking a --without pack in the wizard: '$OUT'"
pass "--without on the command line: carried into a preset's flags and the wizard's starting set; checking it again drops it"

# --- 2d. the command line: missing values, =VALUE, repeats, cancels -------------------
for f in --without --profile --pack; do
    rc=0; out="$("$SH" "$INSTALL" "$f" --dry-run < /dev/null 2>&1)" || rc=$?
    [[ "$rc" == 1 && "$out" == *"$f: missing "* && "$out" != *"unknown"* ]] || fail "$f --dry-run: rc=$rc $out"
    rc=0; out="$("$SH" "$INSTALL" --dry-run "$f" < /dev/null 2>&1)" || rc=$?
    [[ "$rc" == 1 && "$out" == *"$f: missing "* ]] || fail "$f at the end: rc=$rc $out"
done
out="$("$SH" "$INSTALL" --profile=desktop --pack=nvim --without=tmux --without tmux --dry-run < /dev/null 2>&1)" || fail "=VALUE forms: $out"
[[ "$out" == *"profile:  desktop"* && "$out" == *"--pack:   nvim"* ]] || fail "=VALUE forms not read: $out"
[[ "$(grep -c -- '--without: tmux$' <<<"$out")" == 1 ]] || fail "a repeated --without is not listed once: $(grep -- '--without:' <<<"$out")"
[[ "$out" == *"--without tmux: tmux is not part of this selection; nothing to leave out"* ]] || fail "a --without outside the selection is not said: $out"
for a in "--list-packs --without bogus" "--without bogus --list-packs"; do
    # shellcheck disable=SC2086
    out="$("$SH" "$INSTALL" $a 2>&1)" || fail "'$a' failed: $out"
    [[ "$out" == *"Optional packs"* && "$out" == *"--without NAME"* ]] || fail "'$a' did not list (with --without): $out"
done
for a in "--help --without bogus" "--without bogus --help"; do
    # shellcheck disable=SC2086
    out="$("$SH" "$INSTALL" $a 2>&1)" || fail "'$a' failed: $out"
    [[ "$out" == *"preview the changes"* ]] || fail "'$a' did not help: $out"
done
for pair in "--pack tmux:--pack tmux" "--ui:--ui"; do
    flag="${pair%%:*}" name="${pair##*--}"; name="${name##* }"
    rc=0
    # shellcheck disable=SC2086
    out="$("$SH" "$INSTALL" $flag --without "$name" --dry-run < /dev/null 2>&1)" || rc=$?
    [[ "$rc" == 1 && "$out" == *"--without $name cancels ${pair##*:}: $name is left out"* \
       && "$out" == *"nothing left to install after --without $name"* && "$out" != *"Configuring the shell"* ]] \
        || fail "$flag --without $name: rc=$rc $out"
done
pass "flags: a value-taking flag before another flag is a missing value; =VALUE works; repeats count once; --help/--list-packs win; --pack X --without X is an error"

# --- 2e. order: monitoring before herdr-core ------------------------------------------
order() { "$SH" "$INSTALL" "$@" --dry-run < /dev/null 2>&1 | sed -n 's/.*Running pack: //p' | tr '\n' ' '; }
o="$(order --pack herdr-core --pack monitoring)"
[[ "$o" == "monitoring herdr-core " ]] || fail "--pack herdr-core --pack monitoring runs: $o"
o="$(order --pack herdr-core --profile full)"
[[ "$o" == *"monitoring herdr-core "* ]] || fail "--pack herdr-core --profile full runs: $o"
o="$(order --pack herdr-core)"
[[ "$o" == "herdr-core " ]] || fail "herdr-core alone: $o"
pass "monitoring runs before herdr-core whenever both are in the run, whatever the flag order"

# --- 2f. a machine's recorded exclusions --------------------------------------------
ST="$HOME/.config/tuidev"
record() {  # record PROFILE EXTRA_PACKS EXCLUDED
    mkdir -p "$ST"
    printf 'profile=%s\ncore=true\nremote=true\nsandbox=true\nui=true\nextras=true\nextra_packs=%s\nexcluded_packs=%s\n' "$1" "$2" "$3" > "$ST/profile"
}
dry() { "$SH" "$INSTALL" "$@" --dry-run < /dev/null 2>&1; }
record full "ai-clis orchestration monitoring tmux fnm release-age ci" "herdr cooling"
out="$(dry --profile full)"
[[ "$out" == *"still left out, as recorded: herdr cooling (to add one back, name it: --pack herdr, --pack cooling)"* \
   && "$out" == *"--without: herdr cooling"* && "$out" != *"Running pack: herdr"* && "$out" != *"Running pack: cooling"* ]] \
    || fail "a re-run of the recorded profile installs what it left out: $(grep -E 'left out|without|Running pack: (herdr|cooling)' <<<"$out")"
out="$(dry --profile full --pack herdr)"
[[ "$out" == *"still left out, as recorded: cooling "* && "$out" == *"Running pack: herdr"* \
   && "$out" == *"no longer left out (this run installs it): herdr"* ]] || fail "--pack herdr does not end its exclusion: $(grep -E 'left out|Running pack: herdr' <<<"$out")"
out="$(dry --profile full --without fnm)"
[[ "$out" == *"--without: fnm herdr cooling"* && "$out" != *"Running pack: fnm"* ]] || fail "a new --without beside the recorded ones: $(grep -- '--without' <<<"$out")"
out="$(dry --profile desktop)"
[[ "$out" != *"still left out"* ]] || fail "another profile kept the recorded exclusions: $out"
choose $'1+\n\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without cooling --without herdr" ]] || fail "the wizard does not start with recorded exclusions unchecked: '$OUT'"
choose $'1+\nherdr\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without cooling --pack herdr" ]] || fail "re-checking a recorded exclusion must name it: '$OUT'"
[[ "$ERR" == *"left out: herdr cooling"* ]] || fail "the menu does not say what this machine left out: $ERR"
pass "recorded exclusions: kept on a re-run of that profile (one line says so), ended by --pack NAME or a check in the wizard, joined by a new --without"

# What gets written: kept and new exclusions stay, one named again goes.
# install.sh's own _selection_set and _write_profile, against a fixture record:
# _SELECTED is taken before the --without names leave EXTRA_PACKS, as there.
for f in _selection_set _write_profile; do
    body="$(sed -n "/^$f() {/,/^}/p" "$INSTALL")"   # in a variable first: bash 3.2
    [[ -n "$body" ]] || fail "install.sh has no $f"
    eval "$body"
done
FULL_EXTRA="ai-clis orchestration monitoring cooling herdr tmux fnm release-age ci"
write_run() {  # write_run PROFILE "EXTRA_PACKS before --without" WITHOUT... — groups on for a profile
    local prof="$1" extra="$2" w p kept=()
    shift 2
    # shellcheck source=profile.sh disable=SC1091
    . "$SCRIPT_DIR/profile.sh"
    TUIDEV_PROFILE_FILE_DEFAULT="$ST/profile" TUIDEV_REPO="$REPO_DIR" DRY_RUN=false PROFILE="$prof"
    PACKS_CORE=false PACKS_REMOTE=false PACKS_SANDBOX=false PACKS_UI=false PACKS_EXTRAS=false
    case "$prof" in
        full)    PACKS_CORE=true PACKS_REMOTE=true PACKS_SANDBOX=true PACKS_UI=true PACKS_EXTRAS=true ;;
        desktop) PACKS_CORE=true PACKS_SANDBOX=true PACKS_UI=true ;;
    esac
    # shellcheck disable=SC2206
    EXTRA_PACKS=($extra) WITHOUT_PACKS=("$@")
    _SELECTED="$(_selection_set)"
    for p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
        for w in "$@"; do [[ "$p" != "$w" ]] || continue 2; done
        kept+=("$p")
    done
    EXTRA_PACKS=(${kept[@]+"${kept[@]}"})
    _write_profile >/dev/null
}
record full "ai-clis orchestration monitoring tmux fnm release-age ci" "herdr cooling"
( write_run full "$FULL_EXTRA" fnm herdr
  grep -qx 'excluded_packs=herdr fnm' "$ST/profile" || { cat "$ST/profile" >&2; exit 1; }
) || fail "the profile written after a re-run does not keep herdr, add fnm and drop cooling"
pass "the profile written keeps the exclusions still in force, adds a new --without, drops one named again"

# A --without for a pack the run does not select records nothing: a full
# machine with tmux installed, `--pack nvim --without tmux` (or option 6 with
# the command line's --without tmux, which gives those flags).
fixture_full() { record full "$FULL_EXTRA" "$1"; }   # an empty excluded_packs= reads as none
fixture_full ""
( write_run "" "nvim" tmux
  ! grep -q '^excluded_packs=' "$ST/profile" && grep -q '^extra_packs=.* nvim$' "$ST/profile" && grep -qx 'profile=full' "$ST/profile" \
      || { cat "$ST/profile" >&2; exit 1; }
) || fail "--pack nvim --without tmux recorded an exclusion of an installed pack"
fixture_full "herdr"
( write_run "" "nvim" tmux; grep -qx 'excluded_packs=herdr' "$ST/profile" || { cat "$ST/profile" >&2; exit 1; }
) || fail "--pack nvim --without tmux changed the recorded exclusions"
fixture_full ""
( write_run full "$FULL_EXTRA" tmux; grep -qx 'excluded_packs=tmux' "$ST/profile" || { cat "$ST/profile" >&2; exit 1; }
) || fail "--profile full --without tmux did not record tmux"
fixture_full ""
out="$(dry --pack nvim --without tmux)"
[[ "$out" == *"--without tmux: tmux is not part of this selection; nothing to leave out"* \
   && "$out" == *"packs it would record as left out (excluded_packs): none"* ]] || fail "dry run of --pack nvim --without tmux: $(grep -E 'without|excluded' <<<"$out")"
out="$(dry --profile full --without tmux)"
[[ "$out" == *"(excluded_packs): tmux"* ]] || fail "dry run of --profile full --without tmux: $(grep -E 'excluded' <<<"$out")"
wo_choose $'6\nnvim\n' --without tmux
[[ "$RC" == 0 && "$OUT" == "--pack nvim --without tmux" ]] || fail "option 6 with --without tmux: rc=$RC out='$OUT'"
pass "a --without outside the run's selection is not recorded (flags, option 6, the write itself); one inside it is"

# A profile switch keeps only the exclusions the new selection has (or that
# keep a pack the record lists out of check and update); "still left out" is
# never said of a pack outside the selection, even from a stale record.
record full "ai-clis orchestration monitoring tmux fnm release-age ci" "herdr cooling"
( write_run desktop "" ; ! grep -q '^excluded_packs=' "$ST/profile" && grep -qx 'profile=desktop' "$ST/profile" \
      || { cat "$ST/profile" >&2; exit 1; }
) || fail "a switch to desktop kept full's exclusions"
out="$(dry)"
[[ "$out" == *"recorded profile: --profile desktop"* && "$out" != *"still left out"* ]] || fail "after the switch: $(grep -E 'left out|re-running' <<<"$out")"
record desktop "ai-clis orchestration monitoring tmux fnm release-age ci" "herdr cooling"   # written by an older release
out="$(dry)"
[[ "$out" != *"still left out"* && "$out" == *"(excluded_packs): none"* ]] || fail "a stale record's exclusions: $(grep -E 'left out|excluded' <<<"$out")"
record full "$FULL_EXTRA" "herdr"   # herdr installed once, then left out
( write_run desktop ""; grep -qx 'excluded_packs=herdr' "$ST/profile" || { cat "$ST/profile" >&2; exit 1; }
) || fail "a switch dropped an exclusion that keeps a recorded pack (herdr in extra_packs) out of check and update"
record full "ai-clis orchestration monitoring tmux fnm release-age ci" "herdr cooling"
( write_run full "$FULL_EXTRA" herdr cooling; grep -qx 'excluded_packs=herdr cooling' "$ST/profile" || { cat "$ST/profile" >&2; exit 1; }
) || fail "a re-run of the same profile lost its exclusions"
pass "a profile switch drops the old exclusions that mean nothing now, keeps one that masks a recorded pack; no 'still left out' outside the selection"

# No flags and no terminal on a machine with a record: that record, not the default.
record remote "ai-clis" "tmux"
out="$(dry)"
[[ "$out" == *"re-running this machine's recorded profile: --profile remote"* && "$out" == *"profile:  remote"* \
   && "$out" != *"defaulting to"* && "$out" == *"still left out, as recorded: tmux"* && "$out" != *"Running pack: tmux"* ]] \
    || fail "no flags over a remote install: $(head -12 <<<"$out")"
printf 'profile=custom\ncore=false\nremote=false\nsandbox=false\nui=false\nextras=false\nextra_packs=nvim\n' > "$ST/profile"
out="$(dry)"
[[ "$out" == *"re-running this machine's recorded packs: --pack nvim"* && "$out" == *"--pack:   nvim"* && "$out" != *"defaulting to"* ]] \
    || fail "no flags over a pack-only install: $(head -12 <<<"$out")"
rm -rf "$ST"
pass "no flags and no terminal: the recorded profile (and its exclusions) or packs, said in one line"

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

    # --without typed with no pack flag: the menu is asked, and the answer
    # keeps it in the line it shows, the preview and after [t]oggle.
    rc=0; TTY_INPUT=$'1\np\nt\n\nn\n' with_tty "$SH" "$INSTALL" --without herdr > "$tmp/tty.out" 2>&1 || rc=$?
    clean="$(tr -d '\r' < "$tmp/tty.out" | sed $'s/\033\\[[0-9;]*m//g')"
    [[ "$rc" == 0 && "$(grep -c 'Ready to run: tuidev install --profile full --without herdr$' <<<"$clean")" -ge 3 ]] \
        || fail "the command line's --without is lost on the menu path: rc=$rc $(grep 'Ready to run' <<<"$clean")"
    grep -q -- '--without: herdr' <<<"$clean" && ! grep -q 'Running pack: herdr$' <<<"$clean" \
        || fail "[p]review ran without the --without: $(grep -E 'without|Running pack: herdr' <<<"$clean")"
    grep -q "nothing installed" <<<"$clean" || fail "n after the preview went on"
    # Answers to '? NAME' and unknown names come after the list they answer.
    rc=0; TTY_INPUT=$'1+\n? herdr\nbogus\nq\n' with_tty "$SH" "$INSTALL" --dry-run > "$tmp/tty.out" 2>&1 || rc=$?
    clean="$(tr -d '\r' < "$tmp/tty.out" | sed $'s/\033\\[[0-9;]*m//g')"
    awk '/Selected: core/ { n++ } /herdr: Herdr agent-aware/ { if (n == 2) a = 1 } /Ignoring unknown selection: bogus/ { if (n == 3) b = 1 } END { exit !(a && b) }' <<<"$clean" \
        || fail "'? NAME' and unknown names are not shown below the redrawn list: $clean"
    pass "on a terminal: --without survives the menu, [p]review and [t]oggle; answers show under the redrawn list"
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
