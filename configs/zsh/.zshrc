# tuidev's shipped zsh config, installed as the managed block `tuidev-zshrc`.
# Your own lines go outside the block or in ~/.zshrc.local, which is sourced last.

# tuidev env: written by install.sh, exports TUIDEV_REPO, TUIDEV_PROFILE and
# TUIDEV_SUGGEST_KEY (the key that accepts the grey suggestion, see below).
# Kept at the top so every downstream block (update helpers, pack fragments)
# can rely on these.
_tuidev_state="${XDG_CONFIG_HOME:-$HOME/.config}/tuidev"
[[ -f "$_tuidev_state/env" ]] && . "$_tuidev_state/env"

# Open files: macOS starts every process with a soft limit of 256 and Linux
# with 1024. Node raises its own; file watchers, test runners and databases
# started from this shell may not, and fail with EMFILE once several agents
# run. Raised only when the current limit is a lower number (never lowered,
# never past the hard limit). Everything started from this shell inherits it.
() {
  local soft="$(ulimit -n)" hard="$(ulimit -Hn)" want=65536
  [[ $hard == <-> ]] && (( hard < want )) && want=$hard
  [[ $soft == <-> ]] && (( soft < want )) && ulimit -n $want 2>/dev/null
  return 0
}

# ============================================================================
# Environment Variables
# ============================================================================
# EDITOR/VISUAL are set once PATH is complete (see "Editor" below).

# _cache_init NAME CMD... — source the init script CMD prints, cached in
# $XDG_CACHE_HOME/zsh/init-NAME.zsh. CMD runs again only when its binary is
# replaced (new resolved path, e.g. a Homebrew upgrade) or rewritten in place
# (newer than the cache), or when the command line itself changes. Returns
# non-zero, sourcing nothing, if CMD is missing or fails. The script is written
# to a per-shell temp file and moved into place, so a shell starting in
# parallel never sources a half-written cache. A CMD that prints nothing is
# not cached (`brew shellenv` prints nothing when PATH already starts with its
# prefix, as in a nested shell): there is nothing to source, and the next
# shell asks again, so an empty cache never stands in for the real script.
# Words of the form VAR=value before CMD are not run: they are settings CMD
# reads from its environment when it prints the script (zoxide's _ZO_ECHO).
# CMD gets them in its environment, this shell and what it starts do not, and
# a change of one asks CMD again, like a change of its command line.
_cache_init() {
  local name=$1; shift
  local bin cache line body tmp key=
  local -a vars
  while [[ $1 == [A-Za-z_]*=* && ${1%%=*} != *[^A-Za-z0-9_]* ]]; do key+="$1 "; vars+=("$1"); shift; done
  # CMD may be an absolute path (a tool not on PATH yet, like brew before its
  # own shellenv ran), else it is looked up on PATH.
  if [[ $1 == /* ]]; then [[ -x $1 ]] && bin=$1; else bin=${commands[$1]}; fi
  [[ -n $bin ]] || return 1
  bin=${bin:A}
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/zsh/init-$name.zsh
  # The header, and whether anything follows it.
  [[ -r $cache ]] && { read -r line; read -r body || [[ -n $body ]] && body=1 } < $cache
  if [[ $line != "# $key$bin $*" || -z $body || $bin -nt $cache ]]; then
    mkdir -p -- ${cache:h}
    tmp=$cache.$$
    { { print -r -- "# $key$bin $*" && ( (( ! $#vars )) || export "$vars[@]"; "$@" ) } >| $tmp 2>/dev/null } || { rm -f -- $tmp; return 1; }
    body=
    { read -r line; read -r body || [[ -n $body ]] && body=1 } < $tmp
    [[ -n $body ]] || { rm -f -- $tmp $cache; return 0; }
    mv -f -- $tmp $cache || { rm -f -- $tmp; return 1; }
  fi
  source $cache
}

# ============================================================================
# PATH Configuration
# ============================================================================

# Homebrew (supports both Apple Silicon and Intel Macs). `brew shellenv`
# prints static exports (PATH and MANPATH are joined at source time, not when
# it ran), so its output is cached like the other inits: that saves about
# 25 ms of the brew process on every new shell. It runs again when brew
# updates itself (the binary's file is then newer than the cache).
if [[ -x "/opt/homebrew/bin/brew" ]]; then
    _cache_init brew /opt/homebrew/bin/brew shellenv || eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x "/usr/local/bin/brew" ]]; then
    _cache_init brew /usr/local/bin/brew shellenv || eval "$(/usr/local/bin/brew shellenv)"
fi
# Prefix for the fpath/plugin lookups below. Falls back to the brew on PATH
# (<prefix>/bin/brew) so no `brew --prefix` subprocess is ever spawned.
_tuidev_brew_prefix=${HOMEBREW_PREFIX:-}
[[ -z $_tuidev_brew_prefix && -n ${commands[brew]} ]] && _tuidev_brew_prefix=${commands[brew]:h:h}

# Rust (cargo) - if installed; exposes `cargo install`ed tools
[[ -d "$HOME/.cargo/bin" ]] && export PATH="$HOME/.cargo/bin:$PATH"

# Local binaries — tuidev's own install target: sbx, notify.sh, and on Debian
# the fd/bat shims core.sh creates for Debian's renamed binaries.
#
# Unconditional (no -d guard): the directory is often created later in the same
# install run, and a guard would leave PATH stale until the next shell. Prepend
# so our shims win over a same-named system binary. `typeset -U` keeps the
# entry unique, so re-sourcing this file never grows PATH.
typeset -U path PATH
path=("$HOME/.local/bin" $path)
export PATH

# Language toolchains and SDKs (Ruby, Java, Android, Google Cloud, ...) are
# not part of the agent terminal: set them up in ~/.zshrc.local, which is
# sourced last, so its PATH entries come before everything here.

# ============================================================================
# Completions
# ============================================================================
# Homebrew adds its completion dirs; Debian/Ubuntu already ship theirs in
# the default $fpath. compinit itself must run everywhere — the tool inits
# below (fzf, atuin, ...) call compdef and fail without it. Tools that ship
# a _cmd file in site-functions (gh, eza, atuin, ...) need no eval here.
typeset -U fpath
if [[ -n $_tuidev_brew_prefix ]]; then
  fpath=("$_tuidev_brew_prefix/share/zsh-completions" "$_tuidev_brew_prefix/share/zsh/site-functions" $fpath)
fi

# The dump lives in $XDG_CACHE_HOME. The full fpath scan plus security audit
# (-i: skip insecure dirs silently; `make fix-completions` repairs them) runs
# at most once a day; otherwise -C trusts the dump, saving ~100 ms per shell.
# Run `rm "${XDG_CACHE_HOME:-$HOME/.cache}"/zsh/zcompdump-*` after
# installing new completions to pick them up immediately.
autoload -Uz compinit
() {
  setopt local_options extended_glob
  local dump="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump-${ZSH_VERSION}"
  if [[ -n $dump(#qN.mh-24) ]]; then
    compinit -C -d "$dump"
  else
    mkdir -p -- "${dump:h}"
    compinit -i -d "$dump" && touch -- "$dump"
  fi
}

zstyle ':completion:*' menu select                              # a menu: Tab / Shift-Tab or arrows
zmodload zsh/complist 2>/dev/null && bindkey -M menuselect '^[[Z' reverse-menu-complete   # Shift-Tab goes back
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*'  # case-insensitive, then partial words
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompcache"
zstyle ':completion:*' group-name ''                            # group matches by type
zstyle ':completion:*:descriptions' format '%F{blue}-- %d --%f'

# ============================================================================
# Modern CLI Tools Integration
# ============================================================================

# Emacs line editing, set explicitly and before any tool binds keys: zsh
# silently starts in vi mode whenever $EDITOR/$VISUAL contain "vi" (nvim or
# vim over SSH, or inherited from a parent shell or tmux). Put `bindkey -v` in
# ~/.zshrc.local for vi.
bindkey -e

# Starship Prompt (replaces oh-my-zsh themes). Once per shell: its init wraps
# the zle-keymap-select widget again on every run, and from the third run (a
# `starship init` line of your own, then `reload`) the wrapper calls itself.
(( $+functions[prompt_starship_precmd] )) || _cache_init starship starship init zsh --print-full-init

# fzf - Fuzzy Finder
# `fzf --zsh` needs fzf >= 0.48 (Homebrew); Debian/Ubuntu ship older builds
# that reject the flag, so fall back to their example scripts.
# Key bindings need a terminal: without one (agent tool shells, `ssh host cmd`)
# fzf's option save/restore fails with "can't change option: zle".
if [[ ! -t 0 ]]; then
  :
elif [[ -f ~/.fzf.zsh ]]; then
  source ~/.fzf.zsh
elif (( $+commands[fzf] )) && ! _cache_init fzf fzf --zsh; then
  [[ -f /usr/share/doc/fzf/examples/key-bindings.zsh ]] && source /usr/share/doc/fzf/examples/key-bindings.zsh
  [[ -f /usr/share/doc/fzf/examples/completion.zsh ]]   && source /usr/share/doc/fzf/examples/completion.zsh
fi

# Set fzf to use ripgrep for faster searches
export FZF_DEFAULT_COMMAND='rg --files --hidden --follow --glob "!.git/*"'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_ALT_C_COMMAND="fd --type d --hidden --follow --exclude .git"

# fzf colors (Tokyo Night): bg+ is the highlight row, so it must differ from bg.
export FZF_DEFAULT_OPTS='
  --color=fg:#c0caf5,bg:#1a1b26,hl:#bb9af7
  --color=fg+:#c0caf5,bg+:#292e42,hl+:#7dcfff
  --color=info:#7aa2f7,prompt:#7dcfff,pointer:#7dcfff
  --color=marker:#9ece6a,spinner:#9ece6a,header:#9ece6a
  --color=border:#565f89,gutter:#1a1b26
  --height 50% --layout=reverse --border
'
# Previews per widget: file contents for Ctrl-T, a tree for Alt-C (directories).
export FZF_CTRL_T_OPTS="--preview 'bat --style=numbers --color=always --line-range :500 {}'"
export FZF_ALT_C_OPTS="--preview 'eza --tree --level=2 --color=always {} | head -200'"

# zoxide: `z WORDS` jumps to the best-ranked directory you have been in that
# matches, `zi` picks from the list. `cd` is not zoxide (see Navigation below).
# - _ZO_ECHO=1: z prints the directory it went to, so no jump is silent.
# - _ZO_EXCLUDE_DIRS: what zoxide never records. Its own default ($HOME) plus
#   everything under the temp dirs, which would otherwise rank beside real
#   projects. A list of globs with `:` between them; `/tmp/*` leaves /tmp.
# A value you set wins. _ZO_ECHO has to be set before this block (above it in
# ~/.zshrc, or in ~/.zshenv; exported or not): zoxide reads it once, when it
# prints the init script, and the script it prints has the answer in it. So
# `zoxide init` is given it, it is part of the cache key, and it is not
# exported from here: a bash or another tool started from this shell keeps its
# own zoxide setting. _ZO_EXCLUDE_DIRS is read by `zoxide add`, a process, on
# every directory change: it has to be exported, and ~/.zshrc.local works for
# it too.
export _ZO_EXCLUDE_DIRS="${_ZO_EXCLUDE_DIRS-$HOME:/tmp/*:/private/tmp/*:/var/tmp/*:/var/folders/*:/private/var/folders/*}"
_cache_init zoxide "_ZO_ECHO=${_ZO_ECHO-1}" "_ZO_RESOLVE_SYMLINKS=${_ZO_RESOLVE_SYMLINKS-}" zoxide init zsh

# atuin - Better shell history. Ctrl-R opens atuin's search; Up stays plain
# prefix history (see Key Bindings) instead of opening the full-screen UI.
_cache_init atuin atuin init zsh --disable-up-arrow

# ============================================================================
# ZSH Plugins (Homebrew on macOS, apt on Debian/Ubuntu)
# ============================================================================

# Homebrew installs under <prefix>/share, Debian/Ubuntu under /usr/share.
# Probe both so Linux boxes without brew stay warning-free.
_tuidev_plugin_dirs=(${_tuidev_brew_prefix:+$_tuidev_brew_prefix/share} /usr/share)

# Syntax highlighting (must be near the end)
for _tuidev_dir in "${_tuidev_plugin_dirs[@]}"; do
  if [[ -f "$_tuidev_dir/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]]; then
    source "$_tuidev_dir/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
    break
  fi
done

# Autosuggestions (must be at the end)
for _tuidev_dir in "${_tuidev_plugin_dirs[@]}"; do
  if [[ -f "$_tuidev_dir/zsh-autosuggestions/zsh-autosuggestions.zsh" ]]; then
    source "$_tuidev_dir/zsh-autosuggestions/zsh-autosuggestions.zsh"
    break
  fi
done
unset _tuidev_plugin_dirs _tuidev_dir _tuidev_brew_prefix

# Autosuggestion behavior: the grey text is the newest history line that
# starts with what is typed, else what completion would add. The history part
# is the plugin's own strategy with one rule more: a `cd` or `pushd` line
# whose directory can be read off the line, and is not there from here, is
# not offered, so the suggestion does not lead into a path that is somewhere
# else. Every other line is offered as the plugin offers it: a cd whose
# target would have to be worked out by the shell, and `z` lines, which match
# by words from anywhere. For the plugin's own behaviour, set
# ZSH_AUTOSUGGEST_STRATEGY=(history completion) in ~/.zshrc.local.
ZSH_AUTOSUGGEST_STRATEGY=(tuidev_history completion)
ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=20

# _tuidev_cd_target LINE — read the directory a `cd` or `pushd` line names,
# without running anything in it: no command substitution, no glob, no
# process. A comment after the target is not part of it. Returns
#   0  REPLY is the target as a path. Read are: a plain word; quotes and
#      backslashes in it (`my\ dir`, 'my dir', "my dir"); a leading ~, ~name
#      (a named directory or a user), $VAR or ${VAR}, also inside one pair of
#      double quotes around the whole word ("$HOME/my dir"). reply is the
#      target as typed, then the word after it (empty, or what continues the
#      line: `&&`, `;`, a redirection);
#   1  LINE is not a cd, or has nothing to check (no target, `-`, `+2`);
#   2  a cd whose target is not read here: a command substitution, a glob or
#      a brace, an expansion anywhere but at the start, `~-`, `~+1`, a ~name
#      that is not known, a variable that is empty or not a string, cd's
#      two-argument form.
_tuidev_cd_target() {
  emulate -L zsh
  setopt extended_glob
  local -a w match mbegin mend; w=(${(Z:C:)1})
  [[ $w[1] == (cd|pushd) ]] || return 1
  local -i i=2 dq=0
  while [[ $w[i] == -[LPqs]## ]]; do (( i++ )); done
  [[ $w[i] != -- ]] || (( i++ ))
  local t=$w[i] next=$w[i+1] sep='([;&|)]|[0-9]#[<>])*' base= name
  [[ -z $t || $t == $~sep || $t == [-+]<-># ]] && return 1
  [[ -z $next || $next == $~sep ]] || return 2
  reply=("$t" "$next")
  # "..." around the whole word: all in it is literal, but for $, ` and \.
  [[ $t != \"[^\"\\\`]#\" ]] || { t=${t[2,-2]}; dq=1; }
  if (( ! dq )) && [[ $t == \~* ]]; then
    name=${${t#\~}%%/*}
    if [[ -z $name ]]; then base=$HOME
    elif (( $+nameddirs[$name] )); then base=$nameddirs[$name]
    elif (( $+userdirs[$name] )); then base=$userdirs[$name]
    else return 2
    fi
    t=${t#\~$name}
  elif [[ $t == (#b)\$([A-Za-z_][A-Za-z0-9_]#)(|/*) || $t == (#b)\$\{([A-Za-z_][A-Za-z0-9_]#)\}(|/*) ]]; then
    [[ ${(Pt)match[1]} == scalar* ]] || return 2
    base=${(P)match[1]} t=$match[2]
    [[ -n $base ]] || return 2
  fi
  if (( dq )); then
    [[ $t != *\$* ]] || return 2
    REPLY=$base$t
  else
    [[ $t != (=*|*[\$\`\*\?\[\{\<\(\~\^\#]*) ]] || return 2
    REPLY=$base${(Q)t}
  fi
}

# _tuidev_cd_line_ok LINE — false only when LINE is a cd or pushd whose
# target was read (0 above) and is not a directory from $PWD ($cdpath
# counts). True for every other line, a cd whose target was not read (2)
# included: what is not known is offered, as the plugin would. True for any
# line while `cd` is zoxide's (`zoxide init --cmd cd` or `alias cd=z` in
# ~/.zshrc.local): that cd goes anywhere. A stat or two.
_tuidev_cd_line_ok() {
  emulate -L zsh
  local REPLY dir; local -a reply
  [[ ${aliases[cd]-} != (z|__zoxide_z) && ${functions[cd]-} != *'z "$@"'* ]] || return 0
  _tuidev_cd_target $1 || return 0
  [[ -d $REPLY ]] && return 0
  [[ $REPLY != /* ]] || return 1
  for dir in $cdpath; do [[ -d $dir/$REPLY ]] && return 0; done
  # `cd NAME` is `cd ~NAME` when ./NAME is not there and CDABLE_VARS is set
  # (whether it was when the line ran is not known here): a named directory,
  # or a variable that holds a path, may be what is meant, so it is offered.
  dir=${REPLY%%/*}
  [[ $dir == [A-Za-z_]* && $dir != *[^A-Za-z0-9_]* ]] && { (( $+nameddirs[$dir] )) || [[ ${(P)dir-} == /* ]] }
}

# The strategy. One lookup, as in the plugin, when the newest match is
# offered (the usual case). When it is a cd into a directory that is not
# here, the lines before it are read one by one, newest first, for the next
# match that is offered. That walk has a budget, because a lookup of all the
# older matches at once (`history[(R)...]`) copies every one of them: 11.6 ms
# on a 50000-line history of cds, where the plugin's lookup takes 1.1 ms (and
# 2.6 ms when nothing matches). The budget is a count, so the result is the
# same on every machine: each line read costs its distance from the newest
# line (zsh finds a line by its number by walking to it) plus 1500, each
# different cd that is looked at and not offered 14000, and the walk ends at
# 500000. That is 300 lines back from a recent line, fewer from an old one,
# and 32 different cds at the most: about 1 ms more at the worst, under twice
# the plugin's own lookup for the same keys. Past it nothing is offered from
# history, and completion makes its own suggestion.
_zsh_autosuggest_strategy_tuidev_history() {
  emulate -L zsh
  setopt extended_glob
  typeset -g suggestion=
  local pattern="${(b)1}*" line
  local -a hit
  [[ -z $ZSH_AUTOSUGGEST_HISTORY_IGNORE ]] || pattern="($pattern)~($ZSH_AUTOSUGGEST_HISTORY_IGNORE)"
  hit=("${(@kv)history[(r)$pattern]}")
  line=$hit[2]
  if [[ -z $line ]] || _tuidev_cd_line_ok $line; then suggestion=$line; return 0; fi
  local -A seen; seen[$line]=1
  local -i e=$hit[1] top=$hit[1] cost=0
  (( HISTCMD > top )) && top=HISTCMD
  while (( --e > 0 && (cost += top - e + 1500) < 500000 )); do
    line=$history[$e]
    [[ -n $line && $line == $~pattern && -z $seen[$line] ]] || continue
    if _tuidev_cd_line_ok $line; then suggestion=$line; return 0; fi
    seen[$line]=1; (( cost += 14000 ))
  done
  return 0
}

# The key that accepts the grey suggestion. Right-arrow always does (the
# plugin's default). With TUIDEV_SUGGEST_KEY=tab (the env file sourced at the
# top; `tuidev install --suggest-key right|tab` sets it) Tab does too: with a
# suggestion showing and the cursor at the end of the line it takes it,
# otherwise it runs what Tab ran until here (fzf-completion when fzf's key
# bindings took it above, else expand-or-complete). An open completion menu
# reads its own keymap (menuselect), so Tab and Shift-Tab still move in it.
# The widget goes on the plugin's ignore list: wrapped like any other widget,
# the plugin would clear $POSTDISPLAY before the widget could look at it.
# Nothing happens without the plugin, or with the variable unset or `right`.
# Bound in the keymap in effect here (emacs): after `bindkey -v` in
# ~/.zshrc.local, add `bindkey '^I' tuidev-tab-accept` there.
_tuidev_suggest_key() {
  (( $+widgets[autosuggest-accept] )) || return 0
  local was="${${(z)"$(bindkey '^I' 2>/dev/null)"}[2]}"
  if [[ ${TUIDEV_SUGGEST_KEY:-right} != tab ]]; then
    # Sourced again (`reload`) after a switch back to right: Tab as it was.
    [[ $was != tuidev-tab-accept ]] || bindkey '^I' ${_tuidev_tab_complete:-expand-or-complete}
    return 0
  fi
  case $was in
    tuidev-tab-accept) ;;   # sourced again: what was saved the first time holds
    ''|undefined-key)  typeset -g _tuidev_tab_complete=expand-or-complete ;;
    *)                 typeset -g _tuidev_tab_complete=$was ;;
  esac
  _tuidev_tab_accept() {
    if [[ -n $POSTDISPLAY ]] && (( CURSOR == $#BUFFER )); then
      zle autosuggest-accept
    else
      zle ${_tuidev_tab_complete:-expand-or-complete}
    fi
  }
  zle -N tuidev-tab-accept _tuidev_tab_accept
  (( ${ZSH_AUTOSUGGEST_IGNORE_WIDGETS[(I)tuidev-tab-accept]} )) || ZSH_AUTOSUGGEST_IGNORE_WIDGETS+=(tuidev-tab-accept)
  bindkey '^I' tuidev-tab-accept
}
_tuidev_suggest_key
unfunction _tuidev_suggest_key

# ============================================================================
# Aliases - Modern TUI Tools
# ============================================================================

# Modern replacements, for a person at a terminal. Claude Code captures aliases
# and functions into the shell its commands run in, and agents write the real
# flags: `ls -lt`, `cat -v` and `top -l 1` all fail under eza, bat and btm. So
# cat, ls and top are functions that hand over to the real command whenever
# stdout is not a terminal (an agent, a pipe, a script). Always `--icons=auto`:
# a bare `--icons` takes the next word as its value.
unalias cat ls top tree 2>/dev/null
# At a terminal bat is told to act like cat: plain (no header, grid or line
# numbers) and no pager; only the colour is bat's.
function cat { if [[ -t 1 ]] && (( $+commands[bat] )); then bat --style=plain --paging=never "$@"; else command cat "$@"; fi; }
function ls { if [[ -t 1 ]] && (( $+commands[eza] )); then eza --icons=auto "$@"; else command ls "$@"; fi; }
# Complete them as the tools they run, where those tools' completions exist
# (Debian's bat completes as batcat, and compdef complains about a name it
# does not know).
(( $+_comps[bat] )) && compdef cat=bat
(( $+_comps[eza] )) && compdef ls=eza
alias ll='eza -l --icons=auto --git'
alias la='eza -la --icons=auto --git'
alias lt='eza --tree --level=2 --icons=auto'
# tree: eza's tree only for a bare `tree` at a terminal. With any argument, or
# in a pipe, the real tree runs when it is installed, so `tree -L 2`, `-d` and
# `-I` mean what tree's own manual says; eza stands in only when tree is absent.
function tree {
  if [[ -t 1 ]] && (( $+commands[eza] )) && { (( $# == 0 )) || ! (( $+commands[tree] )); }; then
    eza --tree --icons=auto "$@"
  elif (( $+commands[tree] )); then
    command tree "$@"
  else
    print -u2 "tree: command not found (eza or tree is needed)"; return 127
  fi
}

# Git
command -v lazygit &>/dev/null && alias lg='lazygit'   # --extras
alias gs='git status'
alias ga='git add'
alias gc='git commit'
alias gp='git push'
alias gl='git pull'
alias gd='git diff'
alias gco='git checkout'
alias gb='git branch'

# tldr pages
command -v tldr &>/dev/null && alias help='tldr'

# procs and dust are NOT aliased over ps and du: their flags differ, which
# silently breaks scripts and the agents that inherit this shell. Call them by
# their own names.

# Navigation
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
# cd is the shell's own cd: `cd foo` goes to ./foo (or through $cdpath) or
# fails, and never jumps to a match somewhere else. `z WORDS` and `zi` are the
# jumps (zoxide, above), and zoxide still learns every directory: its chpwd
# hook sees each change, whatever made it. Nothing stands in front of cd, so
# its flags and its errors are the builtin's, for agents and scripts as well.
#
# So that this holds whatever stands above this block, two things named cd
# are taken away here: an alias `cd`, and a function `cd` that hands over to
# z (`z "$@"` in its body, which `__zoxide_z "$@"` is too). That is the
# function earlier versions of this block defined, which a `reload` would
# keep, and the one `eval "$(zoxide init zsh --cmd cd)"` defines. Any other
# cd function of yours stays. To have zoxide as cd, put that line, or
# `alias cd=z`, in ~/.zshrc.local: it is read after this block, so it stays,
# through a `reload` too, and the grey suggestion then offers every cd line.
# The installer and `tuidev check` name either one they find above the block.
unalias cd 2>/dev/null
[[ ${functions[cd]-} != *'z "$@"'* ]] || unfunction cd

# The one addition is a hint, for a person: after a `cd X` typed at the prompt
# has failed because X is not here, and zoxide has a match for it, one line
# says where `z X` would go. Nothing jumps. Two hooks: preexec keeps a typed
# `cd ...` line (one test per command), precmd looks at it only after a
# failure, and asks zoxide only when the line was a cd into nothing. A cd
# that works costs nothing more, and commands that are not typed (scripts,
# agents, a cd inside a function) never reach the hooks.
if [[ -o interactive ]]; then
  _tuidev_cd_typed() {
    typeset -g _tuidev_cd_line=
    [[ $1 != cd[[:space:]]* ]] || _tuidev_cd_line=$1
  }
  _tuidev_cd_hint() {
    local -i ret=$?
    emulate -L zsh
    local line=${_tuidev_cd_line-}; typeset -g _tuidev_cd_line=
    (( ret )) && [[ -n $line ]] && (( $+commands[zoxide] && $+functions[z] )) || return 0
    local REPLY to; local -a reply
    _tuidev_cd_target $line && [[ -z $reply[2] && ! -e $REPLY ]] || return 0
    to="$(command zoxide query --exclude "$PWD" -- "$REPLY" 2>/dev/null)" && [[ -n $to ]] \
      && print -ru2 -- "cd: z $reply[1] would go to ${(D)to}"
    return 0
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook preexec _tuidev_cd_typed
  add-zsh-hook precmd _tuidev_cd_hint
fi

# System
if command -v btm &>/dev/null; then
  function top { if [[ -t 1 ]]; then btm "$@"; else command top "$@"; fi; }   # bottom, for a person
fi

# Markdown viewer. glow wraps at 80 columns whatever the pane; at a terminal
# it gets the pane's width (your own -w, given after, still wins).
if (( $+commands[glow] )); then
  function glow {
    if [[ -t 1 ]]; then command glow -w "${COLUMNS:-80}" "$@"; else command glow "$@"; fi
  }
  alias md='glow'
fi

# Utility
alias reload='source ~/.zshrc'
# Functions, not aliases: $EDITOR may carry arguments (code --wait).
unalias zshconfig 2>/dev/null
function zshconfig { ${=EDITOR} ~/.zshrc; }

# Code stats
command -v tokei &>/dev/null && alias loc='tokei'

# ============================================================================
# Functions
# ============================================================================

# The functions from here on are written `name() {`, which zsh refuses when
# `name` is an alias ("defining function based on alias") and then reads no
# further in this file. So an alias with one of their names, set above this
# block, is dropped first, as for cat and ls; one in ~/.zshrc.local stays.
unalias fcd fif mkcd fshow mdp bench tui-update tui-check ts-status ts-ip remote-status 2>/dev/null

# Quick directory navigation with fzf
fcd() {
  local dir
  dir=$(fd --type d --hidden --follow --exclude .git | fzf +m) && cd "$dir"
}

# Search in files with fzf + ripgrep
fif() {
  if [ ! "$#" -gt 0 ]; then echo "Need a string to search for!"; return 1; fi
  rg --files-with-matches --no-messages "$1" | fzf --preview "bat --color=always {} 2> /dev/null | rg --colors 'match:bg:yellow' --ignore-case --pretty --context 10 '$1' || rg --ignore-case --pretty --context 10 '$1' {}"
}

# Create directory and cd into it
mkcd() {
  mkdir -p "$1" && cd "$1"
}

# Git commit browser with fzf
fshow() {
  git log --graph --color=always \
      --format="%C(auto)%h%d %s %C(black)%C(bold)%cr" "$@" |
  fzf --ansi --no-sort --reverse --tiebreak=index --bind=ctrl-s:toggle-sort \
      --bind "ctrl-m:execute:
                (grep -o '[a-f0-9]\{7\}' | head -1 |
                xargs -I % sh -c 'git show --color=always % | less -R') << 'FZF-EOF'
                {}
FZF-EOF"
}

# Preview markdown files (uses glow or bat)
mdp() {
  if command -v glow &>/dev/null; then
    glow -p "$1"
  elif command -v bat &>/dev/null; then
    bat --language=markdown "$1"
  else
    cat "$1"
  fi
}

# Quick benchmark command
bench() {
  if command -v hyperfine &>/dev/null; then
    hyperfine "$@"
  else
    time "$@"
  fi
}

# ============================================================================
# tmux (--pack tmux)
# ============================================================================
# Durable sessions for always-on nodes. `t NAME` attaches to session NAME
# (default "main"), creating it if needed; inside tmux it switches the client
# instead (tmux refuses to nest). `tls` lists sessions.
unalias t tls 2>/dev/null
if command -v tmux >/dev/null 2>&1; then
  function t {
    local name="${1:-main}"
    if [[ -n "$TMUX" ]]; then
      tmux has-session -t "=$name" 2>/dev/null || tmux new-session -d -s "$name" || return
      tmux switch-client -t "=$name"
    else
      tmux new-session -A -s "$name"
    fi
  }
  function tls { tmux list-sessions 2>/dev/null || echo "no tmux sessions"; }
fi

# Herdr (>= 0.9.2) and tmux set TERM_PROGRAM=herdr / tmux, which hyperlink
# detection (Claude Code, supports-hyperlinks) doesn't recognize, so agents
# stop emitting OSC 8 links. Herdr renders them (Ctrl+click) and the shipped
# tmux.conf passes them through, so advertise it; an explicit value, including
# 0, wins.
[[ ( -n "$HERDR_ENV" || -n "$TMUX" ) && -z "${FORCE_HYPERLINK+x}" ]] && export FORCE_HYPERLINK=1

# ============================================================================
# Update helpers
# ============================================================================

tui-update() {
  if (( $+commands[tuidev] )); then
    tuidev update "$@"
    return
  fi
  local repo_dir="${TUIDEV_REPO:-$HOME/tuidev}"
  if [[ -d "$repo_dir" ]]; then
    "$repo_dir/scripts/update.sh" "$@"
  else
    echo "tuidev repo not found at $repo_dir"
    echo "set TUIDEV_REPO or re-run the installer from your checkout."
  fi
}

tui-check() { tui-update --check; }

# ============================================================================
# Remote Access Functions
# ============================================================================

# Show Tailscale connection status
ts-status() {
  if command -v tailscale &>/dev/null; then
    tailscale status
  else
    echo "Tailscale is not installed. Install with: brew install --cask tailscale-app"
  fi
}

# Show Tailscale IPv4 address
ts-ip() {
  if command -v tailscale &>/dev/null; then
    tailscale ip -4
  else
    echo "Tailscale is not installed. Install with: brew install --cask tailscale-app"
  fi
}

# Remote access dashboard - SSH, Tailscale, and tmux status
remote-status() {
  echo "Remote Access Status"
  echo "===================="
  echo ""

  # SSH status
  echo "SSH Server:"
  if [[ "$(uname)" == "Darwin" ]]; then
    local ssh_status
    ssh_status=$(sudo systemsetup -getremotelogin 2>/dev/null || echo "unknown")
    echo "  $ssh_status"
  else
    if systemctl is-active sshd &>/dev/null; then
      echo "  SSH: running"
    else
      echo "  SSH: not running"
    fi
  fi
  echo ""

  # Tailscale status
  echo "Tailscale:"
  if command -v tailscale &>/dev/null; then
    local ts_ip
    ts_ip=$(tailscale ip -4 2>/dev/null)
    local ts_state
    ts_state=$(tailscale status --json 2>/dev/null | jq -r '.Self.Online // "unknown"' 2>/dev/null || echo "unknown")
    echo "  IP: ${ts_ip:-not connected}"
    echo "  Online: $ts_state"
  else
    echo "  Not installed"
  fi
  echo ""

  # tmux sessions (--pack tmux)
  echo "tmux Sessions:"
  if command -v tmux &>/dev/null; then
    local sessions
    sessions=$(tmux list-sessions 2>/dev/null)
    if [[ -n "$sessions" ]]; then
      echo "$sessions" | sed 's/^/  /'
    else
      echo "  no active sessions"
    fi
  else
    echo "  tmux not installed"
  fi
  echo ""

}

# ============================================================================
# History Configuration
# ============================================================================

# Raised, never lowered: a SAVEHIST below a larger one set above this block
# would cut the history file down to it when the shell exits.
(( HISTSIZE >= 50000 )) || HISTSIZE=50000
(( SAVEHIST >= 50000 )) || SAVEHIST=50000
HISTFILE=~/.zsh_history

setopt EXTENDED_HISTORY          # Write timestamp to history
setopt HIST_EXPIRE_DUPS_FIRST   # Expire duplicates first
setopt HIST_IGNORE_DUPS         # Don't record duplicates
setopt HIST_IGNORE_SPACE        # Don't record commands starting with space
setopt HIST_VERIFY              # Show command with history expansion before running
# Appends as typed (safe on a crash) without reading other shells' lines, unlike SHARE_HISTORY.
setopt INC_APPEND_HISTORY_TIME  # Append to the file as typed, with the real finish time

# ============================================================================
# ZSH Options
# ============================================================================

setopt AUTO_CD                  # cd by typing directory name
setopt AUTO_PUSHD              # Make cd push old directory onto directory stack
setopt PUSHD_IGNORE_DUPS       # Don't push duplicates
setopt PUSHD_SILENT            # Don't print directory stack after pushd/popd
setopt INTERACTIVE_COMMENTS    # Allow comments in interactive shells

# ============================================================================
# Key Bindings (emacs keymap, selected above)
# ============================================================================

# Ctrl-R: atuin's search when present, zsh's incremental search otherwise.
if [[ "${widgets[atuin-search]+set}" == set ]]; then
  bindkey '^R' atuin-search
else
  bindkey '^R' history-incremental-search-backward
fi

# Up/Down: recall history entries that start with what is already typed.
# Both the normal (CSI) and application (SS3) cursor-key forms are bound.
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey '^[[A' up-line-or-beginning-search   '^[OA' up-line-or-beginning-search
bindkey '^[[B' down-line-or-beginning-search '^[OB' down-line-or-beginning-search

# Home/End/Delete: zsh binds none of them by default. Terminals send CSI/SS3
# H/F; tmux (tmux-256color) sends 1~/4~.
bindkey '^[[H' beginning-of-line '^[OH' beginning-of-line '^[[1~' beginning-of-line
bindkey '^[[F' end-of-line       '^[OF' end-of-line       '^[[4~' end-of-line
bindkey '^[[3~' delete-char

# ============================================================================
# Node.js
# ============================================================================

# Node.js via fnm (--pack fnm): ~1ms init, puts Node on PATH eagerly and
# switches on .nvmrc/.node-version. fnm's PATH entry is a per-shell symlink
# that long-lived children (agents, MCP servers, git hooks) inherit and that
# can outlive its shell's cleanup, so the default alias follows it as a
# fallback: when the link is gone, `node` is still the default version.
if (( $+commands[fnm] )); then
  # --shell zsh: fnm otherwise infers the shell from its parent processes, and
  # fails ("can't infer your shell") under launchd, a sandbox or an agent's shell.
  # Once per shell (the hook it defines says it ran here): each run makes a new
  # per-shell link and PATH entry, so a second one (`reload`, an fnm line of
  # your own) would leave the first behind.
  (( $+functions[_fnm_autoload_hook] )) || eval "$(fnm env --use-on-cd --shell zsh)"
  if [[ -n "$FNM_DIR" && -d "$FNM_DIR/aliases/default/bin" ]]; then
    _fnm_i=${path[(i)$FNM_MULTISHELL_PATH/bin]}
    path[_fnm_i+1,_fnm_i]=("$FNM_DIR/aliases/default/bin")
    unset _fnm_i
  fi
fi

# ============================================================================
# Editor
# ============================================================================
# Only while EDITOR is empty: one you set (in the environment, or above this
# block) is never replaced. Then a GUI editor locally, else (and over SSH) the
# first terminal editor found: nvim, vim, vi, nano. With none of them, EDITOR
# stays empty. VISUAL follows EDITOR only while it is empty too.
if [[ -z "$EDITOR" ]]; then
  if [[ -z "$SSH_CONNECTION" ]] && command -v code >/dev/null 2>&1; then
    export EDITOR='code --wait'
  elif [[ -z "$SSH_CONNECTION" ]] && command -v cursor >/dev/null 2>&1; then
    export EDITOR='cursor --wait'
  else
    for _ed in nvim vim vi nano; do
      if command -v "$_ed" >/dev/null 2>&1; then export EDITOR="$_ed"; break; fi
    done
    unset _ed
  fi
fi
[[ -n "$EDITOR" && -z "$VISUAL" ]] && export VISUAL="$EDITOR"

# ============================================================================
# Optional pack shell fragments
# ============================================================================
# Each opt-in pack that needs shell hooks (e.g. `--pack nvim`) drops a
# *.zsh file into ~/.config/tuidev/shell.d/. Sourced last so PATH (node,
# cargo, brew) is fully resolved before any fragment's `command -v` guards run.
if [[ -d "$_tuidev_state/shell.d" ]]; then
  for _tuidev_frag in "$_tuidev_state"/shell.d/*.zsh(N); do
    source "$_tuidev_frag"
  done
  unset _tuidev_frag
fi

# ============================================================================
# End of Configuration
# ============================================================================

# Load local customizations (if any). An `if`, not `&&`: a missing file must
# not leave $? = 1 for the first prompt.
# Tokens belong in the secret store (`secret`, docs/secrets.md); tuidev never
# sources ~/.config/zsh/secrets.zsh, the plaintext stopgap. If you still do,
# keep it yours alone.
if [[ -f ~/.config/zsh/secrets.zsh ]] && zmodload -F zsh/stat b:zstat 2>/dev/null \
   && zstat -A _tuidev_mode +mode ~/.config/zsh/secrets.zsh 2>/dev/null && (( _tuidev_mode[1] & 8#077 )); then
  print -u2 "tuidev: ~/.config/zsh/secrets.zsh is readable by others: chmod 600 it, or move its tokens: secret import --remove ~/.config/zsh/secrets.zsh"
fi
unset _tuidev_mode

if [[ -f ~/.zshrc.local ]]; then source ~/.zshrc.local; fi
