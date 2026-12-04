#!/bin/bash
# Tests for directory navigation in the shipped zsh config (configs/zsh/.zshrc):
# cd is the shell's own and never jumps, the hint after a typed cd that failed,
# what zoxide is given (_ZO_ECHO, _ZO_EXCLUDE_DIRS, the init cache key) and the
# history strategy that keeps a cd into a missing directory out of the grey
# suggestion. The blocks are cut out of the .zshrc and run under `zsh -f -i`
# in a throwaway HOME against a stub zoxide; then against zoxide itself, the
# zsh-autosuggestions plugin and a real prompt on a pty, where each exists.
# Run: bash scripts/lib/test_zsh_nav.sh  -> exit 0 on pass (also under /bin/bash).
#
# shellcheck disable=SC2015,SC2016  # `a && b || fail` checks; zsh programs in single quotes

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
ZSHRC="$REPO_DIR/configs/zsh/.zshrc"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }
trap 'echo "FAIL: line $LINENO: a command failed" >&2' ERR

if ! command -v zsh >/dev/null 2>&1; then
    echo "SKIP: no zsh (directory navigation in the shipped .zshrc)"
    exit 0
fi
zsh -n "$ZSHRC" || fail ".zshrc is not valid zsh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-zshnav.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

REAL_ZOXIDE="$(command -v zoxide 2>/dev/null || true)"
export HOME="$tmp/home"
mkdir -p "$HOME/work/api" "$tmp/proj/src" "$tmp/proj/build" "$tmp/proj/my dir" "$tmp/else/deep" \
    "$tmp/bin" "$tmp/nobin" "$tmp/realbin"
ln -s "$tmp/else" "$tmp/proj/link"
: > "$tmp/proj/file"

# --- the blocks under test, as shipped ------------------------------------------
{
    sed -n '/^_cache_init() {/,/^}/p' "$ZSHRC"
    sed -n '/^export _ZO_ECHO=/,/^_cache_init zoxide /p' "$ZSHRC"
    sed -n '/^ZSH_AUTOSUGGEST_STRATEGY=/p' "$ZSHRC"
    sed -n '/^_tuidev_cd_target() {/,/^}/p;/^_tuidev_cd_line_ok() {/,/^}/p' "$ZSHRC"
    sed -n '/^_zsh_autosuggest_strategy_tuidev_history() {/,/^}/p' "$ZSHRC"
    sed -n '/^unalias cd 2>/,/^fi$/p' "$ZSHRC"
} > "$tmp/nav.zsh"
for want in '^_cache_init() {' '^export _ZO_ECHO=' '^export _ZO_EXCLUDE_DIRS=' '^_cache_init zoxide ' \
    '^ZSH_AUTOSUGGEST_STRATEGY=(tuidev_history completion)$' '^_tuidev_cd_target() {' '^_tuidev_cd_line_ok() {' \
    '^_zsh_autosuggest_strategy_tuidev_history() {' '^unalias cd 2>' 'add-zsh-hook precmd _tuidev_cd_hint'; do
    grep -q -- "$want" "$tmp/nav.zsh" || fail ".zshrc has no line matching: $want"
done
zsh -n "$tmp/nav.zsh" || fail "the blocks cut from .zshrc are not valid zsh on their own"
# The strategy is set after the plugin is sourced and before ~/.zshrc.local,
# which can set another one.
awk '/zsh-autosuggestions\.zsh"$/ { a = NR } /^ZSH_AUTOSUGGEST_STRATEGY=/ { b = NR } /source ~\/\.zshrc\.local/ { c = NR } END { exit !(a && b && c && a < b && b < c) }' "$ZSHRC" \
    || fail "ZSH_AUTOSUGGEST_STRATEGY is not set between the plugin and ~/.zshrc.local"

# A stand-in for zoxide. Every call is logged. `init zsh` prints a script of
# zoxide's shape: the chpwd hook, __zoxide_cd with the echo when _ZO_ECHO=1,
# and z. `query` answers from $STUB_DB, lines of "KEYWORD PATH".
cat > "$tmp/bin/zoxide" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$STUB_LOG"
case "$1" in
    init)
        printf '%s\n' 'function __zoxide_hook() { \command zoxide add -- "$PWD" }' 'chpwd_functions+=(__zoxide_hook)'
        if [ "${_ZO_ECHO:-}" = 1 ]; then
            printf '%s\n' 'function __zoxide_cd() { \builtin cd -- "$@" && \builtin pwd -L }'
        else
            printf '%s\n' 'function __zoxide_cd() { \builtin cd -- "$@" }'
        fi
        printf '%s\n' 'function z() { if [[ -d $1 ]]; then __zoxide_cd "$1"; else \builtin local r; r="$(\command zoxide query --exclude "$PWD" -- "$@")" && __zoxide_cd "$r"; fi }'
        ;;
    query)
        while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done
        [ $# -ge 2 ] && [ -f "$STUB_DB" ] || exit 1
        while read -r kw path; do
            if [ "$kw" = "$2" ]; then printf '%s\n' "$path"; exit 0; fi
        done < "$STUB_DB"
        exit 1 ;;
esac
exit 0
STUB
chmod +x "$tmp/bin/zoxide"
LOG="$tmp/zoxide.log"
printf 'api %s\n' "$HOME/work/api" > "$tmp/zoxide.db"

# zsh_i PRE PROGRAM [ARG...] — an interactive `zsh -f`: PRE, the blocks, then
# PROGRAM ($T is the temp root). ZBIN is the directory zoxide is found in;
# ZMODE=+i makes the shell a non-interactive one.
ZBIN="$tmp/bin"
ZMODE=-i
zsh_i() {
    local pre="$1" prog="$2"; shift 2
    env -u _ZO_ECHO -u _ZO_EXCLUDE_DIRS -u _ZO_RESOLVE_SYMLINKS -u CDPATH -u ZDOTDIR \
        -u ZSH_AUTOSUGGEST_STRATEGY -u ZSH_AUTOSUGGEST_HISTORY_IGNORE \
        HOME="$HOME" XDG_CACHE_HOME="$tmp/cache" _ZO_DATA_DIR="$tmp/zdata" PATH="$ZBIN:$PATH" \
        STUB_LOG="$LOG" STUB_DB="$tmp/zoxide.db" T="$tmp" \
        zsh -f "$ZMODE" -c "$pre"$'\n''source "$1" || exit 97; shift'$'\n'"$prog" _ "$tmp/nav.zsh" "$@" < /dev/null
}
calls() { grep -c -- "^$1" "$LOG" 2>/dev/null || true; }   # calls WORD — how often the stub ran `zoxide WORD`

# --- 1. cd is the builtin ---------------------------------------------------------
out="$(zsh_i '' 'print -r -- "$(whence -w cd) alias=${+aliases[cd]} $(whence -w z)"' 2>&1)"
[[ "$out" == "cd: builtin alias=0 z: function" ]] || fail "cd is not the shell's own: $out"
# A reload over a shell that still has the function earlier versions defined
# drops it; a function of the user's own is left alone.
old='function cd { if [[ -t 1 && "${1:-}" != -?* ]] && (( $+functions[z] )); then z "$@"; else builtin cd "$@"; fi }'
out="$(zsh_i "alias cd=z; $old" 'print -r -- "$(whence -w cd) alias=${+aliases[cd]}"' 2>&1)"
[[ "$out" == "cd: builtin alias=0" ]] || fail "the old cd function or alias survived a reload: $out"
out="$(zsh_i 'function cd { builtin cd "$@" && print mine }' 'whence -w cd' 2>&1)"
[[ "$out" == "cd: function" ]] || fail "a cd function of the user's own was removed: $out"
pass "cd is the builtin: no function, no alias; the old z-running function goes on a reload, a user's own stays"

# --- 2. a missing directory: an error, no jump, zoxide not asked ----------------------
: > "$LOG"
out="$(zsh_i '' 'builtin cd -q $T/proj; cd api; print -r -- "rc=$? pwd=${PWD#$T/}"' 2> "$tmp/err")"
[[ "$out" == "rc=1 pwd=proj" ]] || fail "cd into a missing directory (zoxide has a match for it): $out"
grep -q 'no such file or directory: api' "$tmp/err" || fail "cd's own error is missing: $(cat "$tmp/err")"
[[ "$(wc -l < "$tmp/err" | tr -d ' ')" == 1 ]] || fail "more than cd's one error line: $(cat "$tmp/err")"
[[ "$(calls query)" == 0 ]] || fail "a failed cd asked zoxide: $(cat "$LOG")"
pass "cd into a missing directory fails with cd's error, stays where it was and never asks zoxide"

# --- 3. a real directory, and cd's forms, exactly as the builtin --------------------------
# The same steps through `cd` and through `builtin cd` print the same.
steps='setopt auto_pushd pushd_silent pushd_ignore_dups; builtin cd -q $T/proj
    step() { "$@"; print -r -- "rc=$? pwd=${PWD#$T/} old=${OLDPWD#$T/} stack=${#dirstack}"; }
    step $=1 src; step $=1 -; step $=1; step $=1 $T/proj; step $=1 -P link; step $=1 -q $T/proj
    step $=1 -- "my dir"; step $=1 ..; cdpath=($T/else); step $=1 deep; cdpath=()
    step $=1 +1; step $=1 file; step $=1 nope; step $=1 $T/proj; step $=1 proj else; step $=1 a b c'
: > "$LOG"
got="$(zsh_i '' "$steps" 'cd' 2>&1)"
[[ "$(calls query)" == 0 ]] || fail "a cd asked zoxide: $(grep '^query' "$LOG")"
adds="$(calls add)"
want="$(zsh_i '' "$steps" 'builtin cd' 2>&1)"
[[ "$got" == "$want" ]] || fail "cd differs from builtin cd:"$'\n'"$got"$'\n'"--- builtin:"$'\n'"$want"
[[ "$got" == *"rc=0 pwd=proj/src old=proj"*"rc=0 pwd=home"*"rc=0 pwd=else old=proj"*"rc=0 pwd=proj/my dir"*"rc=0 pwd=else/deep"*"rc=1 pwd="* ]] \
    || fail "the cd steps did not go where expected: $got"
# zoxide learns every change (its chpwd hook), -q apart.
grep -qx -- "add -- $tmp/proj/src" "$LOG" && grep -qx -- "add -- $tmp/else/deep" "$LOG" && [[ "$adds" -ge 8 ]] \
    || fail "zoxide did not learn the directories cd went to: $(cat "$LOG")"
out="$(ZMODE=+i zsh_i '' 'print -r -- "$(whence -w cd) hooks=${#precmd_functions}${#preexec_functions} hint=$+functions[_tuidev_cd_hint] i=${options[interactive]}"' 2>&1)"
[[ "$out" == "cd: builtin hooks=00 hint=0 i=off" ]] || fail "a non-interactive shell got more than the builtin: $out"
pass "cd, cd -, cd (home), -P, -q, --, \$cdpath, +1, the two-argument form and the errors: the same as builtin cd; zoxide learns each change; nothing is added to a non-interactive shell"

# --- 4. the hint after a typed cd that failed ---------------------------------------------
# hint LINE STATUS [PRE] — what the precmd hook prints once LINE, typed in proj, ended with STATUS.
hint() {
    : > "$LOG"
    zsh_i "${3:-}" 'builtin cd -q $T/proj; _tuidev_cd_typed "$1"; (exit $2); _tuidev_cd_hint; print -r -- "rc=$?"' "$1" "$2" 2>&1
}
out="$(hint 'cd api' 1)"
[[ "$out" == $'cd: z api would go to ~/work/api\nrc=0' ]] || fail "the hint after a failed 'cd api': $out"
[[ "$(cat "$LOG")" == "query --exclude $tmp/proj -- api" ]] || fail "the hint asked zoxide other than once, as z would: $(cat "$LOG")"
out="$(zsh_i '' 'builtin cd -q $T/proj; _tuidev_cd_typed "cd api"; (exit 1); _tuidev_cd_hint 2>/dev/null; print -r -- "kept=$?"' 2>&1)"
[[ "$out" == "kept=0" ]] || fail "the hint hook's own status: $out"
for t in 'cd api:0' 'cd src:1' 'ls api:1' 'z api:1' 'cd api && make:1' 'cd -:1' 'cd:1' 'cd api extra:1' 'cd $(touch $T/pwned):1' 'cd `touch $T/pwned`:1' 'cd a*:1'; do
    out="$(hint "${t%:*}" "${t##*:}")"
    [[ "$out" == "rc=0" && ! -s "$LOG" ]] || fail "a hint, or a question to zoxide, after '${t%:*}' (status ${t##*:}): $out / $(cat "$LOG")"
done
[[ ! -e "$tmp/pwned" ]] || fail "the hint ran a command substitution from the typed line"
out="$(hint 'cd nomatch' 1)"
[[ "$out" == "rc=0" && "$(calls query)" == 1 ]] || fail "a failed cd zoxide has no match for: $out / $(cat "$LOG")"
out="$(hint 'cd -P api' 1)"; [[ "$out" == *"cd: z api would go to ~/work/api"* ]] || fail "the hint after 'cd -P api': $out"
out="$(hint 'cd api' 1 'path=($T/nobin)')"
[[ "$out" == "rc=0" ]] || fail "a hint without zoxide: $out"
# Once per line: an empty Enter runs precmd again with the old status.
out="$(zsh_i '' 'builtin cd -q $T/proj; _tuidev_cd_typed "cd api"; (exit 1); _tuidev_cd_hint; (exit 1); _tuidev_cd_hint' 2>&1)"
[[ "$out" == "cd: z api would go to ~/work/api" ]] || fail "the hint is not said once per line: $out"
out="$(zsh_i '' 'print -r -- "${preexec_functions[(r)_tuidev_cd_typed]} ${precmd_functions[(r)_tuidev_cd_hint]}"; source "$1"; print -r -- "${#preexec_functions} ${#precmd_functions}"' "$tmp/nav.zsh" 2>&1)"
[[ "$out" == $'_tuidev_cd_typed _tuidev_cd_hint\n1 1' ]] || fail "the hooks are not registered once: $out"
pass "the hint: one line after a typed cd into nothing that zoxide has a match for, asked once and as z would; none after a cd that worked, another command, a longer line, without zoxide, or twice"

# --- 5. what zoxide is given ---------------------------------------------------------------
DEFAULT_EXCLUDE="$HOME:/tmp/*:/private/tmp/*:/var/tmp/*:/var/folders/*:/private/var/folders/*"
out="$(zsh_i '' 'print -r -- "$_ZO_ECHO|$_ZO_EXCLUDE_DIRS"; sh -c "echo \"\$_ZO_ECHO|\$_ZO_EXCLUDE_DIRS\""' 2>&1)"
[[ "$out" == "1|$DEFAULT_EXCLUDE"$'\n'"1|$DEFAULT_EXCLUDE" ]] || fail "the zoxide defaults, exported: $out"
out="$(zsh_i '_ZO_ECHO=0; _ZO_EXCLUDE_DIRS=' 'print -r -- "$_ZO_ECHO|$_ZO_EXCLUDE_DIRS|"; sh -c "echo \"\$_ZO_ECHO|\${_ZO_EXCLUDE_DIRS-unset}|\""' 2>&1)"
[[ "$out" == $'0||\n0||' ]] || fail "values set before the block were not kept (and exported): $out"
# The init script is cached, and _ZO_ECHO is part of the key: zoxide reads it
# when it prints the script.
rm -rf "$tmp/cache"; : > "$LOG"
cache="$tmp/cache/zsh/init-zoxide.zsh"
zsh_i '' ':' 2>&1; zsh_i '' ':' 2>&1
[[ "$(calls init)" == 1 ]] || fail "zoxide init ran $(calls init) times for two shells (want 1, then the cache)"
[[ "$(head -1 "$cache")" == "# _ZO_ECHO=1 _ZO_RESOLVE_SYMLINKS= $tmp/bin/zoxide zoxide init zsh" ]] || fail "the cache header: $(head -1 "$cache")"
grep -q 'pwd -L' "$cache" || fail "zoxide did not see _ZO_ECHO=1 when it printed the script: $(cat "$cache")"
zsh_i '_ZO_ECHO=0' ':' 2>&1
[[ "$(calls init)" == 2 ]] && ! grep -q 'pwd -L' "$cache" || fail "a changed _ZO_ECHO did not ask zoxide again: $(cat "$cache")"
zsh_i 'export _ZO_RESOLVE_SYMLINKS=1' ':' 2>&1
[[ "$(calls init)" == 3 ]] || fail "a changed _ZO_RESOLVE_SYMLINKS did not ask zoxide again"
out="$(zsh_i '' '_cache_init plain zoxide init zsh; head -1 ${XDG_CACHE_HOME}/zsh/init-plain.zsh' 2>&1)"
[[ "$out" == "# $tmp/bin/zoxide zoxide init zsh" ]] || fail "a cache without settings changed its header: $out"
out="$(zsh_i '' 'builtin cd -q $T/proj; z api; print -r -- "pwd=${PWD#$T/}"' 2>&1)"
[[ "$out" == "$HOME/work/api"$'\n'"pwd=home/work/api" ]] || fail "z does not say where it went: $out"
out="$(zsh_i '_ZO_ECHO=0' 'builtin cd -q $T/proj; z api; print -r -- "pwd=${PWD#$T/}"' 2>&1)"
[[ "$out" == "pwd=home/work/api" ]] || fail "_ZO_ECHO=0 set before the block is not honoured: $out"
pass "zoxide: _ZO_ECHO=1 and the temp dirs in _ZO_EXCLUDE_DIRS by default, exported; a value set before wins; the init cache follows _ZO_ECHO and _ZO_RESOLVE_SYMLINKS; z says where it went"

# --- 6. the grey suggestion: a cd is offered only into a directory that is here -------------
# strat DIR BUFFER [PRE] — the suggestion for BUFFER in DIR, over one history
# (oldest first, then $HIST_STALE lines `cd staleN`; the last line written is
# the one zsh holds as current, outside $history).
strat() {
    zsh_i "${3:-}" 'builtin cd -q $1; hash -d pj=$T/proj; fc -p; HISTSIZE=1000
        for l in "cd src" "ls -la" "cd build && make" "git status" "cd deep" "cd gone/far" "cdk deploy" "cd $T/else" "z gone" \
            "cd ~pj/src" "cd \$HOME/work" "cd ~/work/api" "cd ~/nope" "cd \$(touch \$T/pwned)" "cd \`touch \$T/pwned\`" "cd s*" \
            "cd gone2" "pushd gone3" "cd \"my dir\"; ls" "cd \"my gone\""; do print -s -- $l; done
        for (( i = 0; i < ${HIST_STALE:-0}; i++ )); do print -s -- "cd stale$i"; done; print -s true
        suggestion=unset; _zsh_autosuggest_strategy_tuidev_history "$2"; print -r -- "[$suggestion]"' "$1" "$2" 2>&1
}
for t in 'cd |cd "my dir"; ls' 'cd g|' 'cd s|cd src' 'cd b|cd build && make' 'cd d|' 'c|cd "my dir"; ls' 'cd ~|cd ~/work/api' 'cd ~p|cd ~pj/src' \
    'cd $|cd $HOME/work' 'pushd |' 'z |z gone' 'git|git status' 'cdk|cdk deploy' 'l|ls -la' 'nothing-like-it|' 'cd "my g|'; do
    out="$(strat "$tmp/proj" "${t%%|*}")"
    [[ "$out" == "[${t#*|}]" ]] || fail "in proj, the suggestion for '${t%%|*}' is $out, want [${t#*|}]"
done
out="$(strat "$tmp/proj" "cd $tmp/")"; [[ "$out" == "[cd $tmp/else]" ]] || fail "an absolute path that exists: $out"
[[ ! -e "$tmp/pwned" ]] || fail "the strategy ran a command substitution from history"
# The same history from another directory, and through $cdpath.
out="$(strat "$tmp/else" 'cd s')"; [[ "$out" == "[]" ]] || fail "in else, 'cd s' offers a directory that is in proj: $out"
out="$(strat "$tmp/else" 'cd d')"; [[ "$out" == "[cd deep]" ]] || fail "in else, 'cd d': $out"
out="$(strat "$tmp/else" 'cd ')"; [[ "$out" == "[cd ~/work/api]" ]] || fail "in else, 'cd ': $out"
out="$(strat "$tmp/proj" 'cd d' 'cdpath=($T/else)')"; [[ "$out" == "[cd deep]" ]] || fail "a directory reached through \$cdpath: $out"
out="$(strat "$tmp/proj" 'cd s' 'ZSH_AUTOSUGGEST_HISTORY_IGNORE="cd src*"')"; [[ "$out" == "[]" ]] || fail "ZSH_AUTOSUGGEST_HISTORY_IGNORE is not honoured: $out"
# Bounded: at most 100 older matches are looked at.
out="$(HIST_STALE=60 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[cd src]" ]] || fail "60 stale entries hid the one that exists: $out"
out="$(HIST_STALE=140 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[]" ]] || fail "the walk through older matches is not bounded: $out"
pass "the suggestion: a cd or pushd from history is offered only when its directory exists from here (relative, absolute, ~, ~name, \$VAR, quoted, \$cdpath); z and other commands as before; nothing in a line is run; the walk is bounded"

# With the plugin itself, where it is installed: its fetch loop takes the
# strategy by name, and the plugin's own `history` would have offered the miss.
for d in /opt/homebrew/share /usr/local/share /home/linuxbrew/.linuxbrew/share /usr/share; do
    plugin="$d/zsh-autosuggestions/zsh-autosuggestions.zsh"
    [[ -f "$plugin" ]] || continue
    out="$(zsh_i 'source "$2"' 'builtin cd -q $T/proj; fc -p; HISTSIZE=100; print -s "cd src"; print -s "cd gone"; print -s true
        for s in tuidev_history history; do ZSH_AUTOSUGGEST_STRATEGY=($s); _zsh_autosuggest_fetch_suggestion "cd "; print -r -- "$s=[$suggestion]"; done' "$plugin" 2>&1)"
    [[ "$out" == $'tuidev_history=[cd src]\nhistory=[cd gone]' ]] || fail "through zsh-autosuggestions ($plugin): $out"
    pass "zsh-autosuggestions: its fetch loop offers 'cd src' through tuidev_history where its own history strategy offers the missing 'cd gone'"
    break
done

# --- 7. zoxide itself, where it is installed ------------------------------------------------
if [[ -z "$REAL_ZOXIDE" ]] || ! "$REAL_ZOXIDE" query --help 2>&1 | grep -q -- '--exclude'; then
    echo "SKIP: no zoxide with 'query --exclude' (the checks against zoxide itself)"
else
    ln -s "$REAL_ZOXIDE" "$tmp/realbin/zoxide"
    ZBIN="$tmp/realbin"; rm -rf "$tmp/cache"
    # Nothing excluded: cd teaches zoxide, a failed cd stays and gets the hint, z jumps and says where.
    out="$(zsh_i '_ZO_EXCLUDE_DIRS=' 'cd ~/work/api; cd $T/proj; cd api 2>/dev/null; print -r -- "rc=$? pwd=${PWD#$T/}"
        _tuidev_cd_typed "cd api"; (exit 1); _tuidev_cd_hint
        z api; print -r -- "pwd=${PWD#$T/}"' 2>&1)"
    [[ "$out" == "rc=1 pwd=proj"$'\n'"cd: z api would go to ~/work/api"$'\n'"$HOME/work/api"$'\n'"pwd=home/work/api" ]] \
        || fail "with zoxide itself: $out"
    # The default exclusions: a directory under a temp dir is not recorded.
    case "$tmp" in
        /tmp/*|/private/tmp/*|/var/tmp/*|/var/folders/*|/private/var/folders/*)
            out="$(zsh_i '' 'cd $T/else/deep; cd $T/proj/build; zoxide query --list' 2>&1)"
            [[ "$out" != *"/else/deep"* && "$out" != *"/proj/build"* ]] || fail "a temp directory was recorded under the default _ZO_EXCLUDE_DIRS: $out"
            pass "zoxide itself: cd teaches it, a failed cd stays put with the hint, z jumps and prints the directory; temp directories are not recorded" ;;
        *)
            pass "zoxide itself: cd teaches it, a failed cd stays put with the hint, z jumps and prints the directory (TMPDIR is outside the default exclusions: those not checked)" ;;
    esac
    ZBIN="$tmp/bin"
fi

# --- 8. at a real prompt, on a pty -----------------------------------------------------------
# The hooks as zsh runs them: preexec with the typed line, precmd with the
# status. The lines are typed ahead; the read ends at the mark the last one
# prints (typed with a quote in it, so its echo is not the mark), or when
# TMOUT has ended a shell that stalled.
cat > "$tmp/pty.zsh" <<'PTY'
zmodload zsh/zpty 2>/dev/null || exit 3
zpty -b t 'zsh -f -i' 2>/dev/null || exit 3
for line in "TMOUT=30 PS1='> '; unsetopt prompt_sp; source $1" 'builtin cd -q $T/proj' 'cd api' 'print -r -- "after: rc=$? ${PWD#$T/}"' \
    '' 'cd src' 'print -r -- "then: ${PWD#$T/}"' 'z api' 'print -r -- "last: ${PWD#$T/}"' "print EN''D-MARK" 'exit'; do
    zpty -w t $line
done
out=
zpty -r t out '*END-MARK*'
zpty -d t
print -r -- ${out//$'\r'/}
PTY
: > "$LOG"; rc=0
out="$(env -u _ZO_ECHO -u _ZO_EXCLUDE_DIRS -u _ZO_RESOLVE_SYMLINKS -u CDPATH -u ZDOTDIR HOME="$HOME" TERM=dumb \
    XDG_CACHE_HOME="$tmp/cache-pty" _ZO_DATA_DIR="$tmp/zdata" PATH="$tmp/bin:$PATH" STUB_LOG="$LOG" STUB_DB="$tmp/zoxide.db" T="$tmp" \
    zsh -f "$tmp/pty.zsh" "$tmp/nav.zsh" 2>&1 < /dev/null)" || rc=$?
if [[ "$rc" == 3 ]]; then
    echo "SKIP: no pty here (the hint at a real prompt)"
else
    [[ "$rc" == 0 && "$out" == *"no such file or directory: api"*"cd: z api would go to ~/work/api"*"after: rc=1 proj"*"then: proj/src"*"$HOME/work/api"*"last: home/work/api"*"END-MARK"* ]] \
        || fail "at a prompt (rc=$rc): $out"
    [[ "$(grep -c 'would go to' <<<"$out")" == 1 ]] || fail "the hint was printed other than once at the prompt: $out"
    [[ "$(grep -c '^query --exclude .* -- api$' "$LOG")" == 2 ]] || fail "zoxide was asked other than for the hint and for z: $(cat "$LOG")"
    pass "at a prompt: a typed 'cd api' fails with cd's error and one hint line, an empty Enter repeats nothing, cd src works, z api jumps and says where"
fi

echo "ALL PASS"
