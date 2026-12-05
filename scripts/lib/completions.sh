#!/bin/bash
# scripts/lib/completions.sh - the zsh completion dirs compaudit calls
# insecure: find them, name the command that fixes them, fix them.
#
# compinit (the shipped ~/.zshrc runs it with -i) leaves out every dir zsh's
# compaudit reports, and the completions in it, and `tuidev check` fails on
# it. compaudit reports, for each fpath dir:
#   - the dir or its parent when it is group- or world-writable, or owned by
#     neither root nor you (nor the owner of zsh itself, on Linux);
#   - a file in it, or a .zwc beside it, owned by neither;
# except group write by your own private group, and on Debian by staff under
# /usr/local. What each path it reports gets:
#   yours, writable    chmod go-w (the installer, fix_completions.sh and
#                      tuidev check --fix)
#   root's, writable   sudo chmod go-w, only where sudo cannot hang (sudo -n,
#                      or a terminal on stdin and stdout to ask on; never
#                      under --no-sudo, so never from tuidev check --fix);
#                      else the command is named
#   another user's     nothing, ever: no chown, no chmod, no command. Taking
#                      it over (a Homebrew prefix another account installed)
#                      would break that account's brew and only move the
#                      failure there; the shell already skips it (-i). A note
#                      names the path and its owner, and it is no failure.
#   none of these      a line saying which path and why no command applies:
#                      gone, /, $HOME itself, a sticky dir (never touched), or
#                      yours or root's without group or other write.
# Lines that are not absolute paths are ignored. Only write bits are taken
# away, and only from paths compaudit names. The Homebrew dirs the shipped
# ~/.zshrc puts on fpath (zsh-completions and site-functions; `zsh -f` alone
# may not have them) are audited along with zsh's own fpath. A repair that
# changed something removes tuidev's completion dump
# (${XDG_CACHE_HOME:-~/.cache}/zsh/zcompdump-*), which the .zshrc trusts for
# a day (compinit -C): the next shell builds it again, with those dirs.
#
# Source after ui.sh (print_*, run_cmd, DRY_RUN). Public:
#   completions_audit            the insecure paths, one per line
#   completions_plan [PATH...]   REPLY: the command that clears PATHs (default:
#                                what completions_audit reports), "" when none
#                                applies; COMPL_MINE_CMD and COMPL_ROOT_CMD:
#                                its part that needs no root, and the sudo
#                                part
#   completions_pending          the last plan leaves a path of yours or
#                                root's, or one no command clears
#   completions_notes            info lines for the last plan: another user's
#                                paths, and the paths no command clears
#   completions_repair [--no-sudo]
#                                repair; 0 when nothing of yours or root's is
#                                left (or a dry run that would leave nothing),
#                                1 when something is: COMPL_LEFT_CMD names
#                                the command for it ("" when none applies)
#   completions_refresh_dump     remove tuidev's completion dump (run_cmd)
#   completions_install_step     the installer's step: repair when compaudit
#                                reports something, a print_todo for the rest

if [[ -n "${_TUIDEV_COMPLETIONS_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_COMPLETIONS_LOADED=1

# _compl_uid — this user's uid (a function, so the harness can stand in).
_compl_uid() { id -u; }

# _compl_brew_prefix — REPLY: the Homebrew prefix the shipped ~/.zshrc uses:
# HOMEBREW_PREFIX, else the brew on PATH (<prefix>/bin/brew); "" without one.
_compl_brew_prefix() {
    local b
    REPLY="${HOMEBREW_PREFIX:-}"
    if [[ -z "$REPLY" ]]; then
        b="$(command -v brew 2>/dev/null)" || b=""
        [[ "$b" != */bin/brew ]] || REPLY="${b%/bin/brew}"
    fi
    return 0
}

# completions_brew_dirs — the Homebrew completion dirs the shipped ~/.zshrc
# puts on fpath, those that exist.
completions_brew_dirs() {
    local prefix d
    _compl_brew_prefix; prefix="$REPLY"
    [[ -n "$prefix" ]] || return 0
    for d in "$prefix/share/zsh-completions" "$prefix/share/zsh/site-functions"; do
        [[ ! -d "$d" ]] || printf '%s\n' "$d"
    done
    return 0
}

# completions_audit — what compaudit reports for zsh's own fpath plus the
# Homebrew dirs, one absolute path per line (its heading and anything else
# dropped); nothing when zsh is not here.
completions_audit() {
    local dirs=() d
    command -v zsh >/dev/null 2>&1 || return 0
    while IFS= read -r d; do
        [[ -z "$d" ]] || dirs+=("$d")
    done < <(completions_brew_dirs)
    # shellcheck disable=SC2016  # zsh expands these, not bash
    zsh -f -c 'autoload -Uz compaudit; compaudit $fpath "$@"' zsh ${dirs[@]+"${dirs[@]}"} 2>/dev/null \
        | awk '/^\//' || true
    return 0
}

# _compl_owner PATH — REPLY: me, root or other; "" when PATH is gone. Through
# symlinks, as compaudit looks (and as chmod acts).
_compl_owner() {
    local p="$1" me
    REPLY=""
    [[ -e "$p" ]] || return 0
    me="$(_compl_uid)"
    if [[ -n "$(find -L "$p" -prune -user "$me" 2>/dev/null)" ]]; then REPLY=me
    elif [[ -n "$(find -L "$p" -prune -user 0 2>/dev/null)" ]]; then REPLY=root
    else REPLY=other
    fi
}

# _compl_owner_name PATH — the name of PATH's owner (its uid when it has none).
_compl_owner_name() {
    local who
    # shellcheck disable=SC2012  # one path, its owner column
    who="$(LC_ALL=C ls -ldL -- "$1" 2>/dev/null | awk '{ print $3 }')"
    printf '%s\n' "${who:-another user}"
}

# _compl_writable PATH — group or others may write it.
_compl_writable() {
    [[ -n "$(find -L "$1" -prune \( -perm -020 -o -perm -002 \) 2>/dev/null)" ]]
}

# _compl_sticky PATH — a sticky directory (/tmp and its kind).
_compl_sticky() {
    [[ -n "$(find -L "$1" -prune -type d -perm -1000 2>/dev/null)" ]]
}

# _compl_physical PATH — REPLY: PATH with symlinks, . and .. resolved, as the
# file system sees it (compaudit's DIR/.. is the parent of DIR's target); ""
# when it can't be told.
_compl_physical() {
    local p="$1" d
    REPLY=""
    if [[ -d "$p" ]]; then
        REPLY="$(cd -P -- "$p" 2>/dev/null && pwd -P)" || REPLY=""
    elif [[ "$p" == */* ]]; then
        d="${p%/*}"; [[ -n "$d" ]] || d=/
        d="$(cd -P -- "$d" 2>/dev/null && pwd -P)" || return 0
        REPLY="${d%/}/${p##*/}"
    fi
    return 0
}

# _compl_classify PATH... — sorts PATHs into _COMPL_MINE (chmod go-w),
# _COMPL_SUDO (sudo chmod go-w: root's), _COMPL_OTHER with _COMPL_OTHER_WHO
# (another user's, and who: never touched) and _COMPL_NONE with
# _COMPL_NONE_WHY (no command applies, and why). A path with . or ..
# components is named as the file system resolves it.
_compl_classify() {
    local p q home why
    _COMPL_MINE=() _COMPL_SUDO=() _COMPL_OTHER=() _COMPL_OTHER_WHO=() _COMPL_NONE=() _COMPL_NONE_WHY=()
    _compl_physical "$HOME"; home="$REPLY"
    for p in "$@"; do
        [[ "$p" == /* ]] || continue
        _compl_physical "$p"; q="$REPLY"
        case "/$p/" in */./*|*/../*) [[ -z "$q" ]] || p="$q" ;; esac
        why=""
        if [[ ! -e "$p" ]]; then why="it is gone since compaudit listed it"
        elif [[ "$q" == / || "$p" == / ]]; then why="it is /, which tuidev never changes"
        elif [[ -n "$home" && "$q" == "$home" ]]; then why="it is your home directory, which tuidev never changes"
        elif _compl_sticky "$p"; then why="it is a sticky directory (like /tmp), which tuidev never changes"
        fi
        if [[ -n "$why" ]]; then _COMPL_NONE+=("$p"); _COMPL_NONE_WHY+=("$why"); continue; fi
        _compl_owner "$p"
        case "$REPLY" in
            me)    if _compl_writable "$p"; then _COMPL_MINE+=("$p")
                   else _COMPL_NONE+=("$p"); _COMPL_NONE_WHY+=("it is yours, without group or other write, so chmod go-w would change nothing (look at it: ls -ld $(printf '%q' "$p"))")
                   fi ;;
            root)  if _compl_writable "$p"; then _COMPL_SUDO+=("$p")
                   else _COMPL_NONE+=("$p"); _COMPL_NONE_WHY+=("it is root's, without group or other write, so chmod go-w would change nothing (look at it: ls -ld $(printf '%q' "$p"))")
                   fi ;;
            other) _COMPL_OTHER+=("$p"); _COMPL_OTHER_WHO+=("$(_compl_owner_name "$p")") ;;
            *)     _COMPL_NONE+=("$p"); _COMPL_NONE_WHY+=("it is gone since compaudit listed it") ;;
        esac
    done
    return 0
}

# _compl_words WORD... — REPLY: the words as one shell-quoted line.
_compl_words() {
    local w out=""
    for w in "$@"; do out="${out:+$out }$(printf '%q' "$w")"; done
    REPLY="$out"
}

completions_plan() {
    local paths=() p
    if (( $# )); then
        paths=("$@")
    else
        while IFS= read -r p; do
            [[ -z "$p" ]] || paths+=("$p")
        done < <(completions_audit)
    fi
    _compl_classify ${paths[@]+"${paths[@]}"}
    COMPL_MINE_CMD="" COMPL_ROOT_CMD=""
    if (( ${#_COMPL_MINE[@]} )); then
        _compl_words chmod go-w "${_COMPL_MINE[@]}"; COMPL_MINE_CMD="$REPLY"
    fi
    if (( ${#_COMPL_SUDO[@]} )); then
        _compl_words sudo chmod go-w "${_COMPL_SUDO[@]}"; COMPL_ROOT_CMD="$REPLY"
    fi
    REPLY="$COMPL_MINE_CMD"
    [[ -z "$COMPL_ROOT_CMD" ]] || REPLY="${REPLY:+$REPLY && }$COMPL_ROOT_CMD"
    return 0
}

# completions_pending — the last plan leaves something of yours or root's,
# or a path no command clears (another user's paths are not counted).
completions_pending() {
    (( ${#_COMPL_MINE[@]} + ${#_COMPL_SUDO[@]} + ${#_COMPL_NONE[@]} ))
}

completions_notes() {
    local i p who prefix brew tilde='~'
    _compl_brew_prefix; prefix="$REPLY"
    for (( i = 0; i < ${#_COMPL_OTHER[@]}; i++ )); do
        p="${_COMPL_OTHER[$i]}" who="${_COMPL_OTHER_WHO[$i]}" brew=""
        [[ -z "$prefix" || "$p" != "$prefix"/* ]] || brew=", or use a Homebrew of your own"
        if [[ -d "$p" ]]; then
            print_info "completions in ${p/#"$HOME"/$tilde} belong to $who, so your shell skips them (theirs to secure$brew)"
        else
            print_info "${p/#"$HOME"/$tilde} belongs to $who, so your shell skips it (theirs to secure$brew)"
        fi
    done
    (( ${#_COMPL_NONE[@]} )) || return 0
    print_info "compaudit also reports these, which no command here clears:"
    for (( i = 0; i < ${#_COMPL_NONE[@]}; i++ )); do
        print_info "  ${_COMPL_NONE[$i]}: ${_COMPL_NONE_WHY[$i]}"
    done
}

# _compl_sudo — _COMPL_SUDO_CMD: how to run as root without hanging: nothing
# (already root), sudo -n (it needs no password now), or sudo (a terminal on
# stdin and stdout to ask on). False when none of them can. A dry run asks
# sudo nothing: it says sudo when there is one.
_compl_sudo() {
    _COMPL_SUDO_CMD=()
    [[ "$(_compl_uid)" != 0 ]] || return 0
    command -v sudo >/dev/null 2>&1 || return 1
    if [[ "$DRY_RUN" == true ]]; then _COMPL_SUDO_CMD=(sudo); return 0; fi
    if sudo -n true </dev/null >/dev/null 2>&1; then _COMPL_SUDO_CMD=(sudo -n); return 0; fi
    if [[ -t 0 && -t 1 ]]; then _COMPL_SUDO_CMD=(sudo); return 0; fi
    return 1
}

completions_refresh_dump() {
    local dir="${XDG_CACHE_HOME:-$HOME/.cache}/zsh" f dumps=() tilde='~'
    for f in "$dir"/zcompdump-*; do
        [[ -e "$f" ]] && dumps+=("$f")
    done
    (( ${#dumps[@]} )) || return 0
    print_step "zsh's completion dump (${dir/#"$HOME"/$tilde}/zcompdump-*): removing it, so the next shell builds it again with these dirs"
    run_cmd rm -f "${dumps[@]}" || print_warning "could not remove ${dumps[*]}"
}

completions_repair() {
    local nosudo=false root_done=false changed=false p found=() left=() paths
    [[ "${1:-}" != --no-sudo ]] || nosudo=true
    COMPL_LEFT_CMD=""
    while IFS= read -r p; do
        [[ -z "$p" ]] || found+=("$p")
    done < <(completions_audit)
    (( ${#found[@]} )) || return 0
    completions_plan "${found[@]}"

    if (( ${#_COMPL_MINE[@]} )); then
        print_step "zsh completion dirs of yours: removing group and other write"
        if run_cmd chmod go-w "${_COMPL_MINE[@]}"; then changed=true
        else print_warning "chmod go-w failed: ${_COMPL_MINE[*]}"
        fi
    fi
    if [[ -n "$COMPL_ROOT_CMD" ]] && ! $nosudo && _compl_sudo; then
        root_done=true
        if [[ "${_COMPL_SUDO_CMD[*]-}" == sudo && "$DRY_RUN" != true ]]; then
            print_info "sudo asks for your password, to secure zsh completion dirs of root's: $COMPL_ROOT_CMD"
        fi
        print_step "zsh completion dirs of root's: removing group and other write"
        if run_cmd ${_COMPL_SUDO_CMD[@]+"${_COMPL_SUDO_CMD[@]}"} chmod go-w "${_COMPL_SUDO[@]}"; then changed=true
        else print_warning "chmod go-w failed: ${_COMPL_SUDO[*]}"
        fi
    fi

    if [[ "$DRY_RUN" == true ]]; then
        if [[ -n "$COMPL_ROOT_CMD" ]] && ! $root_done; then
            COMPL_LEFT_CMD="$COMPL_ROOT_CMD"
            print_warning "zsh completion dirs of root's would be left as they are (no sudo that can ask here)"
            print_info "Run: $COMPL_LEFT_CMD"
            return 1
        fi
        (( ! ${#_COMPL_NONE[@]} )) || return 1
        return 0
    fi
    $changed && completions_refresh_dump

    while IFS= read -r p; do
        [[ -z "$p" ]] || left+=("$p")
    done < <(completions_audit)
    completions_plan ${left[@]+"${left[@]}"}
    completions_pending || return 0
    COMPL_LEFT_CMD="$REPLY"
    # --no-sudo with only root's left: that was the whole job, and the
    # caller (tuidev check) prints their sudo command as its Fix.
    if $nosudo && (( ${#_COMPL_MINE[@]} == 0 && ${#_COMPL_SUDO[@]} )); then
        return 1
    fi
    if [[ -n "$COMPL_LEFT_CMD" ]]; then
        paths="${_COMPL_MINE[*]-} ${_COMPL_SUDO[*]-}"
        paths="${paths# }"; paths="${paths% }"
        print_warning "zsh completion dirs still insecure: $paths"
        print_info "Run: $COMPL_LEFT_CMD"
    fi
    return 1
}

completions_install_step() {
    [[ -n "$(completions_audit)" ]] || return 0
    completions_plan
    # Only another user's: nothing to do but say so.
    if ! completions_pending; then
        completions_notes
        return 0
    fi
    print_step "zsh completion dirs: compaudit reports some as insecure, so your shell skips them"
    if completions_repair; then
        [[ "$DRY_RUN" == true ]] || print_success "zsh completion dirs pass compaudit: open a new terminal to load the completions it skipped"
        completions_notes
        return 0
    fi
    completions_notes
    if [[ -n "$COMPL_LEFT_CMD" ]]; then
        print_todo "Secure zsh's completion dirs (your shell skips them): $COMPL_LEFT_CMD"
    else
        print_todo "Look at the zsh completion paths compaudit still reports (none has a command here): tuidev check lists them"
    fi
    return 0
}
