#!/bin/bash
# Tests for install.sh's first-run question: `--choose` (asks, prints the flags,
# installs nothing), the menu on stderr and the flags alone on stdout, the
# no-terminal default, and that a choice made on a terminal gives the same
# dry-run plan as the same flags typed; --suggest-key (the flag, the question,
# what is recorded and exported, the zsh widget); and --help (the header as help).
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

if [[ "$(uname)" == Darwin ]]; then DEF="--bundle care"; else DEF="--bundle server"; fi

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
    [[ "$ERR" == *"What should this machine get?"* && "$ERR" == *"1)"* && "$ERR" == *"5)"* && "$ERR" == *"Existing apps & configs are detected and kept"* ]] \
        || fail "answer '$1': no menu or detection note on stderr: $ERR"
    [[ "$OUT" != *"What should"* ]] || fail "the menu leaked to stdout"
}
check $'1\n' "--bundle care"
check $'2\n' "--bundle guard"
check $'3\n' "--bundle shell"
check $'4\n' "--bundle server"
check $'5\n' "--profile full"
check $'\n'  "$DEF"
check '2'    "--bundle guard"   # an answer with no newline at EOF still counts
pass "--choose: 1-5 print their flags alone on stdout, the menu is on stderr, Enter takes the OS default ($DEF)"

# --- 2. no answer is a refusal -----------------------------------------------------
for input in $'q\n' $'Q\n' '' $'9\n' $'0\n' $'full\n' $'--profile full\n' $'$(id)\n' $'1;2\n'; do
    choose "$input"
    [[ "$RC" == 1 && -z "$OUT" ]] || fail "answer '$input': exit $RC, stdout '$OUT' (want exit 1 and nothing on stdout)"
    [[ "$ERR" == *"What should this machine get?"* ]] || fail "answer '$input': no menu"
done
pass "--choose: q, EOF and invalid answers exit 1 with nothing on stdout"

# --- 2b. details (?), customization (1+..5+, 6), existing install (7), --list-bundles, --list-packs ---
check $'?\n5\n' "--profile full"
[[ "$ERR" == *"Bundles"* && "$ERR" == *"Built-in packs"* && "$ERR" == *"Optional packs"* ]] || fail "? did not show full catalog: $ERR"

choose $'5+\nnvim hunk\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without nvim --without hunk" ]] \
    || fail "5+ with pack names (full has every pack, so they go off): rc=$RC out='$OUT'"
choose $'1+\ncooling\n'
[[ "$RC" == 0 && "$OUT" == "--bundle care --without cooling" ]] \
    || fail "1+ toggling off cooling: rc=$RC out='$OUT'"
choose $'1+\n+core\n'
[[ "$RC" == 0 && "$OUT" == "--bundle care --core" ]] \
    || fail "1+ toggling on core: rc=$RC out='$OUT'"
choose $'3+\n-core\n'
[[ "$RC" == 0 && "$OUT" == "--ui" ]] \
    || fail "3+ (shell) toggling off core should emit --ui without --without core: rc=$RC out='$OUT'"
choose $'2+\n-secret +tmux\n'
[[ "$RC" == 0 && "$OUT" == "--bundle guard --without secret --pack tmux" ]] \
    || fail "2+ explicit -/+ operators: rc=$RC out='$OUT'"

choose $'5+\nherdr\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr" ]] \
    || fail "5+ toggling off herdr: rc=$RC out='$OUT'"

choose $'5+\nremote cooling\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without remote --without cooling" ]] \
    || fail "5+ toggling off remote and cooling: rc=$RC out='$OUT'"

out="$("$SH" "$INSTALL" --profile full --without herdr --dry-run < /dev/null 2>&1)" || fail "--without herdr dry-run failed"
[[ "$out" == *"--without: herdr"* && "$out" == *"Pack: herdr-core"* ]] && ! grep -Eq 'Pack: herdr($|[^-])' <<<"$out" || fail "--without herdr still ran herdr: $out"
rc=0; out="$("$SH" "$INSTALL" --profile full --without core --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"--without core: core is always installed"* && "$out" != *"Running pack"* ]] \
    || fail "--without core: rc=$rc $out"
rc=0; out="$("$SH" "$INSTALL" --profile full --without bogus --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"unknown --without pack: bogus (valid: remote sandbox ui extras ai-clis"* && "$out" != *"Running pack"* ]] \
    || fail "--without bogus: rc=$rc $out"
pass "--without flag and interactive toggle-off (1+/2+/3+/5+ including core off non-core bundle) work cleanly"

choose $'6\n1\nnvim\n'
[[ "$RC" == 0 && "$OUT" == "--bundle care --pack nvim" ]] \
    || fail "6 (custom) with base 1 (care) and pick nvim: rc=$RC out='$OUT'"

# Existing install shows current profile and enables option 7 (add packs or bundles).
mkdir -p "$HOME/.config/tuidev"
printf 'profile=full\ncore=true\nremote=true\nsandbox=true\nui=true\nextras=true\nextra_packs=ai-clis orchestration monitoring cooling herdr tmux fnm release-age ci\n' > "$HOME/.config/tuidev/profile"
choose $'7\nnvim\n'
[[ "$RC" == 0 && "$OUT" == "--pack nvim" && "$ERR" == *"Already installed here:"* && "$ERR" == *"7) Add packs or bundles"* ]] \
    || fail "option 7 on existing install: rc=$RC out='$OUT' err='$ERR'"
choose $'7\ncare\n'
[[ "$RC" == 0 && "$OUT" == "--bundle care" ]] \
    || fail "option 7 adding bundle care: rc=$RC out='$OUT'"
# A number too long for $(( )) wraps (2^64+1 is 1): it is an unknown
# selection, never item 1.
BIG=18446744073709551617
choose $'7\n'"$BIG"$'\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Ignoring unknown selection: $BIG"* ]] || fail "option 7 took $BIG as a number: rc=$RC out='$OUT'"
choose $'7\n0001\n'
[[ "$RC" == 1 && "$ERR" == *"Ignoring unknown selection: 0001"* ]] || fail "option 7 took a 4-digit number: rc=$RC out='$OUT'"
rm -rf "$HOME/.config/tuidev"

lb_out="$("$SH" "$INSTALL" --list-bundles)" || fail "--list-bundles exited non-zero"
for b in care guard server shell fleet; do
    [[ "$lb_out" == *"$b"* ]] || fail "--list-bundles missing bundle '$b': $lb_out"
done
list_out="$("$SH" "$INSTALL" --list-packs)" || fail "--list-packs exited non-zero"
[[ "$list_out" == *"Bundles"* && "$list_out" == *"Profiles"* && "$list_out" == *"--core"* && "$list_out" == *"ai-clis"* && "$list_out" == *"herdr-core"* && "$list_out" == *"secret"* ]] \
    || fail "--list-packs output incomplete: $list_out"
# Bundles appear before Profiles in --list-packs.
awk '/^Bundles/ { b=NR } /^Profiles/ { p=NR } END { exit !(b && p && b < p) }' <<<"$list_out" \
    || fail "--list-packs does not list Bundles before Profiles"
pass "--choose: ? shows catalog, 1+-5+/6 customize packs, 7 adds packs/bundles, --list-bundles and --list-packs work"

# --- 2b2. --bundle flag, validation, standalone dry-run, and real non-core isolation ---
rc=0; out="$("$SH" "$INSTALL" --bundle bogus --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"unknown --bundle: bogus"* ]] || fail "--bundle bogus: rc=$rc $out"
rc=0; out="$("$SH" "$INSTALL" --bundle --dry-run < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 1 && "$out" == *"--bundle: missing bundle name"* ]] || fail "--bundle missing value: rc=$rc $out"

care_out="$("$SH" "$INSTALL" --bundle care --dry-run < /dev/null 2>&1)" || fail "--bundle care --dry-run failed: $care_out"
[[ "$care_out" == *"--bundle: care"* && "$care_out" == *"core=false"* \
   && "$care_out" == *"Running pack: monitoring"* && "$care_out" == *"Running pack: cooling"* \
   && "$care_out" != *"Running pack: core"* && "$care_out" != *"Configuring the shell"* \
   && "$care_out" == *"leaving ~/.zshrc, starship.toml, gitconfig, and login shell untouched"* ]] \
    || fail "--bundle care --dry-run wrong: $care_out"

# Real temp-HOME run of --pack secret and --bundle guard: ~/.zshrc, starship.toml,
# .gitconfig, and tuidev-sh must NOT be created/touched, while tuidev, notify.sh,
# secret, and ~/.config/tuidev/{profile,env,manifest,version} ARE installed.
iso="$tmp/iso-home"
stub="$tmp/iso-stub"
mkdir -p "$iso" "$stub"
printf '#!/bin/sh\nexit 0\n' > "$stub/brew"
chmod +x "$stub/brew"
HOME="$iso" PATH="$stub:/usr/bin:/bin" XDG_CONFIG_HOME="" TUIDEV_STATE_DIR="" \
    "$SH" "$INSTALL" --pack secret --no-check --yes < /dev/null > "$tmp/sec.out" 2>&1 \
    || fail "real --pack secret failed: $(cat "$tmp/sec.out")"
[[ ! -e "$iso/.zshrc" && ! -e "$iso/.config/starship.toml" && ! -e "$iso/.gitconfig" && ! -e "$iso/.local/bin/tuidev-sh" ]] \
    || fail "--pack secret touched shell/git files: $(find "$iso" -maxdepth 4)"
for f in "$iso/.local/bin/secret" "$iso/.local/bin/tuidev" "$iso/.local/bin/notify.sh" \
         "$iso/.config/tuidev/profile" "$iso/.config/tuidev/env" "$iso/.config/tuidev/manifest" "$iso/.config/tuidev/version"; do
    [[ -f "$f" ]] || fail "--pack secret did not install $f"
done
grep -qx 'core=false' "$iso/.config/tuidev/profile" || fail "--pack secret set core=true: $(cat "$iso/.config/tuidev/profile")"

iso2="$tmp/iso-guard"
mkdir -p "$iso2"
HOME="$iso2" PATH="$stub:/usr/bin:/bin" XDG_CONFIG_HOME="" TUIDEV_STATE_DIR="" \
    "$SH" "$INSTALL" --bundle guard --no-check --yes < /dev/null > "$tmp/guard.out" 2>&1 \
    || fail "real --bundle guard failed: $(cat "$tmp/guard.out")"
[[ ! -e "$iso2/.zshrc" && ! -e "$iso2/.config/starship.toml" && ! -e "$iso2/.gitconfig" && ! -e "$iso2/.local/bin/tuidev-sh" ]] \
    || fail "--bundle guard touched shell/git files: $(find "$iso2" -maxdepth 4)"
for f in "$iso2/.local/bin/secret" "$iso2/.local/bin/tuidev" "$iso2/.local/bin/notify.sh" \
         "$iso2/.config/tuidev/profile" "$iso2/.config/tuidev/env" "$iso2/.config/tuidev/manifest" "$iso2/.config/tuidev/version"; do
    [[ -f "$f" ]] || fail "--bundle guard did not install $f"
done
grep -qx 'core=false' "$iso2/.config/tuidev/profile" || fail "--bundle guard set core=true"
grep -qx 'bundles=guard' "$iso2/.config/tuidev/profile" || fail "--bundle guard did not record bundles=guard"
grep -qx 'bundle guard' "$iso2/.config/tuidev/manifest" || fail "--bundle guard did not record bundle guard in manifest"
pass "--bundle care --dry-run and real temp-HOME --pack secret / --bundle guard honor the non-core invariant"

# --- 2c. wizard input: unknown names, globs, the command line's --without --------------
choose $'5+\nbogus\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Unknown selection: bogus (nothing toggled"* ]] \
    || fail "an answer of unknown names only, with no terminal, must refuse: rc=$RC out='$OUT' err='$(tail -2 <<<"$ERR")'"
choose $'5+\nnvim bogus\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without nvim" && "$ERR" == *"Ignoring unknown selection: bogus"* ]] \
    || fail "a known and an unknown name: rc=$RC out='$OUT'"
choose $'5+\n18446744073709551617\n'
[[ "$RC" == 1 && -z "$OUT" && "$ERR" == *"Unknown selection: 18446744073709551617 (nothing toggled"* ]] \
    || fail "the wizard took a 20-digit number as item 1: rc=$RC out='$OUT'"
choose $'5+\n? 18446744073709551617\n'
[[ "$ERR" == *"Unknown pack: 18446744073709551617"* ]] || fail "'? NUMBER' took a 20-digit number as item 1: $(tail -3 <<<"$ERR")"
choose $'5+\n3\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr" ]] || fail "a short number no longer toggles: rc=$RC out='$OUT'"
mkdir -p "$tmp/globdir"; : > "$tmp/globdir/herdr"
for g in '*' '?erdr'; do
    rc=0; out="$(cd "$tmp/globdir" && printf '5+\n%s\n' "$g" | "$SH" "$INSTALL" --choose 2>&1 >/dev/null)" || rc=$?
    [[ "$rc" == 1 && "$out" == *"Unknown selection: $g "* ]] || fail "'$g' was globbed against the current directory: rc=$rc $(tail -2 <<<"$out")"
done
[[ "$ERR" == *"does not uninstall"* && "$ERR" == *"-NAME off, +NAME on"* ]] || fail "the wizard does not explain unchecking or -/+NAME"
pass "wizard: unknown names alone refuse with no terminal, mixed ones are named and ignored, '*' and '?x' are not globbed"

wo_choose() {  # wo_choose INPUT FLAGS... — --choose with extra command-line flags
    local rc=0 input="$1"; shift
    printf '%s' "$input" | "$SH" "$INSTALL" --choose "$@" > "$tmp/out" 2> "$tmp/err" || rc=$?
    OUT="$(cat "$tmp/out")"; ERR="$(cat "$tmp/err")"; RC=$rc
}
wo_choose $'5\n' --without herdr
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr" ]] || fail "a preset loses the command line's --without: '$OUT'"
wo_choose $'5+\n\n' --without herdr --without nvim
[[ "$RC" == 0 && "$OUT" == "--profile full --without herdr --without nvim" ]] || fail "the wizard does not start without them: '$OUT'"
wo_choose $'5+\nherdr\n' --without herdr
[[ "$RC" == 0 && "$OUT" == "--profile full" ]] || fail "re-checking a --without pack in the wizard: '$OUT'"
pass "--without on the command line: carried into a preset's flags and the wizard's starting set; checking it again drops it"

# --- 2d. the command line: missing values, =VALUE, repeats, cancels -------------------
for f in --without --profile --pack --suggest-key; do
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
   && "$out" == *"--without: herdr cooling"* && "$out" != *"Running pack: herdr"$'\n'* && "$out" != *"Running pack: cooling"* ]] \
    || fail "a re-run of the recorded profile installs what it left out: $(grep -E 'left out|without|Running pack: (herdr|cooling)' <<<"$out")"
out="$(dry --profile full --pack herdr)"
[[ "$out" == *"still left out, as recorded: cooling "* && "$out" == *"Running pack: herdr"* \
   && "$out" == *"no longer left out (this run installs it): herdr"* ]] || fail "--pack herdr does not end its exclusion: $(grep -E 'left out|Running pack: herdr' <<<"$out")"
out="$(dry --profile full --without fnm)"
[[ "$out" == *"--without: fnm herdr cooling"* && "$out" != *"Running pack: fnm"* ]] || fail "a new --without beside the recorded ones: $(grep -- '--without' <<<"$out")"
out="$(dry --profile desktop)"
[[ "$out" != *"still left out"* ]] || fail "another profile kept the recorded exclusions: $out"
choose $'5+\n\n'
[[ "$RC" == 0 && "$OUT" == "--profile full --without cooling --without herdr" ]] || fail "the wizard does not start with recorded exclusions unchecked: '$OUT'"
choose $'5+\nherdr\n'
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
wo_choose $'7\nnvim\n' --without tmux
[[ "$RC" == 0 && "$OUT" == "--pack nvim --without tmux" ]] || fail "option 7 with --without tmux: rc=$RC out='$OUT'"
pass "a --without outside the run's selection is not recorded (flags, option 7, the write itself); one inside it is"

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

# --- 2g. --suggest-key: the key that accepts zsh's grey suggestion ---------------------
ASK="Accept the grey command suggestion"
# The flag: both forms, a bad value, --help. A dry run says what it would
# record and which key the quick-start names, and writes nothing.
for form in "--suggest-key tab" "--suggest-key=tab"; do
    # shellcheck disable=SC2086
    out="$(dry --profile minimal $form)" || fail "'$form': $out"
    [[ "$out" == *"(suggest_key): tab"* && "$out" == *"Grey suggestion: "*"Tab"*"accepts it"*"tuidev install --suggest-key right"* ]] \
        || fail "'$form' not read: $(grep -E 'suggest|Grey' <<<"$out")"
done
out="$(dry --profile minimal --suggest-key=right)"
[[ "$out" == *"(suggest_key): right"* && "$out" == *"Right arrow"*"accepts it, Tab completes"*"tuidev install --suggest-key tab"* ]] \
    || fail "--suggest-key=right: $(grep -E 'suggest|Grey' <<<"$out")"
out="$(dry --profile minimal)"
[[ "$out" == *"(suggest_key): none (right, the default)"* && "$out" == *"Right arrow"*"accepts it, Tab completes"* && "$out" != *"$ASK"* ]] \
    || fail "no --suggest-key, nothing recorded: $(grep -E 'suggest|Grey' <<<"$out")"
[[ "$(grep -c 'Grey suggestion:' <<<"$out")" == 1 ]] || fail "the suggestion key is not named in exactly one line: $(grep 'Grey' <<<"$out")"
for bad in bogus TAB ""; do
    rc=0; out="$("$SH" "$INSTALL" --profile minimal "--suggest-key=$bad" --dry-run < /dev/null 2>&1)" || rc=$?
    if [[ -n "$bad" ]]; then want="unknown suggest key: $bad  (use right|tab)"; else want="--suggest-key: missing value (right|tab)"; fi
    [[ "$rc" == 1 && "$out" == *"$want"* && "$out" != *"Configuring the shell"* ]] || fail "--suggest-key=$bad: rc=$rc $out"
done
out="$("$SH" "$INSTALL" --help)"
[[ "$out" == *"[--suggest-key right|tab]"* && "$out" == *"--suggest-key right|tab"*"grey inline suggestion"* ]] || fail "--help does not list --suggest-key: $out"
[[ ! -e "$ST/profile" && ! -e "$ST/env" ]] || fail "a dry run with --suggest-key wrote a record: $(ls "$ST")"
pass "--suggest-key: VALUE and =VALUE, a bad or missing value is an error, in --help; a dry run names the key in one line and writes nothing"

# The question itself (install.sh's own functions): Enter is right, and no
# answer is no choice. It is never put to a pipe, --yes or a dry run.
for f in _write_env _ask_suggest_key _resolve_suggest_key; do
    body="$(sed -n "/^$f() {/,/^}/p" "$INSTALL")"
    [[ -n "$body" ]] || fail "install.sh has no $f"
    eval "$body"
done
ask() {  # ask INPUT — OUT is the answer (or "none"), ERR the prompt
    OUT="$(printf '%s' "$1" | { if _ask_suggest_key 2> "$tmp/err"; then echo "$REPLY"; else echo none; fi; })"
    ERR="$(cat "$tmp/err")"
}
for pair in $'\n:right' $'1\n:right' $'right\n:right' $'2\n:tab' $'tab\n:tab' $' 2 \n:tab' '2:tab' $'x\n2\n:tab' ':none' $'x\ny\nz\n2\n:none'; do
    ask "${pair%:*}"
    [[ "$OUT" == "${pair##*:}" ]] || fail "the question answered '${pair%:*}' gave '$OUT', want '${pair##*:}'"
    [[ "$ERR" == *"$ASK with: [1] Right arrow (Tab keeps completing)  [2] Tab (completes only when no suggestion shows)"*"Choice [1]"* ]] \
        || fail "the question's wording: $ERR"
done
resolve() {  # resolve FLAG RECORDED — stdin is a pipe that answers 2; prints RECORD:ACTIVE, a prompt would go to $tmp/err
    printf '2\n' | ( SUGGEST_KEY="$1" REC_SUGGEST_KEY="$2" YES=false DRY_RUN=false
                     _resolve_suggest_key 2> "$tmp/err"; echo "$SUGGEST_KEY_RECORD:$SUGGEST_KEY_ACTIVE" )
}
for t in ":::right" ":tab:tab:tab" "tab::tab:tab" "right:tab:right:right" ":right:right:right"; do
    IFS=: read -r flag rec want_rec want_act <<<"$t"
    [[ "$(resolve "$flag" "$rec")" == "$want_rec:$want_act" ]] || fail "flag '$flag' over recorded '$rec': $(resolve "$flag" "$rec"), want $want_rec:$want_act"
    [[ ! -s "$tmp/err" ]] || fail "the suggestion key was asked with no terminal: $(cat "$tmp/err")"
done
out="$(printf '2\n' | "$SH" "$INSTALL" --profile minimal --dry-run 2>&1)"
[[ "$out" != *"$ASK"* && "$out" == *"(suggest_key): none"* ]] || fail "a pipe on stdin was asked the suggestion key: $(grep -E 'suggest|Accept' <<<"$out")"
pass "the suggestion key: Enter or 1 is right, 2 is tab, no answer chooses nothing; a pipe is never asked and gets the flag, the recorded key or right"

# What is written: a chosen key is recorded and exported, and stays on a
# re-run without the flag, a profile switch, a pack-only run and an edit of
# extra_packs (a migration); a machine that never chose records nothing and
# exports right.
written() {  # written KEY PROFILE "EXTRA_PACKS" WANT_LINE WANT_EXPORT — one run that chose KEY (or nothing)
    ( SUGGEST_KEY_RECORD="$1"; write_run "$2" "$3"
      TUIDEV_ENV_FILE_DEFAULT="$ST/env"; _write_env >/dev/null
      if [[ -n "$4" ]]; then grep -qx "suggest_key=$4" "$ST/profile"; else ! grep -q '^suggest_key=' "$ST/profile"; fi \
          && grep -qx "export TUIDEV_SUGGEST_KEY=\"$5\"" "$ST/env" && grep -q '^export TUIDEV_PROFILE="' "$ST/env" \
          || { cat "$ST/profile" "$ST/env" >&2; exit 1; }
    ) || fail "suggest_key after a run that chose '${1:-nothing}' (--profile ${2:-none}, packs '$3'): want '${4:-no line}', exported $5"
}
record full "$FULL_EXTRA" ""
written ""    full    "$FULL_EXTRA" ""    right   # never chosen
written tab   full    "$FULL_EXTRA" tab   tab     # --suggest-key tab, or the answer 2
written ""    full    "$FULL_EXTRA" tab   tab     # a re-run without the flag
written ""    desktop ""            tab   tab     # a profile switch
written ""    ""      "nvim"        tab   tab     # a pack-only run
# shellcheck source=profile.sh disable=SC1091
( . "$SCRIPT_DIR/profile.sh"; tuidev_profile_remove_pack nvim "$ST/profile" ) && grep -qx 'suggest_key=tab' "$ST/profile" \
    || fail "editing extra_packs (a migration) dropped suggest_key: $(cat "$ST/profile")"
written right full    "$FULL_EXTRA" right right   # --suggest-key right is recorded too
written tab   full    "$FULL_EXTRA" tab   tab
before="$(cat "$ST/profile" "$ST/env")"
out="$(dry)"
[[ "$out" == *"recorded profile: --profile full"* && "$out" == *"(suggest_key): tab"* && "$out" == *"Tab"*"accepts it (and completes"* ]] \
    || fail "no flags over a record with suggest_key=tab: $(grep -E 'suggest|Grey|re-running' <<<"$out")"
out="$(dry --profile desktop)"
[[ "$out" == *"(suggest_key): tab"* ]] || fail "a profile switch (dry) lost the recorded key: $(grep -E 'suggest' <<<"$out")"
out="$(dry --suggest-key right)"
[[ "$out" == *"no profile or pack named — re-running this machine's recorded profile: --profile full"* && "$out" == *"(suggest_key): right"* ]] \
    || fail "--suggest-key alone over a record: $(grep -E 'suggest|re-running|defaulting' <<<"$out")"
[[ "$(cat "$ST/profile" "$ST/env")" == "$before" ]] || fail "a dry run changed the record or the env file"
printf 'profile=full\ncore=true\nsuggest_key=bogus\n' > "$ST/profile"
out="$(dry)"
[[ "$out" == *"(suggest_key): none (right, the default)"* && "$out" == *"Right arrow"*"accepts it, Tab completes"* ]] \
    || fail "an unknown recorded suggest_key is not read as right: $(grep -E 'suggest|Grey' <<<"$out")"
rm -rf "$ST"
pass "suggest_key: recorded and exported (TUIDEV_SUGGEST_KEY) once chosen, kept on a re-run, a profile switch, a pack-only run and a pack edit; unknown reads as right; a dry run writes nothing"

# The zsh side: the block in configs/zsh/.zshrc, against a stubbed plugin.
ZSHRC="$REPO_DIR/configs/zsh/.zshrc"
if ! command -v zsh >/dev/null 2>&1; then
    echo "SKIP: no zsh (the Tab widget checks)"
else
    zsh -n "$ZSHRC" || fail ".zshrc is not valid zsh"
    sed -n '/^_tuidev_suggest_key() {/,/^unfunction _tuidev_suggest_key/p' "$ZSHRC" > "$tmp/suggest.zsh"
    [[ -s "$tmp/suggest.zsh" ]] || fail ".zshrc has no _tuidev_suggest_key block"
    # The block sits after the plugin is sourced and before ~/.zshrc.local.
    awk '/zsh-autosuggestions\.zsh"$/ { a = NR } /^_tuidev_suggest_key$/ { b = NR } /source ~\/\.zshrc\.local/ { c = NR } END { exit !(a && b && c && a < b && b < c) }' "$ZSHRC" \
        || fail "the Tab block is not between the plugin and ~/.zshrc.local"
    zrun() {  # zrun KEY SETUP — the block under `zsh -f` after SETUP: Tab's widget, ours, what it falls back to, the ignore list
        env -u TUIDEV_SUGGEST_KEY ${1:+TUIDEV_SUGGEST_KEY="$1"} zsh -fc "$2"'
            source "$1" || exit 1
            print -r -- "tab=${${(z)"$(bindkey "^I")"}[2]} widget=${widgets[tuidev-tab-accept]:-none} falls=${_tuidev_tab_complete:-none} ignored=${ZSH_AUTOSUGGEST_IGNORE_WIDGETS[(r)tuidev-tab-accept]:-no} setup=$+functions[_tuidev_suggest_key]"' _ "$tmp/suggest.zsh" 2>&1
    }
    stub='zle -N autosuggest-accept true;'
    fzf="$stub zle -N fzf-completion true; bindkey '^I' fzf-completion;"
    [[ "$(zrun tab "$stub")" == "tab=tuidev-tab-accept widget=user:_tuidev_tab_accept falls=expand-or-complete ignored=tuidev-tab-accept setup=0" ]] \
        || fail "TUIDEV_SUGGEST_KEY=tab: $(zrun tab "$stub")"
    [[ "$(zrun tab "$fzf")" == "tab=tuidev-tab-accept widget=user:_tuidev_tab_accept falls=fzf-completion ignored=tuidev-tab-accept setup=0" ]] \
        || fail "tab over fzf's Tab: $(zrun tab "$fzf")"
    for key in "" right bogus; do
        [[ "$(zrun "$key" "$stub")" == "tab=expand-or-complete widget=none falls=none ignored=no setup=0" ]] || fail "TUIDEV_SUGGEST_KEY='$key' changed Tab: $(zrun "$key" "$stub")"
    done
    [[ "$(zrun tab "")" == "tab=expand-or-complete widget=none falls=none ignored=no setup=0" ]] || fail "tab without the plugin changed Tab: $(zrun tab "")"
    # Sourced twice (`reload`): the fallback is not the widget itself. Back to
    # right: Tab as it was. The completion menu has a Tab of its own.
    out="$(TUIDEV_SUGGEST_KEY=tab zsh -fc "$fzf"'
        source "$1"; source "$1"; print -r -- "$_tuidev_tab_complete ${#ZSH_AUTOSUGGEST_IGNORE_WIDGETS}"
        zmodload zsh/complist; bindkey -M menuselect "^I"
        TUIDEV_SUGGEST_KEY=right; source "$1"; bindkey "^I"' _ "$tmp/suggest.zsh" 2>&1)"
    [[ "$out" == $'fzf-completion 1\n"^I" complete-word\n"^I" fzf-completion' ]] || fail "sourced again, the menu's own Tab, then back to right: $out"
    # The widget: accepts with a suggestion showing and the cursor at the end, else completes.
    out="$(TUIDEV_SUGGEST_KEY=tab zsh -fc "$stub"' source "$1"
        zle() { print -r -- "zle $*"; }
        POSTDISPLAY=" status" BUFFER=git CURSOR=3; _tuidev_tab_accept
        POSTDISPLAY=""        BUFFER=git CURSOR=3; _tuidev_tab_accept
        POSTDISPLAY=" status" BUFFER=git CURSOR=1; _tuidev_tab_accept' _ "$tmp/suggest.zsh" 2>&1)"
    [[ "$out" == $'zle autosuggest-accept\nzle expand-or-complete\nzle expand-or-complete' ]] || fail "what Tab runs: $out"
    # Where the plugin itself is installed: it wraps expand-or-complete, as
    # every widget, and leaves ours alone (a wrapped one sees no suggestion).
    for d in /opt/homebrew/share /usr/local/share /home/linuxbrew/.linuxbrew/share /usr/share; do
        plugin="$d/zsh-autosuggestions/zsh-autosuggestions.zsh"
        [[ -f "$plugin" ]] || continue
        out="$(TUIDEV_SUGGEST_KEY=tab zsh -fc 'source "$2"; source "$1"; _zsh_autosuggest_bind_widgets
            print -r -- "$widgets[tuidev-tab-accept] ${widgets[expand-or-complete]%%_bound_*}"' _ "$tmp/suggest.zsh" "$plugin" 2>&1)"
        [[ "$out" == "user:_tuidev_tab_accept user:_zsh_autosuggest" ]] || fail "zsh-autosuggestions ($plugin) wraps the Tab widget: $out"
        break
    done
    pass "zsh: with TUIDEV_SUGGEST_KEY=tab and the plugin, Tab is a widget the plugin ignores that accepts or runs what Tab ran (fzf's too); unset, right or no plugin: untouched; the menu keeps its own Tab"
fi

# --- 3. --choose installs nothing ---------------------------------------------------
choose $'5\n'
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
    pair $'1\n' --bundle care
    pair $'2\n' --bundle guard
    pair $'3\n' --bundle shell
    pair $'4\n' --bundle server
    pair $'5\n' --profile full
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
    for flags in "--core" "--profile minimal" "--pack tmux" "--extras" "--bundle care"; do
        # shellcheck disable=SC2086
        TTY_INPUT='' with_tty "$SH" "$INSTALL" $flags --dry-run > "$tmp/tty.out" 2>&1 || fail "flags '$flags' on a terminal: $(tail -3 "$tmp/tty.out")"
        grep -q "What should this machine get" "$tmp/tty.out" && fail "'$flags' was asked the question"
    done
    pass "any bundle, profile or pack flag skips the question, even on a terminal"

    # --without typed with no pack flag: the menu is asked, and the answer
    # keeps it in the line it shows, the preview and after [t]oggle.
    rc=0; TTY_INPUT=$'5\np\nt\n\nn\n' with_tty "$SH" "$INSTALL" --without herdr > "$tmp/tty.out" 2>&1 || rc=$?
    clean="$(tr -d '\r' < "$tmp/tty.out" | sed $'s/\033\\[[0-9;]*m//g')"
    [[ "$rc" == 0 && "$(grep -c 'Ready to run: tuidev install --profile full --without herdr$' <<<"$clean")" -ge 3 ]] \
        || fail "the command line's --without is lost on the menu path: rc=$rc $(grep 'Ready to run' <<<"$clean")"
    grep -q -- '--without: herdr' <<<"$clean" && ! grep -q 'Running pack: herdr$' <<<"$clean" \
        || fail "[p]review ran without the --without: $(grep -E 'without|Running pack: herdr' <<<"$clean")"
    grep -q "nothing installed" <<<"$clean" || fail "n after the preview went on"
    # Answers to '? NAME' and unknown names come after the list they answer.
    rc=0; TTY_INPUT=$'5+\n? herdr\nbogus\nq\n' with_tty "$SH" "$INSTALL" --dry-run > "$tmp/tty.out" 2>&1 || rc=$?
    clean="$(tr -d '\r' < "$tmp/tty.out" | sed $'s/\033\\[[0-9;]*m//g')"
    awk '/Selected: core/ { n++ } /herdr: Herdr agent-aware/ { if (n == 2) a = 1 } /Ignoring unknown selection: bogus/ { if (n == 3) b = 1 } END { exit !(a && b) }' <<<"$clean" \
        || fail "'? NAME' and unknown names are not shown below the redrawn list: $clean"
    pass "on a terminal: --without survives the menu, [p]review and [t]oggle; answers show under the redrawn list"

    # The suggestion key on a terminal: asked once when nothing is recorded
    # and no flag gave it (never under --yes or a dry run); --suggest-key alone
    # over a record changes that setting without the menu.
    {
        printf '. "%s/scripts/lib/ui.sh"\n' "$REPO_DIR"
        sed -n '/^_ask_suggest_key() {/,/^}/p;/^_resolve_suggest_key() {/,/^}/p' "$INSTALL"
        printf '%s\n' 'SUGGEST_KEY="$1" REC_SUGGEST_KEY="$2" YES="$3" DRY_RUN="$4"' '_resolve_suggest_key' \
            'echo "RESULT=$SUGGEST_KEY_RECORD:$SUGGEST_KEY_ACTIVE"'
    } > "$tmp/resolve.sh"
    tty_resolve() {  # tty_resolve ANSWER FLAG RECORDED YES DRY — the screen, with RESULT=RECORD:ACTIVE
        TTY_INPUT="$1" with_tty "$SH" "$tmp/resolve.sh" "$2" "$3" "$4" "$5" 2>&1 | tr -d '\r'
    }
    out="$(tty_resolve $'2\n' "" "" false false)"
    [[ "$out" == *"$ASK"* && "$out" == *"RESULT=tab:tab"* ]] || fail "a terminal answering 2: $out"
    out="$(tty_resolve $'\n' "" "" false false)"
    [[ "$out" == *"$ASK"* && "$out" == *"RESULT=right:right"* ]] || fail "a terminal answering Enter: $out"
    for t in "tab::false:false:tab:tab" ":tab:false:false:tab:tab" "::true:false::right" "::false:true::right"; do
        IFS=: read -r flag rec yes dry want_rec want_act <<<"$t"
        out="$(tty_resolve $'2\n' "$flag" "$rec" "$yes" "$dry")"
        [[ "$out" != *"$ASK"* && "$out" == *"RESULT=$want_rec:$want_act"* ]] || fail "a terminal with flag '$flag', recorded '$rec', yes=$yes, dry=$dry was asked or chose wrong: $out"
    done
    record full "$FULL_EXTRA" ""
    TTY_INPUT='' with_tty "$SH" "$INSTALL" --suggest-key tab --dry-run > "$tmp/tty.out" 2>&1 || fail "--suggest-key alone on a terminal: $(tail -3 "$tmp/tty.out")"
    grep -q "What should this machine get" "$tmp/tty.out" && fail "--suggest-key alone over a record was asked what to install"
    grep -q "recorded profile: --profile full" "$tmp/tty.out" && grep -q "(suggest_key): tab" "$tmp/tty.out" || fail "--suggest-key alone over a record: $(grep -E 'suggest|re-running' "$tmp/tty.out")"
    rm -rf "$ST"
    pass "on a terminal: the suggestion key is asked once (not with a flag, a record, --yes or a dry run); --suggest-key alone over a record skips the menu"
fi

# --- --help: the header as help, for a clone and for the one-line install -----------
# No `# ` markers or `# ====` rules; `tuidev install` through the CLI or from a
# release (no .git), `./install.sh` run directly in a clone.
help_ok() { ! grep -qE '^#|====' <<<"$1" && [[ "$1" == *"--pack NAME"* && "$1" == *"preview the changes"* ]]; }
rel="$tmp/rel"; mkdir -p "$rel"; cp -R "$REPO_DIR/scripts" "$REPO_DIR/install.sh" "$rel/"
out="$("$SH" "$rel/install.sh" --help)" || fail "--help in a release"
help_ok "$out" && [[ "$out" == *"tuidev install [--bundle"* && "$out" != *"./install.sh"* ]] || fail "--help in a release: $out"
if [[ -e "$REPO_DIR/.git" ]]; then
    out="$("$SH" "$INSTALL" --help)" || fail "--help in a clone"
    help_ok "$out" && [[ "$out" == *"./install.sh [--bundle"* ]] || fail "--help run directly in a clone: $out"
fi
out="$(TUIDEV_VIA_CLI=1 "$SH" "$INSTALL" --help)" || fail "--help through tuidev"
help_ok "$out" && [[ "$out" == *"tuidev install [--bundle"* && "$out" != *"./install.sh"* ]] || fail "--help through tuidev install: $out"
pass "--help: the header without comment markers; tuidev install through the CLI or a release, ./install.sh in a clone"

echo ""
echo "All install --choose tests passed."
