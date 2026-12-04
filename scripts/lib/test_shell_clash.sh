#!/bin/bash
# Tests for scripts/lib/shell_clash.sh and what it guards in the shipped
# configs/zsh/.zshrc: the probe of the user's own zsh startup files (one
# fixture per clash class), the installer's ~/.zshrc step (the block appended,
# the user's lines kept, a backup, idempotent, a dry run writes nothing, a
# link kept, a read-only file and a ZDOTDIR handled with the line to add, a
# ZDOTDIR .zshrc that is ~/.zshrc itself, an editor's temporary ZDOTDIR),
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
[[ " $_TSC_OPTS " == *" INC_APPEND_HISTORY_TIME "* && " $_TSC_OPTS " != *" local_options "* ]] || fail "options read from the block: $_TSC_OPTS"
[[ " $_TSC_FUNCS " != *" _cache_init "* ]] || fail "a private function is in the list: $_TSC_FUNCS"
# cd is only taken away: its alias, and the function that hands over to z.
[[ " $_TSC_UNALIAS " == *" cd "* && " $_TSC_FUNCS " != *" cd "* && " $_TSC_ALIASES " != *" cd "* ]] || fail "cd is not only unaliased by the block: unalias [$_TSC_UNALIAS] functions [$_TSC_FUNCS]"
[[ "${_TSC_UNFUNC# }" == cd ]] || fail "the functions the block may remove are not just cd: [$_TSC_UNFUNC]"
# Every function the block defines as `name() {` has its alias dropped first:
# zsh stops reading the file at such a line when `name` is an alias.
paren="$(sed -n 's/^\([A-Za-z][A-Za-z0-9_.:-]*\)() *{.*/\1/p' "$SRC")"
[[ -n "$paren" ]] || fail "fixture: the block defines no name() function"
for n in $paren; do
    [[ " $_TSC_UNALIAS " == *" $n "* ]] || fail "the block defines $n() without an unalias $n first: an alias $n above the block stops zsh reading ~/.zshrc"
done
pass "names: aliases, functions, options and what the block takes away (cd) are read from the shipped block; every name() function is unaliased first"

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
unsetopt inc_append_history_time
setopt NO_AUTO_CD notify
HISTFILE=~/.cache/zsh/history
eval "$(pyenv init -)"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
[[ -z $TMUX ]] && exec tmux
EOF
out="$(probe)"
want framework before oh-my-zsh
want prompt before ZSH_THEME "set"
want plugin before zsh-autosuggestions; want plugin before zsh-syntax-highlighting
want compinit before compinit
for t in starship zoxide fzf atuin fnm; do want init before "$t"; done
want name before ll alias:alias; want name before gl alias:alias; want name before gs function:alias
want name before mkcd alias:function; want name before bench function:function
wantnot name before glow   # an alias the block does not remove stays in front of its function: no clash
want key before "bindkey -v"; want key before Ctrl-R; wantnot key before Up
want option before INC_APPEND_HISTORY_TIME; want option before AUTO_CD; want option before HISTFILE
want toolchain before pyenv; want toolchain before nvm
want stop before "exec"
[[ "$(printf '%s\n' "$out" | awk -F'\t' '$6 == "gl" { print $3 ":" $4 }')" == "$HOME/.zshrc:12" ]] || fail "file and line of a finding: $out"
[[ "$out" != *$'\t\t'* ]] && ! printf '%s\n' "$out" | awk -F'\t' 'NF != 7 { f = 1 } END { exit !f }' || fail "a finding without its seven fields: $out"
pass "before the block: framework, prompt, plugins, compinit, tool inits, names, keys, options, toolchains and an early exec are each found, with file and line"

# The prompts that redraw themselves, and the other frameworks.
printf '%s\n' 'source ~/powerlevel10k/powerlevel10k.zsh-theme' 'autoload -U promptinit; promptinit' 'prompt adam1' \
    'zinit light zsh-users/zsh-completions' 'antidote load' 'PROMPT="%~ %# "' > "$HOME/.zshrc"
out="$(probe)"
want prompt before powerlevel10k redraws; want prompt before prompt "set"; want prompt before PROMPT "set"
want framework before zinit; want framework before antidote
said="$(_tuidev_shell_lines "$out" "$SRC")"
[[ "$said" == *"~/.zshrc:3  a prompt theme is chosen here (the prompt command); tuidev's block starts Starship after it"* ]] || fail "the prompt command is not said: $said"
printf '%s\n' 'ZSH_THEME="agnoster-mine"' 'export PS1="secret-prompt> "' > "$HOME/.zshrc"; printf '%s\n' 'prompt walters' "ZSH_THEME='later-theme'" > "$HOME/.zshrc.local"
out="$(probe)"; said="$(_tuidev_shell_lines "$out" "$SRC")"
want prompt before ZSH_THEME "set"; want prompt before PROMPT "set"; want prompt "local" prompt "set"
[[ "$said" == *"~/.zshrc:1  a theme is set here (ZSH_THEME); tuidev's block starts Starship after it, which replaces that prompt"* \
    && "$said" == *"~/.zshrc.local:1  a prompt theme is chosen here (the prompt command), after tuidev's block has started Starship"* ]] || fail "a theme is not said as a theme: $said"
for v in agnoster secret-prompt walters later-theme robbyrussell adam1; do
    [[ "$out$said" != *"$v"* ]] || fail "the value of a theme or prompt line is printed ($v): $out / $said"
done
rm -f "$HOME/.zshrc.local"
pass "prompts: one that redraws itself (powerlevel10k) is told apart from one that is set once; which theme or prompt is never printed; zinit and antidote are frameworks"

# cd: the block takes an alias cd away, and zoxide's cd function with it.
printf '%s\n' 'alias cd=z' > "$HOME/.zshrc"
out="$(probe)"; said="$(_tuidev_shell_lines "$out" "$SRC")"
want name before cd alias:removed
[[ "$said" == *"~/.zshrc:1  alias cd is set here; tuidev's block removes it: under the block, cd is the shell's own cd and never jumps. To keep yours, move this line to ~/.zshrc.local"* ]] || fail "alias cd=z above the block: $said"
for form in 'eval "$(zoxide init zsh --cmd cd)"' 'eval "$(zoxide init --cmd=cd zsh)"' "source <(zoxide init zsh --cmd 'cd' --hook pwd)"; do
    printf '%s\n' '# zoxide' "$form" > "$HOME/.zshrc"
    out="$(probe)"; said="$(_tuidev_shell_lines "$out" "$SRC")"
    want init before zoxide cmd-cd
    [[ "$said" == *"~/.zshrc:2  zoxide is set up here as cd (--cmd cd)."*"cd is the shell's own cd and never jumps. To keep zoxide as cd, move this line to ~/.zshrc.local"* && "$said" != *harmless* ]] \
        || fail "'$form' above the block: $said"
done
printf '%s\n' 'eval "$(zoxide init zsh --cmd cdx)"' 'eval "$(zoxide init zsh --cmd j)"' > "$HOME/.zshrc"
out="$(probe)"; want init before zoxide; wantnot init before zoxide cmd-cd
[[ "$(_tuidev_shell_lines "$out" "$SRC")" == *"zoxide is set up here and again in tuidev's block, which sets it up as z and zi"* ]] || fail "a plain zoxide init above the block: $(_tuidev_shell_lines "$out" "$SRC")"
printf '%s\n' 'cd() { z "$@"; }' > "$HOME/.zshrc"
out="$(probe)"; want name before cd function:removed
[[ "$(_tuidev_shell_lines "$out" "$SRC")" == *"function cd is defined here. tuidev's block removes a cd function that hands over to z"*"leaves any other cd function as it is"* ]] || fail "a cd function above the block: $(_tuidev_shell_lines "$out" "$SRC")"
# Below the block, or in ~/.zshrc.local, either one is how to keep zoxide as cd: not a finding.
{ printf '%s\n' "$B" 'tuidev lines' "$E" 'alias cd=z'; } > "$HOME/.zshrc"
printf '%s\n' 'eval "$(zoxide init zsh --cmd cd)"' 'function cd { z "$@" }' > "$HOME/.zshrc.local"
out="$(probe)"; [[ -z "$out" ]] || fail "zoxide as cd after the block is a finding: $out"
rm -f "$HOME/.zshrc.local"
# Of these, alias cd and zoxide --cmd cd are warnings: what that line does
# changes, and `tuidev check --brief` after an update shows only warnings.
for form in 'alias cd=z' 'eval "$(zoxide init zsh --cmd cd)"'; do
    printf '%s\n' "$form" "alias gl='git log'" > "$HOME/.zshrc"
    out="$(probe)"
    [[ "$(printf '%s\n' "$out" | awk -F'\t' '$1 == "warn" { print $6 }')" == "$(sed -n 's/^alias cd=.*/cd/p; s/.*zoxide.*/zoxide/p' <<<"$form")" ]] \
        || fail "'$form' is not the one warning: $out"
    out="$(tuidev_shell_report check "$SRC" true 2>&1)"
    [[ "$out" == *"~/.zshrc:1  "*"never jumps"* && "$out" != *"alias gl"* ]] || fail "check --brief does not show '$form': $out"
done
printf '%s\n' 'cd() { z "$@"; }' > "$HOME/.zshrc"
out="$(probe)"; [[ "$out" == note$'\t'* ]] || fail "a cd function is no longer a note: $out"
pass "cd: alias cd=z, zoxide init --cmd cd and a cd function above the block are named with what happens to them (the first two as warnings); after the block or in ~/.zshrc.local they are not findings"

# After the block, and ~/.zshrc.local: yours win there, so only what is done
# twice, or what stops the file, is a finding.
{ printf '%s\n' "alias gd='git diff --stat'" "$B" 'tuidev lines' "alias inside='not the user'" "$E"
  printf '%s\n' 'eval "$(atuin init zsh)"' "alias ll='ls -l'" 'bindkey -v' 'unsetopt inc_append_history_time' 'compinit' 'gc() { git commit -m "$*"; }'; } > "$HOME/.zshrc"
printf '%s\n' 'function gp { git push --force-with-lease; }' 'unalias gb' 'gb() { git branch -vv; }' "alias gs='git status -sb'" 'eval "$(starship init zsh)"' > "$HOME/.zshrc.local"
out="$(probe)"
want name before gd alias:alias
want init after atuin; want compinit after compinit
wantnot name after ll; wantnot key after "bindkey -v"; wantnot option after INC_APPEND_HISTORY_TIME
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

# A sourced file that is a link (stow, a dotfiles repo) is followed to its
# target, which is what is read and named, under the same rules; a loop, a
# target outside HOME or named like secrets is not.
fresh
mkdir -p "$HOME/dotfiles/zsh" "$HOME/.zsh"
printf '%s\n' "alias gl='git log'" > "$HOME/dotfiles/zsh/aliases.zsh"; ln -s ../dotfiles/zsh/aliases.zsh "$HOME/.zsh/aliases.zsh"
printf '%s\n' "alias gs='SECRET'" > "$HOME/dotfiles/zsh/secrets.zsh"; ln -s ../dotfiles/zsh/secrets.zsh "$HOME/.zsh/keys.zsh"
printf '%s\n' "alias gp='OUTSIDE'" > "$tmp/outside.zsh"; ln -s "$tmp/outside.zsh" "$HOME/.zsh/out.zsh"
ln -s loop2.zsh "$HOME/.zsh/loop1.zsh"; ln -s loop1.zsh "$HOME/.zsh/loop2.zsh"
ln -s ../../../../../../../../../../../../../../../etc/hosts "$HOME/.zsh/up.zsh"
printf '%s\n' 'source ~/.zsh/aliases.zsh' 'source ~/.zsh/keys.zsh' 'source ~/.zsh/out.zsh' 'source ~/.zsh/loop1.zsh' 'source ~/.zsh/up.zsh' > "$HOME/.zshrc"
out="$(probe)"
want name before gl alias:alias; wantnot name before gs; wantnot name before gp
[[ "$(printf '%s\n' "$out" | awk -F'\t' '$6 == "gl" { print $3 ":" $4 }')" == "$(cd "$HOME/dotfiles/zsh" && pwd -P)/aliases.zsh:1" ]] || fail "a linked sourced file: the finding does not name its target: $out"
pass "sourced files: a link is followed to its target (named in the finding); a loop, a target outside HOME and one named like secrets are not"

# oh-my-zsh plugins=(...): fzf and zoxide set those tools up, on one line or several.
fresh
printf '%s\n' 'plugins=(git fzf zoxide)' 'source $ZSH/oh-my-zsh.sh' > "$HOME/.zshrc"
out="$(probe)"; want init before fzf; want init before zoxide; want framework before oh-my-zsh
printf '%s\n' 'plugins=(' '  git' '  fzf   # keys' '  zsh-autosuggestions' ')' 'alias fzfx=1' > "$HOME/.zshrc"
out="$(probe)"; want init before fzf; want plugin before zsh-autosuggestions; wantnot init before zoxide
[[ "$(printf '%s\n' "$out" | awk -F'\t' '$2 == "init" && $6 == "fzf" { print $4 }')" == 3 ]] || fail "plugins on several lines: the fzf finding's line: $out"
printf '%s\n' 'plugins=(git fzf-tab zoxided)' > "$HOME/.zshrc"
out="$(probe)"; [[ -z "$out" ]] || fail "plugins named like fzf or zoxide are findings: $out"
pass "oh-my-zsh plugins: fzf and zoxide count as those tools set up (one line or several); fzf-tab does not"

# The names are looked for below HOME: a home under /private/..., or a user
# called token, does not stop every sourced file being read.
(
    HOME="$tmp/private/Users/token-secret.history"; mkdir -p "$HOME/.zsh" "$HOME/.config/zsh"
    printf '%s\n' "alias gl='git log'" > "$HOME/.zsh/aliases.zsh"
    printf '%s\n' "alias gs='SECRETFILE'" > "$HOME/.config/zsh/secrets.zsh"
    printf '%s\n' "alias ga='TOKENS'" > "$HOME/.zsh/Tokens.zsh"
    printf '%s\n' 'source ~/.zsh/aliases.zsh' 'source ~/.config/zsh/secrets.zsh' 'source $HOME/.zsh/Tokens.zsh' > "$HOME/.zshrc"
    out="$(probe)"
    want name before gl alias:alias; wantnot name before gs; wantnot name before ga
    _tuidev_shell_follow "$HOME/.zsh/aliases.zsh" >/dev/null || fail "a plain file under a home called private/token is not followed"
    ! _tuidev_shell_follow "$HOME/.config/zsh/secrets.zsh" >/dev/null || fail "a secrets file is followed"
) || exit 1
pass "sourced files: 'private', 'token' or 'history' in the home directory's own path stops nothing; in the path below it, it still does"

# --- 3. the file itself: a link, read-only, ZDOTDIR, chezmoi ---------------------------
fresh
mkdir -p "$HOME/dotfiles"; printf '%s\n' 'mine' > "$HOME/dotfiles/zshrc"; ln -s dotfiles/zshrc "$HOME/.zshrc"
out="$(probe)"; want target before symlink dotfiles/zshrc
rm "$HOME/.zshrc"; ln -s dotfiles/missing "$HOME/.zshrc"
out="$(probe)"; want target before dangling dotfiles/missing
rm "$HOME/.zshrc"; printf '%s\n' "$B" 'half a block' > "$HOME/.zshrc"
out="$(probe)"; want target before markers
printf '%s\n' 'mine' > "$HOME/.zshrc"; chmod 444 "$HOME/.zshrc"
out="$(probe)"; want target before readonly
chmod 644 "$HOME/.zshrc"
pass "the file: a link, a link to nothing, a read-only file and markers that do not pair up are findings"

# Markers that do not pair up (a begin with no end, two blocks): tuidev's own
# lines are still not the user's. Only the markers warning and the user's
# own lines are findings, so the list (and the --agent-merge prompt) holds
# nothing of the block's.
for shape in no-end two-blocks trailing-space; do
    fresh
    case "$shape" in
        no-end)     { printf '%s\n' "alias gl='git log'" "$B"; cat "$SRC"; } > "$HOME/.zshrc" ;;
        two-blocks) { printf '%s\n' "alias gl='git log'" "$B"; cat "$SRC"; printf '%s\n' "$E" "$B"; cat "$SRC"; printf '%s\n' "$E"; } > "$HOME/.zshrc" ;;
        trailing-space) { printf '%s\n' "alias gl='git log'" "$B "; cat "$SRC"; printf '%s\r\n' "$E"; } > "$HOME/.zshrc" ;;
    esac
    out="$(probe)"
    want target before markers; want name before gl alias:alias
    [[ "$(grep -c . <<<"$out")" == 2 ]] || fail "markers that do not pair up ($shape): tuidev's own lines are findings: $out"
done
pass "markers that do not pair up (no end, two blocks, a stray blank or CR): the markers warning and the user's lines, never the block's own"

fresh
zd() { tuidev_zsh_dir; printf '%s|%s\n' "$TUIDEV_ZSH_DIR" "$TUIDEV_ZSH_DIR_FROM"; }
[[ "$(zd)" == "$HOME|" ]] || fail "no ZDOTDIR: $(zd)"
mkdir -p "$tmp/zd" "$tmp/zd-empty"; : > "$tmp/zd/.zshrc"
[[ "$(ZDOTDIR="$tmp/zd/" zd)" == "$tmp/zd|env" ]] || fail "ZDOTDIR in the environment: $(ZDOTDIR="$tmp/zd/" zd)"
[[ "$(ZDOTDIR="$HOME" zd)" == "$HOME|" ]] || fail "ZDOTDIR=HOME is not a ZDOTDIR: $(ZDOTDIR="$HOME" zd)"
[[ "$(ZDOTDIR="$HOME/" zd)" == "$HOME|" && "$(ZDOTDIR=/ zd)" == "$HOME|" ]] || fail "ZDOTDIR=HOME/ or /: $(ZDOTDIR="$HOME/" zd) $(ZDOTDIR=/ zd)"
# One that cannot be the user's is passed over: no .zshrc in it and not what
# ~/.zshenv sets, or under a temporary directory (an editor's terminal).
[[ "$(ZDOTDIR="$tmp/zd-empty" zd)" == "$HOME|" ]] || fail "a ZDOTDIR without a .zshrc, not set in ~/.zshenv: $(ZDOTDIR="$tmp/zd-empty" zd)"
[[ "$(ZDOTDIR="$tmp/nowhere" zd)" == "$HOME|" ]] || fail "a ZDOTDIR that is not there: $(ZDOTDIR="$tmp/nowhere" zd)"
ED="$tmp/T/vscode-zsh"; mkdir -p "$ED"; printf '%s\n' 'source ~/.zshrc' > "$ED/.zshrc"
[[ "$(TMPDIR="$tmp/T" ZDOTDIR="$ED" zd)" == "$HOME|" && "$(TMPDIR="$tmp/T/" ZDOTDIR="$ED/" zd)" == "$HOME|" ]] || fail "an editor's ZDOTDIR under TMPDIR: $(TMPDIR="$tmp/T" ZDOTDIR="$ED" zd)"
[[ "$(TMPDIR="$tmp/elsewhere" ZDOTDIR="$ED" zd)" == "$ED|env" ]] || fail "the same directory when it is not under a temporary one: $(TMPDIR="$tmp/elsewhere" ZDOTDIR="$ED" zd)"
( HOME=/nonexistent/home; unset TMPDIR
  for d in /tmp/x /private/tmp/x/y /var/tmp/x /var/folders/ab/cd/T/vscode-zsh /private/var/folders/ab/T/x; do _tuidev_shell_is_temp "$d" || fail "$d is not seen as temporary"; done
  for d in /nonexistent/home/.config/zsh /Users/NAME/.config/zsh /tmpx/zsh /var/foldersx; do ! _tuidev_shell_is_temp "$d" || fail "$d is seen as temporary"; done
  HOME=/tmp/throwaway/home; ! _tuidev_shell_is_temp /tmp/throwaway/zd || fail "a temporary directory that HOME is under counts"
) || exit 1
out="$(TMPDIR="$tmp/T" ZDOTDIR="$ED" probe)"; [[ -z "$out" ]] || fail "an editor's temporary ZDOTDIR has findings: $out"
for form in 'export ZDOTDIR="$HOME/.config/zsh"' 'ZDOTDIR=~/.config/zsh' 'export ZDOTDIR=${XDG_CONFIG_HOME:-$HOME/.config}/zsh  # mine' "  ZDOTDIR='\${HOME}/.config/zsh';"; do
    printf '%s\n' '# env' "$form" > "$HOME/.zshenv"
    [[ "$(zd)" == "$HOME/.config/zsh|zshenv:2" ]] || fail "ZDOTDIR from '$form': $(zd)"
done
# The environment's is taken when it is what ~/.zshenv sets (no .zshrc there
# yet), and an editor's falls back to the line in ~/.zshenv.
[[ "$(ZDOTDIR="$HOME/.config/zsh" zd)" == "$HOME/.config/zsh|env" ]] || fail "ZDOTDIR in the environment and in ~/.zshenv: $(ZDOTDIR="$HOME/.config/zsh" zd)"
[[ "$(TMPDIR="$tmp/T" ZDOTDIR="$ED" zd)" == "$HOME/.config/zsh|zshenv:2" ]] || fail "an editor's ZDOTDIR with a ZDOTDIR line in ~/.zshenv: $(TMPDIR="$tmp/T" ZDOTDIR="$ED" zd)"
[[ "$(ZDOTDIR="$tmp/zd-empty" zd)" == "$HOME/.config/zsh|zshenv:2" ]] || fail "a ZDOTDIR without a .zshrc, another in ~/.zshenv: $(ZDOTDIR="$tmp/zd-empty" zd)"
printf '%s\n' 'export ZDOTDIR="$(somecmd)/zsh"' > "$HOME/.zshenv"
[[ "$(zd)" == "$HOME|unknown:1" ]] || fail "a ZDOTDIR that would have to be run: $(zd)"
out="$(probe)"; want target before zdotdir-unknown
[[ "$(ZDOTDIR="$tmp/zd-empty" zd)" == "$tmp/zd-empty|env" ]] || fail "the environment has the value of a line that could not be read: $(ZDOTDIR="$tmp/zd-empty" zd)"
[[ "$(TMPDIR="$tmp/T" ZDOTDIR="$ED" zd)" == "$HOME|unknown:1" ]] || fail "an editor's ZDOTDIR, an unreadable line in ~/.zshenv: $(TMPDIR="$tmp/T" ZDOTDIR="$ED" zd)"
printf '%s\n' 'export ZDOTDIR="$HOME/.config/zsh"' > "$HOME/.zshenv"
mkdir -p "$HOME/.config/zsh"; printf '%s\n' "alias gl='git log'" > "$HOME/.config/zsh/.zshrc"
out="$(probe)"; want target before zdotdir "$HOME/.config/zsh"; want name before gl alias:alias
printf '%s\n' '[[ -f ~/.zshrc ]] && source ~/.zshrc' >> "$HOME/.config/zsh/.zshrc"
out="$(probe)"; want target before zdotdir-ok; wantnot target before zdotdir
# What a ZDOTDIR .zshrc does after it sources ~/.zshrc comes after the block:
# its aliases and keys win there, and are not said to lose.
printf '%s\n' "alias gl='git log'" 'source ~/.zshrc' "alias gs='git status'" 'bindkey -v' 'gc() { git commit; }' > "$HOME/.config/zsh/.zshrc"
out="$(probe)"
want target before zdotdir-ok; want name before gl alias:alias
wantnot name before gs; wantnot key before "bindkey -v"; want name after gc function-paren:alias
pass "ZDOTDIR: read from the environment or a plain line in ~/.zshenv (never run); one that cannot be the user's (an editor's temporary directory, no .zshrc and not in ~/.zshenv) is passed over; its .zshrc is scanned (after its 'source ~/.zshrc', as after the block), and warned about until it sources ~/.zshrc"

# $ZDOTDIR/.zshrc and ~/.zshrc are one file (a link, either way round): the
# home case. No zdotdir finding, no second scan (it would list tuidev's own
# block as the user's lines), and nothing to add.
for way in home-links zdotdir-links; do
    fresh
    printf '%s\n' 'export ZDOTDIR="$HOME/.config/zsh"' "alias gd='git diff --stat'" > "$HOME/.zshenv"; mkdir -p "$HOME/.config/zsh"
    if [[ "$way" == home-links ]]; then
        real="$HOME/.config/zsh/.zshrc"; ln -s .config/zsh/.zshrc "$HOME/.zshrc"; nfind=3   # the link, gl, gd
    else
        real="$HOME/.zshrc"; ln -s ../../.zshrc "$HOME/.config/zsh/.zshrc"; ln -s ../../.zshenv "$HOME/.config/zsh/.zshenv"; nfind=2   # gl, gd
    fi
    { printf '%s\n' "alias gl='git log'" "$B"; cat "$SRC"; printf '%s\n' "$E" 'bindkey -v'; } > "$real"
    for env in "" "$HOME/.config/zsh"; do
        out="$(ZDOTDIR="$env" probe)"
        wantnot target before zdotdir; wantnot target before zdotdir-ok; wantnot target before zdotdir-unknown
        want name before gl alias:alias; want name before gd alias:alias
        [[ "$(grep -c . <<<"$out")" == "$nfind" ]] || fail "$way (ZDOTDIR in the environment: ${env:-no}): a line of tuidev's own block, or a file read twice, is a finding: $out"
    done
    cp "$real" "$tmp/orig"
    out="$(tuidev_shell_install "$SRC" managed-block 2>&1; print_todos)"
    [[ "$out" != *"source ~/.zshrc"* && "$out" != *"zsh reads this file"* && "$out" != *"To do by hand"* ]] || fail "$way: told to add 'source ~/.zshrc' to the file that is ~/.zshrc: $out"
    cmp -s "$real" "$tmp/orig" && [[ -L "$HOME/.zshrc" || -L "$HOME/.config/zsh/.zshrc" ]] || fail "$way: the file changed on a re-run, or a link was replaced"
    [[ "$out" == *"up to date"* ]] || fail "$way: the block was not found where it is: $out"
done
pass "a ZDOTDIR .zshrc that is ~/.zshrc itself (a link either way): the home case, tuidev's block is not read as the user's lines, and no 'source ~/.zshrc' to-do"

fresh
mkdir -p "$HOME/.local/share/chezmoi"; : > "$HOME/.local/share/chezmoi/private_dot_zshrc.tmpl"; : > "$HOME/.local/share/chezmoi/dot_zshrc.local"
printf '%s\n' 'mine' > "$HOME/.zshrc"
out="$(probe)"; want target before chezmoi private_dot_zshrc.tmpl
rm "$HOME/.local/share/chezmoi/private_dot_zshrc.tmpl"
out="$(probe)"; wantnot target before chezmoi
pass "chezmoi: a ~/.zshrc it manages is a finding (its apply would drop the block); its other files are not"

# --- canary: the probe only reads ------------------------------------------------------
# Every place a line of the user's could be run, expanded or sourced holds a
# command that leaves a file behind. None may appear: not from the probe, the
# report, the check, the installer's dry run or the --agent-merge prompt.
fresh
CAN="$tmp/canary"; mkdir -p "$CAN" "$HOME/.zsh" "$HOME/dotfiles" "$HOME/.config/zsh"
c() { printf '$(touch %s/%s)' "$CAN" "$1"; }
bq() { printf '`touch %s/%s`' "$CAN" "$1"; }
printf '%s\n' "alias gl=\"$(c alias)\"" "source ~/.zsh/$(c srcpath).zsh" "source $(bq srcbq)" ". \"\$HOME/.zsh/linked.zsh\"" \
    "plugins=(git $(c plug) fzf)" "ZSH_THEME=\"$(c theme)\"" "eval \"$(c eval)\"" "HISTFILE=$(c hist)" "[[ -f $(bq test) ]] && return" > "$HOME/.zshrc"
printf '%s\n' "alias gs=\"$(c linked)\"" "source ~/.zsh/$(c deeper)" > "$HOME/dotfiles/linked.zsh"; ln -s ../dotfiles/linked.zsh "$HOME/.zsh/linked.zsh"
printf '%s\n' "export ZDOTDIR=\"$(c zdotdir)\"" "alias ga=$(bq zshenv)" > "$HOME/.zshenv"
printf '%s\n' "eval \"$(c local)\"" > "$HOME/.zshrc.local"
printf '%s\n' "$(c zprofile)" > "$HOME/.zprofile"
mkdir -p "$TUIDEV_STATE_DIR"; : > "$TUIDEV_STATE_DIR/profile"
probe >/dev/null
tuidev_shell_report check "$SRC" false >/dev/null 2>&1
( DRY_RUN=true; tuidev_shell_install "$SRC" managed-block >/dev/null 2>&1 )
( PATH="/usr/bin:/bin"; tuidev_shell_install "$SRC" managed-block >/dev/null 2>&1; tuidev_shell_agent_merge "$SRC" >/dev/null 2>&1 )
[[ -z "$(ls -A "$CAN")" ]] || fail "the probe ran a line of the user's: $(ls -A "$CAN")"
pass "canary: no line of the user's is run or expanded (aliases, sourced paths, a linked sourced file, plugins, ZDOTDIR, eval, ~/.zshrc.local, .zprofile), by the probe, the check, the installer or --agent-merge"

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
# A block that is gone is named where tuidev wrote one (the manifest says
# so). A ~/.zshrc kept as it was (--adopt-existing) has none on purpose.
mkdir -p "$TUIDEV_STATE_DIR"; : > "$TUIDEV_STATE_DIR/profile"; printf '%s\n' 'mine' > "$HOME/.zshrc"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"
[[ "$out" != *"no tuidev block"* && "$out" != *"tuidev install"* && "$out" == *"nothing in your zsh startup files clashes"* ]] || fail "check after --adopt-existing tells the user to write the block: $out"
printf '%s\n' '# manifest' "block tuidev-starship $HOME/.config/starship.toml" "file $HOME/.zshrc" > "$TUIDEV_MANIFEST_FILE"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"; [[ "$out" != *"no tuidev block"* ]] || fail "check, no record of the zshrc block: $out"
printf '%s\n' "block tuidev-zshrc $HOME/.zshrc" >> "$TUIDEV_MANIFEST_FILE"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"
[[ "$out" == *"~/.zshrc  has no tuidev block, though tuidev wrote one into it before"*"tuidev install --core"* ]] || fail "check on an install whose block is gone: $out"
printf '%s\n' "$(tuidev_shell_source_line "$SRC")" > "$HOME/.zshrc"
out="$(tuidev_shell_report check "$SRC" false 2>&1)"; [[ "$out" != *"has no tuidev block"* ]] || fail "check does not see the by-hand source line: $out"
pass "tuidev check: the same list, warnings only when brief, silent or 'nothing clashes' when clean; a block that is gone is named, a ~/.zshrc that was adopted is not"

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
fresh
printf '%s\n' 'mine' > "$HOME/.zshrc"; chmod 444 "$HOME/.zshrc"
out="$(tuidev_shell_install "$SRC" managed-block 2>&1; print_todos)"
[[ "$(cat "$HOME/.zshrc")" == mine && "$(file_mode "$HOME/.zshrc")" == 444 ]] || fail "a read-only ~/.zshrc was written"
[[ "$out" == *"⚠ ~/.zshrc  is read-only: tuidev leaves it as it is."*"$LINE"* && "$out" == *"1. Load tuidev's shell setup"*"$LINE"* ]] \
    || fail "a read-only ~/.zshrc: no warning or no to-do with the line: $out"
[[ "$out" != *"managed block"* ]] || fail "a read-only ~/.zshrc: a write was attempted: $out"
pass "a read-only ~/.zshrc: left byte for byte, with the one line to add as a to-do"

# Read-only, and the block (or the by-hand line) already in it: kept, said
# once as a note. No warning, no to-do (adding the line as well would load
# the setup twice), and `tuidev check --brief` after an update says nothing.
for kind in block line; do
    fresh
    if [[ "$kind" == block ]]; then { printf '%s\n' 'mine' "$B"; cat "$SRC"; printf '%s\n' "$E"; } > "$HOME/.zshrc"
    else printf '%s\n' 'mine' "$LINE" > "$HOME/.zshrc"; fi
    chmod 444 "$HOME/.zshrc"; cp "$HOME/.zshrc" "$tmp/orig"
    out="$(probe)"; want target before readonly-kept "$kind"; wantnot target before readonly
    out="$(tuidev_shell_install "$SRC" managed-block 2>&1; echo "warns=$TUIDEV_SHELL_WARNS all=$TUIDEV_WARNINGS"; print_todos)"
    cmp -s "$HOME/.zshrc" "$tmp/orig" && [[ "$(file_mode "$HOME/.zshrc")" == 444 ]] || fail "read-only with the $kind: the file changed"
    [[ "$out" == *"~/.zshrc  is read-only"* && "$out" == *"warns=0 all=0"* && "$out" != *"⚠"* && "$out" != *"To do"* && "$out" != *"add this line"* ]] \
        || fail "read-only with the $kind in place: a warning or a to-do: $out"
    out="$(tuidev_shell_report check "$SRC" true 2>&1)"; [[ -z "$out" ]] || fail "check --brief, read-only with the $kind in place: $out"
done
pass "a read-only ~/.zshrc that already loads tuidev (the block or the line): a note, no warning, no to-do, nothing in check --brief"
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
# The hand-over is agent_handoff.sh's (test_agent_handoff.sh covers the lib):
# a 0600 prompt under the state dir's handoff/, and `CLI "$(cat FILE)"` printed
# for each agent CLI on PATH, with no flag. The installer starts nothing.
fresh
BIN="$tmp/bin"; mkdir -p "$BIN"
stub() { printf '#!/bin/sh\necho "$0 $*" >> "%s/ran"\n' "$tmp" > "$BIN/$1"; chmod +x "$BIN/$1"; }
HANDOFF="$HOME/.config/tuidev/handoff"
prompts() { ls "$HANDOFF"/shell-merge-*.md 2>/dev/null || true; }
merge() { ( hash -r; PATH="$BIN:/usr/bin:/bin"; DRY_RUN="${1:-false}"; tuidev_shell_agent_merge "$SRC" 2>&1 <<< "y"; echo "cmd=$TUIDEV_SHELL_MERGE_CMD"; echo "file=$TUIDEV_SHELL_MERGE_FILE" ); }
printf '%s\n' 'source $ZSH/oh-my-zsh.sh' "alias gl='git log'" 'export GITHUB_TOKEN=ghp_NOTAREALTOKEN' 'ZSH_THEME="theme-zzq"' 'prompt walterzzq' > "$HOME/.zshrc"
tuidev_shell_install "$SRC" managed-block >/dev/null 2>&1
found="$TUIDEV_SHELL_FINDINGS"
out="$(TUIDEV_SHELL_FINDINGS=""; merge)"
[[ "$out" == *"nothing in your zsh startup files clashes"*"cmd="*"file=" && -z "$(prompts)" ]] || fail "nothing to merge: $out"
out="$(merge true)"
[[ "$out" == *"[DRY RUN] --agent-merge would write the prompt to ~/.config/tuidev/handoff/ and print its path (no agent CLI"*"cmd="*"file=" && -z "$(prompts)" ]] || fail "--agent-merge under --dry-run, no CLI: $out"
pass "--agent-merge: nothing to merge says so and writes nothing; a dry run writes nothing"

# No agent CLI: the prompt is still written, its path printed, no command.
out="$(merge)"
p1="$(prompts)"
[[ -n "$p1" && "$out" == *"No agent CLI (claude, codex) is on PATH. The prompt is in:"*"$p1"*"cmd="$'\n'"file=$p1" ]] || fail "no agent CLI: $out"
rm -f "$p1"
pass "--agent-merge without an agent CLI: the prompt is written and its path printed; no command to run"

stub codex
out="$(merge)"
p1="$(prompts)"
[[ -n "$p1" && "$out" == *"cmd=codex \"\$(cat $p1)\""* ]] || fail "codex command: $out"
rm -f "$p1"; stub claude
out="$(merge true)"
[[ "$out" == *"[DRY RUN] --agent-merge would write the prompt to ~/.config/tuidev/handoff/ and print the command that starts claude on it"*"cmd="$'\n'"file=" && -z "$(prompts)" ]] || fail "--agent-merge under --dry-run wrote or handed over: $out"
out="$(merge)"
PROMPT="$(prompts)"
[[ -n "$PROMPT" && "$out" == *"claude \"\$(cat $PROMPT)\""*"codex \"\$(cat $PROMPT)\""* && "$out" == *"cmd=claude \"\$(cat $PROMPT)\""* ]] || fail "claude command: $out"
[[ "$out" == *"tuidev starts nothing and sends nothing"*"usual mode, where it asks before it edits"* ]] || fail "the hand-over does not say how the agent starts: $out"
[[ "$out" != *bypass* && "$out" != *dangerously* && "$out" != *skip-permissions* && "$out" != *acceptEdits* && "$out" != *--permission-mode* && "$out" != *--sandbox* && "$out" != *--ask-for-approval* && "$out" != *"never"* ]] || fail "the command carries a mode flag: $out"
[[ -f "$PROMPT" && "$(file_mode "$PROMPT")" == 600 && "$(file_mode "$HANDOFF")" == 700 ]] || fail "the prompt file: $(ls -l "$PROMPT" 2>&1)"
p="$(cat "$PROMPT")"
[[ "$(head -n 1 "$PROMPT")" == "# Adapt my zsh startup files to tuidev's block" && "$(grep -c '^# Adapt' "$PROMPT")" == 1 ]] || fail "the prompt's title: $(head -n 3 "$PROMPT")"
for must in "$B" "$E" "Never change anything between the two marker lines" "$SRC" "FILE.before-tuidev-merge" "# tuidev-merge: " \
    "Leave secrets alone" "an .env file, a history file" "as a diff and wait for my yes" "no installs, no network, no git commands" "- $HOME/.zshrc" "- $HOME/.zshrc.local" \
    "~/.zshrc:1  oh-my-zsh loads before tuidev's block" "~/.zshrc:2  alias gl is defined here" "~/.zshrc:4  a theme is set here (ZSH_THEME)" \
    "~/.zshrc:5  a prompt theme is chosen here (the prompt command)"; do
    [[ "$p" == *"$must"* ]] || fail "the prompt lacks '$must': $p"
done
[[ "$p" != *ghp_* && "$p" != *"git log"* && "$p" != *zzq* ]] || fail "the prompt carries a line of the user's file, not only its place: $p"
[[ "$(grep -c "^- $HOME/.zshrc.local\$" <<<"$p")" == 1 ]] || fail "a file is listed twice: $p"
[[ ! -e "$tmp/ran" ]] || fail "an agent CLI was started: $(cat "$tmp/ran")"
[[ "$found" == "$TUIDEV_SHELL_FINDINGS" ]] || fail "the hand-over changed the findings"
pass "--agent-merge: a 0600 prompt with the markers, the rules and each finding's place (never a line of the file), agent_handoff's commands with no flag, claude first, nothing started"

# A finding whose file names a credential path is withheld from the prompt.
rm -f "$PROMPT"
cred="$(printf '%s\n' "$found" | head -n 1 | awk -F'\t' -v OFS='\t' -v f="$HOME/.aws/zsh-extra" '{ $3 = f; print }')"
out="$(TUIDEV_SHELL_FINDINGS="$cred"; merge)"
p="$(cat "$(prompts)")"
[[ "$p" != *".aws"* && "$p" == *"a line was withheld"* ]] || fail "a credential path reached the prompt: $p"
rm -f "$(prompts)"
pass "--agent-merge: a finding that names a credential path is withheld from the prompt (agent_handoff_scrub)"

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
[[ "$out" == *"[DRY RUN] --agent-merge would write the prompt to "*"print the command that starts claude on it"* && "$out" != *"Your zshrc lines:"* ]] || fail "--agent-merge --dry-run: $(grep -n 'agent-merge\|zshrc lines' <<<"$out")"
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

    # cd: what the probe says about `alias cd=z` and `zoxide init --cmd cd`
    # is what the block does. Above the block both are undone; in
    # ~/.zshrc.local both stay, through a reload too. A stand-in for zoxide
    # that prints an init script of zoxide's shape (NAME and NAMEi over
    # __zoxide_z and __zoxide_zi).
    cat > "$ZB/zoxide" <<'STUB'
#!/bin/sh
[ "$1" = init ] || exit 0
cmd=z
while [ $# -gt 0 ]; do
    case "$1" in --cmd) cmd="$2"; shift ;; --cmd=*) cmd="${1#--cmd=}" ;; esac
    shift
done
printf '%s\n' 'function __zoxide_z() { \builtin cd -- "$@" }' 'function __zoxide_zi() { : }' \
    "function ${cmd}() {" '    __zoxide_z "$@"' '}' "function ${cmd}i() {" '    __zoxide_zi "$@"' '}'
STUB
    chmod +x "$ZB/zoxide"
    cdis() {  # cdis PRELUDE... — what cd and z are after PRELUDE, the block and ~/.zshrc.local, and after a reload
        { printf '%s\n' "$@"; printf '%s\n' "$B"; cat "$SRC"; printf '%s\n' "$E"; } > "$HOME/.zshrc"
        # What the other tools on this machine say while they start is not the point here.
        PATH="$ZB:$PATH" zsh -fc 'source ~/.zshrc 2>/dev/null; print -r -- "cd=${$(whence -w cd)#cd: } alias=${aliases[cd]-} z=${$(whence -w z)#z: }"
            source ~/.zshrc 2>/dev/null; print -r -- "reload: cd=${$(whence -w cd)#cd: } alias=${aliases[cd]-} zoxide=${${functions[cd]-}[(w)1]}"' < /dev/null 2>&1
    }
    rm -f "$HOME/.zshrc.local"
    for above in 'alias cd=z' 'eval "$(zoxide init zsh --cmd cd)"' 'function cd { z "$@" }'; do
        out="$(cdis "$above")"
        [[ "$out" == "cd=builtin alias= z=function"$'\n'"reload: cd=builtin alias= zoxide=" ]] || fail "'$above' above the block is not undone (cd is not the shell's own): $out"
    done
    out="$(cdis 'function cd { builtin cd "$@" && print mine }')"
    [[ "$out" == "cd=function alias= z=function"$'\n'"reload: cd=function alias= zoxide=builtin" ]] || fail "a cd function of the user's own, above the block, was removed: $out"
    printf '%s\n' 'eval "$(zoxide init zsh --cmd cd)"' > "$HOME/.zshrc.local"
    out="$(cdis)"
    [[ "$out" == "cd=function alias= z=function"$'\n'"reload: cd=function alias= zoxide=__zoxide_z" ]] || fail "zoxide init --cmd cd in ~/.zshrc.local does not keep zoxide as cd: $out"
    printf '%s\n' 'alias cd=z' > "$HOME/.zshrc.local"
    out="$(cdis)"
    [[ "$out" == "cd=alias alias=z z=function"$'\n'"reload: cd=alias alias=z zoxide=" ]] || fail "alias cd=z in ~/.zshrc.local does not stay: $out"
    rm -f "$HOME/.zshrc.local"
    pass "zsh: alias cd=z and zoxide init --cmd cd above the block are undone (cd is the shell's own), a cd function of your own stays; in ~/.zshrc.local both keep zoxide as cd, through a reload"
fi

echo "all shell clash tests passed"
