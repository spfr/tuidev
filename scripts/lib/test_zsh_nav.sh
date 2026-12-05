#!/bin/bash
# Tests for directory navigation in the shipped zsh config (configs/zsh/.zshrc):
# cd is the shell's own and never jumps (and what of the user's own is taken
# away for that), the hint after a typed cd that failed, what zoxide is given
# (_ZO_ECHO for its init alone, _ZO_EXCLUDE_DIRS, the init cache key) and the
# history strategy that keeps a cd into a directory that is not there out of
# the grey suggestion, offers every line it cannot read, and walks a bounded
# stretch of history. The blocks are cut out of the .zshrc and run under `zsh -f -i`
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
mkdir -p "$HOME/work/api" "$HOME/Library/App Support" "$HOME/x" "$tmp/proj/src" "$tmp/proj/build" "$tmp/proj/my dir" "$tmp/else/deep" \
    "$tmp/bin" "$tmp/nobin" "$tmp/realbin"
ln -s "$tmp/else" "$tmp/proj/link"
: > "$tmp/proj/file"

# --- the blocks under test, as shipped ------------------------------------------
{
    sed -n '/^_cache_init() {/,/^}/p' "$ZSHRC"
    sed -n '/^export _ZO_EXCLUDE_DIRS=/,/^_cache_init zoxide /p' "$ZSHRC"
    sed -n '/^ZSH_AUTOSUGGEST_STRATEGY=/p' "$ZSHRC"
    sed -n '/^_tuidev_cd_target() {/,/^}/p;/^_tuidev_cd_line_ok() {/,/^}/p' "$ZSHRC"
    sed -n '/^_zsh_autosuggest_strategy_tuidev_history() {/,/^}/p' "$ZSHRC"
    sed -n '/^unalias cd 2>/,/^fi$/p' "$ZSHRC"
} > "$tmp/nav.zsh"
for want in '^_cache_init() {' '^export _ZO_EXCLUDE_DIRS=' '^_cache_init zoxide "_ZO_ECHO=' \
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
# __zoxide_z, and z (or the --cmd name) over it. `query` answers from
# $STUB_DB, lines of "KEYWORD PATH".
cat > "$tmp/bin/zoxide" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$STUB_LOG"
[ -z "${STUB_ENVLOG:-}" ] || printf '%s echo=%s\n' "$1" "${_ZO_ECHO-unset}" >> "$STUB_ENVLOG"
case "$1" in
    init)
        printf '%s\n' 'function __zoxide_hook() { \command zoxide add -- "$PWD" }' 'chpwd_functions+=(__zoxide_hook)'
        if [ "${_ZO_ECHO:-}" = 1 ]; then
            printf '%s\n' 'function __zoxide_cd() { \builtin cd -- "$@" && \builtin pwd -L }'
        else
            printf '%s\n' 'function __zoxide_cd() { \builtin cd -- "$@" }'
        fi
        printf '%s\n' 'function __zoxide_z() { if [[ -d $1 ]]; then __zoxide_cd "$1"; else \builtin local r; r="$(\command zoxide query --exclude "$PWD" -- "$@")" && __zoxide_cd "$r"; fi }'
        printf '%s\n' 'function __zoxide_zi() { \builtin local r; r="$(\command zoxide query --interactive -- "$@")" && __zoxide_cd "$r" }'
        # --cmd NAME, as zoxide has it: NAME and NAMEi hand over to the two above.
        cmd=z
        while [ $# -gt 0 ]; do
            case "$1" in --cmd) cmd="$2"; shift ;; --cmd=*) cmd="${1#--cmd=}" ;; esac
            shift
        done
        printf '%s\n' "function ${cmd}() {" '    __zoxide_z "$@"' '}' "function ${cmd}i() {" '    __zoxide_zi "$@"' '}'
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
        STUB_LOG="$LOG" STUB_ENVLOG="$tmp/zoxide.env" STUB_DB="$tmp/zoxide.db" T="$tmp" \
        zsh -f "$ZMODE" -c "$pre"$'\n''source "$1" || exit 97; shift'$'\n'"$prog" _ "$tmp/nav.zsh" "$@" < /dev/null
}
calls() { grep -c -- "^$1" "$LOG" 2>/dev/null || true; }   # calls WORD — how often the stub ran `zoxide WORD`

# --- 1. cd is the builtin ---------------------------------------------------------
out="$(zsh_i '' 'print -r -- "$(whence -w cd) alias=${+aliases[cd]} $(whence -w z)"' 2>&1)"
[[ "$out" == "cd: builtin alias=0 z: function" ]] || fail "cd is not the shell's own: $out"
# Taken away, whatever stands above the block: an alias cd, and a cd function
# that hands over to z. That is the function earlier versions defined (a
# reload would keep it), `alias cd=z`, and what `zoxide init --cmd cd` leaves.
# Any other cd function of the user's is left alone.
old='function cd { if [[ -t 1 && "${1:-}" != -?* ]] && (( $+functions[z] )); then z "$@"; else builtin cd "$@"; fi }'
for above in "alias cd=z; $old" 'alias cd=z' 'function cd() { __zoxide_z "$@" }' 'eval "$(zoxide init zsh --cmd cd)"' 'cd() { z "$@" }'; do
    out="$(zsh_i "$above" 'print -r -- "$(whence -w cd) alias=${+aliases[cd]}"' 2>&1)"
    [[ "$out" == "cd: builtin alias=0" ]] || fail "above the block, '$above' is not undone: $out"
done
out="$(zsh_i 'function cd { builtin cd "$@" && print mine }' 'whence -w cd' 2>&1)"
[[ "$out" == "cd: function" ]] || fail "a cd function of the user's own was removed: $out"
# After the block (as ~/.zshrc.local is), zoxide as cd stays, and a reload of
# the block followed by that line again leaves it in place.
out="$(zsh_i '' 'eval "$(zoxide init zsh --cmd cd)"; print -r -- "$(whence -w cd) $(whence -w cdi)"; source "$1"; print -r -- "$(whence -w cd)"; eval "$(zoxide init zsh --cmd cd)"; print -r -- "$(whence -w cd)"' "$tmp/nav.zsh" 2>&1)"
[[ "$out" == $'cd: function cdi: function\ncd: builtin\ncd: function' ]] || fail "zoxide init --cmd cd after the block: $out"
pass "cd is the builtin: no function, no alias; above the block an alias cd and a cd that hands over to z (the old function, zoxide's --cmd cd) are undone, another cd function stays; after the block zoxide as cd stays"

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
out="$(hint 'cd api   # the service' 1)"; [[ "$out" == *"cd: z api would go to ~/work/api"* ]] || fail "the hint after a cd with a comment: $out"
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
# _ZO_EXCLUDE_DIRS is exported (`zoxide add` reads it on every cd). _ZO_ECHO
# is not: zoxide reads it once, in `zoxide init`, which is given it; this
# shell and what it starts (a bash, an agent, zoxide's own add and query) are
# not.
seen='print -r -- "${_ZO_ECHO-unset}|${_ZO_EXCLUDE_DIRS-unset}|"; sh -c "echo \"\${_ZO_ECHO-unset}|\${_ZO_EXCLUDE_DIRS-unset}|\""'
rm -rf "$tmp/cache"; : > "$tmp/zoxide.env"
out="$(zsh_i '' "$seen"'; builtin cd -q $T/proj; cd src; z api >/dev/null' 2>&1)"
[[ "$out" == "unset|$DEFAULT_EXCLUDE|"$'\n'"unset|$DEFAULT_EXCLUDE|" ]] || fail "the zoxide defaults: _ZO_EXCLUDE_DIRS exported, _ZO_ECHO not set in the shell or its children: $out"
[[ "$(sort -u "$tmp/zoxide.env" | tr '\n' ' ')" == "add echo=unset init echo=1 query echo=unset " ]] \
    || fail "_ZO_ECHO=1 goes to zoxide init and to nothing else: $(sort -u "$tmp/zoxide.env" | tr '\n' ' ')"
out="$(zsh_i '_ZO_ECHO=0; _ZO_EXCLUDE_DIRS=' "$seen" 2>&1)"
[[ "$out" == $'0||\nunset||' ]] || fail "values set before the block: kept, an empty _ZO_EXCLUDE_DIRS exported, a _ZO_ECHO that was not exported still not: $out"
out="$(zsh_i 'export _ZO_ECHO=0' "$seen" 2>&1)"
[[ "$out" == "0|$DEFAULT_EXCLUDE|"$'\n'"0|$DEFAULT_EXCLUDE|" ]] || fail "a _ZO_ECHO the user exported is theirs to export: $out"
# The init script is cached, and _ZO_ECHO is part of the key: zoxide reads it
# when it prints the script.
rm -rf "$tmp/cache"; : > "$LOG"
cache="$tmp/cache/zsh/init-zoxide.zsh"
zsh_i '' ':' 2>&1; zsh_i '' ':' 2>&1
[[ "$(calls init)" == 1 ]] || fail "zoxide init ran $(calls init) times for two shells (want 1, then the cache)"
[[ "$(head -1 "$cache")" == "# _ZO_ECHO=1 _ZO_RESOLVE_SYMLINKS= $tmp/bin/zoxide zoxide init zsh" ]] || fail "the cache header: $(head -1 "$cache")"
grep -q 'pwd -L' "$cache" || fail "zoxide did not see _ZO_ECHO=1 when it printed the script: $(cat "$cache")"
zsh_i '_ZO_ECHO=0' ':' 2>&1
[[ "$(calls init)" == 2 ]] && ! grep -q 'pwd -L' "$cache" || fail "a changed _ZO_ECHO (set, not exported) did not ask zoxide again, or did not reach it: $(cat "$cache")"
zsh_i 'export _ZO_RESOLVE_SYMLINKS=1' ':' 2>&1
[[ "$(calls init)" == 3 ]] || fail "a changed _ZO_RESOLVE_SYMLINKS did not ask zoxide again"
out="$(zsh_i '' '_cache_init plain zoxide init zsh; head -1 ${XDG_CACHE_HOME}/zsh/init-plain.zsh' 2>&1)"
[[ "$out" == "# $tmp/bin/zoxide zoxide init zsh" ]] || fail "a cache without settings changed its header: $out"
out="$(zsh_i '' 'builtin cd -q $T/proj; z api; print -r -- "pwd=${PWD#$T/}"' 2>&1)"
[[ "$out" == "$HOME/work/api"$'\n'"pwd=home/work/api" ]] || fail "z does not say where it went: $out"
out="$(zsh_i '_ZO_ECHO=0' 'builtin cd -q $T/proj; z api; print -r -- "pwd=${PWD#$T/}"' 2>&1)"
[[ "$out" == "pwd=home/work/api" ]] || fail "_ZO_ECHO=0 set before the block is not honoured: $out"
pass "zoxide: _ZO_ECHO=1 by default, given to zoxide init alone and not exported; the temp dirs in _ZO_EXCLUDE_DIRS, exported; a value set before wins; the init cache follows _ZO_ECHO and _ZO_RESOLVE_SYMLINKS; z says where it went"

# --- 6. the grey suggestion: a cd into a directory that is not here is not offered -----------
# The rule, line by line. ok LINE... prints, for each, `0` (offered) or `1`
# (withheld), in proj, with ~pj a named directory, $pdir a variable holding a
# path and a directory stack. Withheld is only a cd whose target was read off
# the line and is not a directory; what is not read is offered.
ok() {
    zsh_i "${OK_PRE:-}" 'builtin cd -q $T/else; builtin cd -q $T/proj; pushd -q $T/else; builtin cd -q $T/proj
        hash -d pj=$T/proj; pdir=$T/else; typeset -a parr; parr=(src build); typeset -i pint=3
        for l; do _tuidev_cd_line_ok $l; print -rn -- "$? "; done' "$@" 2>&1
}
offered=('cd src' 'cd ./src/' 'cd src # a note' 'cd src && make' 'cd src; ls' 'cd -P link' 'cd -- src' 'pushd src' 'pushd -q build'
    'cd my\ dir' "cd 'my dir'" 'cd "my dir"' 'cd "my dir" && ls' 'cd ..' "cd $tmp/else" 'cd ~' 'cd ~/work/api' 'cd ~pj/src' 'cd $HOME/work'
    'cd "$HOME/Library/App Support"' 'cd ${HOME}/x' 'cd "${HOME}/Library/App Support"' 'cd "$HOME"' 'cd $pdir/deep' 'cd ${pdir}'
    'cd' 'cd -' 'cd +1' 'cd -2' 'cd # home' 'echo cd gone' 'cdk gone' 'z gone' 'ls gone'
    'cd ~-' 'cd ~+1' 'cd ~-/deep' 'cd ~nosuchuser_zz/x' 'cd "$(git rev-parse --show-toplevel)"' 'cd $(touch $T/pwned)' 'cd `touch $T/pwned`'
    'cd "`touch $T/pwned`"' 'cd ${x:-$(touch $T/pwned)}' 'cd *(e:"touch $T/pwned":)' 'cd s*' 'cd {src,build}' 'cd sr?' 'cd $UNSET_ZZ/x' 'cd $parr/x'
    'cd $pint' 'cd "$HOME"/work' 'cd gone/$pdir' 'cd "gone/$pdir"' 'cd =ls' 'cd src build' 'cd a b c' 'cd gone~x' 'cd ^gone'
    'cd pj/src' 'cd pdir' 'cd pdir/deep')
withheld=('cd gone' 'cd gone # a note' 'cd gone && make' 'cd gone; ls' 'cd ./gone' 'cd src/gone' 'cd -P gone' 'cd -- gone' 'pushd gone' 'cd file'
    'cd my\ gone' "cd 'my gone'" 'cd "my gone"' 'cd /nonexistent_zz/x' 'cd ~/nope' 'cd ~pj/nope' 'cd $HOME/nope' 'cd ${HOME}/nope'
    'cd "$HOME/Library/No Such"' 'cd "${HOME}/nope"' 'cd $pdir/nope' 'cd "~/work"' 'cd parr' 'cd pint' 'cd gone-zz/x' 'cd UNSET_ZZ' 'cd "a\"b"')
out="$(ok "${offered[@]}")"
[[ "$out" == "$(printf '0 %.0s' "${offered[@]}")" ]] || {
    i=0; for r in $out; do [[ "$r" == 0 ]] || echo "withheld, should be offered: ${offered[$i]}" >&2; i=$((i + 1)); done
    fail "a line that should be offered is withheld: $out"; }
out="$(ok "${withheld[@]}")"
[[ "$out" == "$(printf '1 %.0s' "${withheld[@]}")" ]] || {
    i=0; for r in $out; do [[ "$r" == 1 ]] || echo "offered, should be withheld: ${withheld[$i]}" >&2; i=$((i + 1)); done
    fail "a cd into a directory that is not there is offered: $out"; }
[[ ! -e "$tmp/pwned" ]] || fail "reading a cd line ran a command substitution or a glob qualifier from it"
out="$(OK_PRE='cdpath=($T/else)' ok 'cd deep' 'cd gone')"; [[ "$out" == "0 1 " ]] || fail "\$cdpath: $out"
# With zoxide as cd (after the block, as ~/.zshrc.local sets it) cd goes anywhere: every line is offered.
for pre in 'alias cd=z' 'eval "$(zoxide init zsh --cmd cd)"' 'function cd { z "$@" }'; do
    out="$(zsh_i '' "$pre"'; builtin cd -q $T/proj; _tuidev_cd_line_ok "cd gone"; print -r -- $?' 2>&1)"
    [[ "$out" == 0 ]] || fail "with '$pre' after the block, 'cd gone' is still withheld: $out"
done
# What was read: the path, the target as typed, and what follows it.
out="$(zsh_i '' 'for l; do _tuidev_cd_target $l; print -r -- "$? [$REPLY] [$reply[1]] [$reply[2]]"; done' \
    'cd "$HOME/Library/App Support"' 'cd ${HOME}/x # there' 'cd -P my\ dir && ls' 'cd ~-' 'ls' 2>&1)"
[[ "$out" == "0 [$HOME/Library/App Support] [\"\$HOME/Library/App Support\"] []"$'\n'"0 [$HOME/x] [\${HOME}/x] []"$'\n'"0 [my dir] [my\\ dir] [&&]"$'\n'"2 "*$'\n'"1 "* ]] \
    || fail "_tuidev_cd_target: $out"
pass "a cd line: withheld only when its directory was read off the line and is not there (plain, quoted, ~, ~name, \$VAR, \${VAR}, one pair of double quotes, a comment after it, \$cdpath); a target that is not read (\$(...), a glob, ~-, ~+1, a variable in the middle, a named directory under CDABLE_VARS) is offered, and nothing in it is run; with zoxide as cd every line is offered"

# The strategy over one history. strat DIR BUFFER [PRE] — the suggestion for
# BUFFER in DIR. The history, oldest first: the lines below, then $HIST_PAD
# lines that match nothing, then $HIST_STALE lines `cd staleN`, then
# $HIST_DUP lines that are `cd staleA` and `cd staleB` in turn, then
# $HIST_LAST if set (the last line written is the one zsh holds as current,
# outside $history).
strat() {
    zsh_i "${3:-}" 'builtin cd -q $1; hash -d pj=$T/proj; fc -p; HISTSIZE=5000
        for l in "cd src" "ls -la" "cd build && make" "git status" "cd deep" "cd gone/far" "cdk deploy" "cd $T/else" "z gone" \
            "cd ~pj/src" "cd \$HOME/work" "cd ~/work/api" "cd ~/nope" "cd gone2" "pushd gone3" "cd \"my dir\"; ls" "cd \"my gone\""; do print -s -- $l; done
        for (( i = 0; i < ${HIST_PAD:-0}; i++ )); do print -s -- "make target$i"; done
        for (( i = 0; i < ${HIST_STALE:-0}; i++ )); do print -s -- "cd stale$i"; done
        for (( i = 0; i < ${HIST_DUP:-0}; i++ )); do print -s -- "cd stale${${:-AB}[i % 2 + 1]}"; done
        [[ -z ${HIST_LAST:-} ]] || print -s -- $HIST_LAST
        print -s true
        suggestion=unset; _zsh_autosuggest_strategy_tuidev_history "$2"; print -r -- "[$suggestion]"' "$1" "$2" 2>&1
}
for t in 'cd |cd "my dir"; ls' 'cd g|' 'cd s|cd src' 'cd b|cd build && make' 'cd d|' 'c|cd "my dir"; ls' 'cd ~|cd ~/work/api' 'cd ~p|cd ~pj/src' \
    'cd $|cd $HOME/work' 'pushd |' 'z |z gone' 'git|git status' 'cdk|cdk deploy' 'l|ls -la' 'nothing-like-it|' 'cd "my g|'; do
    out="$(strat "$tmp/proj" "${t%%|*}")"
    [[ "$out" == "[${t#*|}]" ]] || fail "in proj, the suggestion for '${t%%|*}' is $out, want [${t#*|}]"
done
out="$(strat "$tmp/proj" "cd $tmp/")"; [[ "$out" == "[cd $tmp/else]" ]] || fail "an absolute path that exists: $out"
# The newest match is offered as the plugin offers it when its target is not read: never run.
for l in 'cd $(touch $T/pwned)' 'cd `touch $T/pwned`' 'cd s*' 'cd ~-' 'cd "$(git rev-parse --show-toplevel)"' 'cd src # from here' 'cd ${HOME}/x' 'cd "$HOME/Library/App Support"'; do
    out="$(HIST_LAST="$l" strat "$tmp/proj" "${l:0:4}")"; [[ "$out" == "[$l]" ]] || fail "the newest line '$l' is not offered for '${l:0:4}': $out"
done
[[ ! -e "$tmp/pwned" ]] || fail "the strategy ran a command substitution from history"
out="$(HIST_LAST='cd ${HOME}/nope' strat "$tmp/proj" 'cd $')"; [[ "$out" == '[cd $HOME/work]' ]] || fail "a \${VAR} path that is not there is offered, or hides the older one: $out"
# The same history from another directory, and through $cdpath.
out="$(strat "$tmp/else" 'cd s')"; [[ "$out" == "[]" ]] || fail "in else, 'cd s' offers a directory that is in proj: $out"
out="$(strat "$tmp/else" 'cd d')"; [[ "$out" == "[cd deep]" ]] || fail "in else, 'cd d': $out"
out="$(strat "$tmp/else" 'cd ')"; [[ "$out" == "[cd ~/work/api]" ]] || fail "in else, 'cd ': $out"
out="$(strat "$tmp/proj" 'cd d' 'cdpath=($T/else)')"; [[ "$out" == "[cd deep]" ]] || fail "a directory reached through \$cdpath: $out"
out="$(strat "$tmp/proj" 'cd s' 'ZSH_AUTOSUGGEST_HISTORY_IGNORE="cd src*"')"; [[ "$out" == "[]" ]] || fail "ZSH_AUTOSUGGEST_HISTORY_IGNORE is not honoured: $out"
# The walk back from a cd that is not offered has a budget: 32 different cds
# at the most, about 300 lines back, a line seen once counted once.
out="$(HIST_STALE=20 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[cd src]" ]] || fail "20 stale cds hid the one that exists: $out"
out="$(HIST_STALE=60 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[]" ]] || fail "the walk is not bounded by the cds it looks at: $out"
out="$(HIST_DUP=200 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[cd src]" ]] || fail "the same two stale cds, 200 times, hid the one that exists: $out"
out="$(HIST_STALE=1 HIST_PAD=250 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[cd src]" ]] || fail "250 other lines hid the cd that exists: $out"
out="$(HIST_STALE=1 HIST_PAD=400 strat "$tmp/proj" 'cd s')"; [[ "$out" == "[]" ]] || fail "the walk is not bounded by the lines it reads: $out"
out="$(HIST_STALE=1 HIST_PAD=700 strat "$tmp/proj" 'make target69')"; [[ "$out" == "[make target699]" ]] || fail "a line that is not a cd, far back: $out"
# Odd lines in the way (as keys of what was seen, and as patterns).
out="$(zsh_i '' 'builtin cd -q $T/proj; fc -p; HISTSIZE=100
    for l in "cd src" "cd gone]x" "cd gone(r)x" "cd gone\\" "cd gone it'"'"'s" "cd gone \"open" "cd gone]x" "cd gone"; do print -s -- $l; done; print -s true
    _zsh_autosuggest_strategy_tuidev_history "cd "; print -r -- "[$suggestion] $?"' 2>&1)"
[[ "$out" == "[cd gone \"open] 0" || "$out" == "[cd src] 0" ]] || fail "odd history lines broke the walk: $out"
pass "the suggestion: the newest match, unless it is a cd into a directory that is not here; then the next one back that is offered; z and other commands as before; nothing in a line is run; the walk back is bounded by lines and by different cds"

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
if [[ -z "$REAL_ZOXIDE" ]] || ! grep -q -- '--exclude' <<<"$("$REAL_ZOXIDE" query --help 2>&1)"; then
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
    # The function `zoxide init --cmd cd` defines is the one the block takes
    # away above it and the strategy knows after it.
    out="$(zsh_i 'eval "$(zoxide init zsh --cmd cd)"' 'print -r -- "$(whence -w cd)"; eval "$(zoxide init zsh --cmd cd)"; print -r -- "$(whence -w cd)"
        builtin cd -q $T/proj; _tuidev_cd_line_ok "cd gone"; print -r -- "offered=$?"' 2>&1)"
    [[ "$out" == $'cd: builtin\ncd: function\noffered=0' ]] || fail "zoxide's own --cmd cd: above the block it should go, after it stay and be known: $out"
    pass "zoxide itself: its --cmd cd function is undone above the block, stays after it, and cd lines are then all offered"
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
