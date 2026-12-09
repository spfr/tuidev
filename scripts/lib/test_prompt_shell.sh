#!/bin/bash
# scripts/lib/test_prompt_shell.sh - the prompt's shell link and its checks:
# tuidev_install_prompt_shell (config_write.sh), ~/.local/bin/tuidev-sh to
# dash where it runs, else /bin/sh; and tuidev check's prompt rows
# (health_check.sh: probe_starship_version, probe_prompt_shell,
# probe_prompt_marks), against a stub starship and, where it is installed,
# the real one with the shipped config.
# Run directly: bash scripts/lib/test_prompt_shell.sh
# Exit code: 0 on success, non-zero on failure. Fixtures in a temp HOME.

set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$LIB_DIR/../.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"; tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

REAL_STARSHIP="$(command -v starship 2>/dev/null || true)"
export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1 DRY_RUN=false
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME/.config" "$TUIDEV_STATE_DIR"
# The probes' PATH: only the tools they run, so a starship of the system's
# (a Linux image has one in /usr/bin) never stands in for the stub's.
SYS_PATH="$tmp/sysbin"; mkdir -p "$SYS_PATH"
for c in sh bash env grep head readlink mktemp rm cat ln; do
    c_path="$(PATH=/usr/bin:/bin:/usr/sbin:/sbin command -v "$c")" || fail "no $c here"
    ln -s "$c_path" "$SYS_PATH/$c"
done

# shellcheck source=ui.sh disable=SC1091
. "$LIB_DIR/ui.sh"
# shellcheck source=config_write.sh disable=SC1091
. "$LIB_DIR/config_write.sh"
# shellcheck source=manifest.sh disable=SC1091
. "$LIB_DIR/manifest.sh"
for f in _p prompt_ours probe_starship_version probe_prompt_shell probe_prompt_marks path_owner; do
    body="$(sed -n "/^$f() [{]/,/^[}]/p" "$LIB_DIR/../health_check.sh")"   # in a variable first: bash 3.2
    [[ -n "$body" ]] || body="$(grep "^$f() {" "$LIB_DIR/../health_check.sh")"
    [[ -n "$body" ]] || fail "no $f in health_check.sh"
    eval "$body"
done
eval "$(grep '^TUIDEV_STARSHIP_MIN=' "$LIB_DIR/../health_check.sh")"
[[ -n "$TUIDEV_STARSHIP_MIN" ]] || fail "no TUIDEV_STARSHIP_MIN in health_check.sh"

LINK="$HOME/.local/bin/tuidev-sh"
# dash's stand-in at one path, as /bin/dash is: there and working, gone, or failing.
FAKEDASH="$tmp/dash"; export _TUIDEV_DASH="$FAKEDASH"
dash_ok()   { printf '#!/bin/sh\nexec /bin/sh "$@"\n' > "$FAKEDASH"; chmod +x "$FAKEDASH"; }
dash_gone() { rm -f "$FAKEDASH"; }
dash_bad()  { printf '#!/bin/sh\nexit 1\n' > "$FAKEDASH"; chmod +x "$FAKEDASH"; }
dash_ok
# /bin/sh's: a shell that runs under any name, or a multi-call binary that
# takes its job from the name it is run by, as busybox (Alpine's /bin/sh) does.
FAKESH="$tmp/sh"; export _TUIDEV_SH="$FAKESH"
sh_ok()        { printf '#!/bin/sh\nexec /bin/sh "$@"\n' > "$FAKESH"; chmod +x "$FAKESH"; }
# shellcheck disable=SC2016  # the stand-in's own $0 and $@
sh_multicall() { printf '#!/bin/sh\ncase ${0##*/} in sh) exec /bin/sh "$@" ;; esac\necho "$0: applet not found" >&2; exit 127\n' > "$FAKESH"; chmod +x "$FAKESH"; }
sh_ok

# --- tuidev_install_prompt_shell ---------------------------------------------
# shellcheck disable=SC2034  # read by manifest.sh
TUIDEV_MANIFEST_ENABLED=1
tuidev_install_prompt_shell >/dev/null
[[ -L "$LINK" && "$(readlink "$LINK")" == "$FAKEDASH" ]] || fail "dash there: link is $(readlink "$LINK" 2>&1)"
grep -qxF "file $LINK" "$TUIDEV_MANIFEST_FILE" || fail "the link is not recorded in the manifest"
out="$(tuidev_install_prompt_shell 2>&1)"
[[ -z "$out" && "$(grep -cxF "file $LINK" "$TUIDEV_MANIFEST_FILE")" == 1 ]] || fail "a second run said [$out] or recorded twice"
dash_gone; tuidev_install_prompt_shell >/dev/null
[[ "$(readlink "$LINK")" == "$FAKESH" ]] || fail "no dash: link is $(readlink "$LINK")"
dash_bad; tuidev_install_prompt_shell >/dev/null
[[ "$(readlink "$LINK")" == "$FAKESH" ]] || fail "a dash that fails: link is $(readlink "$LINK")"
# A /bin/sh that only runs by its own name, and no dash: no link at all.
dash_gone; sh_multicall; tuidev_install_prompt_shell >/dev/null
[[ ! -e "$LINK" && ! -L "$LINK" ]] || fail "busybox's sh: link is $(readlink "$LINK")"
sh_ok
dash_ok; tuidev_install_prompt_shell >/dev/null
[[ "$(readlink "$LINK")" == "$FAKEDASH" ]] || fail "dash installed later: link is $(readlink "$LINK")"
rm -f "$LINK"
DRY_RUN=true tuidev_install_prompt_shell >/dev/null
[[ ! -e "$LINK" && ! -L "$LINK" ]] || fail "--dry-run made the link"
printf '#!/bin/sh\nexec /bin/sh "$@"\n' > "$LINK"; chmod +x "$LINK"
out="$(tuidev_install_prompt_shell 2>&1)"
[[ -f "$LINK" && ! -L "$LINK" && "$out" == *"not tuidev's link"* ]] || fail "a file of the user's: [$out]"
rm -f "$LINK"; ln -s "$tmp/myshell" "$LINK"
out="$(tuidev_install_prompt_shell 2>&1)"
[[ "$(readlink "$LINK")" == "$tmp/myshell" && "$out" == *"not tuidev's link"* ]] || fail "a link of the user's: [$out] $(readlink "$LINK")"
rm -f "$LINK"
unset TUIDEV_MANIFEST_ENABLED
pass "tuidev-sh: dash where it runs, else /bin/sh, none where neither runs by that name (busybox), pointed again on each run; recorded once; no link under --dry-run; a file or link of yours is kept"

# --- the checks, with a stub starship ----------------------------------------
B="$(tuidev_block_begin tuidev-starship)"; E="$(tuidev_block_end tuidev-starship)"
{ printf '%s\n' "$B"; cat "$REPO_ROOT/configs/starship/starship.toml"; printf '%s\n' "$E"; } > "$HOME/.config/starship.toml"
STUB="$tmp/stub"; mkdir -p "$STUB"
stub_version() { printf '#!/bin/sh\necho "starship %s"\necho "tag:v%s"\n' "$1" "$1" > "$STUB/starship"; chmod +x "$STUB/starship"; }
# probe FN [PATH]: "STATUS|DETAIL|ACTION" from the probe.
probe() { local fn="$1"; PATH="${2:-$STUB:$SYS_PATH}"; "$fn"; PATH="$SAVED_PATH"; REPLY="$P_STATUS|$P_DETAIL|$P_ACTION"; }
SAVED_PATH="$PATH"

rm -f "$STUB/starship"
probe probe_starship_version; [[ "$REPLY" == none* ]] || fail "no starship: $REPLY"
stub_version 1.13.2
probe probe_starship_version; [[ "$REPLY" == "warn|"*"1.13.2 is older than $TUIDEV_STARSHIP_MIN"* ]] || fail "1.13.2: $REPLY"
stub_version "$TUIDEV_STARSHIP_MIN"
probe probe_starship_version; [[ "$REPLY" == ok* ]] || fail "$TUIDEV_STARSHIP_MIN: $REPLY"
stub_version 1.28.0
probe probe_starship_version; [[ "$REPLY" == ok* ]] || fail "1.28.0: $REPLY"
mv "$HOME/.config/starship.toml" "$tmp/starship.toml"
probe probe_starship_version; [[ "$REPLY" == none* ]] || fail "no tuidev block: $REPLY"
mv "$tmp/starship.toml" "$HOME/.config/starship.toml"
pass "starship version: older than $TUIDEV_STARSHIP_MIN warns; nothing without starship or tuidev's block"

ON="$STUB:$HOME/.local/bin:$SYS_PATH"
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "warn|"*"no ~/.local/bin/tuidev-sh"*"|prompt-sh" ]] || fail "no link: $REPLY"
tuidev_install_prompt_shell >/dev/null
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "ok|"*"run in $FAKEDASH"* ]] || fail "the link: $REPLY"
probe probe_prompt_shell; [[ "$REPLY" == "warn|"*"not on PATH"* ]] || fail "not on PATH: $REPLY"
mkdir -p "$tmp/other"; ln -s /bin/sh "$tmp/other/tuidev-sh"
probe probe_prompt_shell "$STUB:$tmp/other:$HOME/.local/bin:$SYS_PATH"; [[ "$REPLY" == "warn|prompt: PATH finds $tmp/other/tuidev-sh"* ]] || fail "another first: $REPLY"
ln -sfn "$FAKESH" "$LINK"
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "warn|"*"is $FAKESH, and $FAKEDASH is the one"*"|prompt-sh" ]] || fail "sh where dash is: $REPLY"
dash_gone; sh_multicall
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "warn|"*"can't run under that name"*"|prompt-sh" ]] || fail "a link busybox can't run: $REPLY"
rm -f "$LINK"
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "ok|"*"fallback sh"* ]] || fail "no link, busybox: $REPLY"
dash_ok; sh_ok
ln -sfn "$FAKEDASH" "$LINK"; dash_gone   # dash removed since
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "warn|"*"which is not there"*"|prompt-sh" ]] || fail "dangling: $REPLY"
dash_ok
rm -f "$LINK"; printf '#!/bin/sh\n' > "$LINK"; chmod +x "$LINK"
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "warn|"*"not tuidev's link"*"|" ]] || fail "a file of yours: $REPLY"
rm -f "$LINK"; ln -s /usr/bin/true "$LINK"
probe probe_prompt_shell "$ON"; [[ "$REPLY" == "warn|"*"not tuidev's link"*"|" ]] || fail "a link of yours: $REPLY"
rm -f "$LINK"
# A recorded link that is gone is the prompt row's to put back, not dropped.
path_owner "$LINK" && [[ "$REPLY" == prompt-sh ]] || fail "path_owner: [$REPLY]"
pass "tuidev-sh check: missing, dangling or not the shell to use (fixable), none needed with busybox, a file or link of yours, PATH; the manifest row leaves it to this one"

# --- uninstall removes only tuidev's link ---------------------------------------
body="$(sed -n '/^_remove_helper() [{]/,/^[}]/p' "$REPO_ROOT/uninstall.sh")"; eval "$body"
done_msg() { :; }
# shellcheck disable=SC2034  # read by _remove_helper
TUIDEV_LIB_DIR="$tmp/lib"
for t in /bin/sh /bin/dash; do
    ln -sfn "$t" "$LINK"; _remove_helper "$LINK" >/dev/null
    [[ ! -e "$LINK" && ! -L "$LINK" ]] || fail "uninstall kept tuidev's link to $t"
done
printf '#!/bin/sh\n' > "$LINK"; _remove_helper "$LINK" >/dev/null
[[ -f "$LINK" ]] || fail "uninstall removed a file of yours"
rm -f "$LINK"; ln -s /usr/bin/true "$LINK"; _remove_helper "$LINK" >/dev/null
[[ -L "$LINK" ]] || fail "uninstall removed a link of yours"
rm -f "$LINK"
pass "uninstall: tuidev's link goes, a file or link of yours at that path stays"

# --- through the real starship --------------------------------------------------
if [[ -n "$REAL_STARSHIP" ]]; then
    ln -sf "$REAL_STARSHIP" "$STUB/starship"
    probe probe_prompt_marks "$ON"; [[ "$REPLY" == "ok|"* ]] || fail "no link (Starship's fallback sh): $REPLY"
    tuidev_install_prompt_shell >/dev/null
    probe probe_prompt_marks "$ON"; [[ "$REPLY" == "ok|"* ]] || fail "with the link: $REPLY"
    dash_gone; tuidev_install_prompt_shell >/dev/null
    probe probe_prompt_marks "$ON"; [[ "$REPLY" == "ok|"* ]] || fail "linked to /bin/sh: $REPLY"
    # Linked as tuidev-sh, a multi-call sh draws nothing: why none is made.
    sh_multicall; ln -sfn "$FAKESH" "$LINK"
    probe probe_prompt_marks "$ON"; [[ "$REPLY" == "warn|"* ]] || fail "a multi-call sh linked: $REPLY"
    tuidev_install_prompt_shell >/dev/null; [[ ! -L "$LINK" ]] || fail "the link busybox can't run stayed"
    probe probe_prompt_marks "$ON"; [[ "$REPLY" == "ok|"* ]] || fail "busybox, no link (fallback): $REPLY"
    dash_ok; sh_ok
    TUIDEV_PIN=off probe probe_prompt_marks "$ON"; [[ "$REPLY" == "ok|"* ]] || fail "with TUIDEV_PIN=off here: $REPLY"
    # A block from before the pin marks: none drawn.
    # shellcheck disable=SC2016  # Starship's $directory
    printf '%s\nformat = "$directory"\n%s\n' "$B" "$E" > "$HOME/.config/starship.toml"
    probe probe_prompt_marks "$ON"; [[ "$REPLY" == "warn|"*"|configs" ]] || fail "an old block: $REPLY"
    pass "through starship: the marks draw with the link, with /bin/sh and without it (fallback); an old block warns"
else
    echo "SKIP: starship not installed (the marks drawn through it)"
fi

echo "ALL PASS"
