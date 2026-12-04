#!/bin/bash
# Tests for the shell defaults in configs/zsh/.zshrc that must not change what
# standard commands do: cat (plain, no pager, bytes as cat's in a pipe), tree
# (the real flags reach the real tree), EDITOR/VISUAL (set only while empty),
# history (appended as typed, never shared live) and the shell options (each
# one documented in docs/CHEATSHEET.md). The blocks are cut out of the .zshrc
# and run under `zsh -f -i` on a pty (for a terminal stdout) against stubs.
# Run: bash scripts/lib/test_zsh_defaults.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016  # `a && b || fail` checks; zsh programs in single quotes

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
ZSHRC="$REPO_DIR/configs/zsh/.zshrc"
DOC="$REPO_DIR/docs/CHEATSHEET.md"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }
trap 'echo "FAIL: line $LINENO: a command failed" >&2' ERR

if ! command -v zsh >/dev/null 2>&1; then
    echo "SKIP: no zsh (shell defaults in the shipped .zshrc)"
    exit 0
fi
zsh -n "$ZSHRC" || fail ".zshrc is not valid zsh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-zshdef.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME" "$tmp/bin" "$tmp/empty"
REAL_PATH="/usr/bin:/bin"

# --- 1. history: appended as typed, never shared live -----------------------------------------
live="$(grep -E '^[[:space:]]*setopt[[:space:]]+(SHARE_HISTORY|INC_APPEND_HISTORY)([[:space:]]|$)' "$ZSHRC" || true)"
[[ -z "$live" ]] || fail "the .zshrc shares history live between shells: $live"
grep -qE '^setopt INC_APPEND_HISTORY_TIME([[:space:]]|$)' "$ZSHRC" || fail "the .zshrc does not append history as typed (INC_APPEND_HISTORY_TIME)"
pass "history: INC_APPEND_HISTORY_TIME, no SHARE_HISTORY or INC_APPEND_HISTORY"

# --- 2. every global option the .zshrc sets is in the cheatsheet ---------------------------
opts="$(grep -E '^setopt[[:space:]]+[A-Za-z_]+' "$ZSHRC" | awk '{ print $2 }')"
[[ -n "$opts" ]] || fail "no top-level setopt found in the .zshrc"
for o in $opts; do
    grep -q "\`$o\`" "$DOC" || fail "setopt $o is not documented in docs/CHEATSHEET.md"
done
pass "every top-level setopt is documented: $(echo "$opts" | tr "\n" " ")"

# --- 3. the editor: set only while empty ---------------------------------------------------
sed -n '/^if \[\[ -z "\$EDITOR" \]\]; then$/,/^\[\[ -n "\$EDITOR" && -z "\$VISUAL" \]\]/p' "$ZSHRC" > "$tmp/editor.zsh"
grep -q 'VISUAL' "$tmp/editor.zsh" || fail "could not cut the editor block out of the .zshrc"
zsh -n "$tmp/editor.zsh" || fail "the editor block is not valid zsh on its own"
for e in nvim vim vi nano code cursor; do printf '#!/bin/sh\n' > "$tmp/bin/$e"; chmod +x "$tmp/bin/$e"; done
ed() { env -i HOME="$HOME" PATH="$tmp/bin:$REAL_PATH" "$@" zsh -f -c 'source "$1"; print -r -- "[$EDITOR][$VISUAL]"' x "$tmp/editor.zsh"; }
[[ "$(ed EDITOR=emacs)" == "[emacs][emacs]" ]] || fail "a user's EDITOR was replaced: $(ed EDITOR=emacs)"
[[ "$(ed EDITOR=emacs VISUAL=kak)" == "[emacs][kak]" ]] || fail "a user's VISUAL was replaced: $(ed EDITOR=emacs VISUAL=kak)"
[[ "$(ed VISUAL=kak)" == "[code --wait][kak]" ]] || fail "VISUAL set, EDITOR empty: $(ed VISUAL=kak)"
[[ "$(ed)" == "[code --wait][code --wait]" ]] || fail "nothing set: $(ed)"
[[ "$(ed SSH_CONNECTION=x)" == "[nvim][nvim]" ]] || fail "over SSH: $(ed SSH_CONNECTION=x)"
[[ "$(ed EDITOR= VISUAL=)" == "[code --wait][code --wait]" ]] || fail "empty values count as unset: $(ed EDITOR= VISUAL=)"
none="$(env -i HOME="$HOME" PATH="$tmp/empty" "$(command -v zsh)" -f -c 'source "$1"; print -r -- "[$EDITOR][$VISUAL]"' x "$tmp/editor.zsh")"
[[ "$none" == "[][]" ]] || fail "no editor installed: EDITOR should stay empty: $none"
pass "EDITOR and VISUAL are set only while empty; a value of yours is kept"

# --- 4. cat and tree, on a terminal and in a pipe ------------------------------------------
sed -n '/^unalias cat ls top tree 2>/,/^# Git$/p' "$ZSHRC" > "$tmp/fns.zsh"
grep -q '^function tree' "$tmp/fns.zsh" || fail "could not cut the cat/ls/tree block out of the .zshrc"
zsh -n "$tmp/fns.zsh" || fail "the cat/ls/tree block is not valid zsh on its own"
# Stubs that print who they are and the arguments they got.
for t in bat eza tree; do printf '#!/bin/sh\necho "%s $*"\n' "$t" > "$tmp/bin/$t"; chmod +x "$tmp/bin/$t"; done
# eza and bat only, no tree
mkdir -p "$tmp/notree"; cp "$tmp/bin/bat" "$tmp/bin/eza" "$tmp/notree/"

# Not a terminal: the real commands, byte for byte (stdout is a pipe here).
printf 'a\nb\tc\n' > "$tmp/f.txt"
run() { local p="$1"; shift; env -i HOME="$HOME" PATH="$p:$REAL_PATH" zsh -f -c 'source "$1"; shift; "$@"' x "$tmp/fns.zsh" "$@"; }
[[ "$(run "$tmp/bin" cat "$tmp/f.txt" | od -c)" == "$(/bin/cat "$tmp/f.txt" | od -c)" ]] || fail "cat in a pipe is not byte-identical to cat"
[[ "$(run "$tmp/bin" tree -L 2 x | head -1)" == "tree -L 2 x" ]] || fail "tree in a pipe is not the real tree: $(run "$tmp/bin" tree -L 2 x)"
[[ "$(run "$tmp/bin" tree | head -1)" == "tree " ]] || fail "a bare tree in a pipe is not the real tree"

# A terminal: zpty gives the shell one. The command line goes through a file,
# and a perl alarm keeps a stuck pty from hanging the harness.
cat > "$tmp/pty.zsh" <<'PTY'
zmodload zsh/zpty 2>/dev/null || exit 3
zpty -b t "env -i HOME=$HOME PATH=$1:/usr/bin:/bin $4 -f -c 'source $2; source $3; print END-MARK'" 2>/dev/null || exit 3
out=
zpty -r t out '*END-MARK*' || exit 3
zpty -d t
print -r -- ${out//$'\r'/}
PTY
ZSH_BIN="$(command -v zsh)"
tty_run() {
    local p="$1"; printf '%s\n' "$2" > "$tmp/cmd.zsh"
    perl -e 'alarm 20; exec @ARGV' "$ZSH_BIN" -f "$tmp/pty.zsh" "$p" "$tmp/fns.zsh" "$tmp/cmd.zsh" "$ZSH_BIN"
}
probe_out="$(tty_run "$tmp/bin" "echo hi" 2>/dev/null)" || probe_out=""
if [[ "$probe_out" != *hi* ]]; then
    echo "SKIP: no usable pty (zpty): cat and tree on a terminal"
else
    t1="$(tty_run "$tmp/bin" "cat f.txt")"
    [[ "$t1" == *"bat --style=plain --paging=never f.txt"* ]] || fail "cat on a terminal is not plain bat without a pager: $t1"
    t2="$(tty_run "$tmp/bin" "tree")"
    [[ "$t2" == *"eza --tree --icons=auto"* ]] || fail "a bare tree on a terminal is not eza's tree: $t2"
    t3="$(tty_run "$tmp/bin" "tree -L 2 -d")"
    [[ "$t3" == *"tree -L 2 -d"* && "$t3" != *eza* ]] || fail "tree with flags did not reach the real tree: $t3"
    # The pty's PATH ends in /usr/bin:/bin, so "no real tree" can only be checked where the system ships none.
    if [[ -x /usr/bin/tree || -x /bin/tree ]]; then
        echo "SKIP: this system has its own tree: eza standing in, and tree with neither"
    else
        t4="$(tty_run "$tmp/notree" "tree -L 2")"
        [[ "$t4" == *"eza --tree --icons=auto -L 2"* ]] || fail "without a real tree, eza stands in: $t4"
        t5="$(tty_run "$tmp/empty" "tree")"
        [[ "$t5" == *"command not found"* ]] || fail "without eza or tree, tree should say so: $t5"
    fi
    pass "on a terminal: cat is plain bat without a pager; a bare tree is eza's; tree with flags is the real tree (eza stands in only without one)"
fi
pass "in a pipe: cat is byte-identical to the real cat and tree is the real tree"

echo "ALL PASS"
