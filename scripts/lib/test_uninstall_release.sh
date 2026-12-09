#!/bin/bash
# uninstall.sh and the no-git install: it removes the update-check cache and
# the releases get.sh unpacked (even when it runs from one of them), keeps a
# clone that is not tuidev's to delete, and --dry-run removes nothing.
# Run: bash scripts/lib/test_uninstall_release.sh  -> exit 0 on pass (also /bin/bash).
#
# A throwaway HOME and a stub brew; the real HOME is never touched.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-unrel.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

for v in XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME TUIDEV_REPO TUIDEV_HOME; do unset "$v"; done
export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1 NO_COLOR=1
export TUIDEV_HOME="$HOME/.local/share/tuidev"
mkdir -p "$HOME" "$tmp/stub"
printf '#!/bin/sh\nexit 1\n' > "$tmp/stub/brew"; chmod +x "$tmp/stub/brew"   # no manifest: uninstall probes brew
export PATH="$tmp/stub:/usr/bin:/bin"

# A release as get.sh leaves it, with the real uninstall.sh and its libs in it.
tree="$tmp/tuidev-9.9.9"
mkdir -p "$tree"
cp -R "$REPO_DIR/scripts" "$REPO_DIR/lib" "$REPO_DIR/configs" "$REPO_DIR/bin" "$REPO_DIR/templates" \
      "$REPO_DIR/install.sh" "$REPO_DIR/uninstall.sh" "$REPO_DIR/get.sh" "$tree/"
echo 9.9.9 > "$tree/VERSION"

setup() {
    rm -rf "$HOME"; mkdir -p "$HOME/.cache/tuidev" "$HOME/.local/bin" "$TUIDEV_HOME/versions"
    cp -R "$tree" "$TUIDEV_HOME/versions/9.9.9"; cp -R "$tree" "$TUIDEV_HOME/versions/9.9.8"
    ln -s versions/9.9.9 "$TUIDEV_HOME/current"; echo 9.9.8 > "$TUIDEV_HOME/previous"
    echo "9.9.9 1 1" > "$HOME/.cache/tuidev/latest"; echo 9.9.9 > "$HOME/.cache/tuidev/notified"; : > "$HOME/.cache/tuidev/notified.9.9.9"; mkdir "$HOME/.cache/tuidev/notified.9.9.8"; echo keep > "$HOME/.cache/tuidev/other"
    echo "9.9.9 1 1" > "$HOME/.cache/tuidev/latest.12345"; echo 1 > "$HOME/.cache/tuidev/lock"; echo 1 > "$HOME/.cache/tuidev/lock.claim"
    cp "$tree/bin/tuidev" "$HOME/.local/bin/tuidev"; chmod +x "$HOME/.local/bin/tuidev"
}

# 1. --dry-run changes nothing.
setup
bash "$TUIDEV_HOME/current/uninstall.sh" --all --dry-run </dev/null > "$tmp/log" 2>&1 || fail "--dry-run: $(tail -8 "$tmp/log")"
[[ -d "$TUIDEV_HOME/versions/9.9.9" && -L "$TUIDEV_HOME/current" && -e "$HOME/.cache/tuidev/latest" && -e "$HOME/.local/bin/tuidev" ]] || fail "--dry-run removed something"
pass "--dry-run removes nothing"

# 2. From inside the release being removed.
setup
bash "$TUIDEV_HOME/current/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1 || fail "uninstall: $(tail -8 "$tmp/log")"
[[ ! -e "$HOME/.cache/tuidev/latest" && ! -e "$HOME/.cache/tuidev/notified" && ! -e "$HOME/.cache/tuidev/notified.9.9.9" ]] || fail "the update-check cache stayed"
[[ "$(cat "$HOME/.cache/tuidev/other")" == keep ]] || fail "a file that is not tuidev's was removed"
[[ ! -e "$HOME/.cache/tuidev/latest.12345" && ! -e "$HOME/.cache/tuidev/lock" ]] || fail "a half-written latest.N or the check lock stayed: $(ls -A "$HOME/.cache/tuidev")"
[[ ! -e "$TUIDEV_HOME" ]] || fail "the unpacked releases stayed: $(ls -A "$TUIDEV_HOME")"
[[ ! -e "$HOME/.local/bin/tuidev" ]] || fail "$HOME/.local/bin/tuidev stayed"
grep -q "removed the tuidev releases" "$tmp/log" || fail "no note about the releases: $(tail -8 "$tmp/log")"
pass "uninstall from inside a release removes the cache, the releases and the command, nothing else"

# 2b. Nothing else in the cache directory: the directory goes too.
setup; rm -f "$HOME/.cache/tuidev/other"
bash "$TUIDEV_HOME/current/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1 || fail "uninstall: $(tail -8 "$tmp/log")"
[[ ! -e "$HOME/.cache/tuidev" ]] || fail "an empty ~/.cache/tuidev stayed: $(ls -A "$HOME/.cache/tuidev")"
pass "uninstall also removes latest.N, the check lock and an emptied ~/.cache/tuidev (a directory with other files stays)"

# 2c. The home is the one the release lives in, not what TUIDEV_HOME says now
# (unset, or another); run through current/ or through versions/X.Y.Z.
for via in current versions/9.9.9; do
    setup; rm -rf "$TUIDEV_HOME"; elsewhere="$tmp/elsewhere"; rm -rf "$elsewhere"; mkdir -p "$elsewhere/versions"
    cp -R "$tree" "$elsewhere/versions/9.9.9"; ln -s versions/9.9.9 "$elsewhere/current"
    mkdir -p "$TUIDEV_HOME/versions"; echo other > "$TUIDEV_HOME/versions/mine"; ln -s versions/mine "$TUIDEV_HOME/current"
    (unset TUIDEV_HOME; bash "$elsewhere/$via/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1) || fail "uninstall via $via: $(tail -8 "$tmp/log")"
    [[ ! -e "$elsewhere" ]] || fail "via $via: the home the release lives in stayed: $(ls -A "$elsewhere")"
    [[ -e "$TUIDEV_HOME/versions/mine" ]] || fail "via $via: another home was removed"
done
rm -rf "$TUIDEV_HOME" "$tmp/elsewhere"
pass "uninstall removes the releases of the home it runs from, through current/ or versions/X.Y.Z"

# 3. A clone is the user's: current that is not a symlink to versions/ stays.
setup; rm -rf "$TUIDEV_HOME"; mkdir -p "$TUIDEV_HOME"; cp -R "$tree" "$TUIDEV_HOME/current"; mkdir "$TUIDEV_HOME/current/.git"
bash "$TUIDEV_HOME/current/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1 || fail "uninstall with a clone: $(tail -8 "$tmp/log")"
[[ -d "$TUIDEV_HOME/current/.git" ]] || fail "a plain directory named current was deleted"
[[ ! -e "$HOME/.cache/tuidev/latest" ]] || fail "the cache stayed with a clone"
pass "a git clone (current not a symlink) is left alone; the cache still goes"

# --help: the header without `# ` markers or rules, every usage line (to
# --purge-history), as `tuidev uninstall` in a release or through the CLI.
help_ok() { ! grep -qE '^#|====' <<<"$1" && [[ "$1" == *"--purge-history"* ]]; }
out="$(bash "$tree/uninstall.sh" --help)" || fail "--help in a release"
help_ok "$out" && [[ "$out" == *"tuidev uninstall --dry-run"* && "$out" != *"./uninstall.sh"* ]] || fail "--help in a release: $out"
out="$(TUIDEV_VIA_CLI=1 bash "$REPO_DIR/uninstall.sh" --help)" || fail "--help through tuidev"
help_ok "$out" && [[ "$out" == *"tuidev uninstall --all"* ]] || fail "--help through tuidev uninstall: $out"
if [[ -e "$REPO_DIR/.git" ]]; then
    out="$(bash "$REPO_DIR/uninstall.sh" --help)" || fail "--help in a clone"
    help_ok "$out" && [[ "$out" == *"./uninstall.sh --all"* ]] || fail "--help run directly in a clone: $out"
fi
pass "--help: the header without comment markers; tuidev uninstall through the CLI or a release, ./uninstall.sh in a clone"

# 4. Recorded tools: a path that is a plain file the user put there is kept
# (said so), answered y or n; our links into the tools dir and a plain herdr go.
tools_run() {  # tools_run ANSWER: the records in $HOME, uninstall, the log
    mkdir -p "$TUIDEV_STATE_DIR" "$tmp/psstub"; printf '#!/bin/sh\nexit 0\n' > "$tmp/psstub/ps"; chmod +x "$tmp/psstub/ps"   # no Herdr server
    printf 'tool %s/.local/bin/nvim\ntool %s/.local/bin/hunk\ntool %s/.local/bin/herdr\n' "$HOME" "$HOME" "$HOME" > "$TUIDEV_STATE_DIR/manifest"
    if [[ "$1" == y ]]; then
        PATH="$tmp/psstub:$PATH" bash "$tree/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1 || fail "uninstall tools ($1): $(tail -8 "$tmp/log")"
    else
        printf 'yn' | PATH="$tmp/psstub:$PATH" bash "$tree/uninstall.sh" > "$tmp/log" 2>&1 || fail "uninstall tools ($1): $(tail -8 "$tmp/log")"
    fi
}
tools_setup() {
    rm -rf "$HOME"; mkdir -p "$HOME/.local/bin" "$HOME/.local/share/tuidev/hunk/1/bin"
    printf '#!/bin/sh\n' > "$HOME/.local/bin/nvim"                       # the user's own, where our link was
    printf '#!/bin/sh\n' > "$HOME/.local/share/tuidev/hunk/1/bin/hunk"
    ln -s "$HOME/.local/share/tuidev/hunk/1/bin/hunk" "$HOME/.local/bin/hunk"
    printf '#!/bin/sh\n' > "$HOME/.local/bin/herdr"
}
tools_setup; tools_run y
[[ -f "$HOME/.local/bin/nvim" && "$(cat "$tmp/log")" == *"kept $HOME/.local/bin/nvim (not tuidev's any more)"* ]] || fail "y: a user's file at a recorded tool path was removed or not said: $(cat "$tmp/log")"
[[ ! -e "$HOME/.local/bin/hunk" && ! -L "$HOME/.local/bin/hunk" ]] || fail "y: a link into the tools dir stayed"
[[ ! -e "$HOME/.local/bin/herdr" ]] || fail "y: a plain herdr file stayed"
tools_setup; tools_run n
[[ -f "$HOME/.local/bin/nvim" && "$(cat "$tmp/log")" == *"kept $HOME/.local/bin/nvim (not tuidev's any more)"* ]] || fail "n: not said for the user's file: $(cat "$tmp/log")"
[[ "$(cat "$tmp/log")" == *"kept $HOME/.local/bin/hunk (rm $HOME/.local/bin/hunk removes it)"* && "$(cat "$tmp/log")" == *"kept $HOME/.local/bin/herdr (rm "* ]] || fail "n: our own tools were not listed as kept: $(cat "$tmp/log")"
[[ -L "$HOME/.local/bin/hunk" && -f "$HOME/.local/bin/herdr" ]] || fail "n: a tool was removed"
pass "uninstall tools: a plain file at a recorded path is kept as not tuidev's (y and n); our link and a plain herdr still go on y"

# 4b. A tree recorded under another data dir (XDG_DATA_HOME was set at
# install) and its link go on y and are listed on n; a recorded dir outside
# any tuidev/ data dir is not ours.
xdg_setup() {
    rm -rf "$HOME"; mkdir -p "$HOME/.local/bin" "$HOME/xdg/tuidev/nvim/bin" "$HOME/mine"
    printf '#!/bin/sh\n' > "$HOME/xdg/tuidev/nvim/bin/nvim"
    ln -s "$HOME/xdg/tuidev/nvim/bin/nvim" "$HOME/.local/bin/nvim"
    mkdir -p "$TUIDEV_STATE_DIR"
    printf 'tool %s/.local/bin/nvim\ntool %s/xdg/tuidev/nvim\ntool %s/mine\n' "$HOME" "$HOME" "$HOME" > "$TUIDEV_STATE_DIR/manifest"
}
xdg_setup
PATH="$tmp/psstub:$PATH" bash "$tree/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1 || fail "uninstall (other data dir): $(tail -8 "$tmp/log")"
[[ ! -e "$HOME/xdg/tuidev/nvim" && ! -L "$HOME/.local/bin/nvim" ]] || fail "y: a tree under another data dir, or its link, stayed: $(cat "$tmp/log")"
[[ -d "$HOME/mine" && "$(cat "$tmp/log")" == *"kept $HOME/mine (not tuidev's any more)"* ]] || fail "y: a recorded dir outside a tuidev/ data dir was removed or not said: $(cat "$tmp/log")"
xdg_setup
printf 'yn' | PATH="$tmp/psstub:$PATH" bash "$tree/uninstall.sh" > "$tmp/log" 2>&1 || fail "uninstall n (other data dir): $(tail -8 "$tmp/log")"
[[ "$(cat "$tmp/log")" == *"kept $HOME/xdg/tuidev/nvim (rm -rf "* && "$(cat "$tmp/log")" == *"kept $HOME/.local/bin/nvim (rm "* && -d "$HOME/xdg/tuidev/nvim" ]] \
    || fail "n: the tree under another data dir was not listed as kept: $(cat "$tmp/log")"
pass "uninstall tools: a tree recorded under another XDG_DATA_HOME and its link go (y) or are listed (n); a dir elsewhere is not ours"

# 5. Herdr's plugin unlink with no server running: a plain line, not Herdr's JSON.
rm -rf "$HOME"; mkdir -p "$HOME/.local/bin" "$HOME/.local/lib/tuidev/herdr-plugins/tuidev-link" "$TUIDEV_STATE_DIR"
printf '#!/bin/sh\necho "{\\"id\\":\\"cli:plugin\\",\\"error\\":{\\"code\\":\\"server_not_running\\"}}"; exit 1\n' > "$HOME/.local/bin/herdr"
chmod +x "$HOME/.local/bin/herdr"; : > "$TUIDEV_STATE_DIR/manifest"
PATH="$tmp/psstub:$PATH" bash "$tree/uninstall.sh" --all </dev/null > "$tmp/log" 2>&1 || fail "uninstall (herdr plugin): $(tail -8 "$tmp/log")"
[[ "$(cat "$tmp/log")" == *"no Herdr server is running to unlink the tuidev.link plugin from"* && "$(cat "$tmp/log")" != *'{"id"'* ]] \
    || fail "the unlink with no Herdr server: $(cat "$tmp/log")"
pass "uninstall: Herdr's plugin unlink with no server says so in a line, not Herdr's JSON"

echo ""
echo "All uninstall release tests passed."
