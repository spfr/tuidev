#!/bin/bash
# Unit tests for scripts/health_check.sh: the compinit check
# (check_zshrc_compinit), the Seatbelt smoke probe run inside a sandbox (a
# stub sandbox-exec), and the pack probes (packs.sh pack_check and each
# pack's <pack>_check, against stub commands). Fixtures in a temp HOME,
# nothing real read.
# Run: bash scripts/lib/test_health_check.sh  -> exit 0 on pass.
# shellcheck disable=SC2016  # zsh text in single quotes on purpose
set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"; tmp="$(cd "$tmp" && pwd)"   # no "//" from a TMPDIR that ends in a slash: paths are compared as text
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1
unset ZDOTDIR XDG_CONFIG_HOME FNM_DIR
mkdir -p "$HOME" "$TUIDEV_STATE_DIR"

# shellcheck source=../ui.sh disable=SC1091
. "$LIB_DIR/ui.sh"
# shellcheck source=config_write.sh disable=SC1091
. "$LIB_DIR/config_write.sh"
# shellcheck source=shell_clash.sh disable=SC1091
. "$LIB_DIR/shell_clash.sh"
eval "$(sed -n '/^check_zshrc_compinit() {/,/^}/p' "$LIB_DIR/../health_check.sh")"

B="$(tuidev_block_begin tuidev-zshrc)"; E="$(tuidev_block_end tuidev-zshrc)"
# The shipped block: two compinit branches, one of which runs.
block() { printf '%s\n' "$B"; grep -v '^#' "$LIB_DIR/../../configs/zsh/.zshrc"; printf '%s\n' "$E"; }
run() { ( OPT_WARN=0; check_zshrc_compinit 2>&1; echo "end $OPT_WARN" ); }

# The shipped file alone: one compinit.
block > "$HOME/.zshrc"
[[ "$(grep -c 'compinit' "$HOME/.zshrc")" -gt 1 ]] || fail "fixture: the shipped block has no compinit branches"
out="$(run)"; [[ "$out" == "end 0" ]] || fail "the shipped block alone warns: $out"
pass "the tuidev block counts as one compinit however many branches it has"

# An installer's own call after it: two. Comments and autoload are not calls.
{ block; printf '%s\n' '# compinit is run above' 'autoload -Uz compinit' 'autoload -U compinit && compinit' ; } > "$HOME/.zshrc"
out="$(run)"
[[ "$out" == *"compinit runs 2 times"*"~/.zshrc: 2"*"never edits"*"end 1" ]] || fail "an added compinit: $out"
pass "an installer's compinit after the block: warned once, with the advice"

# Others: indented, after ;, &&, then; and ~/.zshrc.local is counted too.
{ printf '%s\n' 'if true; then' '  compinit -i' 'fi' 'x=1; compinit'; } > "$HOME/.zshrc"
printf '%s\n' '[[ -n $X ]] && compinit -C' > "$HOME/.zshrc.local"
out="$(run)"; [[ "$out" == *"3 times"*"~/.zshrc.local: 1"*"end 1" ]] || fail "forms of a call: $out"
pass "indented calls and calls after ; or && count, ~/.zshrc.local included"

# Not the file's own business otherwise: one call, none, no file, a trailing comment.
printf '%s\n' 'autoload -Uz compinit && compinit  # once' > "$HOME/.zshrc"; rm -f "$HOME/.zshrc.local"
out="$(run)"; [[ "$out" == "end 0" ]] || fail "one call warned: $out"
rm -f "$HOME/.zshrc"
out="$(run)"; [[ "$out" == "end 0" ]] || fail "no file warned: $out"
before="$(printf '%s\n' 'compinit' 'compinit')"; printf '%s\n' "$before" > "$HOME/.zshrc"; run >/dev/null
[[ "$(cat "$HOME/.zshrc")" == "$before" ]] || fail "the check edited the file"
pass "one call, no file: silent; the file is never edited"

# ZDOTDIR: its .zshrc is counted beside ~/.zshrc and ~/.zshrc.local, once when
# it is ~/.zshrc itself (a link), and not at all when it is an editor
# terminal's temporary directory.
block > "$HOME/.zshrc"; mkdir -p "$HOME/.config/zsh" "$tmp/T/vscode-zsh"
printf '%s\n' 'compinit' 'source ~/.zshrc' > "$HOME/.config/zsh/.zshrc"
out="$(ZDOTDIR="$HOME/.config/zsh" run)"; [[ "$out" == *"2 times"*"~/.config/zsh/.zshrc: 1, ~/.zshrc: 1"*"end 1" ]] || fail "a ZDOTDIR .zshrc with its own compinit: $out"
printf '%s\n' 'compinit' 'compinit' 'source ~/.zshrc' > "$tmp/T/vscode-zsh/.zshrc"
out="$(TMPDIR="$tmp/T" ZDOTDIR="$tmp/T/vscode-zsh" run)"; [[ "$out" == "end 0" ]] || fail "an editor's temporary ZDOTDIR is counted: $out"
rm "$HOME/.config/zsh/.zshrc"; ln -s ../../.zshrc "$HOME/.config/zsh/.zshrc"
out="$(ZDOTDIR="$HOME/.config/zsh" run)"; [[ "$out" == "end 0" ]] || fail "a ZDOTDIR .zshrc that is ~/.zshrc counted twice: $out"
rm -rf "$HOME/.config/zsh" "$HOME/.zshrc"
pass "ZDOTDIR: its .zshrc counts too, once when it is ~/.zshrc, never an editor's temporary one"

# --- Your own startup lines beside the block (check_shell_clashes) ---------------------
# The list the installer printed, again (scripts/lib/shell_clash.sh, which
# test_shell_clash.sh covers): a warning counts, notes stay out of --brief,
# and the second compinit is left to the count above.
eval "$(sed -n '/^check_shell_clashes() {/,/^}/p' "$LIB_DIR/../health_check.sh")"
# shellcheck disable=SC2034  # REPO_DIR and BRIEF are the eval'd check's
clash() { ( REPO_DIR="$LIB_DIR/../.." OPT_WARN=0 BRIEF="$1"; check_shell_clashes 2>&1; echo "end $OPT_WARN" ); }
{ printf '%s\n' "alias gl='git log'"; block; printf '%s\n' 'compinit'; } > "$HOME/.zshrc"
printf '%s\n' 'gc() { git commit -m "$*"; }' > "$HOME/.zshrc.local"
before="$(cat "$HOME/.zshrc" "$HOME/.zshrc.local")"
out="$(clash false)"
[[ "$out" == *"Shell startup files"*"  - ~/.zshrc:1  alias gl is defined here"*"⚠ ~/.zshrc.local:1  function gc is defined here"*"unalias gc"*"end 1" && "$out" != *compinit* ]] \
    || fail "the clashes, in full: $out"
out="$(clash true)"
[[ "$out" == *"⚠ ~/.zshrc.local:1  function gc"*"end 1" && "$out" != *"alias gl"* ]] || fail "the clashes, brief: $out"
[[ "$(cat "$HOME/.zshrc" "$HOME/.zshrc.local")" == "$before" ]] || fail "the check edited a startup file"
rm -f "$HOME/.zshrc.local"
out="$(clash true)"; [[ "$out" == "end 0" ]] || fail "notes alone, brief: $out"
rm -f "$HOME/.zshrc"
out="$(clash false)"; [[ "$out" == *"nothing in your zsh startup files clashes"*"end 0" ]] || fail "no startup files: $out"
pass "your own lines beside the block: listed, a line that stops a file counts as a warning, notes stay out of --brief, nothing edited"

# --- The Seatbelt smoke probe inside a sandbox ---------------------------------------
# A fake sandbox-exec: Seatbelt refusing to nest (rc 71), or another failure.
STUBS="$tmp/stubs"; mkdir -p "$STUBS"
cat > "$STUBS/sandbox-exec" <<'EOF'
#!/bin/bash
case "${SBX_STUB:-ok}" in
    nested) echo "sandbox-exec: sandbox_apply: Operation not permitted" >&2; exit 71 ;;
    broken) echo "sandbox-exec: invalid profile" >&2; exit 65 ;;
esac
EOF
chmod +x "$STUBS/sandbox-exec"
# shellcheck disable=SC2034  # read by print_fix
FIX_SEEN=$'\n' TUIDEV_REACH_SHOWN=true   # the reach line has its own tests; not here, whatever this machine's PATH
# shellcheck disable=SC2034  # read by runtime_has_missing
TUIDEV_PROFILE_FOUND=false   # no recorded install: every group row is its own
for f in section print_fix check_required check_optional have_cmd runtime_has_missing check_bin check_sandbox; do
    body="$(sed -n "/^$f() [{]/,/^[}]/p" "$LIB_DIR/../health_check.sh")"   # in a variable first: bash 3.2
    eval "$body"
done
# shellcheck disable=SC2034  # TUIDEV_OS is read by check_sandbox
smoke() { ( PATH="$STUBS:/usr/bin:/bin" TUIDEV_OS=Darwin REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0; SBX_STUB="$1" check_sandbox required 2>&1 || true; echo "fail=$REQ_FAIL pass=$REQ_PASS" ); }
out="$(smoke nested)"
[[ "$out" == *"sandbox-exec works (inline smoke profile): skipped, already inside a sandbox"* && "$out" != *"sandbox-exec works (inline smoke profile) (required)"* && "$out" == *"fail=2 pass=0" ]] \
    || fail "nested Seatbelt: the smoke probe must be skipped (the other two still fail here): $out"
out="$(smoke broken)"
[[ "$out" == *"sandbox-exec works (inline smoke profile) (required)"* && "$out" == *"fail=3 "* ]] || fail "another sandbox-exec failure must stay a required failure: $out"
out="$(smoke ok)"
[[ "$out" != *"skipped"* && "$out" == *"fail=2 pass=1" ]] || fail "a working sandbox-exec passes: $out"
pass "sandbox-exec refused for nesting is a skip; any other failure is still a required failure"

# --- GUI apps: Rectangle is optional; no desktop login makes a missing app n/a ----------
# shellcheck source=packs.sh disable=SC1091
. "$LIB_DIR/packs.sh"
# shellcheck source=brew.sh disable=SC1091
. "$LIB_DIR/brew.sh"
for f in check_na no_gui_answer no_desktop_login check_gui check_ghostty_theme check_ui; do
    body="$(sed -n "/^$f() [{]/,/^[}]/p" "$LIB_DIR/../health_check.sh")"
    eval "$body"
done
eval "$(grep '^NO_GUI_WHY=' "$LIB_DIR/../health_check.sh")"
cat > "$STUBS/launchctl" <<'EOF'
#!/bin/bash
if [[ "${NOGUI:-}" == 125 ]]; then echo "Could not print domain: 125: Domain does not support specified action" >&2; exit 125; fi
if [[ -n "${NOGUI:-}" ]]; then printf 'Bad request.\nCould not find domain for user gui: 501\n' >&2; exit 112; fi
exit 0
EOF
chmod +x "$STUBS/launchctl"
have_app() { [[ " ${APPS:-} " == *" $1 "* ]]; }
mkdir -p "$HOME/.config/ghostty"; : > "$HOME/.config/ghostty/config"
# shellcheck disable=SC2034  # read by the eval'd checks
gui() { ( PATH="$STUBS:/usr/bin:/bin" TUIDEV_OS=Darwin BRIEF=false REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0 NA_COUNT=0 HC_NOGUI=""
          APPS="$1" check_ui required 2>&1; echo "fail=$REQ_FAIL warn=$OPT_WARN na=$NA_COUNT" ); }
out="$(gui Ghostty)"
[[ "$out" == *"⚠ Rectangle.app (optional)"* && "$out" == *"fail=0 warn=1 na=0" ]] || fail "a missing Rectangle must be an optional warning: $out"
out="$(gui "")"
[[ "$out" == *"✗ Ghostty installed (required)"* && "$out" == *"fail=1 warn=1 na=0" ]] || fail "a missing Ghostty stays required: $out"
out="$(NOGUI=1 gui "")"
[[ "$out" == *"ℹ Ghostty installed: not applicable here (no desktop login for this account (SSH?))"* \
    && "$out" == *"ℹ Rectangle.app: not applicable here"* && "$out" == *"fail=0 warn=0 na=2" ]] || fail "no desktop login: missing apps are n/a: $out"
out="$(NOGUI=125 gui "")"
[[ "$out" == *"ℹ Ghostty installed: not applicable here"* && "$out" == *"fail=0 warn=0 na=2" ]] || fail "no desktop login (launchd's error 125): missing apps are n/a: $out"
# A theme line of yours beside tuidev's block: a note, never counted; not for tuidev's own lines, nor in a config tuidev does not manage.
printf 'theme = dracula\n# >>> tuidev managed (tuidev-ghostty) >>>\nbackground = 1a1b26\nwindow-theme = dark\n# <<< tuidev managed (tuidev-ghostty) <<<\n' > "$HOME/.config/ghostty/config"
out="$(gui "Ghostty Rectangle")"
[[ "$out" == *"ℹ Ghostty: your theme = dracula in ~/.config/ghostty/config is not what you see"* && "$out" == *"fail=0 warn=0 na=0" ]] || fail "a theme of yours beside tuidev's block is noted, not counted: $out"
printf '# >>> tuidev managed (tuidev-ghostty) >>>\ntheme = inside\n# <<< tuidev managed (tuidev-ghostty) <<<\n' > "$HOME/.config/ghostty/config"
out="$(gui "Ghostty Rectangle")"; [[ "$out" != *"your theme ="* ]] || fail "a theme line inside tuidev's block is not yours: $out"
printf 'theme = dracula\n' > "$HOME/.config/ghostty/config"
out="$(gui "Ghostty Rectangle")"; [[ "$out" != *"your theme ="* ]] || fail "a config tuidev does not manage: no note: $out"
out="$(NOGUI=1 gui "Ghostty Rectangle")"
[[ "$out" == *"✓ Rectangle.app"* && "$out" == *"fail=0 warn=0 na=0" ]] || fail "no desktop login, apps there: they pass: $out"
rm -rf "$HOME/.config/ghostty"
pass "GUI apps: Ghostty required, Rectangle optional; with no desktop login a missing app is not applicable"

# --- Pack probes (scripts/lib/packs.sh pack_check, each pack's <pack>_check) ----------
# shellcheck source=packs.sh disable=SC1091
. "$LIB_DIR/packs.sh"
# shellcheck source=pkg.sh disable=SC1091
. "$LIB_DIR/pkg.sh"
PB="$tmp/pbin"; mkdir -p "$PB"
stub() { local c; for c in "$@"; do printf '#!/bin/bash\n' > "$PB/$c"; chmod +x "$PB/$c"; done; }
os() { printf '#!/bin/bash\necho %s\n' "$1" > "$PB/uname"; chmod +x "$PB/uname"; }
probe() { PATH="$PB:/usr/bin:/bin" RELEASE_AGE_TOOL_DIRS="$tmp/none" pack_check "$1" >/dev/null 2>&1; }
os Linux

# release-age (no binary of its own): passes when each installed tool waits.
probe release-age || fail "release-age with none of npm, bun, uv installed has nothing to wait for"
stub bun; ! probe release-age || fail "release-age: bun without a minimumReleaseAge passed"
printf '[install]\nminimumReleaseAge = 259200\n' > "$HOME/.bunfig.toml"; probe release-age || fail "release-age: bun waits"
stub npm; ! probe release-age || fail "release-age: npm without a setting or a record passed"
printf 'block tuidev-release-age %s\n' "$HOME/.npmrc" > "$TUIDEV_STATE_DIR/manifest"
probe release-age || fail "release-age: npm with our block recorded (the file is not read then)"
rm -f "$TUIDEV_STATE_DIR/manifest"; printf 'min-release-age=5\n' > "$HOME/.npmrc"
probe release-age || fail "release-age: npm with your own setting"
pass "release-age: each installed npm, bun and uv waits, by our block or your own setting"

# cooling: nothing to do off Apple Silicon, so it passes there.
probe cooling || fail "cooling on Linux has nothing to do"
pass "cooling: passes where the pack has nothing to do"

# cooling on an Apple Silicon Mac (faked; the daemon's files, the source and
# the stamp in the temp dir): in place only when built from this source.
FAN="$tmp/fan"; mkdir -p "$FAN/lib/fan"
cooling() (   # cooling FN — the pack's FN, its paths under $FAN
    set +eu
    # shellcheck source=../install/packs/cooling.sh disable=SC1091
    . "$LIB_DIR/../install/packs/cooling.sh" >/dev/null 2>&1
    set +e
    # shellcheck disable=SC2329  # the pack's functions call it
    _cooling_apple_silicon() { return 0; }
    # shellcheck disable=SC2034  # read by the pack's functions
    COOLING_PLIST="$FAN/plist" COOLING_ROOT_BIN="$FAN/bin" COOLING_SRC="$FAN/tuidev-fan.swift" TUIDEV_LIB_DIR="$FAN/lib"
    "$1"
)
STAMP="$FAN/lib/fan/tuidev-fan.source.sha256"
printf 'one\n' > "$FAN/tuidev-fan.swift"
! cooling cooling_check || fail "cooling without its daemon passed"
! cooling cooling_outdated || fail "no daemon at all is not an outdated one"
: > "$FAN/plist"; printf '#!/bin/sh\n' > "$FAN/bin"; chmod +x "$FAN/bin"
file_sha256 "$FAN/tuidev-fan.swift" > "$STAMP"
cooling cooling_check || fail "cooling with its daemon built from this source"
! cooling cooling_outdated || fail "a daemon built from this source reads as outdated"
printf 'two\n' > "$FAN/tuidev-fan.swift"
! cooling cooling_check || fail "cooling passed with a daemon built from another source"
cooling cooling_outdated || fail "a daemon built from another source is not outdated"
file_sha256 "$FAN/tuidev-fan.swift" > "$STAMP"; cooling cooling_check || fail "cooling after a rebuild"
rm -f "$STAMP"
cooling cooling_outdated || fail "a daemon with no stamp (the root step never finished) is not outdated"
# The root step done by hand (sudo …/tuidev-fan install) writes no source
# stamp: the daemon being this source's build, byte for byte, counts.
BUILT="$FAN/lib/fan/tuidev-fan.built.sha256"
cp "$FAN/bin" "$FAN/lib/fan/tuidev-fan"; chmod +x "$FAN/lib/fan/tuidev-fan"
cooling cooling_outdated || fail "a build of unknown source is not proof the daemon is current"
file_sha256 "$FAN/tuidev-fan.swift" > "$BUILT"
! cooling cooling_outdated || fail "the daemon is this source's build, installed by hand: still outdated"
cooling cooling_check || fail "the daemon is this source's build, installed by hand: the probe fails"
printf '#!/bin/sh\n# older\n' > "$FAN/bin"
cooling cooling_outdated || fail "a daemon that differs from this source's build is not outdated"
cp "$FAN/lib/fan/tuidev-fan" "$FAN/bin"; echo other > "$BUILT"
cooling cooling_outdated || fail "a build of another source proves nothing"
# cooling_install with that by-hand daemon: records the source stamp, builds nothing, asks nothing.
file_sha256 "$FAN/tuidev-fan.swift" > "$BUILT"
# shellcheck disable=SC2329  # called by cooling_install in the subshell
cooling_run() {
    _cooling_have_swiftc() { return 0; }
    swiftc() { printf '%s\n' '#!/bin/sh' "printf 'updated\\nfan\\t0\\n'" '# a new build' > "${*: -1}"; chmod +x "${*: -1}"; }
    sudo() { echo "sudo $*" >> "$FAN/sudo.log"; return 1; }
    DRY_RUN=false HOME="$FAN/home" TUIDEV_STATE_DIR="$FAN/home/.config/tuidev" cooling_install < /dev/null 2>&1
}
mkdir -p "$FAN/home/.config/tuidev"; : > "$FAN/sudo.log"
out="$(cooling cooling_run)"
[[ "$out" == *"the fan daemon is current"* && "$out" == *"✓ cooling pack complete"* && ! -s "$FAN/sudo.log" ]] || fail "a by-hand daemon of this build: $out $(cat "$FAN/sudo.log")"
[[ "$(cat "$STAMP")" == "$(file_sha256 "$FAN/tuidev-fan.swift")" ]] || fail "the source stamp was not recorded for a by-hand daemon"
# A new source and no terminal for sudo: the command is tuidev's (it writes
# the stamp), never the raw sudo line, and the pack does not claim success.
printf 'three\n' > "$FAN/tuidev-fan.swift"
out="$(cooling cooling_run)"
[[ "$out" == *"no terminal here to ask for your password; run: tuidev install --pack cooling"* ]] || fail "no terminal: the command to run: $out"
[[ "$out" != *"sudo '"* && "$out" != *"✓ cooling pack complete"* && "$out" == *"cooling pack done, with the follow-up above"* ]] || fail "no terminal: a raw sudo line or a false success: $out"
[[ "$(cat "$BUILT")" == "$(file_sha256 "$FAN/tuidev-fan.swift")" ]] || fail "the build stamp was not written"
cooling cooling_outdated || fail "after a root step that did not happen the daemon is still outdated"
# tuidev check --fix's configs repair (TUIDEV_CONFIGS_ONLY=1): no sudo, no
# build, and no warning; the command for the root step is named.
printf 'four\n' > "$FAN/tuidev-fan.swift"; : > "$FAN/sudo.log"; cp "$BUILT" "$tmp/built.before"
out="$(TUIDEV_CONFIGS_ONLY=1 cooling cooling_run)"
[[ "$out" == *"never does: tuidev install --pack cooling"* && "$out" != *"⚠"* && ! -s "$FAN/sudo.log" ]] || fail "configs only: $out $(cat "$FAN/sudo.log")"
cmp -s "$BUILT" "$tmp/built.before" || fail "configs only: tuidev-fan was built"
# The tmux pack under TUIDEV_CONFIGS_ONLY=1: TPM is there but a plugin is
# missing; install_plugins (a download) is not run. Without it, it is.
TM="$tmp/tmux"; mkdir -p "$TM/tpm/.git" "$TM/tpm/bin"
printf '#!/bin/sh\necho ran >> "%s/calls"\n' "$TM" > "$TM/tpm/bin/install_plugins"; chmod +x "$TM/tpm/bin/install_plugins"
tmux_plugins() (   # tmux_plugins [ENV=1]: _tmux_bootstrap_plugins with a stand-in TPM under $TM
    set +eu
    # shellcheck source=../install/packs/tmux.sh disable=SC1091
    . "$LIB_DIR/../install/packs/tmux.sh" >/dev/null 2>&1
    set +e
    mkdir -p "$TM/home/.config/tmux/plugins"; rm -rf "$TM/home/.config/tmux/plugins/tpm"; ln -s "$TM/tpm" "$TM/home/.config/tmux/plugins/tpm"
    # shellcheck disable=SC2329  # called by the pack
    _tmux_tpm_run() { shift; "$@"; }
    # shellcheck disable=SC2329
    command_exists() { return 0; }
    # shellcheck disable=SC2329
    tuidev_manifest_record() { :; }
    [[ -n "${1:-}" ]] && export TUIDEV_CONFIGS_ONLY=1
    DRY_RUN=false HOME="$TM/home" _tmux_bootstrap_plugins </dev/null 2>&1
)
: > "$TM/calls"
tmux_plugins configs >/dev/null
[[ ! -s "$TM/calls" ]] || fail "tmux configs only: install_plugins ran with a plugin missing"
tmux_plugins >/dev/null
[[ "$(cat "$TM/calls")" == ran ]] || fail "tmux: install_plugins did not run without TUIDEV_CONFIGS_ONLY (the configs-only case proves nothing)"
pass "tmux pack: TUIDEV_CONFIGS_ONLY=1 with TPM present and a plugin missing runs no install_plugins; a normal run does"
printf 'three\n' > "$FAN/tuidev-fan.swift"
# That build installed by hand after all: current, with no further step.
cp "$FAN/lib/fan/tuidev-fan" "$FAN/bin"
! cooling cooling_outdated || fail "the new build installed by hand still reads as outdated"
rm -f "$STAMP" "$BUILT" "$FAN/lib/fan/tuidev-fan"; printf '#!/bin/sh\n' > "$FAN/bin"; printf 'two\n' > "$FAN/tuidev-fan.swift"
# tuidev check says what to run (check_cooling_daemon), and nothing otherwise.
body="$(sed -n '/^check_cooling_daemon() [{]/,/^[}]/p' "$LIB_DIR/../health_check.sh")"
[[ -n "$body" ]] || fail "health_check.sh has no check_cooling_daemon"
eval "$body"
# A stand-in pack_call (check_cooling_daemon calls it): the real one would
# read this machine's own daemon.
# shellcheck disable=SC2329
out="$(FIX_SEEN=$'\n'; pack_call() { [[ "$1 $2" == "cooling cooling_outdated" ]]; }; check_cooling_daemon 2>&1)"
[[ "$out" == "ℹ Fix: tuidev install --pack cooling"$'\n'"ℹ      the fan daemon is older than this tuidev; rebuilding it asks for your password once" ]] \
    || fail "an outdated fan daemon: the Fix, then why on its own line: $out"
# shellcheck disable=SC2329
out="$(FIX_SEEN=$'\n'; pack_call() { return 1; }; check_cooling_daemon 2>&1)"
[[ "$out" == "ℹ Fix: tuidev install --pack cooling" ]] || fail "no daemon at all: the Fix alone: $out"
pass "cooling: a daemon built from another source (or with no stamp) fails the probe, and tuidev check says how to rebuild it"

# herdr-core: the binary and the job that keeps it up.
! probe herdr-core || fail "herdr-core without herdr-core passed"
stub herdr-core; ! probe herdr-core || fail "herdr-core without its systemd timer passed"
mkdir -p "$HOME/.config/systemd/user"; : > "$HOME/.config/systemd/user/tuidev-hc.timer"
probe herdr-core || fail "herdr-core with its binary and timer"
pass "herdr-core: its binary and the job that keeps it up"

# The fallback, for packs with no probe of their own: what they declare.
! probe hunk || fail "hunk without hunk passed"
stub hunk; probe hunk || fail "hunk with hunk"
printf '#!/bin/bash\necho "NVIM v0.12.0"\n' > "$PB/nvim"; chmod +x "$PB/nvim"
probe nvim || fail "nvim: the neovim formula's command is nvim"
printf '#!/bin/bash\necho "NVIM v0.9.5"\n' > "$PB/nvim"
! probe nvim || fail "nvim: an nvim older than the config needs passed on Linux"
stub actionlint zizmor; ! probe ci || fail "ci with two of its three tools passed"
stub betterleaks; probe ci || fail "ci with all three"
stub agents btm; ! probe monitoring || fail "monitoring without its sampler's systemd timer passed"
: > "$HOME/.config/systemd/user/tuidev-sample.timer"
probe monitoring || fail "monitoring on Linux needs no terminal-notifier"
os Darwin; ! probe monitoring || fail "monitoring on macOS without the sampler's LaunchAgent passed"
mkdir -p "$HOME/Library/LaunchAgents"; : > "$HOME/Library/LaunchAgents/dev.tuidev.sample.plist"
probe monitoring || fail "monitoring on macOS with agents, btm and the sampler's LaunchAgent"
os Linux
stub tmux; ! probe tmux || fail "tmux without its config passed"
mkdir -p "$HOME/.config/tmux"; : > "$HOME/.config/tmux/tmux.conf"; probe tmux || fail "tmux with its config"
pass "the fallback looks for the declared commands (macOS-only ones skipped elsewhere); tmux checks its config too"

# --- tuidev_manifest_drop: that one record, backslashes and all ------------------
(
    # shellcheck source=manifest.sh disable=SC1091
    . "$LIB_DIR/manifest.sh"
    TUIDEV_MANIFEST_FILE="$tmp/manifest.drop"
    printf '%s\n' '# m' 'file /a\\b' 'file /a\b' 'file /c' > "$TUIDEV_MANIFEST_FILE"
    tuidev_manifest_drop file '/a\\b'
    [[ "$(cat "$TUIDEV_MANIFEST_FILE")" == $'# m\nfile /a\\b\nfile /c' ]] || { cat "$TUIDEV_MANIFEST_FILE" >&2; exit 1; }
    tuidev_manifest_drop file '/not/there'
    [[ "$(cat "$TUIDEV_MANIFEST_FILE")" == $'# m\nfile /a\\b\nfile /c' ]]
) || fail "tuidev_manifest_drop removed another record than the one named"
pass "tuidev_manifest_drop removes exactly that record: file /a\\\\b leaves file /a\\b alone"

# --- Runtime probes and --fix: the whole script, against a fixture home ----------
# Stubs: every core command this machine lacks, zsh, uname (FAKE_OS),
# launchctl (state in $RT.loaded.LABEL; LCTL=sandbox answers as inside
# Seatbelt), systemctl (state in $RT.sd.UNIT.*; SD_DOWN=1: no user manager).
# Both log every call to $RT.calls. Nothing real is loaded or started.
HC="$LIB_DIR/../health_check.sh"; REPO="$(cd "$LIB_DIR/../.." && pwd)"
FIXES="$tmp/fixes.out"; : > "$FIXES"   # every run's output: its Fix lines are judged at the end
RT="$tmp/rt"; RS="$tmp/rts"; RL="$tmp/rtl"; RD="$tmp/rtd"; SYS="$tmp/sys"; JQ=""
mkdir -p "$RS" "$RL" "$RD" "$SYS"
ln -s /usr/bin/* "$SYS/" 2>/dev/null || true
ln -s /bin/* "$SYS/" 2>/dev/null || true
rm -f "$SYS/jq" "$SYS/launchctl" "$SYS/systemctl" "$SYS/uname" "$SYS/tuidev" "$SYS/agents"
if command -v jq >/dev/null 2>&1; then mkdir -p "$tmp/jq"; ln -s "$(command -v jq)" "$tmp/jq/jq"; JQ="$tmp/jq"; fi
for b in $(pack_binaries core); do
    [[ "$b" == jq ]] || PATH="$SYS" command -v "$b" >/dev/null 2>&1 || printf '#!/bin/sh\nexit 0\n' > "$RS/$b"
done
# zsh is always the stub: the real one's compaudit reads this machine's own
# completion dirs (a group-writable Homebrew share dir fails it). It prints
# $FAKE_COMPAUDIT, the insecure dirs compaudit would list (none by default).
cat > "$RS/zsh" <<'EOF'
#!/bin/sh
case "$*" in *compaudit*) [ -z "${FAKE_COMPAUDIT:-}" ] || echo "$FAKE_COMPAUDIT" ;; esac
exit 0
EOF
cat > "$RS/uname" <<'EOF'
#!/bin/sh
case "$1" in -r) echo 1.0 ;; -m) echo arm64 ;; *) echo "${FAKE_OS:-Darwin}" ;; esac
EOF
cat > "$RL/launchctl" <<'EOF'
#!/bin/bash
echo "launchctl $*" >> "$RTM.calls"
case "$1" in
    print) if [[ "${LCTL:-}" == sandbox ]]; then echo "Could not print domain: 1: Operation not permitted" >&2; exit 1; fi
           # NOGUI=1: an account with no desktop login (SSH only).
           if [[ "${NOGUI:-}" == 125 ]]; then echo "Could not print domain: 125: Domain does not support specified action" >&2; exit 125; fi
           if [[ -n "${NOGUI:-}" ]]; then printf 'Bad request.\nCould not find domain for user gui: 501\n' >&2; exit 112; fi
           [[ "$2" == */*/* ]] || exit 0   # the gui domain itself: a desktop login
           [[ ! -e "$RTM.loaded.${2##*/}" ]] || exit 0
           printf 'Bad request.\nCould not find service "%s" in domain for user gui: 501\n' "${2##*/}" >&2; exit 113 ;;
    bootstrap) l="${3##*/}"; : > "$RTM.loaded.${l%.plist}" ;;
esac
exit 0
EOF
cat > "$RD/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$RTM.calls"
[[ "$1" != --user ]] || shift
cmd="$1"; shift
now=0; units=()
for a in "$@"; do case "$a" in --now) now=1 ;; -*) ;; *) units+=("$a") ;; esac; done
case "$cmd" in
    show-environment) exit "${SD_DOWN:-0}" ;;
    is-enabled) if [[ -e "$RTM.sd.${units[0]}.enabled" ]]; then echo enabled; else echo disabled; exit 1; fi ;;
    is-active)  if [[ -e "$RTM.sd.${units[0]}.active" ]]; then echo active; else echo inactive; exit 3; fi ;;
    enable)     for u in "${units[@]}"; do : > "$RTM.sd.$u.enabled"; [[ $now == 0 ]] || : > "$RTM.sd.$u.active"; done ;;
    start|restart) for u in "${units[@]}"; do : > "$RTM.sd.$u.active"; done ;;
esac
exit 0
EOF
chmod +x "$RS"/* "$RL/launchctl" "$RD/systemctl"

# rt_fixture PACKS — a fresh home: the profile, this release applied, and the
# commands every install puts in ~/.local/bin, as these files have them.
# RT_UI=true: the ui pack is in the profile.
# With monitoring, agents and its modules too.
H="$RT/home"; HS="$H/.config/tuidev"
rt_fixture() {
    rm -rf "$RT" "$RT".*; mkdir -p "$HS" "$H/.local/bin" "$H/Library/LaunchAgents" "$H/.config/systemd/user" "$H/.claude"
    printf 'profile=minimal\ncore=%s\nremote=false\nsandbox=%s\nui=%s\nextras=false\nextra_packs=%s\nrepo=%s\n' \
        "${RT_CORE:-true}" "${RT_SANDBOX:-false}" "${RT_UI:-false}" "$1" "$REPO" > "$HS/profile"
    cp "$REPO/VERSION" "$HS/version"
    cp "$REPO/bin/tuidev" "$REPO/bin/secret" "$REPO/bin/mcp-lazy" "$H/.local/bin/"
    cp "$REPO/scripts/notify.sh" "$H/.local/bin/notify.sh"
    if [[ " $1 " == *" monitoring "* ]]; then
        mkdir -p "$H/.local/lib/tuidev/agents"
        cp -R "$REPO/lib/agents/." "$H/.local/lib/tuidev/agents/"
        cp "$REPO/bin/agents" "$H/.local/bin/agents"
    fi
    chmod +x "$H/.local/bin/"*
    printf '# tuidev install manifest\n' > "$HS/manifest"
}
# hc ARGS... — the whole check as tuidev check runs it; output, then "rc=N".
# PRE: a dir first on PATH; NOLB=1: no ~/.local/bin on it; NOLC=1, NOSD=1, NOJQ=1: no launchctl, systemctl,
# jq; PROFILE: the --profile to force (minimal).
hc() {
    local rc=0 p="${PRE:+$PRE:}$RS"
    [[ -n "${NOLC:-}" ]] || p+=":$RL"
    [[ -n "${NOSD:-}" ]] || p+=":$RD"
    [[ -n "${NOLB:-}" ]] || p+=":$H/.local/bin"
    p+=":$SYS"
    [[ -n "${NOJQ:-}" || -z "$JQ" ]] || p+=":$JQ"
    env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u CODEX_HOME -u CLAUDE_CONFIG_DIR -u CODEX_SANDBOX \
        -u HOMEBREW_PREFIX -u HERDR_CONFIG_DIR -u HERDR_ENV \
        HOME="$H" TUIDEV_STATE_DIR="$HS" TUIDEV_NO_COLOR=1 RTM="$RT" FAKE_OS="${FAKE_OS:-Darwin}" HERDR_INSTALL_DIR="${HID:-$H/.local/bin}" \
        AGENTS_HISTORY=0 AGENTS_MEM_GUARD=off AGENTS_NO_HERDR=1 AGENTS_CONF="$tmp/none.conf" PATH="$p" \
        "$BASH" "$HC" --profile "${PROFILE:-minimal}" "$@" > "$tmp/hc.last" 2>&1 || rc=$?
    cat "$tmp/hc.last" >> "$FIXES"; cat "$tmp/hc.last"
    echo "rc=$rc"
}
has() { [[ "$out" == *"$1"* ]] || fail "${2:-expected}: no '$1' in: $(printf '%s\n' "$out" | sed -n '/Runtime/,$p')"; }
hasnt() { [[ "$out" != *"$1"* ]] || fail "${2:-unexpected}: '$1' in: $(printf '%s\n' "$out" | sed -n '/Runtime/,$p')"; }
snap() { find "$H" -type f -exec cksum {} + 2>/dev/null | LC_ALL=C sort; find "$H" | LC_ALL=C sort; }

# Exit codes on a healthy fixture, and a bad argument.
rt_fixture ""
out="$(hc)"; has "rc=0" "a healthy home"; has "Runtime failed:    0"
out="$(hc --bogus)"; has "rc=2" "a bad argument"
mkdir -p "$tmp/gw"; chmod 0777 "$tmp/gw"   # yours and writable: compaudit's to report
out="$(FAKE_COMPAUDIT="$tmp/gw" hc)"
has "✗ zsh completion directories fail compaudit, so your shell skips them and some tab completions are missing (required)" "an insecure completion dir"; has "Required failed:   1"; has "rc=1"
rm "$HS/profile"; out="$(hc)"; has "runtime: skipped: no install is recorded here"; hasnt "is not installed (fix"
pass "exit 0 when nothing fails, 2 for a bad argument, 1 when compaudit lists a dir; with no install recorded the runtime probes are skipped"

# Packs the install left out (--without, excluded_packs): never required. A
# full install without ui, sandbox and remote names each once and fails none
# of their probes; a pack in extra_packs that is also excluded is not checked.
rt_fixture "tmux"
printf 'profile=full\ncore=true\nremote=true\nsandbox=true\nui=true\nextras=false\nextra_packs=tmux\nexcluded_packs=ui sandbox remote extras tmux\nrepo=%s\n' "$REPO" > "$HS/profile"
out="$(PROFILE=full hc)"
for g in ui sandbox remote extras; do has "ℹ $g: excluded on this machine (--without $g); not checked"; done
hasnt "Ghostty config"; hasnt "Rectangle.app"; hasnt "sandbox profile present"; hasnt "tmux"
has "Required failed:   0"; has "rc=0" "excluded groups are not required failures"
printf 'profile=remote\ncore=true\nremote=true\nsandbox=false\nui=false\nextras=false\nextra_packs=\nexcluded_packs=tmux\nrepo=%s\n' "$REPO" > "$HS/profile"
out="$(PROFILE=remote hc)"; hasnt "tmux" "remote's derived tmux was checked though excluded"
pass "excluded built-in groups are one info line each, never a required failure; an excluded tmux is not derived or checked"

# 1. macOS: each LaunchAgent the active packs declare is loaded, not only on disk.
rt_fixture monitoring
for l in sample memguard; do printf '<plist/>\n' > "$H/Library/LaunchAgents/dev.tuidev.$l.plist"; done
: > "$RT.loaded.dev.tuidev.memguard"
out="$(hc)"
has "⚠ dev.tuidev.sample is installed but not loaded (turned off?) (fix: launchctl bootstrap gui/$UID ~/Library/LaunchAgents/dev.tuidev.sample.plist; tuidev check --fix does it)"
has "✓ dev.tuidev.memguard loaded (launchd)"
has "✗ dev.tuidev.link: no LaunchAgent at ~/Library/LaunchAgents/dev.tuidev.link.plist"
has "Runtime failed:    1"; has "rc=1" "a missing LaunchAgent is a failure"
grep -q "launchctl print gui/$UID/dev.tuidev.sample" "$RT.calls" || fail "launchctl print was not asked"
! grep -qE 'launchctl (bootstrap|bootout|kickstart)' "$RT.calls" || fail "the check changed launchd: $(cat "$RT.calls")"
out="$(LCTL=sandbox hc)"
has "dev.tuidev.sample loaded: skipped: launchd can't be asked from inside a sandbox"
hasnt "✗ dev.tuidev.sample" "inside a sandbox a job must be skipped, not failed"
out="$(NOLC=1 hc)"
has "dev.tuidev.memguard loaded: skipped: launchctl is not here"
printf '<plist/>\n' > "$H/Library/LaunchAgents/dev.tuidev.link.plist"
out="$(hc)"; has "⚠ dev.tuidev.link is installed but not loaded (turned off?)"; has "Runtime failed:    0"
has "rc=0" "a job turned off (bootout) is a warning, not a failure"
printf '%s\n' '<plist><dict><key>ProgramArguments</key><array>' '<string>/bin/bash</string>' "<string>$H/.local/bin/agents</string>" \
    '<string>mem</string>' '</array></dict></plist>' > "$H/Library/LaunchAgents/dev.tuidev.memguard.plist"
out="$(hc)"; has "✓ dev.tuidev.memguard loaded (launchd)"
mv "$H/.local/bin/agents" "$tmp/agents.away"
out="$(hc)"; has "✗ dev.tuidev.memguard starts ~/.local/bin/agents, which is not there"; has "rc=1" "a loaded job whose program is gone"
mv "$tmp/agents.away" "$H/.local/bin/agents"; printf '<plist/>\n' > "$H/Library/LaunchAgents/dev.tuidev.link.plist"; rm -f "$H/Library/LaunchAgents/dev.tuidev.link.plist"
pass "LaunchAgents: loaded passes; unloaded warns (turned off) with the command; a missing plist or program fails; a sandbox or no launchctl is a skip"

# --fix --dry-run changes nothing and says what it would do; --fix loads them
# with the pack's own step (the plist written as the pack writes it) and probes again.
before="$(snap)"; rm -f "$RT.calls"
out="$(hc --fix --dry-run)"
has "[DRY RUN] the monitoring pack's step for its sampler (_monitoring_sampler)"
has "[DRY RUN] the monitoring pack's step for its link watcher (_monitoring_link)"
has "That was a dry run"; has "rc=1" "a dry run leaves the failures (the link plist)"
[[ "$(snap)" == "$before" ]] || fail "--fix --dry-run changed the home: $(diff <(echo "$before") <(snap) | head -5)"
! grep -qE 'launchctl (bootstrap|bootout|kickstart)' "$RT.calls" || fail "--fix --dry-run ran launchctl: $(cat "$RT.calls")"
out="$(hc --fix)"
has "--fix: the monitoring pack's step for its sampler (_monitoring_sampler)"
has "✓ dev.tuidev.sample loaded (launchd)"; has "✓ dev.tuidev.link loaded (launchd)"
has "Runtime failed:    0"; has "rc=0" "--fix repaired every failure"
grep -q "launchctl bootstrap gui/$UID $H/Library/LaunchAgents/dev.tuidev.link.plist" "$RT.calls" || fail "no bootstrap: $(cat "$RT.calls")"
grep -q "<string>$H/.local/bin/agents</string>" "$H/Library/LaunchAgents/dev.tuidev.link.plist" || fail "the link plist was not written from the template"
grep -qxF "file $H/Library/LaunchAgents/dev.tuidev.link.plist" "$HS/manifest" || fail "--fix did not record what it wrote"
[[ ! -e "$HS/update.lock" ]] || fail "--fix left its lock"
pass "--fix --dry-run changes nothing; --fix loads each LaunchAgent with the pack's step, records it, probes again: exit 0"

# 2. Linux: user units enabled (and a timer active); no systemd is a skip.
FAKE_OS=Linux; export FAKE_OS
rt_fixture monitoring
U="$H/.config/systemd/user"; : > "$U/tuidev-sample.timer"; : > "$U/tuidev-sample.service"; : > "$U/tuidev-memguard.service"
: > "$RT.sd.tuidev-sample.timer.enabled"; : > "$RT.sd.tuidev-sample.timer.active"; : > "$RT.sd.tuidev-memguard.service.enabled"
out="$(hc)"
has "✓ tuidev-sample.timer enabled and active (systemd)"; has "✓ tuidev-memguard.service enabled (systemd)"
hasnt "dev.tuidev." "LaunchAgents are not probed on Linux"; has "rc=0"
rm -f "$RT.sd.tuidev-sample.timer.active"
out="$(hc)"; has "⚠ tuidev-sample.timer is enabled but inactive (stopped?) (fix: systemctl --user enable --now tuidev-sample.timer; tuidev check --fix does it)"
has "rc=0" "a stopped timer is a warning"
rm -f "$RT.sd.tuidev-sample.timer.enabled"
out="$(hc)"; has "⚠ tuidev-sample.timer is disabled (turned off?)"; has "rc=0" "a timer turned off (disable --now) is a warning"
printf '[Service]\nExecStart=/bin/bash %%h/.local/bin/agents-gone sample --scheduled\n' > "$U/tuidev-sample.service"
out="$(hc)"; has "✗ tuidev-sample.timer starts ~/.local/bin/agents-gone, which is not there"; has "rc=1"
: > "$U/tuidev-sample.service"
out="$(SD_DOWN=1 hc)"; has "tuidev-sample.timer enabled: skipped: no systemd user manager answers here"; hasnt "✗ tuidev-sample"
out="$(NOSD=1 hc)"; has "tuidev-sample.timer enabled: skipped: systemctl is not here"
out="$(hc --fix)"
has "--fix: start tuidev-sample.timer"; has "✓ tuidev-sample.timer enabled and active (systemd)"; has "rc=0"
rm -f "$U/tuidev-memguard.service" "$RT".sd.*
out="$(hc --fix)"
has "--fix: the monitoring pack's step for its sampler and memory guard units (_monitoring_linux_units)"
has "✓ tuidev-memguard.service enabled (systemd)"; has "rc=0"
cmp -s "$U/tuidev-memguard.service" "$REPO/configs/agents/tuidev-memguard.service" || fail "the unit was not written as shipped"
# A timer's service is the job's too: gone, it is put back, never dropped
# from the manifest; one on disk and unrecorded is recorded.
grep -qxF "file $U/tuidev-sample.service" "$HS/manifest" || fail "the pack did not record the service"
rm "$U/tuidev-sample.service"
out="$(hc)"; has "✗ tuidev-sample.service: no unit at ~/.config/systemd/user/tuidev-sample.service, so its timer starts nothing"
hasnt "the manifest records files that are gone" "a job's own file is the job row's"
out="$(hc --fix)"
[[ -f "$U/tuidev-sample.service" ]] || fail "--fix did not put the service back"
grep -qxF "file $U/tuidev-sample.service" "$HS/manifest" || fail "--fix dropped the service's record"; has "rc=0"
grep -v "tuidev-sample.service" "$HS/manifest" > "$tmp/m" && cat "$tmp/m" > "$HS/manifest"
out="$(hc)"; has "⚠ not in the manifest, so tuidev uninstall would leave them: ~/.config/systemd/user/tuidev-sample.service"
out="$(hc --fix)"; grep -qxF "file $U/tuidev-sample.service" "$HS/manifest" || fail "--fix did not record the service"
FAKE_OS=Darwin
pass "Linux: units enabled and a timer active; disabled or stopped warns; a gone service or program fails; --fix enables, or writes the units; a timer's service is restored and recorded"

# 3. Version drift: the installed commands against these files, and PATH.
rt_fixture ""
echo "# edited" >> "$H/.local/bin/tuidev"; rm "$H/.local/bin/notify.sh"; echo 0.0.1 > "$HS/version"
mkdir -p "$tmp/other"; printf '#!/bin/sh\n' > "$tmp/other/secret"; chmod +x "$tmp/other/secret"
out="$(PRE="$tmp/other" hc)"
has "⚠ tuidev: ~/.local/bin/tuidev is not the one in $REPO (1 file(s) differ)"
has "✗ notify.sh: ~/.local/bin/notify.sh is not installed"
has "⚠ tuidev: the configs applied are 0.0.1's, the files in $REPO are $(cat "$REPO/VERSION") (fix: tuidev update --configs; tuidev check --fix does it)"
has "⚠ secret: PATH finds $tmp/other/secret before ~/.local/bin/secret (fix: remove $tmp/other/secret, or put ~/.local/bin earlier in PATH)"
has "rc=1"
out="$(PRE="$tmp/other" hc --fix --dry-run)"; has "[DRY RUN] tuidev update --configs: these files' migrations and configs"
[[ "$(cat "$HS/version")" == 0.0.1 ]] || fail "--fix --dry-run recorded a version"
# This release's configs applied: the copies alone are put back (the
# configs repair, with the real update.sh, is the clone's test below).
cp "$REPO/VERSION" "$HS/version"
out="$(PRE="$tmp/other" hc --fix)"
{ cmp -s "$H/.local/bin/tuidev" "$REPO/bin/tuidev" && cmp -s "$H/.local/bin/notify.sh" "$REPO/scripts/notify.sh"; } || fail "--fix did not put the commands back"
has "✓ notify.sh: ~/.local/bin/notify.sh is the one in these files"
hasnt "tuidev update --configs: these files'" "--fix ran update --configs with this release's configs applied"
has "⚠ secret: PATH finds $tmp/other/secret"; [[ -e "$tmp/other/secret" ]] || fail "--fix touched a file on PATH that is not tuidev's"
pass "version drift: an edited or missing copy, configs from another release, another copy first on PATH; --fix reinstalls tuidev's own"

# Files that moved without their configs (tuidev update --repo, a pull by
# hand, an update that stopped early): --fix runs these files' update.sh
# --configs, hands it the lock, and asks again. A clone whose update.sh
# records how it ran and writes the version, as the real one does last.
CU="$tmp/clone-upd"; mkdir -p "$CU"; cp -R "$REPO/scripts" "$REPO/bin" "$REPO/lib" "$REPO/configs" "$CU/"; echo 9.9.9 > "$CU/VERSION"
cat > "$CU/scripts/update.sh" <<'UPD'
#!/bin/bash
lock=free; [[ ! -e "$TUIDEV_STATE_DIR/update.lock" ]] || lock=held
echo "update.sh $* from_check=${TUIDEV_FROM_CHECK:-} configs_only=${TUIDEV_CONFIGS_ONLY:-} lock=$lock stdin=$([[ -t 0 ]] && echo tty || echo closed)" >> "$RTM.update"
[[ -z "${UPD_FAIL:-}" ]] || { echo "⚠ a migration failed"; exit 1; }
cat "$(dirname "$0")/../VERSION" > "$TUIDEV_STATE_DIR/version"
UPD
chmod +x "$CU/scripts/update.sh"
rt_fixture ""; echo 3.0.0 > "$HS/version"; echo "# edited" >> "$H/.local/bin/tuidev"
# A migration still to run: --fix leaves it, and the configs, to tuidev update.
out="$(HC="$CU/scripts/health_check.sh" hc --fix)"
has "--fix: $(find "$CU/scripts/migrations" -maxdepth 1 -name '[0-9]*_*.sh' | grep -c .) migration(s) to run first; run: tuidev update --configs"
[[ ! -e "$RT.update" && "$(cat "$HS/version")" == 3.0.0 ]] || fail "--fix ran update.sh with migrations pending: $(cat "$RT.update" 2>&1)"
find "$CU/scripts/migrations" -maxdepth 1 -name '[0-9]*_*.sh' -exec basename {} .sh \; > "$HS/migrations"
out="$(HC="$CU/scripts/health_check.sh" hc)"
has "⚠ tuidev: the configs applied are 3.0.0's, the files in $CU are 9.9.9 (fix: tuidev update --configs; tuidev check --fix does it)"
out="$(HC="$CU/scripts/health_check.sh" hc --fix --dry-run)"
[[ ! -e "$RT.update" && "$(cat "$HS/version")" == 3.0.0 ]] || fail "--fix --dry-run ran update.sh: $(cat "$RT.update" 2>&1)"
# update.sh fails: the row stays, and fix_cli, which puts tuidev back, never
# records a version (an unfinished update would look finished).
out="$(HC="$CU/scripts/health_check.sh" UPD_FAIL=1 hc --fix)"
has "--fix: tuidev update --configs: these files' migrations and configs"; has "⚠ a migration failed"
has "⚠ tuidev: the configs applied are 3.0.0's, the files in $CU are 9.9.9"
cmp -s "$H/.local/bin/tuidev" "$CU/bin/tuidev" || fail "--fix did not put tuidev back"
[[ "$(cat "$HS/version")" == 3.0.0 ]] || fail "--fix recorded a version its configs did not apply"
rm -f "$RT.update"
out="$(HC="$CU/scripts/health_check.sh" hc --fix)"
[[ "$(cat "$RT.update")" == "update.sh --configs --yes --no-check from_check=1 configs_only=1 lock=free stdin=closed" ]] || fail "--fix ran update.sh as: $(cat "$RT.update" 2>&1)"
has "✓ tuidev 9.9.9: the configs applied are this release's"; has "rc=0"
[[ ! -e "$HS/update.lock" ]] || fail "--fix left its lock after handing it to update.sh"
rm "$HS/version"
out="$(HC="$CU/scripts/health_check.sh" hc)"; has "⚠ tuidev 9.9.9: no installed version recorded ($HS/version) (fix: tuidev update --configs; tuidev check --fix does it)"
out="$(HC="$CU/scripts/health_check.sh" hc --fix)"; has "✓ tuidev 9.9.9: the configs applied are this release's"
pass "configs from another release: --fix leaves pending migrations to tuidev update, else runs these files' update.sh --configs (lock handed over, stdin closed, tuidev's own lines only, TUIDEV_CONFIGS_ONLY: no package or download), then probes again; --dry-run runs nothing"

# agents' modules are compared on what the monitoring pack installs only: a
# stray file in a clone (.DS_Store, notes) is no drift --fix could never clear.
CR="$tmp/clone"; mkdir -p "$CR"; cp -R "$REPO/scripts" "$REPO/bin" "$REPO/lib" "$REPO/configs" "$REPO/VERSION" "$CR/"
: > "$CR/lib/agents/.DS_Store"; echo notes > "$CR/lib/agents/notes.txt"
rt_fixture monitoring
out="$(HC="$CR/scripts/health_check.sh" hc)"; has "✓ agents: ~/.local/bin/agents is the one in these files"
echo "# edited" >> "$H/.local/lib/tuidev/agents/cli.sh"; rm "$H/.local/lib/tuidev/agents/awk/json.awk"
out="$(HC="$CR/scripts/health_check.sh" hc)"; has "⚠ agents: ~/.local/bin/agents is not the one in $CR (2 file(s) differ)"
out="$(HC="$CR/scripts/health_check.sh" hc --fix)"; has "✓ agents: ~/.local/bin/agents is the one in these files"
pass "agents' modules: only what the pack installs is compared; an edited or missing module is drift, and --fix clears it"

# 4. Hooks that start a program that is gone: tuidev's fail, the rest warn, none is edited.
if [[ -n "$JQ" ]]; then
rt_fixture ""
rm "$H/.local/bin/notify.sh"; mkdir -p "$H/bin" "$H/.codex"; printf '#!/bin/sh\n' > "$H/bin/ok-hook"; chmod +x "$H/bin/ok-hook"; : > "$H/bin/not-exec"
cat > "$H/.claude/settings.json" <<'EOF'
{"hooks":{
  "Notification":[{"matcher":"x","hooks":[{"type":"command","command":"\"$HOME/.local/bin/notify.sh\" 'Claude Code' 'Needs you'"}]}],
  "Stop":[{"hooks":[{"type":"command","command":"~/bin/their-hook.sh --flag"},{"type":"command","command":"python3 ${HOME}/bin/gone.py"},
                    {"type":"command","command":"~/bin/ok-hook"},{"type":"command","command":"$HOME/bin/not-exec"},
                    {"type":"command","command":"[ -x \"$HOME/.local/bin/agents\" ] && exit 0"},{"type":"command","command":"jq -n 1"},
                    {"type":"command","command":"/Applications/My\\ App/x --y"}]}]},
 "statusLine":{"type":"command","command":"/opt/nowhere/status"}}
EOF
printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/opt/codex-hook.sh"}]}]}}\n' > "$H/.codex/hooks.json"
printf 'model = "x"\nnotify = ["/opt/notifier", "--x"]\n[tui]\nnotify = ["/ignored"]\n' > "$H/.codex/config.toml"
before="$(cksum "$H/.claude/settings.json" "$H/.codex/hooks.json" "$H/.codex/config.toml")"
out="$(hc)"
has "✗ ~/.claude/settings.json: the Notification hook runs ~/.local/bin/notify.sh, which is not there (fix: tuidev update --configs; tuidev check --fix does it)"
has "⚠ ~/.claude/settings.json: the Stop hook runs ~/bin/their-hook.sh, which is not there (not tuidev's"
has "⚠ ~/.claude/settings.json: the Stop hook runs ~/bin/gone.py, which is not there (not tuidev's"
has "⚠ ~/.claude/settings.json: the Stop hook runs ~/bin/not-exec, which is not executable (not tuidev's"
has "⚠ ~/.claude/settings.json: the statusLine hook runs /opt/nowhere/status, which is not there"
has "⚠ ~/.codex/hooks.json: the SessionStart hook runs /opt/codex-hook.sh, which is not there (not tuidev's"
has "⚠ ~/.codex/config.toml: the notify hook runs /opt/notifier, which is not there (not tuidev's"
hasnt "ok-hook" "a hook whose program is there"; hasnt "/ignored" "notify under another table"
hasnt "/Applications/My" "a path with an escaped space can't be told, so it is skipped"
out="$(hc --fix)"
has "✓ notify.sh: ~/.local/bin/notify.sh is the one in these files"; hasnt "✗ ~/.claude/settings.json" "the tuidev hook after --fix"
has "the Stop hook runs ~/bin/their-hook.sh, which is not there (not tuidev's"
[[ "$(cksum "$H/.claude/settings.json" "$H/.codex/hooks.json" "$H/.codex/config.toml")" == "$before" ]] || fail "--fix edited a hooks file"
out="$(NOJQ=1 hc)"; has "hooks: skipped: jq is not installed"; hasnt "Notification hook"
pass "hooks: tuidev's missing program fails and --fix reinstalls it; others warn as not tuidev's and are never edited; no jq is a skip"
else
    echo "SKIP: hooks (no jq on this machine)"
fi

# 5. The manifest against the disk.
rt_fixture monitoring
printf '<plist/>\n' > "$H/Library/LaunchAgents/dev.tuidev.memguard.plist"; printf '<plist/>\n' > "$H/Library/LaunchAgents/dev.tuidev.mine.plist"
: > "$RT.loaded.dev.tuidev.memguard"
{ echo "file $H/.config/gone.conf"; echo "block tuidev-x $H/.gone-rc"; echo "file $H/.local/bin/tuidev"
  echo "file $H/.local/lib/tuidev/agents/cli.sh"; } >> "$HS/manifest"
rm "$H/.local/lib/tuidev/agents/cli.sh"
out="$(hc)"
has "⚠ the manifest records files that are gone: ~/.config/gone.conf, ~/.gone-rc (uninstall skips them"
has "✗ gone, though tuidev installed them: ~/.local/lib/tuidev/agents/cli.sh (fix: tuidev update --configs; tuidev check --fix does it)"
has "⚠ not in the manifest, so tuidev uninstall would leave them: ~/Library/LaunchAgents/dev.tuidev.memguard.plist"
hasnt "dev.tuidev.mine" "a file of yours that only shares the prefix"
cp "$HS/manifest" "$tmp/manifest.before"
out="$(hc --fix --dry-run)"
has "[DRY RUN] tuidev_manifest_drop file $H/.config/gone.conf"; has "[DRY RUN] tuidev_manifest_record file $H/Library/LaunchAgents/dev.tuidev.memguard.plist"
cmp -s "$HS/manifest" "$tmp/manifest.before" || fail "--fix --dry-run changed the manifest"
out="$(hc --fix)"
! grep -q "gone.conf\|\.gone-rc" "$HS/manifest" || fail "--fix kept the records of files that are gone"
grep -qxF "file $H/.local/bin/tuidev" "$HS/manifest" || fail "--fix dropped a record whose file is there"
grep -qxF "file $H/Library/LaunchAgents/dev.tuidev.memguard.plist" "$HS/manifest" || fail "--fix did not record tuidev's job"
! grep -q "dev.tuidev.mine" "$HS/manifest" || fail "--fix recorded a plist tuidev does not ship"
hasnt "dev.tuidev.mine" "after --fix"; [[ -f "$H/Library/LaunchAgents/dev.tuidev.mine.plist" ]] || fail "a plist that is not tuidev's was touched"
cmp -s "$H/.local/lib/tuidev/agents/cli.sh" "$REPO/lib/agents/cli.sh" || fail "--fix did not put the module back"
hasnt "gone, though tuidev installed them" "after --fix"
pass "manifest: gone records warn and --fix drops them; tuidev's own files come back; unrecorded jobs tuidev ships get recorded, a file of yours is never named"

# --fix repairs only what the install recorded, never a forced --profile.
RT_CORE=false rt_fixture ""; rm "$H/.local/bin/secret"
out="$(hc --fix)"; [[ ! -e "$H/.local/bin/secret" ]] || fail "--fix installed secret on an install without the core pack"
hasnt "secret: ~/.local/bin/secret is not installed" "secret is not this install's"
rt_fixture ""
out="$(PROFILE=desktop hc --fix)"; [[ ! -e "$H/.local/bin/sbx" ]] || fail "--profile desktop --fix installed sbx on a minimal install"
hasnt "sbx: ~/.local/bin/sbx is not installed" "sbx is not this install's"
RT_SANDBOX=true rt_fixture ""
out="$(hc)"; has "✗ sbx: ~/.local/bin/sbx is not installed" "an install that recorded the sandbox pack"
pass "--fix repairs only the packs the install recorded: no secret without core, no sbx for a forced --profile desktop"

# A command this install puts in ~/.local/bin and that is gone is one failure, in Runtime: its group's
# "on PATH" row is a note. One that is not this install's keeps its group's row.
RT_SANDBOX=true rt_fixture ""; rm "$H/.local/bin/secret"
out="$(PROFILE=desktop hc)"
has "✗ secret: ~/.local/bin/secret is not installed" "the missing secret is Runtime's failure"
has "ℹ secret on PATH: ~/.local/bin/secret is gone; Runtime below reports it, with the fix"
hasnt "⚠ secret on PATH"; hasnt "✗ secret on PATH"
has "✗ sbx: ~/.local/bin/sbx is not installed"; has "ℹ sbx wrapper on PATH: ~/.local/bin/sbx is gone; Runtime below reports it, with the fix"
hasnt "✗ sbx wrapper on PATH" "the missing sbx failed twice"
rm "$H/.local/bin/tuidev"; out="$(PROFILE=desktop hc)"
has "✗ tuidev: ~/.local/bin/tuidev is not installed"; hasnt "⚠ tuidev on PATH" "the missing tuidev was reported twice"
has "it puts the tuidev command back in ~/.local/bin" "the way back to a tuidev command is still shown"
rt_fixture ""; out="$(PROFILE=desktop hc)"
has "✗ sbx wrapper on PATH (required)" "sbx is not this install's: its group still says it is missing"
RT_CORE=false rt_fixture ""; rm "$H/.local/bin/secret"; out="$(hc)"
has "⚠ secret on PATH (optional)" "secret is not this install's: its group still says it is missing"
pass "a missing command this install owns is reported once, in Runtime; one it does not own keeps its group's row"

# 6. agents doctor's rows are counted here: one implementation.
rt_fixture monitoring
mkdir -p "$tmp/dr"
cat > "$tmp/dr/agents" <<'EOF'
#!/bin/bash
echo "agents $*" >> "$RTM.calls"
case "$1" in
    doctor) [[ -z "${DOCTOR_RC:-}" ]] || exit "$DOCTOR_RC"
            case " $* " in *" --fix "*) printf 'did\tmemory guard\tagents mem restart\t\nok\tmemory guard\ton (pid 9)\t\n'; exit 0 ;; esac
            printf 'ok\tsampler\tlast sample at 10:00 (5s ago)\t\nfail\tmemory guard\tinstalled, but no guard runs\tagents mem restart\nskip\tps\tthe process table cannot be read here\t\n'; exit 1 ;;
esac
exit 0
EOF
chmod +x "$tmp/dr/agents"
out="$(PRE="$tmp/dr" hc)"
has "✓ sampler: last sample at 10:00 (5s ago)"; has "ℹ ps: skipped: the process table cannot be read here"
has "✗ memory guard: installed, but no guard runs (fix: agents mem restart; tuidev check --fix does it)"; has "rc=1"
grep -q "agents doctor --tsv$" "$RT.calls" || fail "doctor was not asked for its rows: $(cat "$RT.calls")"
out="$(PRE="$tmp/dr" hc --fix)"; has "--fix: agents mem restart (memory guard)"; has "✓ memory guard: on (pid 9)"
grep -q "agents doctor --tsv --fix$" "$RT.calls" || fail "doctor --fix: $(cat "$RT.calls")"
out="$(PRE="$tmp/dr" hc --fix --dry-run)"; grep -q "agents doctor --tsv --fix -n$" "$RT.calls" || fail "doctor --fix -n: $(cat "$RT.calls")"
out="$(DOCTOR_RC=2 PRE="$tmp/dr" hc)"; has "agents doctor: skipped: this agents has no doctor"
out="$(DOCTOR_RC=1 PRE="$tmp/dr" hc)"; has "⚠ agents doctor gave no answer (exit 1; agents --help says why)"
pass "agents doctor's rows: counted as the check's own, --fix and -n passed on, an agents without doctor is a skip"

# A doctor row whose repair is tuidev update --configs (a menu plugin the
# release before installed): --fix runs that (the clone's recording
# update.sh), then asks the doctor again.
mkdir -p "$tmp/dr2"
cat > "$tmp/dr2/agents" <<'EOF'
#!/bin/bash
case "$1" in
    doctor) if [[ -e "$RTM.update" ]]; then printf 'ok\tmenu plugin\ttuidev 9.9.9s, at ~/p\t\n'
            else printf 'warn\tmenu plugin\tinstalled from tuidev 3.0.0, older than the tuidev installed now\ttuidev update --configs\n'; fi ;;
esac
exit 0
EOF
chmod +x "$tmp/dr2/agents"
rt_fixture monitoring; echo 9.9.9 > "$HS/version"; rm -f "$RT.update"
find "$CU/scripts/migrations" -maxdepth 1 -name '[0-9]*_*.sh' -exec basename {} .sh \; > "$HS/migrations"
out="$(HC="$CU/scripts/health_check.sh" PRE="$tmp/dr2" hc)"; has "⚠ menu plugin: installed from tuidev 3.0.0, older than the tuidev installed now (fix: tuidev update --configs)"
out="$(HC="$CU/scripts/health_check.sh" PRE="$tmp/dr2" hc --fix --dry-run)"; [[ ! -e "$RT.update" ]] || fail "--fix --dry-run ran update.sh for the doctor's row"
out="$(HC="$CU/scripts/health_check.sh" PRE="$tmp/dr2" hc --fix)"
[[ "$(cat "$RT.update" 2>/dev/null)" == "update.sh --configs --yes --no-check from_check=1 configs_only=1 lock=free stdin=closed" ]] || fail "the doctor's configs row: $(cat "$RT.update" 2>&1)"
has "✓ menu plugin: tuidev 9.9.9s, at ~/p"; hasnt "⚠ menu plugin"
pass "a doctor row whose repair is tuidev update --configs: --fix runs it once, then asks the doctor again"

# 6b. An account with no desktop login (SSH only, macOS): the LaunchAgents
# wait for the next login, and so do the sampler and the guard doctor finds
# not running: skipped with the reason, never a failure.
for l in sample memguard link; do printf '<plist/>\n' > "$H/Library/LaunchAgents/dev.tuidev.$l.plist"; done
out="$(NOGUI=1 PRE="$tmp/dr" hc)"
has "ℹ dev.tuidev.sample loaded: skipped: no desktop login for this account (SSH?): launchd loads it at your next login"
has "ℹ memory guard: skipped: no desktop login for this account (SSH?): launchd starts it at your next login"
hasnt "✗ memory guard"; hasnt "Bad request"; has "Runtime failed:    0"; has "rc=0" "no desktop login is not a failure"
out="$(NOGUI=125 PRE="$tmp/dr" hc)"
has "ℹ dev.tuidev.sample loaded: skipped: no desktop login for this account (SSH?): launchd loads it at your next login" "launchd's error 125 is the same answer"
hasnt "✗ memory guard"; hasnt "launchctl print said"; has "Runtime failed:    0"; has "rc=0" "error 125: no desktop login is not a failure"
out="$(PRE="$tmp/dr" hc)"; has "✗ memory guard: installed, but no guard runs" "with a desktop login the guard's failure stays"
pass "no desktop login: LaunchAgents and the doctor's sampler and guard are skipped with the reason, never failed"

# 6c. Built-in groups the profile does not require and the install never
# chose: one not-applicable line each (out of --brief), never a warning per
# tool; a group the install chose is checked as optional.
rt_fixture ""
out="$(hc)"
for g in remote sandbox ui extras; do has "ℹ $g: not applicable here (not part of this install: tuidev install --$g adds it)"; done
hasnt "mosh on PATH"; hasnt "sbx wrapper on PATH"; hasnt "Rectangle.app"; hasnt "Extras (optional"
has "Not applicable:    4 (not counted)"; has "rc=0"
out="$(hc --brief)"; hasnt "not applicable here" "--brief lists only what needs you"
printf 'profile=minimal\ncore=true\nremote=true\nsandbox=false\nui=false\nextras=false\nextra_packs=\nrepo=%s\n' "$REPO" > "$HS/profile"
out="$(hc)"; has "mosh on PATH" "a group the install chose is checked"; hasnt "ℹ remote: not applicable"
out="$(FAKE_OS=Linux hc)"; has "ℹ ui: not applicable here (macOS only)"; has "ℹ sandbox: not applicable here (macOS only)"; hasnt "tuidev install --ui"
rm "$HS/profile"; out="$(hc)"; has "mosh on PATH" "with no install recorded every group is checked"; hasnt "not applicable here"
pass "groups outside the install are one not-applicable line each, counted apart; chosen ones are checked"

# 7. A terminal-notifier that is installed and fails, as notify.sh recorded
# it ($TUIDEV_STATE_DIR/run/notifier.fail): a warning with what it said and
# what to try. Only the record is read: the stub is never run.
rt_fixture ""
mkdir -p "$HS/run" "$tmp/tnb"; NF="$HS/run/notifier.fail"; TNB="$tmp/tnb/terminal-notifier"
printf '#!/bin/sh\necho posted >> "%s"\n' "$tmp/tn.calls" > "$TNB"; chmod +x "$TNB"
# nfail AGE STATUS STDERR STDOUT — the record of a failure AGE seconds ago.
nfail() { printf '%s\t%s\t%s\t%s\n' "$(( $(date +%s) - $1 ))" "$2" "$3" "$4" > "$NF"; }
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; hasnt "terminal-notifier" "no failure on record"; has "rc=0"
# As terminal-notifier 3.1.0 answers when macOS has its notifications off.
nfail 7300 3 - "Notifications are turned off for this application."
before="$(cksum "$NF")"
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"
has "⚠ terminal-notifier can't post banners: macOS has its notifications turned off (exit 3, 2 h ago), so a notification is osascript's banner"
has "(fix: System Settings > Notifications > terminal-notifier > Allow notifications; if it is not listed there: brew reinstall terminal-notifier, then let one banner fire so macOS asks)"
hasnt "tccutil" "a reset that macOS refuses"; has "Runtime failed:    0"; has "rc=0" "a failing terminal-notifier is a warning"
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc --brief)"; has "⚠ terminal-notifier can't post banners" "--brief keeps the warning"
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc --fix)"; has "⚠ terminal-notifier can't post banners" "--fix has nothing to repair it with"
[[ "$(cksum "$NF")" == "$before" && ! -e "$tmp/tn.calls" ]] || fail "the check changed the record, or ran terminal-notifier (a banner)"
# Any other failure: what it said (stderr, then stdout), and the general fix.
nfail 90 1 "sandbox failed: Operation not permitted" "Connection invalid"
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"
has "⚠ terminal-notifier failed when notify.sh last called it (exit 1, 1 min ago: sandbox failed: Operation not permitted; Connection invalid), so a notification"
has "(fix: allow notifications for terminal-notifier in System Settings > Notifications, or brew reinstall terminal-notifier)"
nfail 200000 70 - -
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; has "⚠ terminal-notifier failed when notify.sh last called it (exit 70, 2 d ago), so a notification"
printf '%s\t1\tbad\033[31mred %s\t-\n' "$(date +%s)" "$(printf 'x%.0s' $(seq 1 300))" > "$NF"
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; has "0 min ago: bad [31mred xxx"; hasnt "$(printf 'x%.0s' $(seq 1 157))" "a long line is cut"
pass "a terminal-notifier that fails when notify.sh calls it: a warning with its exit status, what it said and the fix; read-only, no banner"

# Not this probe's: a record older than 7 days (or unreadable as one), no
# terminal-notifier (the monitoring pack's line says so), Linux.
nfail $(( 8 * 86400 )) 3 - "Notifications are turned off for this application."
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; hasnt "terminal-notifier" "a failure 8 days ago"
nfail -600 3 - "Notifications are turned off for this application."
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; hasnt "terminal-notifier" "a failure dated in the future"
for bad in "" "garbage" $'soon\t3\t-\t-' "$(date +%s)"$'\tx\t-\t-'; do
    printf '%s\n' "$bad" > "$NF"
    out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; hasnt "terminal-notifier" "a record that is not one: '$bad'"; has "rc=0"
done
nfail 60 3 - "Notifications are turned off for this application."
out="$(TUIDEV_TERMINAL_NOTIFIER="" hc)"; hasnt "terminal-notifier" "none installed: not a failing one"
out="$(TUIDEV_TERMINAL_NOTIFIER="$tmp/tnb/gone" hc)"; hasnt "terminal-notifier" "the one named is not there"
out="$(FAKE_OS=Linux TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; hasnt "terminal-notifier" "Linux has no terminal-notifier to fail"
out="$(TUIDEV_TERMINAL_NOTIFIER="$TNB" hc)"; has "⚠ terminal-notifier can't post banners" "the same record, on macOS with one installed"
pass "no warning for a record older than 7 days or malformed, without terminal-notifier, or on Linux"

# --- Fix lines under failed checks -------------------------------------------------------
# Output is "<mark> name (optional|required)" then "<mark> Fix: TEXT" directly below.
fx() { ( FIX_SEEN=$'\n' REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0; "$@" 2>&1 || true ) | tee -a "$FIXES"; }
line() { printf '%s\n' "$1" | sed -n "${2}p"; }
out="$(fx check_optional "thing on PATH" "false" "tuidev install --pack thing")"
[[ "$(line "$out" 1)" == *"thing on PATH (optional)" && "$(line "$out" 2)" == *"Fix: tuidev install --pack thing" ]] \
    || fail "a failed optional check prints its Fix line right under it: $out"
out="$(fx check_required "thing on PATH" "false" "tuidev install --core")"
[[ "$(line "$out" 1)" == *"thing on PATH (required)" && "$(line "$out" 2)" == *"Fix: tuidev install --core" ]] \
    || fail "a failed required check prints its Fix line right under it: $out"
out="$(fx check_optional "thing" "false")"
[[ "$out" != *"Fix:"* && "$(printf '%s\n' "$out" | wc -l)" -eq 1 ]] || fail "a two-argument call prints no Fix: $out"
out="$(fx check_required "thing" "true" "tuidev install --core")"; [[ "$out" != *"Fix:"* ]] || fail "a passing check prints no Fix: $out"
out="$(fx check_optional "thing" "true" "tuidev install --core")"; [[ "$out" != *"Fix:"* ]] || fail "a passing optional check prints no Fix: $out"
out="$( ( FIX_SEEN=$'\n' BRIEF=true REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0; check_optional "thing" "false" "do it"; check_optional "ok" "true" "do it" ) 2>&1 )"
[[ "$(line "$out" 2)" == *"Fix: do it" && "$(printf '%s\n' "$out" | wc -l)" -eq 2 ]] || fail "--brief keeps the Fix under a failure and prints nothing for a pass: $out"
out="$(fx check_optional "thing" "false" "tuidev install --pack thing" "why it helps")"
[[ "$(line "$out" 3)" == "ℹ      why it helps" ]] || fail "a note goes on its own line, under the command: $out"
pass "check_required and check_optional print a Fix line under a failure only"

# A section prints a given Fix once: the first failure carries it, the rest
# keep their own lines; counts are unchanged. A new section prints it again.
for brief in false true; do
    # shellcheck disable=SC2034  # read by print_fix
    out="$( ( BRIEF=$brief FIX_SEEN=$'\n' REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0
              section "One"; check_required "a" false "tuidev install --core"; check_required "b" false "tuidev install --core"
              check_optional "c" false "tuidev install --core"; check_optional "d" false "tuidev install --extras"
              section "Two"; check_optional "e" false "tuidev install --core"
              echo "req=$REQ_FAIL opt=$OPT_WARN" ) 2>&1 )"
    [[ "$(grep -c 'Fix: tuidev install --core' <<< "$out")" == 2 && "$(grep -c 'Fix: tuidev install --extras' <<< "$out")" == 1 ]] \
        || fail "--brief=$brief: one Fix per section: $out"
    [[ "$(grep -c '^✗ [ab] (required)' <<< "$out")" == 2 && "$(grep -c '^⚠ [cde] (optional)' <<< "$out")" == 3 && "$out" == *"req=2 opt=3" ]] \
        || fail "--brief=$brief: every failure keeps its line and its count: $out"
    [[ "$(line "$out" "$(grep -n '^✗ a' <<< "$out" | cut -d: -f1 | awk '{ print $1 + 1 }')")" == "ℹ Fix: tuidev install --core" ]] \
        || fail "--brief=$brief: the first failure carries the Fix: $out"
done
pass "a Fix is printed once a section (full and --brief), under the first failure that needs it; counts unchanged"

# The remote section: the Linux Tailscale wording matches remote.sh's; macOS re-runs the installer.
body="$(sed -n '/^check_remote() {/,/^}/p' "$LIB_DIR/../health_check.sh")"; eval "$body"
rem() { ( PATH="$STUBS:/usr/bin:/bin" TUIDEV_OS="$1" BRIEF=false REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0; check_remote optional 2>&1 || true ) | tee -a "$FIXES"; }
out="$(rem Linux)"
[[ "$out" == *"tailscale on PATH (optional)"$'\n'"ℹ Tailscale on Linux: install it with its official installer, https://tailscale.com/download/linux"* ]] || fail "Linux Tailscale: $out"
[[ "$(grep -c 'Fix:' <<< "$out")" == 1 ]] || fail "Linux Tailscale is a pointer, not a Fix line: $out"
grep -q 'https://tailscale.com/download/linux' "$LIB_DIR/../install/remote.sh" || fail "remote.sh no longer prints the Linux Tailscale link the check names"
[[ "$out" == *"mosh on PATH (optional)"*"Fix: tuidev install --remote"* ]] || fail "mosh fix: $out"
out="$(rem Darwin)"
[[ "$out" == *"Tailscale installed (optional)"*"Fix: tuidev install --remote"* && "$out" != *"tailscale.com"* ]] || fail "macOS Tailscale fix: $out"
pass "remote: Linux names the official Tailscale page, macOS and mosh re-run the remote pack"

# The packs loop: a generic fix, except cooling (prints its own) and herdr (its own section).
body="$(sed -n '/^check_packs() {/,/^}/p' "$LIB_DIR/../health_check.sh")"; eval "$body"
body="$(sed -n '/^check_cooling_daemon() {/,/^}/p' "$LIB_DIR/../health_check.sh")"; eval "$body"
# shellcheck disable=SC2329  # called by check_packs
tuidev_extra_packs() { printf '%s\n' tmux cooling herdr; }
# shellcheck disable=SC2329
pack_check() { return 1; }
# shellcheck disable=SC2329
pack_call() { return 1; }
# shellcheck disable=SC2034  # read by check_packs
packs() { ( PATH="$STUBS:/usr/bin:/bin" TUIDEV_OS=Linux BRIEF=false PROFILE=full REQ_PASS=0 REQ_FAIL=0 OPT_WARN=0; check_packs 2>&1 || true ) | tee -a "$FIXES"; }
out="$(packs)"
[[ "$out" == *"pack: tmux (optional)"*"Fix: tuidev install --pack tmux"* ]] || fail "a failed pack names its fix: $out"
[[ "$out" == *"pack: cooling (optional)"*"Fix: tuidev install --pack cooling"* && "$out" != *"older than this tuidev"* ]] || fail "cooling without its daemon: its Fix: $out"
[[ "$out" == *"pack: herdr (optional)"* && "$out" != *"--pack herdr"* ]] || fail "herdr gets no generic Fix: $out"
pack_call() { return 0; }   # the daemon is outdated: cooling's own line
out="$(packs)"
[[ "$(printf '%s\n' "$out" | grep -c 'Fix: tuidev install --pack cooling')" -eq 1 && "$out" == *"ℹ      the fan daemon is older than this tuidev"* ]] || fail "cooling prints exactly one Fix line, and why: $out"
# shellcheck disable=SC2329  # called by check_packs
pack_check() { [[ "$1" != cooling ]] && return 1; return 0; }
out="$(packs)"; [[ "$out" != *"--pack cooling"* ]] || fail "a cooling pack that passes prints a Fix: $out"
pack_check() { return 1; }
pass "packs: a generic fix per pack; cooling its own, with why when outdated; herdr none"

# 8. The herdr pack: why herdr is not usable, and the palette key. A stand-in
# herdr answers `plugin list` as FAKE_PLUGIN says (linked, disabled, none,
# denied: an agent's sandbox, old: no plugin command); Ghostty's config is
# always written on macOS, so no answer depends on the apps installed here.
packs_part() { printf '%s\n' "$out" | sed -n '/Packs/,/Runtime/p'; }
hp() { [[ "$out" == *"$1"* ]] || fail "${2:-expected}: no '$1' in: $(packs_part)"; }
hpnt() { [[ "$(packs_part)" != *"$1"* ]] || fail "${2:-unexpected}: '$1' in: $(packs_part)"; }
fake_herdr() {  # fake_herdr DIR
    mkdir -p "$1"
    cat > "$1/herdr" <<'EOF'
#!/bin/bash
case "$1 $2" in
    "plugin list")
        case "${FAKE_PLUGIN:-linked}" in
            linked)   echo "1 plugin installed:"; echo "- tuidev.link (tuidev link) enabled [local:/x/tuidev-link]" ;;
            disabled) echo "1 plugin installed:"; echo "- tuidev.link (tuidev link) disabled [local:/x/tuidev-link]" ;;
            none)     echo "0 plugins installed" ;;
            denied)   echo 'Error: Os { code: 1, kind: PermissionDenied, message: "Operation not permitted" }' >&2; exit 1 ;;
            old)      echo "error: unrecognized subcommand 'plugin'" >&2; exit 2 ;;
        esac ;;
    "--version "*) echo "herdr 0.1.0" ;;
esac
exit 0
EOF
    chmod +x "$1/herdr"
}
herdr_keys() {  # the tuidev-keys block, as the pack writes it
    mkdir -p "$H/.config/herdr"
    { printf '[ui]\nstatus_indicators = "symbols"\n\n'; tuidev_block_begin tuidev-keys; echo
      cat "$REPO/configs/herdr/keys.toml"; tuidev_block_end tuidev-keys; echo; } > "$H/.config/herdr/config.toml"
}
ghostty_conf() {  # ghostty_conf LINE... — ~/.config/ghostty/config
    mkdir -p "$H/.config/ghostty"; printf '%s\n' "$@" > "$H/.config/ghostty/config"
}
BIND='keybind = cmd+p=text:\x02a'
MG='# >>> tuidev managed (tuidev-ghostty) >>>'  # the ui pack's block: tuidev manages this config

# Not installed: the pack's line, then why and what to run.
rt_fixture herdr; ghostty_conf "$BIND"
out="$(hc)"
hp "⚠ pack: herdr (optional)"
hp "herdr is not installed (none on PATH, none at ~/.local/bin/herdr)"
hp "Fix: tuidev install --pack herdr"$'\n'"ℹ      it downloads Herdr's release binary"
hpnt "Herdr palette" "no herdr: nothing to ask about the palette"; has "rc=0"

# Installed where PATH doesn't look (HERDR_INSTALL_DIR elsewhere): said so,
# with the PATH line, and the palette is still checked through that binary.
fake_herdr "$H/opt/herdr-bin"; herdr_keys
out="$(HID="$H/opt/herdr-bin" hc)"
hp "⚠ pack: herdr (optional)"
hp "herdr is installed at ~/opt/herdr-bin/herdr, but ~/opt/herdr-bin is not on this shell's PATH"
hp 'Fix: export PATH="$HOME/opt/herdr-bin:$PATH"'
hp "ℹ      add that line to your shell's startup file to keep it"
hpnt "a new terminal finds it" "a HERDR_INSTALL_DIR of your own is not what tuidev's .zshrc adds"
hpnt "herdr is not installed" "installed off PATH is not 'not installed'"
hp "✓ Herdr palette: prefix+a (tuidev.link linked, its keys in ~/.config/herdr/config.toml)"
rm -rf "${H:?}/opt"
# The release binary in ~/.local/bin, which tuidev's ~/.zshrc block puts on
# PATH: a new terminal finds it, and there is no Fix line to paste.
fake_herdr "$H/.local/bin"; herdr_keys
{ tuidev_block_begin tuidev-zshrc; echo; grep -v '^#' "$REPO/configs/zsh/.zshrc"; tuidev_block_end tuidev-zshrc; echo; } > "$H/.zshrc"
out="$(NOLB=1 hc)"
hp "herdr is installed at ~/.local/bin/herdr, but ~/.local/bin is not on this shell's PATH"
hp "a new terminal finds it: tuidev's ~/.zshrc block puts ~/.local/bin on PATH"
hpnt 'Fix: export PATH="$HOME/.local/bin' "a new terminal is the fix"
rm -f "$H/.zshrc" "$H/.local/bin/herdr"
pass "herdr: not installed and installed off PATH are told apart, each with its Fix"

# Healthy: linked, keys block, Ghostty's bind; no warning, no Fix.
fake_herdr "$H/.local/bin"
out="$(hc)"
hp "✓ pack: herdr"; hp "✓ Herdr palette: prefix+a"; hp "✓ Ghostty: Cmd+P sends prefix+a (the palette, in Herdr)"
hpnt "⚠ Herdr palette" "a healthy palette warns"; hpnt "Fix: tuidev install --pack herdr"; hpnt "⚠ Ghostty"
[[ "$(packs_part | grep -c '⚠')" == 0 ]] || fail "a healthy herdr pack warns: $(packs_part)"; has "rc=0"
owarn() { sed -n 's/.*Optional warnings: *\([0-9]*\).*/\1/p' <<< "$out"; }
base="$(owarn)"
out="$(hc --brief)"; hpnt "✓ Herdr palette" "--brief hides passing lines"; hpnt "Ghostty: Cmd+P"

# The plugin not linked, disabled, or herdr too old: each warns with its Fix.
out="$(FAKE_PLUGIN=none hc)"
hp "⚠ Herdr palette: the tuidev.link plugin is not linked, so prefix+a (ctrl+b a) does nothing"
hp "Fix: tuidev install --pack herdr"$'\n'"ℹ      from a normal pane, not a tuidev popup (prefix+a, prefix+u): it links tuidev.link, then binds its key"
[[ "$(owarn)" == $((base + 1)) ]] || fail "an unlinked plugin should be one optional warning: $(owarn) vs $base"; has "rc=0" "the palette is an optional warning"
out="$(FAKE_PLUGIN=disabled hc)"
hp "⚠ Herdr palette: the tuidev.link plugin is disabled"; hp "Fix: herdr plugin enable tuidev.link"
out="$(FAKE_PLUGIN=old hc)"
hp "⚠ Herdr palette: this herdr (herdr 0.1.0) has no plugin command"; hp "Fix: tuidev update --packages && tuidev install --pack herdr"
# One installed another way: updated that way; tuidev update does nothing for it.
mv "$H/.local/bin/herdr" "$tmp/otherherdr"; mkdir -p "$tmp/other"; mv "$tmp/otherherdr" "$tmp/other/herdr"
out="$(FAKE_PLUGIN=old PRE="$tmp/other" hc)"
hp "this herdr ($tmp/other/herdr) was installed another way: update it the way it was installed, then run: tuidev install --pack herdr"
hpnt "tuidev update --packages" "an update that does nothing for a herdr installed another way"
mv "$tmp/other/herdr" "$H/.local/bin/herdr"
# An agent's sandbox: herdr can't be asked, so the plugin is skipped, not warned.
out="$(FAKE_PLUGIN=denied hc)"
hp "Herdr palette: tuidev.link plugin: skipped: herdr plugin list failed: Error: Os { code: 1, kind: PermissionDenied"
hpnt "⚠ Herdr palette" "a sandbox's refusal is not a missing plugin"
hp "✓ Herdr palette: prefix+a (its keys in ~/.config/herdr/config.toml)" "a skipped plugin is not claimed linked"
pass "herdr palette: plugin not linked, disabled or unsupported warns with its Fix; a refusal (sandbox) is a skip"

# The keys block missing (one Fix, not two, beside an unlinked plugin), or
# your own prefix+a outside it.
rm "$H/.config/herdr/config.toml"
out="$(hc)"
hp "⚠ Herdr palette: Herdr has no prefix+a (ctrl+b a) palette key in ~/.config/herdr/config.toml"
hp "Fix: tuidev install --pack herdr"
out="$(FAKE_PLUGIN=none hc)"
[[ "$(grep -c 'Fix: tuidev install --pack herdr' <<< "$out")" == 1 ]] || fail "the same Fix twice: $(packs_part)"
hp "⚠ Herdr palette: Herdr has no prefix+a palette key" "ctrl+b a is spelled out once"
hpnt "(in Herdr, prefix+a still opens it)" "prefix+a does nothing here"
herdr_keys; printf '\n[[keys.command]]\nkey = "prefix+a"\ntype = "plugin_action"\ncommand = "mine.thing"\n' >> "$H/.config/herdr/config.toml"
out="$(hc)"
hp "⚠ Herdr palette: ~/.config/herdr/config.toml binds prefix+a (ctrl+b a) to something of yours, outside tuidev's keys, and yours wins"
hp "ℹ Remove your prefix+a binding from ~/.config/herdr/config.toml (or point it at tuidev.link.palette), then run: herdr server reload-config"
hpnt "Fix: remove" "an instruction is not a Fix line"
herdr_keys; printf '\n[[keys.command]]\nkey = "prefix+b"  # mine\ncommand = "mine.thing"\n' >> "$H/.config/herdr/config.toml"
out="$(hc)"; hpnt "⚠ Herdr palette" "another key of yours is not prefix+a"
herdr_keys
pass "herdr palette: a missing keys block, or your own prefix+a outside it, warns with its Fix"

# Ghostty (macOS): no Cmd+P bind warns; a bind of your own after tuidev's is
# a note; a later `keybind = clear` drops it. Linux: no Ghostty line at all.
ghostty_conf 'font-size = 14'
# A Ghostty config tuidev does not manage (no tuidev-ghostty block): the
# herdr pack writes no key there, so a note.
out="$(hc)"
hp "ℹ Ghostty: Cmd+P is not the palette here; the herdr pack binds it only in a Ghostty config tuidev manages, which the ui pack writes (tuidev install --ui)"
hpnt "⚠ Ghostty" "not tuidev's Ghostty config: nothing the pack would fix"
ghostty_conf "$MG" 'font-size = 14'
out="$(hc)"
hp "⚠ Ghostty: no Cmd+P for the palette in ~/.config/ghostty/config (in Herdr, prefix+a still opens it)"
hp "Fix: tuidev install --pack herdr"$'\n'"ℹ      then reload Ghostty's config: Cmd+Shift+, in Ghostty"
out="$(FAKE_PLUGIN=none hc)"
hp "⚠ Ghostty: no Cmd+P for the palette in ~/.config/ghostty/config"; hpnt "prefix+a still opens it" "after prefix+a does nothing"
ghostty_conf "$BIND" 'keybind = cmd+p=unbind'
out="$(hc)"; hp "ℹ Ghostty: your config binds Cmd+P itself (cmd+p=unbind)"; hpnt "⚠ Ghostty"
ghostty_conf 'keybind = super+p=new_tab' "$BIND"
out="$(hc)"; hp "✓ Ghostty: Cmd+P sends prefix+a" "tuidev's bind after one of yours wins"
ghostty_conf "$MG" "$BIND" 'keybind = clear'
out="$(hc)"; hp "⚠ Ghostty: no Cmd+P for the palette" "keybind = clear drops the bind"
# With the pack's block in place, the pack has nothing more to write: a note.
ghostty_conf "$MG" '# >>> tuidev managed (tuidev-ghostty-herdr) >>>' "$BIND" 'keybind = clear'
out="$(hc)"; hp "ℹ Ghostty: a keybind = clear of yours after tuidev's block drops Cmd+P"; hpnt "⚠ Ghostty"
# What the pack takes as a Cmd+P of yours (and so leaves its block out) is a note here too.
ghostty_conf "$MG" 'keybind = cmd+key_p=unbind'
out="$(hc)"; hp "ℹ Ghostty: your config binds Cmd+P itself"; hpnt "⚠ Ghostty" "cmd+key_p is Cmd+P"
ghostty_conf "$MG" 'keybind = cmd+p>x=new_tab'
out="$(hc)"; hp "ℹ Ghostty: your config binds Cmd+P itself"; hpnt "⚠ Ghostty" "a sequence from Cmd+P is yours"
# A read-only config: the pack would leave it, so no Fix that changes nothing.
ghostty_conf "$MG" 'font-size = 14'; chmod a-w "$H/.config/ghostty/config"
out="$(hc)"; hp "is read-only, so tuidev leaves it as it is: make it writable, then run tuidev install --pack herdr"; hpnt "Fix: tuidev install --pack herdr"$'\n'"ℹ      then reload"
chmod u+w "$H/.config/ghostty/config"
out="$(FAKE_OS=Linux hc)"; hpnt "Ghostty" "Linux has no Cmd key"; hp "✓ Herdr palette: prefix+a"
ghostty_conf "$BIND"
pass "Ghostty's Cmd+P: present passes, missing warns with its Fix, yours is a note; nothing on Linux"

# Another herdr first on PATH: warned, with the PATH line.
fake_herdr "$tmp/brewish"
out="$(PRE="$tmp/brewish" hc)"
hp "⚠ herdr: PATH finds $tmp/brewish/herdr before tuidev's ~/.local/bin/herdr"
hp 'Fix: export PATH="$HOME/.local/bin:$PATH"'
out="$(hc)"; hpnt "PATH finds" "the release binary first on PATH"
rm -rf "$tmp/brewish"
pass "herdr: another herdr first on PATH warns with the PATH line"

# tuidev off PATH: the Fix that makes it runnable comes first, before any Fix
# that starts with tuidev; it names this checkout when tuidev is gone.
rt_fixture ""; rm "$H/.local/bin/tuidev"
out="$(PRE="" hc --brief)"
has "ℹ tuidev on PATH: ~/.local/bin/tuidev is gone; Runtime below reports it, with the fix"
has "✗ tuidev: ~/.local/bin/tuidev is not installed"
has "Fix: $(printf '%q' "$REPO/scripts/update.sh") --configs && export PATH=\"\$HOME/.local/bin:\$PATH\""
[[ "$(grep -n 'Fix: ' <<< "$out" | head -n 1)" == *"update.sh"* ]] || fail "the Fix that brings tuidev back is not the first: $out"
# In ~/.local/bin, which this shell's PATH lacks: the PATH line comes first.
rt_fixture ""
out="$(NOLB=1 hc --brief)"
[[ "$(grep -m1 'Fix: ' <<< "$out")" == 'ℹ Fix: export PATH="$HOME/.local/bin:$PATH"' ]] || fail "tuidev off PATH: the PATH line is not the first Fix: $out"
has "tuidev is in ~/.local/bin, which this shell's PATH lacks; add that line to your shell's startup file to keep it"
pass "tuidev not on PATH: the command that brings it back comes first"

# A bare machine (no core tools) in --brief: each Fix once a section, every
# failure kept, the same counts and exit as before.
rt_fixture ""
bare="$tmp/bare"; mkdir -p "$bare"
for b in bash sh cat sed awk grep find env mkdir rm cp chmod ls uname id dirname basename head tail tr wc cut sort date stat cksum mktemp ps od printf readlink; do
    p="$(PATH="$SYS" command -v "$b" 2>/dev/null)" && ln -sf "$p" "$bare/$b"
done
ln -sf "$RS/zsh" "$bare/zsh"; ln -sf "$RS/uname" "$bare/uname"
out="$(env -i HOME="$H" TUIDEV_STATE_DIR="$HS" TUIDEV_NO_COLOR=1 PATH="$bare:$H/.local/bin" FAKE_OS=Darwin "$BASH" "$HC" --profile minimal --brief 2>&1; echo "rc=$?")"
cat <<< "$out" >> "$FIXES"
n_core="$(grep -c 'on PATH (required)' <<< "$out")"
[[ "$n_core" -ge 10 && "$(grep -c 'Fix: tuidev install --core' <<< "$out")" == 1 ]] || fail "--brief on a bare machine repeats the core Fix ($n_core failures): $out"
[[ "$(grep -c 'Fix: tuidev install --extras' <<< "$out")" -le 1 ]] || fail "--brief repeats the extras Fix: $out"
has "Required failed:   $n_core"; has "rc=1"
# Linux without Homebrew: a core tool the distribution may not package is
# optional, and tuidev install --core can't install it: its install page.
out="$(env -i HOME="$H" TUIDEV_STATE_DIR="$HS" TUIDEV_NO_COLOR=1 PATH="$bare:$H/.local/bin" FAKE_OS=Linux "$BASH" "$HC" --profile minimal --brief 2>&1; echo "rc=$?")"
cat <<< "$out" >> "$FIXES"
has "⚠ eza on PATH (optional)"$'\n'"ℹ eza: your distribution may not package it; its own install page: https://"
has "✗ bat on PATH (required)"$'\n'"ℹ Fix: tuidev install --core"
pass "--brief on a bare machine: each Fix once a section, every failure line and count kept; Linux points at the pages of what the distro may lack"

# Lid sleep left disabled (macOS): the pmset command, and the other way on a
# line of its own.
mkdir -p "$tmp/pm"; printf '#!/bin/sh\nprintf " SleepDisabled\t\t1\\n"\n' > "$tmp/pm/pmset"; chmod +x "$tmp/pm/pmset"
out="$(PRE="$tmp/pm" hc)"
has "Lid sleep is disabled and nothing will restore it"
has "ℹ Fix: sudo pmset -a disablesleep 0"$'\n'"ℹ      or: agents awake restore"
rm -rf "$tmp/pm"
pass "lid sleep left disabled: the pmset Fix, with agents awake restore on its own line"

# Every Fix line any run above printed: one command line that runs as printed
# (bash parses it), with no prose after it.
n=0
while IFS= read -r text; do
    n=$((n + 1))
    bash -n -c "$text" 2>/dev/null || fail "a Fix line is not a command line: $text"
    [[ "$text" != *")" && "$text" != *"   ("* && "$text" != *", then "* ]] || fail "a Fix line carries prose: $text"
done < <(sed -n 's/^ℹ Fix: //p' "$FIXES" | LC_ALL=C sort -u)
[[ $n -ge 10 ]] || fail "too few Fix lines judged ($n): the collection broke"
pass "every Fix line ($n kinds) is one command line that runs as printed"

# Non-core custom install (core=false): no required core/shell/compaudit/prompt checks.
rt_fixture ""
cat > "$HS/profile" <<EOF
profile=custom
core=false
remote=false
sandbox=false
ui=false
extras=false
extra_packs=
installed_at=2026-01-01T00:00:00Z
repo=$REPO
EOF
bare_nc="$tmp/bare_nc"; mkdir -p "$bare_nc"
for b in bash sh cat sed awk grep find env mkdir rm cp chmod ls uname id dirname basename head tail tr wc cut sort date stat cksum mktemp ps od printf readlink; do
    p="$(PATH="$SYS" command -v "$b" 2>/dev/null)" && ln -sf "$p" "$bare_nc/$b"
done
ln -sf "$RS/uname" "$bare_nc/uname"
out="$(env -i HOME="$H" TUIDEV_STATE_DIR="$HS" TUIDEV_NO_COLOR=1 PATH="$bare_nc:$H/.local/bin" FAKE_OS=Darwin "$BASH" "$HC" 2>&1; echo "rc=$?")"
has "Base (non-core install)"
has "core shell/CLI probes: not applicable here"
has "shell startup clash/compinit probes: not applicable here"
has "prompt/starship/tuidev-sh probes: not applicable here"
has "Required failed:   0"
[[ "$out" != *"compaudit"* && "$out" != *"zsh on PATH (required)"* ]] || fail "non-core install ran core/shell checks: $out"
rm -rf "$bare_nc"
pass "non-core custom install (core=false) skips core/shell/compaudit/prompt probes"

echo
echo "All health check tests passed."
