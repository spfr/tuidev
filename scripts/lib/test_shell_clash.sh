#!/bin/bash
# Tests for scripts/lib/shell_clash.sh and what it guards in the shipped
# configs/zsh/.zshrc: the probe of the user's own zsh startup files (one
# fixture per clash class), the installer's ~/.zshrc step (the block appended,
# the user's lines kept, a backup, idempotent, a dry run writes nothing, a
# link kept, a read-only file and a ZDOTDIR handled with the line to add),
# --agent-merge (a prompt file and a command, nothing started), and the block
# itself under zsh beside lines that used to break it.
# Fixtures in a throwaway HOME; nothing of this machine's is read.
# Run: bash scripts/lib/test_shell_clash.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2016,SC2015,SC2030,SC2031,SC2034,SC2088,SC2012  # zsh text in single quotes and a said ~ on purpose; `a && b || fail` checks; state set in subshells for the lib; ls of fixture names

set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$LIB_DIR/../.." && pwd)"
SRC="$REPO_DIR/configs/zsh/.zshrc"
SH="$BASH"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test-clash.XXXXXX")"; tmp="$(cd "$tmp" && pwd)"
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

export HOME="$tmp/home" TUIDEV_NO_COLOR=1
unset ZDOTDIR XDG_CONFIG_HOME XDG_DATA_HOME TUIDEV_STATE_DIR TUIDEV_BACKUP_DIR TUIDEV_HOME
mkdir -p "$HOME"

# shellcheck source=./shell_clash.sh disable=SC1091
. "$LIB_DIR/shell_clash.sh"

B="$(tuidev_block_begin tuidev-zshrc)"; E="$(tuidev_block_end tuidev-zshrc)"
fresh() { chmod -R u+w "$HOME" 2>/dev/null || true; rm -rf "$HOME"; mkdir -p "$HOME"; TUIDEV_TODOS=""; TUIDEV_WARNINGS=0; }
probe() { tuidev_shell_probe "$SRC"; }
# has CLASS WHERE SUBJECT [DETAIL] — is that finding in $out? (FILE and LINE are checked where they matter.)
has() { printf '%s\n' "$out" | awk -F'\t' -v c="$1" -v w="$2" -v s="$3" -v d="${4:-}" '$2 == c && $5 == w && $6 == s && (d == "" || $7 == d) { f = 1 } END { exit !f }'; }
want() { has "$@" || fail "no finding [$*] in:"$'\n'"$out"; }
wantnot() { ! has "$@" || fail "an unexpected finding [$*] in:"$'\n'"$out"; }

# --- 1. the names come from the shipped block ------------------------------------------
_tuidev_shell_names "$SRC" || fail "could not read the names $SRC defines"
for n in ll gs gl gc; do [[ " $_TSC_ALIASES " == *" $n "* ]] || fail "alias $n not read from the block: $_TSC_ALIASES"; done
for n in cat ls mkcd tui-update; do [[ " $_TSC_FUNCS " == *" $n "* ]] || fail "function $n not read from the block: $_TSC_FUNCS"; done
[[ " $_TSC_OPTS " == *" SHARE_HISTORY "* && " $_TSC_OPTS " != *" local_options "* ]] || fail "options read from the block: $_TSC_OPTS"
[[ " $_TSC_FUNCS " != *" _cache_init "* ]] || fail "a private function is in the list: $_TSC_FUNCS"
# Every function the block defines as `name() {` has its alias dropped first:
# zsh stops reading the file at such a line when `name` is an alias.
paren="$(sed -n 's/^\([A-Za-z][A-Za-z0-9_.:-]*\)() *{.*/\1/p' "$SRC")"
[[ -n "$paren" ]] || fail "fixture: the block defines no name() function"
for n in $paren; do
    [[ " $_TSC_UNALIAS " == *" $n "* ]] || fail "the block defines $n() without an unalias $n first: an alias $n above the block stops zsh reading ~/.zshrc"
done
pass "names: aliases, functions and options are read from the shipped block; every name() function is unaliased first"

# --- 2. one fixture per clash class ----------------------------------------------------
fresh
out="$(probe)"; [[ -z "$out" ]] || fail "an empty home has findings: $out"
printf '%s\n' '# only a comment' 'export FOO=bar' 'alias mine="echo mine"' 'mkcd2() { :; }' '[[ $- != *i* ]] && return' > "$HOME/.zshrc"
out="$(probe)"; [[ -z "$out" ]] || fail "lines that clash with nothing have findings: $out"
pass "nothing to say about an empty home, or lines that clash with nothing (the not-interactive guard included)"

cat > "$HOME/.zshrc" <<'EOF'
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="robbyrussell"
plugins=(git zsh-autosuggestions zsh-syntax-highlighting)
source $ZSH/oh-my-zsh.sh
  autoload -Uz compinit && compinit
eval "$(starship init zsh)"
eval "$(zoxide init zsh)"
[ -f ~/.fzf.zsh ] && source ~/.fzf.zsh
eval "$(atuin init zsh)"
eval "$(fnm env --use-on-cd)"
alias ll='ls -lah'
alias -g gl='git log'   # a comment naming gs
alias mkcd='echo x'
alias glow='glow -p'
function bench { time "$@"; }
gs() { git status -sb; }
bindkey -v
bindkey '^R' history-incremental-search-backward
bindkey -M vicmd '^[[A' up-history
unsetopt share_history
setopt NO_AUTO_CD notify
HISTFILE=~/.cache/zsh/history
eval "$(pyenv init -)"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
[[ -z $TMUX ]] && exec tmux
EOF
out="$(probe)"
want framework before oh-my-zsh
want prompt before "ZSH_THEME=robbyrussell" "set"
want plugin before zsh-autosuggestions; want plugin before zsh-syntax-highlighting
want compinit before compinit
for t in starship zoxide fzf atuin fnm; do want init before "$t"; done
want name before ll alias:alias; want name before gl alias:alias; want name before gs function:alias
want name before mkcd alias:function; want name before bench function:function
wantnot name before glow   # an alias the block does not remove stays in front of its function: no clash
want key before "bindkey -v"; want key before Ctrl-R; wantnot key before Up
want option before SHARE_HISTORY; want option before AUTO_CD; want option before HISTFILE
want toolchain before pyenv; want toolchain before nvm
want stop before "exec"
[[ "$(printf '%s\n' "$out" | awk -F'\t' '$6 == "gl" { print $3 ":" $4 }')" == "$HOME/.zshrc:12" ]] || fail "file and line of a finding: $out"
[[ "$out" != *$'\t\t'* ]] && ! printf '%s\n' "$out" | awk -F'\t' 'NF != 7 { f = 1 } END { exit !f }' || fail "a finding without its seven fields: $out"
pass "before the block: framework, prompt, plugins, compinit, tool inits, names, keys, options, toolchains and an early exec are each found, with file and line"

# The prompts that redraw themselves, and the other frameworks.
printf '%s\n' 'source ~/powerlevel10k/powerlevel10k.zsh-theme' 'autoload -U promptinit; promptinit' 'prompt adam1' \
    'zinit light zsh-users/zsh-completions' 'antidote load' 'PROMPT="%~ %# "' > "$HOME/.zshrc"
out="$(probe)"
want prompt before powerlevel10k redraws; want prompt before "prompt adam1" "set"; want prompt before PROMPT "set"
want framework before zinit; want framework before antidote
pass "prompts: one that redraws itself (powerlevel10k) is told apart from one that is set once; zinit and antidote are frameworks"

# After the block, and ~/.zshrc.local: yours win there, so only what is done
# twice, or what stops the file, is a finding.
{ printf '%s\n' "alias gd='git diff --stat'" "$B" 'tuidev lines' "alias inside='not the user'" "$E"
  printf '%s\n' 'eval "$(atuin init zsh)"' "alias ll='ls -l'" 'bindkey -v' 'unsetopt share_history' 'compinit' 'gc() { git commit -m "$*"; }'; } > "$HOME/.zshrc"
printf '%s\n' 'function gp { git push --force-with-lease; }' 'unalias gb' 'gb() { git branch -vv; }' "alias gs='git status -sb'" 'eval "$(starship init zsh)"' > "$HOME/.zshrc.local"
out="$(probe)"
want name before gd alias:alias
want init after atuin; want compinit after compinit
wantnot name after ll; wantnot key after "bindkey -v"; wantnot option after SHARE_HISTORY
want name after gc function-paren:alias
want name "local" gp function-kw:alias; wantnot name "local" gb; wantnot name "local" gs
want init "local" starship
[[ "$(printf '%s\n' "$out" | awk -F'\t' '$6 == "gc" { print $1 }')" == warn ]] || fail "a function over tuidev's alias is not a warning: $out"
[[ "$out" != *inside* ]] || fail "a line inside tuidev's markers was scanned: $out"
pass "after the block and in ~/.zshrc.local: your lines win and are not listed, except what runs twice and a function over tuidev's alias (a warning, unless unaliased first)"

# Sourced files: one level, plain paths under HOME, never one named like secrets.
mkdir -p "$HOME/.zsh" "$HOME/.config/zsh"
printf '%s\n' "alias gl='git log'" 'source ~/.zsh/deeper.zsh' > "$HOME/.zsh/aliases.zsh"
printf '%s\n' "alias gco='git checkout -b'" > "$HOME/.zsh/deeper.zsh"
printf '%s\n' "alias gs='SECRETFILE'" > "$HOME/.config/zsh/secrets.zsh"
printf '%s\n' "alias ga='DOTENV'" > "$HOME/.zsh/my.env"
printf '%s\n' "alias gb='HOSTFILE'" > "$HOME/.zsh/host.zsh"
printf '%s\n' "alias gp='OUTSIDE'" > "$tmp/outside.zsh"
printf '%s\n' 'source ~/.zsh/aliases.zsh' '. "$HOME/.config/zsh/secrets.zsh"' 'source ~/.zsh/my.env' 'source ~/.zsh/$(hostname).zsh' \
    "source $tmp/outside.zsh" 'source ~/.zsh/missing.zsh' > "$HOME/.zshrc"
rm -f "$HOME/.zshrc.local"
out="$(probe)"
want name before gl alias:alias
[[ "$(printf '%s\n' "$out" | awk -F'\t' '$6 == "gl" { print $3 ":" $4 }')" == "$HOME/.zsh/aliases.zsh:1" ]] || fail "a sourced file's finding does not name that file: $out"
wantnot name before gco; wantnot name before gs; wantnot name before ga; wantnot name before gb; wantnot name before gp
pass "sourced files: one level deep, a plain path under HOME; a secrets file, an .env, a computed path and a file outside HOME are never opened"

# --- 3. the file itself: a link, read-only, ZDOTDIR, chezmoi ---------------------------
fresh
mkdir -p "$HOME/dotfiles"; printf '%s\n' 'mine' > "$HOME/dotfiles/zshrc"; ln -s dotfiles/zshrc "$HOME/.zshrc"
out="$(probe)"; want target before symlink dotfiles/zshrc
rm "$HOME/.zshrc"; ln -s dotfiles/missing "$HOME/.zshrc"
out="$(probe)"; want target before dangling dotfiles/missing
rm "$HOME/.zshrc"; printf '%s\n' "$B" 'half a block' > "$HOME/.zshrc"
out="$(probe)"; want target before markers
if [[ "$(id -u)" != 0 ]]; then
    printf '%s\n' 'mine' > "$HOME/.zshrc"; chmod 444 "$HOME/.zshrc"
    out="$(probe)"; want target before readonly
    chmod 644 "$HOME/.zshrc"
fi
pass "the file: a link, a link to nothing, a read-only file and markers that do not pair up are findings"

fresh
zd() { tuidev_zsh_dir; printf '%s|%s\n' "$TUIDEV_ZSH_DIR" "$TUIDEV_ZSH_DIR_FROM"; }
[[ "$(zd)" == "$HOME|" ]] || fail "no ZDOTDIR: $(zd)"
[[ "$(ZDOTDIR="$tmp/zd/" zd)" == "$tmp/zd|env" ]] || fail "ZDOTDIR in the environment: $(ZDOTDIR="$tmp/zd/" zd)"
[[ "$(ZDOTDIR="$HOME" zd)" == "$HOME|" ]] || fail "ZDOTDIR=HOME is not a ZDOTDIR: $(ZDOTDIR="$HOME" zd)"
for form in 'export ZDOTDIR="$HOME/.config/zsh"' 'ZDOTDIR=~/.config/zsh' 'export ZDOTDIR=${XDG_CONFIG_HOME:-$HOME/.config}/zsh  # mine' "  ZDOTDIR='\${HOME}/.config/zsh';"; do
    printf '%s\n' '# env' "$form" > "$HOME/.zshenv"
    [[ "$(zd)" == "$HOME/.config/zsh|zshenv:2" ]] || fail "ZDOTDIR from '$form': $(zd)"
done
printf '%s\n' 'export ZDOTDIR="$(somecmd)/zsh"' > "$HOME/.zshenv"
[[ "$(zd)" == "$HOME|unknown:1" ]] || fail "a ZDOTDIR that would have to be run: $(zd)"
out="$(probe)"; want target before zdotdir-unknown
printf '%s\n' 'export ZDOTDIR="$HOME/.config/zsh"' > "$HOME/.zshenv"
mkdir -p "$HOME/.config/zsh"; printf '%s\n' "alias gl='git log'" > "$HOME/.config/zsh/.zshrc"
out="$(probe)"; want target before zdotdir "$HOME/.config/zsh"; want name before gl alias:alias
printf '%s\n' '[[ -f ~/.zshrc ]] && source ~/.zshrc' >> "$HOME/.config/zsh/.zshrc"
out="$(probe)"; want target before zdotdir-ok; wantnot target before zdotdir
pass "ZDOTDIR: read from the environment or a plain line in ~/.zshenv (never run); its .zshrc is scanned, and warned about until it sources ~/.zshrc"

fresh
mkdir -p "$HOME/.local/share/chezmoi"; : > "$HOME/.local/share/chezmoi/private_dot_zshrc.tmpl"; : > "$HOME/.local/share/chezmoi/dot_zshrc.local"
printf '%s\n' 'mine' > "$HOME/.zshrc"
out="$(probe)"; want target before chezmoi private_dot_zshrc.tmpl
rm "$HOME/.local/share/chezmoi/private_dot_zshrc.tmpl"
out="$(probe)"; wantnot target before chezmoi
pass "chezmoi: a ~/.zshrc it manages is a finding (its apply would drop the block); its other files are not"

# --- 4. the installer's step: report, write, backup, idempotent ------------------------
fresh
cat > "$HOME/.zshrc" <<'EOF'
source $ZSH/oh-my-zsh.sh
alias gl='git log --oneline'
EOF
printf '%s\n' 'gc() { git commit -m "$*"; }' > "$HOME/.zshrc.local"
cp "$HOME/.zshrc" "$tmp/orig"
( DRY_RUN=true; tuidev_shell_install "$SRC" managed-block > "$tmp/dry.out" 2>&1 )
cmp -s "$HOME/.zshrc" "$tmp/orig" || fail "a dry run changed ~/.zshrc"
[[ ! -e "$HOME/.config" ]] || fail "a dry run wrote under ~/.config: $(ls -A "$HOME/.config")"
grep -q "DRY RUN.*would write managed block 'tuidev-zshrc'" "$tmp/dry.out" && grep -q '~/.zshrc:1  oh-my-zsh loads before' "$tmp/dry.out" \
    || fail "a dry run does not list the clashes and the write it would make: $(cat "$tmp/dry.out")"
pass "a dry run lists the clashes and what it would write, and writes nothing"

tuidev_shell_install "$SRC" managed-block > "$tmp/run1.out" 2>&1
[[ "$TUIDEV_SHELL_COUNT" == 3 && "$TUIDEV_SHELL_WARNS" == 1 && "$TUIDEV_WARNINGS" == 1 ]] \
    || fail "counts after the report: $TUIDEV_SHELL_COUNT findings, $TUIDEV_SHELL_WARNS warning(s), TUIDEV_WARNINGS=$TUIDEV_WARNINGS"
grep -q '^>>> Your zsh startup files' "$tmp/run1.out" || fail "no heading: $(cat "$tmp/run1.out")"
grep -q "^  - ~/.zshrc:2  alias gl is defined here, and tuidev's block sets its own alias gl after it: tuidev's runs. To keep yours, move this line to ~/.zshrc.local" "$tmp/run1.out" \
    || fail "the alias line: $(cat "$tmp/run1.out")"
grep -q '^⚠ ~/.zshrc.local:1  function gc is defined here as .gc().*unalias gc 2>/dev/null' "$tmp/run1.out" || fail "the warning line: $(cat "$tmp/run1.out")"
[[ "$(grep -n 'Your zsh startup files' "$tmp/run1.out" | cut -d: -f1)" -lt "$(grep -n "managed block 'tuidev-zshrc'" "$tmp/run1.out" | cut -d: -f1)" ]] \
    || fail "the clashes are not said before the write"
[[ "$(head -2 "$HOME/.zshrc")" == "$(cat "$tmp/orig")" ]] || fail "the user's lines changed: $(head -3 "$HOME/.zshrc")"
[[ "$(read_managed_block "$HOME/.zshrc" tuidev-zshrc)" == "$(cat "$SRC")" ]] || fail "the block is not the shipped file"
[[ "$(_tuidev_block_check "$HOME/.zshrc" tuidev-zshrc)" == one ]] || fail "markers after the install"
bk="$(ls "$TUIDEV_BACKUP_DIR"/.zshrc.* 2>/dev/null | head -1)"
[[ -n "$bk" ]] && cmp -s "$bk" "$tmp/orig" || fail "no backup of the ~/.zshrc as it was (in $TUIDEV_BACKUP_DIR)"
pass "a real run: clashes said first, the block appended, the user's lines byte for byte, the old file backed up"

cp "$HOME/.zshrc" "$tmp/after1"
tuidev_shell_install "$SRC" managed-block > "$tmp/run2.out" 2>&1
cmp -s "$HOME/.zshrc" "$tmp/after1" || fail "a second run changed ~/.zshrc"
[[ "$(ls -A "$TUIDEV_BACKUP_DIR" | wc -l | tr -d ' ')" == 1 ]] || fail "a second run made another backup: $(ls -A "$TUIDEV_BACKUP_DIR")"
grep -q "up to date" "$tmp/run2.out" || fail "a second run does not say up to date: $(cat "$tmp/run2.out")"
[[ "$TUIDEV_SHELL_COUNT" == 3 ]] && grep -q '~/.zshrc:2  alias gl' "$tmp/run2.out" || fail "a second run lost the findings: $(cat "$tmp/run2.out")"
pass "a second run: the file byte-identical, no new backup, the same findings"

# What `tuidev check` says afterwards: the same list; only warnings when brief.
out="$(tuidev_shell_report check "$SRC" false 2>&1; echo "warns=$TUIDEV_SHELL_WARNS")"
[[ "$out" == *"Shell startup files"*"~/.zshrc:1  oh-my-zsh"*"~/.zshrc.local:1  function gc"*"warns=1" ]] || fail "check, in full: $out"
out="$(tuidev_shell_report check "$SRC" true 2>&1; echo "warns=$TUIDEV_SHELL_WARNS")"
[[ "$out" == *"~/.zshrc.local:1  function gc"*"warns=1" && "$out" != *oh-my-zsh* ]] || fail "check --brief shows notes, or no warning: $out"
rm "$HOME/.zshrc.local"; printf '%s\n' "$B" "$(cat "$SRC")" "$E" > "$HOME/.zshrc"
out="$(tuidev_shell_report check "$SRC" true 2>&1)"; [[ -z "$out" ]] || fail "check --brief with nothing to say printed: $out"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"; [[ "$out" == *"nothing in your zsh startup files clashes"* ]] || fail "check with nothing to say: $out"
printf '%s\n' 'compinit' >> "$HOME/.zshrc"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"; [[ "$out" == *"nothing in your zsh startup files clashes"* ]] || fail "check lists a second compinit, which check_zshrc_compinit counts: $out"
mkdir -p "$TUIDEV_STATE_DIR"; : > "$TUIDEV_STATE_DIR/profile"; printf '%s\n' 'mine' > "$HOME/.zshrc"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"; [[ "$out" == *"~/.zshrc  has no tuidev block"*"tuidev install --core"* ]] || fail "check on an install without the block: $out"
printf '%s\n' "$(tuidev_shell_source_line "$SRC")" > "$HOME/.zshrc"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"; [[ "$out" != *"has no tuidev block"* ]] || fail "check does not see the by-hand source line: $out"
pass "tuidev check: the same list, warnings only when brief, silent or 'nothing clashes' when clean, a missing block named"

# The list is capped for the installer, never for the check.
fresh
for n in ll la lt tree gs ga gc gp gl gd gco gb help md reload loc; do printf "alias %s='mine'\n" "$n"; done > "$HOME/.zshrc"
out="$(DRY_RUN=true; tuidev_shell_install "$SRC" managed-block 2>&1)"
[[ "$(grep -c '^  - ~/.zshrc:' <<<"$out")" == 12 && "$out" == *"  - and 4 more: tuidev check lists them all"* ]] || fail "the installer's list is not capped at 12: $out"
[[ "$(tuidev_shell_report check "$SRC" false 2>&1 | grep -c '^  - ~/.zshrc:')" == 16 ]] || fail "the check does not list all 16"
pass "the installer lists 12 notes and counts the rest; the check lists them all"

# --- 5. files tuidev must not write, and the line to add instead ------------------------
fresh
mkdir -p "$HOME/dotfiles"; printf '%s\n' 'mine' > "$HOME/dotfiles/zshrc"; chmod 600 "$HOME/dotfiles/zshrc"; ln -s dotfiles/zshrc "$HOME/.zshrc"
out="$(tuidev_shell_install "$SRC" managed-block 2>&1)"
[[ -L "$HOME/.zshrc" && "$(readlink "$HOME/.zshrc")" == dotfiles/zshrc ]] || fail "the link was replaced"
[[ "$(head -1 "$HOME/dotfiles/zshrc")" == mine && "$(read_managed_block "$HOME/dotfiles/zshrc" tuidev-zshrc)" == "$(cat "$SRC")" ]] || fail "the link's target did not get the block"
[[ "$(file_mode "$HOME/dotfiles/zshrc")" == 600 ]] || fail "the target's mode changed: $(file_mode "$HOME/dotfiles/zshrc")"
[[ "$out" == *"~/.zshrc  is a link to dotfiles/zshrc: tuidev's block goes into that file, and the link stays a link"* ]] || fail "the link is not said: $out"
bk="$(ls "$TUIDEV_BACKUP_DIR"/.zshrc.* | head -1)"; [[ -f "$bk" && ! -L "$bk" && "$(cat "$bk")" == mine ]] || fail "the backup of a linked ~/.zshrc is not a copy of its content"
pass "a linked ~/.zshrc: said, the link kept, its target written with its mode, a real copy backed up"

LINE="$(tuidev_shell_source_line "$SRC")"
[[ "$LINE" == "source \"$SRC\"" ]] || fail "the by-hand line: $LINE"
if [[ "$(id -u)" != 0 ]]; then
    fresh
    printf '%s\n' 'mine' > "$HOME/.zshrc"; chmod 444 "$HOME/.zshrc"
    out="$(tuidev_shell_install "$SRC" managed-block 2>&1; print_todos)"
    [[ "$(cat "$HOME/.zshrc")" == mine && "$(file_mode "$HOME/.zshrc")" == 444 ]] || fail "a read-only ~/.zshrc was written"
    [[ "$out" == *"⚠ ~/.zshrc  is read-only: tuidev leaves it as it is."*"$LINE"* && "$out" == *"1. Load tuidev's shell setup"*"$LINE"* ]] \
        || fail "a read-only ~/.zshrc: no warning or no to-do with the line: $out"
    [[ "$out" != *"managed block"* ]] || fail "a read-only ~/.zshrc: a write was attempted: $out"
    pass "a read-only ~/.zshrc: left byte for byte, with the one line to add as a to-do"
fi
fresh
ln -s nowhere/zshrc "$HOME/.zshrc"
out="$(tuidev_shell_install "$SRC" managed-block 2>&1; print_todos)"
[[ -L "$HOME/.zshrc" && ! -e "$HOME/nowhere" && "$out" == *"is a link to a file that is not there (nowhere/zshrc)"*"1. Load tuidev's shell setup"* ]] \
    || fail "a link to a missing file: $out"
pass "a ~/.zshrc that links to nothing: nothing written or created, a to-do"

fresh
printf '%s\n' 'export ZDOTDIR="$HOME/.config/zsh"' > "$HOME/.zshenv"; mkdir -p "$HOME/.config/zsh"; printf '%s\n' 'mine' > "$HOME/.config/zsh/.zshrc"
out="$(tuidev_shell_install "$SRC" managed-block 2>&1; print_todos)"
[[ "$(cat "$HOME/.config/zsh/.zshrc")" == mine ]] || fail "the ZDOTDIR .zshrc was edited"
[[ "$(read_managed_block "$HOME/.zshrc" tuidev-zshrc)" == "$(cat "$SRC")" ]] || fail "with a ZDOTDIR, ~/.zshrc did not get the block"
[[ "$out" == *"⚠ ~/.config/zsh/.zshrc  zsh reads this file, not ~/.zshrc"*"source ~/.zshrc"* && "$out" == *"1. Load tuidev's block (zsh reads ~/.config/zsh/.zshrc, not ~/.zshrc): add this line to that file: source ~/.zshrc"* ]] \
    || fail "a ZDOTDIR: no warning or no to-do: $out"
pass "a ZDOTDIR: the block still goes to ~/.zshrc, the ZDOTDIR file is not edited, and the line it needs is a to-do"

fresh
printf '%s\n' "alias gl='git log'" > "$HOME/.zshrc"
out="$(tuidev_shell_install "$SRC" adopt-existing 2>&1)"
[[ "$(cat "$HOME/.zshrc")" == "alias gl='git log'" && "$out" == *"adopt-existing: leaving"* && "$out" != *"Your zsh startup files"* ]] \
    || fail "--adopt-existing with a ~/.zshrc: $out"
pass "--adopt-existing: an existing ~/.zshrc is left as it is, as before, with nothing listed"

# --- 6. --agent-merge ------------------------------------------------------------------
fresh
BIN="$tmp/bin"; mkdir -p "$BIN"
stub() { printf '#!/bin/sh\necho "$0 $*" >> "%s/ran"\n' "$tmp" > "$BIN/$1"; chmod +x "$BIN/$1"; }
PROMPT="$HOME/.config/tuidev/shell-merge.md"
merge() { ( PATH="$BIN:/usr/bin:/bin"; DRY_RUN="${1:-false}"; tuidev_shell_agent_merge "$SRC" 2>&1; echo "cmd=$TUIDEV_SHELL_MERGE_CMD" ); }
printf '%s\n' 'source $ZSH/oh-my-zsh.sh' "alias gl='git log'" 'export GITHUB_TOKEN=ghp_NOTAREALTOKEN' > "$HOME/.zshrc"
tuidev_shell_install "$SRC" managed-block >/dev/null 2>&1
found="$TUIDEV_SHELL_FINDINGS"
out="$(merge)"
[[ "$out" == *"no agent CLI on PATH (claude or codex), so nothing was handed over"*"cmd=" && ! -e "$PROMPT" ]] || fail "no agent CLI: $out"
out="$(TUIDEV_SHELL_FINDINGS=""; merge)"
[[ "$out" == *"nothing in your zsh startup files clashes"*"cmd=" && ! -e "$PROMPT" ]] || fail "nothing to merge: $out"
pass "--agent-merge: no agent CLI, or nothing to merge: says so, writes nothing"

stub codex
out="$(merge)"
[[ "$out" == *'cmd=codex --sandbox read-only --ask-for-approval on-request "$(cat ~/.config/tuidev/shell-merge.md)"' ]] || fail "codex command: $out"
rm -f "$PROMPT"; stub claude
out="$(merge true)"
[[ "$out" == *"[DRY RUN] --agent-merge would write the prompt for claude"*"cmd=" && ! -e "$PROMPT" ]] || fail "--agent-merge under --dry-run wrote or handed over: $out"
out="$(merge)"
[[ "$out" == *'cmd=claude --permission-mode plan "$(cat ~/.config/tuidev/shell-merge.md)"' && "$out" == *"tuidev starts nothing and sends nothing"* ]] || fail "claude command: $out"
[[ "$out" != *bypass* && "$out" != *dangerously* && "$out" != *skip-permissions* && "$out" != *acceptEdits* && "$out" != *"never"* ]] || fail "the command skips the agent's questions: $out"
[[ -f "$PROMPT" && "$(file_mode "$PROMPT")" == 600 ]] || fail "the prompt file: $(ls -l "$PROMPT" 2>&1)"
p="$(cat "$PROMPT")"
for must in "$B" "$E" "Never change anything between the two marker lines" "$SRC" "FILE.before-tuidev-merge" "# tuidev-merge: " \
    "Leave secrets alone" "as a diff and wait for my yes" "no installs, no network, no git commands" "- $HOME/.zshrc" "- $HOME/.zshrc.local" \
    "~/.zshrc:1  oh-my-zsh loads before tuidev's block" "~/.zshrc:2  alias gl is defined here"; do
    [[ "$p" == *"$must"* ]] || fail "the prompt lacks '$must': $p"
done
[[ "$p" != *ghp_* && "$p" != *"git log"* ]] || fail "the prompt carries a line of the user's file, not only its place: $p"
[[ "$(grep -c "^- $HOME/.zshrc.local\$" <<<"$p")" == 1 ]] || fail "a file is listed twice: $p"
[[ ! -e "$tmp/ran" ]] || fail "an agent CLI was started: $(cat "$tmp/ran")"
[[ "$found" == "$TUIDEV_SHELL_FINDINGS" ]] || fail "the hand-over changed the findings"
pass "--agent-merge: a 0600 prompt with the markers, the rules and each finding's place (never a line of the file), the command in a mode that asks, claude before codex, nothing started"

# --- 7. install.sh: the flag, and a dry run end to end ---------------------------------
fresh
out="$("$SH" "$REPO_DIR/install.sh" --help 2>&1)"
[[ "$out" == *"[--agent-merge]"* && "$out" == *"--agent-merge  "*"tuidev starts nothing"* ]] || fail "--help does not list --agent-merge: $out"
printf '%s\n' 'source $ZSH/oh-my-zsh.sh' 'bindkey -v' > "$HOME/.zshrc"; cp "$HOME/.zshrc" "$tmp/orig"
out="$(PATH="$BIN:$PATH" "$SH" "$REPO_DIR/install.sh" --profile minimal --dry-run < /dev/null 2>&1)" || fail "install.sh --dry-run failed: $(tail -5 <<<"$out")"
[[ "$out" == *"Configuring the shell"*"Your zsh startup files"*"~/.zshrc:2  vi keys are selected here"*"would write managed block 'tuidev-zshrc'"* ]] \
    || fail "install.sh does not list the clashes before the write: $(sed -n '/Configuring the shell/,/starship/p' <<<"$out")"
[[ "$out" == *"Your zshrc lines:    2 meet tuidev's block (listed above)"*"tuidev install --agent-merge"* ]] || fail "the offer of --agent-merge is missing: $(grep -n 'zshrc lines' <<<"$out")"
out="$(PATH="$BIN:$PATH" "$SH" "$REPO_DIR/install.sh" --profile minimal --agent-merge --dry-run < /dev/null 2>&1)" || fail "install.sh --agent-merge --dry-run failed"
[[ "$out" == *"[DRY RUN] --agent-merge would write the prompt for claude"* && "$out" != *"Your zshrc lines:"* ]] || fail "--agent-merge --dry-run: $(grep -n 'agent-merge\|zshrc lines' <<<"$out")"
cmp -s "$HOME/.zshrc" "$tmp/orig" && [[ ! -e "$HOME/.config/tuidev" && ! -e "$tmp/ran" ]] || fail "a dry run of install.sh wrote something or started an agent: $(ls -A "$HOME")"
rm -f "$HOME/.zshrc"
out="$("$SH" "$REPO_DIR/install.sh" --profile minimal --dry-run < /dev/null 2>&1)"
[[ "$out" != *"Your zsh startup files"* && "$out" != *"Your zshrc lines"* ]] || fail "a home without a ~/.zshrc is told about clashes: $(grep -n 'zsh' <<<"$out")"
pass "install.sh: --agent-merge in --help; a dry run lists the clashes before the write and offers the flag; nothing written, nothing started; silent on a new home"

# --- 8. the block under zsh, beside lines that used to break it ------------------------
if ! command -v zsh >/dev/null 2>&1; then
    echo "SKIP: no zsh (the block beside clashing lines)"
else
    fresh
    unset FNM_DIR FNM_MULTISHELL_PATH
    # Stubs in ~/.local/bin, which the block puts first on PATH (ahead of a
    # Homebrew that has the real ones): each records that it was started.
    ZB="$HOME/.local/bin"; mkdir -p "$ZB"
    for c in starship fnm; do printf '#!/bin/sh\necho "%s $*" >> "%s/zran"\n' "$c" "$tmp" > "$ZB/$c"; chmod +x "$ZB/$c"; done
    zrc() {  # zrc PRELUDE... — a ~/.zshrc of PRELUDE lines then the block, sourced by a plain zsh; prints what it left
        { printf '%s\n' "$@"; printf '%s\n' "$B"; cat "$SRC"; printf '%s\n' "$E" 'print END-OF-ZSHRC'; } > "$HOME/.zshrc"
        rm -f "$tmp/zran"
        PATH="$ZB:$PATH" zsh -fc 'source ~/.zshrc; print "hist=$HISTSIZE/$SAVEHIST file=$HISTFILE"; print "mkcd=$(whence -w mkcd) bench=$(whence -w bench)"' < /dev/null 2>&1
    }
    out="$(zrc "alias mkcd='echo mine'" "alias bench='echo mine'" "alias tui-update='echo mine'")"
    [[ "$out" == *END-OF-ZSHRC* && "$out" != *"defining function based on alias"* && "$out" != *"parse error"* ]] || fail "an alias named like one of the block's functions stops ~/.zshrc: $out"
    [[ "$out" == *"mkcd=mkcd: function bench=bench: function"* ]] || fail "the block's functions are not defined over the aliases: $out"
    pass "zsh: an alias named like a function of the block (mkcd, bench) no longer stops ~/.zshrc being read"

    out="$(zrc)"
    [[ "$out" == *"hist=50000/50000 file=$HOME/.zsh_history"* ]] || fail "history defaults: $out"
    out="$(zrc 'HISTSIZE=900000' 'SAVEHIST=800000')"
    [[ "$out" == *"hist=900000/800000 "* ]] || fail "a larger history set above the block was lowered: $out"
    out="$(zrc 'HISTSIZE=100' 'SAVEHIST=100')"
    [[ "$out" == *"hist=50000/50000 "* ]] || fail "a small history set above the block was not raised: $out"
    pass "zsh: history is raised to 50000, and a larger one set above the block is never lowered"

    zrc >/dev/null
    grep -q '^starship init zsh' "$tmp/zran" && grep -q '^fnm env --use-on-cd' "$tmp/zran" || fail "fixture: the block alone does not start starship and fnm: $(cat "$tmp/zran" 2>&1)"
    zrc 'prompt_starship_precmd() { : }' '_fnm_autoload_hook() { : }' >/dev/null
    [[ ! -e "$tmp/zran" ]] || fail "the block started starship or fnm again in a shell that has them: $(cat "$tmp/zran")"
    pass "zsh: Starship and fnm are started once per shell (not again after a line of yours, or a reload)"
fi

echo "all shell clash tests passed"
