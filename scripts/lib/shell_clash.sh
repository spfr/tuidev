#!/bin/bash
# scripts/lib/shell_clash.sh - what in your own zsh startup files meets
# tuidev's managed block (`tuidev-zshrc`), and the installer's ~/.zshrc step.
#
# Provides:
#   tuidev_zsh_dir                  sets TUIDEV_ZSH_DIR (where zsh reads its
#                                   .zshrc) and TUIDEV_ZSH_DIR_FROM
#   tuidev_shell_probe SOURCE       the findings, one line each (format below)
#   tuidev_shell_report MODE SOURCE [BRIEF]
#                                   the probe, said for a person: MODE install
#                                   (before the block is written) or check
#                                   (`tuidev check`). Sets TUIDEV_SHELL_FINDINGS,
#                                   TUIDEV_SHELL_COUNT and TUIDEV_SHELL_WARNS
#   tuidev_shell_install SOURCE WRITE_MODE
#                                   install.sh's ~/.zshrc step: the report, then
#                                   the block (or, where the file cannot be
#                                   written, the one line to add by hand)
#   tuidev_shell_agent_merge SOURCE `tuidev install --agent-merge`: a prompt
#                                   file and the command that hands it to an
#                                   agent CLI (agent_handoff.sh; printed, never
#                                   started). Sets TUIDEV_SHELL_MERGE_CMD and
#                                   TUIDEV_SHELL_MERGE_FILE
#
# SOURCE is the shipped configs/zsh/.zshrc: the names the block defines (its
# aliases, functions and options) are read from it, so the probe follows the
# block as it changes.
#
# The probe reads; it never sources, evaluates or runs a line of your files.
# It reads ~/.zshenv, .zprofile, .zshrc (outside tuidev's markers) and
# ~/.zshrc.local with awk, and one level of the files those `source` by a
# plain path under $HOME (through a link, to a target under $HOME), except
# ones whose name says secrets or history (_tuidev_shell_follow). It prints a
# file, a line number and what it knew there: a name from its own lists (a
# framework, a tool, a key, an option) or one of the block's alias and
# function names. Never a line, and never a
# value on one (which theme, what an alias runs). Three things of the user's
# are printed as they are: where a linked ~/.zshrc points, the ZDOTDIR
# directory, and the name of chezmoi's source file for ~/.zshrc.
#
# A finding is seven tab-separated fields, none empty (`-` stands for nothing):
#   LEVEL   warn (something does not load, or stops loading) | note
#   CLASS   target framework compinit prompt init plugin name key option
#           toolchain stop
#   FILE    the file, as an absolute path
#   LINE    the line, 0 for the file as a whole
#   WHERE   before | after (tuidev's block in ~/.zshrc; the block is appended,
#           so a file without one is all `before`) | local (~/.zshrc.local,
#           which the block sources last)
#   SUBJECT what it is (oh-my-zsh, gl, Ctrl-R, pyenv, ...)
#   DETAIL  class-specific
# What each means and what tuidev does about it is _tuidev_shell_say.
#
# bash 3.2. Requires nothing sourced first.

if [[ -n "${_TUIDEV_SHELL_CLASH_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_SHELL_CLASH_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
# shellcheck source=./config_write.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/config_write.sh"
# shellcheck source=./agent_handoff.sh disable=SC1091
declare -F agent_handoff_write >/dev/null || . "$(dirname "${BASH_SOURCE[0]}")/agent_handoff.sh"

_TUIDEV_SHELL_BLOCK="tuidev-zshrc"
# A sourced file larger than this is somebody's plugin, not a list of aliases.
_TUIDEV_SHELL_FOLLOW_MAX=262144

# ---------------------------------------------------------------------------
# Where zsh reads its startup files
# ---------------------------------------------------------------------------

# tuidev_zsh_dir — TUIDEV_ZSH_DIR: the directory zsh reads .zshrc from. That
# is $ZDOTDIR when this process has one that can be the user's (below), else
# a ZDOTDIR=... line in ~/.zshenv whose value is plain enough to read ($HOME,
# ~ and XDG_CONFIG_HOME with its default; anything else would have to be
# run), else $HOME.
# TUIDEV_ZSH_DIR_FROM: empty ($HOME), `env`, `zshenv:LINE`, or
# `unknown:LINE` for a value that could not be read (the directory is then
# reported as $HOME, and the caller says so).
#
# A ZDOTDIR in the environment is not always the user's: the terminals of
# VS Code, Cursor and other editors start zsh with ZDOTDIR set to a temporary
# directory of their own, whose .zshrc loads the real one, and can leave it
# set. So it is taken only when it is not under a temporary directory, and
# either holds a .zshrc or is what ~/.zshenv sets (a line there that could
# not be read counts: the environment then has its value). Otherwise it is
# passed over, without a word, for what ~/.zshenv says.
tuidev_zsh_dir() {
    TUIDEV_ZSH_DIR="$HOME" TUIDEV_ZSH_DIR_FROM=""
    local env="${ZDOTDIR:-}"
    env="${env%/}"
    _tuidev_zshenv_zdotdir
    if [[ -n "$env" ]]; then
        [[ "$env" != "$HOME" ]] || return 0
        if ! _tuidev_shell_is_temp "$env" \
            && { [[ -e "$env/.zshrc" || -L "$env/.zshrc" || "$_TSC_ZE_DIR" == "$env" ]] || [[ "$_TSC_ZE_FROM" == unknown:* ]]; }; then
            TUIDEV_ZSH_DIR="$env" TUIDEV_ZSH_DIR_FROM="env"
            return 0
        fi
    fi
    case "$_TSC_ZE_FROM" in
        unknown:*) TUIDEV_ZSH_DIR_FROM="$_TSC_ZE_FROM" ;;
        zshenv:*)  [[ "$_TSC_ZE_DIR" == "$HOME" ]] || { TUIDEV_ZSH_DIR="$_TSC_ZE_DIR"; TUIDEV_ZSH_DIR_FROM="$_TSC_ZE_FROM"; } ;;
    esac
    return 0
}

# _tuidev_shell_is_temp DIR — is DIR under a temporary directory: $TMPDIR, or
# one of the system's? A temporary directory that $HOME itself is under does
# not count (a throwaway home, as in a container or a test).
_tuidev_shell_is_temp() {
    local d="$1" t
    for t in "${TMPDIR:-}" /tmp /private/tmp /var/tmp /private/var/tmp /var/folders /private/var/folders; do
        t="${t%/}"
        [[ -n "$t" ]] || continue
        case "$HOME/" in "$t"/*) continue ;; esac
        case "$d/" in "$t"/*) return 0 ;; esac
    done
    return 1
}

# _tuidev_zshenv_zdotdir — what the last ZDOTDIR=... line of ~/.zshenv sets,
# read as text. Sets _TSC_ZE_FROM: empty (no such line), `zshenv:LINE` with
# the directory in _TSC_ZE_DIR, or `unknown:LINE` (a value that would have to
# be run).
_tuidev_zshenv_zdotdir() {
    _TSC_ZE_DIR="" _TSC_ZE_FROM=""
    local hit n val pat rep
    [[ -f "$HOME/.zshenv" && -r "$HOME/.zshenv" ]] || return 0
    hit="$(LC_ALL=C awk '
        { s = $0; sub(/^[ \t]+/, "", s) }
        s ~ /^(export[ \t]+)?ZDOTDIR=/ {
            sub(/^[^=]*=/, "", s); sub(/[ \t]+#.*$/, "", s); sub(/[ \t;]+$/, "", s)
            r = NR "\t" s
        }
        END { if (r != "") print r }' "$HOME/.zshenv")"
    [[ -n "$hit" ]] || return 0
    n="${hit%%$'\t'*}" val="${hit#*$'\t'}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
    # shellcheck disable=SC2016  # the literal text of a zsh line, not ours to expand
    for pat in '${XDG_CONFIG_HOME:-$HOME/.config}' '${XDG_CONFIG_HOME:-${HOME}/.config}' '${XDG_CONFIG_HOME:-~/.config}'; do
        rep="${XDG_CONFIG_HOME:-$HOME/.config}"
        val=${val//"$pat"/$rep}
    done
    if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
        # shellcheck disable=SC2016
        for pat in '${XDG_CONFIG_HOME}' '$XDG_CONFIG_HOME'; do val=${val//"$pat"/$XDG_CONFIG_HOME}; done
    fi
    # shellcheck disable=SC2016
    for pat in '${HOME}' '$HOME'; do val=${val//"$pat"/$HOME}; done
    # shellcheck disable=SC2088  # the ~ a zsh line wrote, matched as text
    case "$val" in "~") val="$HOME" ;; "~/"*) val="$HOME/${val#\~/}" ;; esac
    val="${val%/}"
    case "$val" in
        /*) ;;
        *)  _TSC_ZE_FROM="unknown:$n"; return 0 ;;
    esac
    case "$val" in
        *'$'*|*'`'*|*'('*|*'*'*) _TSC_ZE_FROM="unknown:$n"; return 0 ;;
    esac
    _TSC_ZE_DIR="$val" _TSC_ZE_FROM="zshenv:$n"
    return 0
}

# ---------------------------------------------------------------------------
# What the block defines
# ---------------------------------------------------------------------------

# _tuidev_shell_names SOURCE — the names SOURCE defines, space-separated:
# _TSC_ALIASES (alias NAME=), _TSC_FUNCS (function NAME / NAME() at the start
# of a line; not the private _names), _TSC_UNALIAS (the aliases it removes:
# before it defines a function of that name, or, for cd, so that the command
# is the shell's own), _TSC_UNFUNC (the functions it may remove: `unfunction
# NAME` anywhere in a line, the private _names apart) and _TSC_OPTS (its
# top-level setopt lines).
_tuidev_shell_names() {
    local out
    _TSC_ALIASES="" _TSC_FUNCS="" _TSC_UNALIAS="" _TSC_UNFUNC="" _TSC_OPTS=""
    [[ -f "$1" ]] || return 1
    out="$(LC_ALL=C awk '
        { s = $0; sub(/^[ \t]+/, "", s) }
        s == "" || s ~ /^#/ { next }
        {
            n = split(s, t, /[ \t]+/)
            for (i = 1; i < n; i++) {
                if (t[i] == "alias" && (i == 1 || t[i-1] == "&&")) {
                    eq = index(t[i+1], "=")
                    if (eq > 1) a = a " " substr(t[i+1], 1, eq - 1)
                }
                if (t[i] == "unfunction" && t[i+1] ~ /^[A-Za-z]/) x = x " " t[i+1]
            }
            if (t[1] == "function" && n >= 2 && t[2] !~ /^_/) { nm = t[2]; sub(/[({].*$/, "", nm); f = f " " nm }
            else if (s ~ /^[A-Za-z][A-Za-z0-9_.:-]*\(\)/) { nm = s; sub(/\(\).*$/, "", nm); f = f " " nm }
            else if (t[1] == "unalias") { for (i = 2; i <= n && t[i] !~ /^[0-9]*[<>&]/; i++) u = u " " t[i] }
            else if ($0 ~ /^setopt[ \t]/) { for (i = 2; i <= n && t[i] !~ /^#/; i++) o = o " " t[i] }
        }
        END { print a; print f; print u; print x; print o }' "$1")" || return 1
    { IFS= read -r _TSC_ALIASES; IFS= read -r _TSC_FUNCS; IFS= read -r _TSC_UNALIAS; IFS= read -r _TSC_UNFUNC; IFS= read -r _TSC_OPTS; } <<EOF
$out
EOF
    return 0
}

# ---------------------------------------------------------------------------
# The scan of one file
# ---------------------------------------------------------------------------
# One awk program, one pass, no state kept between files. Environment:
# TSC_F (the path to print), TSC_B / TSC_E (tuidev's marker lines, or empty),
# TSC_WHERE (before | local), TSC_STOPS (1: also look for a top-level return,
# exit or exec), TSC_RC (1: a line that sources ~/.zshrc, which holds the
# block, makes the lines after it `after`: a ZDOTDIR .zshrc), TSC_AL / TSC_FN
# / TSC_UN / TSC_UF / TSC_OP (the names above).
# Every line from a begin marker to the next end marker is tuidev's and is
# skipped, whether or not the markers pair up (a marker line compared without
# trailing blanks or a CR): with two blocks, or a begin with no end, tuidev's
# own lines are still not read as the user's. An end marker starts `after`.
# A `src` record names a file the line sources: _tuidev_shell_scan follows it.
# shellcheck disable=SC2016  # awk's own $0 and fields
_TUIDEV_SHELL_SCAN_AWK='
function emit(level, class, subject, detail,   k) {
    k = class SUBSEP subject SUBSEP where
    if (k in seen) return
    seen[k] = 1
    printf "%s\t%s\t%s\t%d\t%s\t%s\t%s\n", level, class, f, NR, where, subject, (detail == "" ? "-" : detail)
}
# Is word i where a command starts?
function cmdpos(i) { return i == 1 || t[i-1] ~ /(&&|\|\||;|then|do|else|\{)$/ }
function name(kind, nm, form) {
    if (nm == "") return
    if (where == "before") {
        if (nm in AL) emit("note", "name", nm, kind ":alias")
        else if (nm in FN) {
            if (kind == "function") emit("note", "name", nm, "function:function")
            else if (nm in UN) emit("note", "name", nm, "alias:function")
        }
        # A name the block only takes away (cd): an alias of yours goes, and
        # a function of yours goes when it is the kind the block removes.
        # alias cd: what that line of yours does changes (cd stops jumping),
        # so it is a warning, which `tuidev check --brief` after an update shows.
        else if (kind == "alias" && (nm in UN)) emit(nm == "cd" ? "warn" : "note", "name", nm, "alias:removed")
        else if (kind == "function" && (nm in UF)) emit("note", "name", nm, "function:removed")
    } else if (kind == "function" && (nm in AL) && !(nm in UA)) emit("warn", "name", nm, form ":alias")
}
BEGIN {
    f = ENVIRON["TSC_F"]; b = ENVIRON["TSC_B"]; e = ENVIRON["TSC_E"]
    where = ENVIRON["TSC_WHERE"]; stops = ENVIRON["TSC_STOPS"] + 0
    n = split(ENVIRON["TSC_AL"], x, " "); for (i = 1; i <= n; i++) AL[x[i]] = 1
    n = split(ENVIRON["TSC_FN"], x, " "); for (i = 1; i <= n; i++) FN[x[i]] = 1
    n = split(ENVIRON["TSC_UN"], x, " "); for (i = 1; i <= n; i++) UN[x[i]] = 1
    n = split(ENVIRON["TSC_UF"], x, " "); for (i = 1; i <= n; i++) UF[x[i]] = 1
    n = split(ENVIRON["TSC_OP"], x, " ")
    for (i = 1; i <= n; i++) { k = toupper(x[i]); gsub(/_/, "", k); OP[k] = x[i] }
    rc = ENVIRON["TSC_RC"] + 0; q = sprintf("%c", 39)
    rcx = "^[ \t]*([^#]*(&&|;)[ \t]*)?(source|[.])[ \t]+[\"" q "]?(~|[$]HOME|[$][{]HOME[}])/[.]zshrc[\"" q "]?[ \t]*($|;|#)"
}
{ m = $0; sub(/[ \t\r]+$/, "", m) }
b != "" && m == b { inb = 1; next }
e != "" && m == e { inb = 0; where = "after"; next }
inb { next }
rc && where == "before" && $0 ~ rcx { where = "after"; next }
# oh-my-zsh plugins=(...), on one line or several: a plugin that sets up a
# tool the block sets up too counts as an init of that tool.
inplug || /^[ \t]*plugins\+?=\(/ {
    p = $0; sub(/#.*$/, "", p)
    if (!inplug) sub(/^[ \t]*plugins\+?=\(/, "", p)
    inplug = (p !~ /\)/); sub(/\).*$/, "", p)
    k = split(p, pw, /[ \t"\047]+/)
    for (i = 1; i <= k; i++) if (pw[i] == "fzf" || pw[i] == "zoxide") emit("note", "init", pw[i])
}
{
    s = $0; sub(/^[ \t]+/, "", s); ind = (s != $0)
    if (s == "" || s ~ /^#/) next
    sub(/[ \t]+#.*$/, "", s)
    n = split(s, t, /[ \t]+/)
    bef = (where == "before")

    if (s ~ /oh-my-zsh\.sh/) emit("note", "framework", "oh-my-zsh")
    if (s ~ /\.zprezto|prezto\/init\.zsh/) emit("note", "framework", "prezto")
    if (s ~ /zinit\.zsh|(^|[ \t;&])zinit[ \t]+(light|load|ice|snippet|wait)/) emit("note", "framework", "zinit")
    if (s ~ /antidote\.zsh|(^|[ \t;&(])antidote[ \t]+(load|bundle|init)/) emit("note", "framework", "antidote")
    if (s ~ /antigen\.zsh|(^|[ \t;&])antigen[ \t]+(apply|bundle|use|theme)/) emit("note", "framework", "antigen")
    if (s ~ /(^|[ \t;&])zplug[ \t]/) emit("note", "framework", "zplug")
    if (s ~ /(^|[ \t;&])znap[ \t]+(source|prompt|eval|install)/) emit("note", "framework", "znap")
    if (s ~ /(^|[ \t;&])zgen(om)?[ \t]+(load|oh-my-zsh|prezto|save)/) emit("note", "framework", "zgenom")
    if (s ~ /zimfw|\.zim\/init\.zsh/) emit("note", "framework", "zim")
    if (s ~ /sheldon[ \t]+source/) emit("note", "framework", "sheldon")

    if (s ~ /(^|[;&|({]|[ \t](then|else|do))[ \t]*compinit([ \t;)}]|$)/) emit("note", "compinit", "compinit")

    if (s ~ /powerlevel10k|p10k-instant-prompt|\.p10k\.zsh/) emit("note", "prompt", "powerlevel10k", "redraws")
    else if (s ~ /prompt[ \t]+pure|pure\.zsh|sindresorhus\/pure/) emit("note", "prompt", "pure", "redraws")
    else if (s ~ /oh-my-posh[ \t]+init/) emit("note", "prompt", "oh-my-posh", "redraws")
    else if (s ~ /spaceship(\.zsh|-prompt)/) emit("note", "prompt", "spaceship", "redraws")
    # Which theme or prompt is yours to know: the subject is the kind of
    # line, never the value on it.
    else if (s ~ /^(export[ \t]+)?ZSH_THEME=/) {
        v = s; sub(/^[^=]*=/, "", v); gsub(/"/, "", v); gsub(/\047/, "", v)
        if (v != "") emit("note", "prompt", "ZSH_THEME", "set")
    }
    else if (s ~ /^(export[ \t]+)?(PROMPT|PS1)=/) emit("note", "prompt", "PROMPT", "set")
    else for (i = 1; i < n; i++) if (t[i] == "prompt" && cmdpos(i) && t[i+1] ~ /^[a-z]/) { emit("note", "prompt", "prompt", "set"); break }

    if (s ~ /starship[ \t]+init/) emit("note", "init", "starship")
    # zoxide as cd (--cmd cd): above the block it is undone, which is said;
    # below it, or in ~/.zshrc.local, it is how to keep zoxide as cd, and is
    # not a finding.
    if (s ~ /zoxide[ \t]+init/) {
        if (s !~ /--cmd[ \t=]+("|\047)?cd([^A-Za-z0-9_-]|$)/) emit("note", "init", "zoxide")
        else if (bef) emit("warn", "init", "zoxide", "cmd-cd")
    }
    if (s ~ /atuin[ \t]+init/) emit("note", "init", "atuin")
    if (s ~ /fzf[ \t]+--zsh|\.fzf\.zsh|fzf\/(shell|examples)\/(key-bindings|completion)\.zsh/) emit("note", "init", "fzf")
    if (s ~ /fnm[ \t]+env/) emit("note", "init", "fnm")

    if (s ~ /zsh-autosuggestions/) emit("note", "plugin", "zsh-autosuggestions")
    if (s ~ /zsh-syntax-highlighting/) emit("note", "plugin", "zsh-syntax-highlighting")

    for (i = 1; i <= n; i++) if (t[i] == "unalias" && cmdpos(i)) { for (j = i + 1; j <= n; j++) UA[t[j]] = 1; break }
    for (i = 1; i < n; i++) if (t[i] == "alias" && cmdpos(i)) {
        j = i + 1; while (j < n && t[j] ~ /^-/) j++
        eq = index(t[j], "="); if (eq > 1) name("alias", substr(t[j], 1, eq - 1), "")
    }
    if (t[1] == "function" && n >= 2) { nm = t[2]; sub(/[({].*$/, "", nm); name("function", nm, "function-kw") }
    else if (s ~ /^[A-Za-z0-9_.:-]+[ \t]*\(\)/) { nm = s; sub(/[ \t]*\(\).*$/, "", nm); name("function", nm, "function-paren") }

    if (bef) {
        for (i = 1; i <= n; i++) if (t[i] == "bindkey" && cmdpos(i)) {
            if (s ~ /bindkey[ \t]+-v([ \t;]|$)/) emit("note", "key", "bindkey -v")
            else if (s !~ /-M[ \t]*(vicmd|viins|visual|viopp|menuselect|isearch|command)/) {
                if (s ~ /\^[Rr]/) emit("note", "key", "Ctrl-R")
                if (s ~ /(\^\[|\\e)(\[|O)A|kcuu1/) emit("note", "key", "Up")
                if (s ~ /(\^\[|\\e)(\[|O)B|kcud1/) emit("note", "key", "Down")
                if (s ~ /\^I/) emit("note", "key", "Tab")
            }
            break
        }
        if (t[1] == "setopt" || t[1] == "unsetopt") for (i = 2; i <= n; i++) {
            k = toupper(t[i]); gsub(/_/, "", k)
            if (t[1] == "setopt") { if (k !~ /^NO/) continue; k = substr(k, 3) }
            if (k in OP) emit("note", "option", OP[k])
        }
        if (s ~ /^(export[ \t]+)?HISTFILE=/) emit("note", "option", "HISTFILE")

        if (s ~ /pyenv[ \t]+init|\.pyenv\/(bin|shims)/) emit("note", "toolchain", "pyenv")
        if (s ~ /rbenv[ \t]+init|\.rbenv\/(bin|shims)/) emit("note", "toolchain", "rbenv")
        if (s ~ /nodenv[ \t]+init/) emit("note", "toolchain", "nodenv")
        if (s ~ /jenv[ \t]+init|\.jenv\/(bin|shims)/) emit("note", "toolchain", "jenv")
        if (s ~ /asdf\.sh|\.asdf\/shims|asdf[ \t]+exec/) emit("note", "toolchain", "asdf")
        if (s ~ /(mise|rtx)[ \t]+activate/) emit("note", "toolchain", "mise")
        if (s ~ /nvm\.sh/) emit("note", "toolchain", "nvm")
        if (s ~ /\.volta\/bin|VOLTA_HOME/) emit("note", "toolchain", "volta")
        if (s ~ /sdkman-init\.sh/) emit("note", "toolchain", "sdkman")
        if (s ~ /conda\.sh|conda.*shell\.zsh|mamba[ \t]+shell/) emit("note", "toolchain", "conda")
        if (s ~ /\.rvm\/(scripts\/rvm|bin)/) emit("note", "toolchain", "rvm")

        # A line that can end the file before the block. Only at the left
        # margin (inside a function it ends the function), and not the usual
        # "not interactive" guard: zsh reads .zshrc in interactive shells only.
        if (stops && !ind && s !~ /\$-|PS1|interactive/) {
            if (s ~ /^return([ \t;]|$)/ || s ~ /(&&|\|\|)[ \t]*return([ \t;]|$)/) emit("note", "stop", "return")
            else if (s ~ /^exit([ \t;]|$)/ || s ~ /(&&|\|\|)[ \t]*exit([ \t;]|$)/) emit("note", "stop", "exit")
            else if (s ~ /(^|&&[ \t]*|\|\|[ \t]*)exec[ \t]+[A-Za-z\/$~]/) emit("note", "stop", "exec")
        }
    }

    for (i = 1; i < n; i++) if ((t[i] == "source" || t[i] == ".") && cmdpos(i)) {
        printf "src\t-\t%s\t%d\t%s\t%s\t-\n", f, NR, where, t[i+1]
        break
    }
}
'

# _tuidev_shell_resolve WORD — the path a `source WORD` names, when WORD is a
# plain path: quotes off, a leading ~, $HOME or $ZDOTDIR filled in. Fails for
# anything that would have to be expanded by a shell.
_tuidev_shell_resolve() {
    local p="$1" pat
    p="${p%;}"; p="${p#[\"\']}"; p="${p%[\"\']}"
    # shellcheck disable=SC2016  # the literal text of a zsh line
    for pat in '${ZDOTDIR:-$HOME}' '${ZDOTDIR:-~}' '${ZDOTDIR}' '$ZDOTDIR'; do
        p=${p//"$pat"/$TUIDEV_ZSH_DIR}
    done
    # shellcheck disable=SC2016
    for pat in '${HOME}' '$HOME'; do p=${p//"$pat"/$HOME}; done
    # shellcheck disable=SC2088  # the ~ a zsh line wrote, matched as text
    case "$p" in "~/"*) p="$HOME/${p#\~/}" ;; esac
    case "$p" in
        /*) ;;
        *)  return 1 ;;
    esac
    case "$p" in
        *'$'*|*'`'*|*'*'*|*'?'*|*'('*|*'['*|*'{'*) return 1 ;;
    esac
    printf '%s\n' "$p"
}

# _tuidev_shell_follow PATH — the file the probe reads for PATH, a file a
# startup file sources, on stdout; fails where it may not. Only a regular file
# under $HOME, of a size a person writes, that is not one of the startup files
# themselves, not a framework's or a tool's own script (the line that sources
# it is already a finding), and not named like secrets, credentials or
# history: those are not the probe's to open. The names are looked for in the
# path below $HOME only: where the home directory is (/private/..., a user
# called token) says nothing about the file. A path outside $HOME is never
# followed, so it needs no name check. A link (stow, a dotfiles repo) is
# followed to its target, at most 40 links deep (a loop fails), and the
# target must pass the same checks: it is what is read, and named.
_tuidev_shell_follow() {
    local p="$1" home real dir
    _tuidev_shell_follow_ok "$p" "$HOME" || return 1
    if [[ -L "$p" ]]; then
        real="$(_tuidev_real_path "$p")" || return 1
        dir="$(cd "$(dirname "$real")" 2>/dev/null && pwd -P)" || return 1
        home="$(cd "$HOME" 2>/dev/null && pwd -P)" || return 1
        p="$dir/$(basename "$real")"
        [[ ! -L "$p" ]] && _tuidev_shell_follow_ok "$p" "$home" || return 1
    fi
    [[ -f "$p" && -r "$p" ]] || return 1
    printf '%s\n' "$p"
}

# _tuidev_shell_follow_ok PATH HOME — PATH's name and size, as above.
_tuidev_shell_follow_ok() {
    local p="$1" h="$2" low size
    case "$p" in "$h"/*) ;; *) return 1 ;; esac
    [[ -f "$p" && -r "$p" ]] || return 1
    low="$(printf '/%s' "${p#"$h"/}" | tr '[:upper:]' '[:lower:]')"
    case "$low" in
        *secret*|*token*|*credential*|*passw*|*private*|*history*|*.env|*.env.*|*/.ssh/*|*/.aws/*|*/.gnupg/*|*/.netrc) return 1 ;;
        */.zshrc|*/.zshrc.local|*/.zshenv|*/.zprofile|*/.zlogin|*/.config/tuidev/*) return 1 ;;
        */.oh-my-zsh/*|*/oh-my-zsh.sh|*/.zprezto/*|*zinit*|*/.antidote/*|*/.antigen/*|*/.zplug/*|*/.zim/*) return 1 ;;
        */.p10k.zsh|*powerlevel10k*|*/.fzf.zsh|*/fzf/*|*/.nvm/*|*/.sdkman/*|*/.cargo/env|*conda*) return 1 ;;
        *zsh-autosuggestions*|*zsh-syntax-highlighting*|*/.cache/*|*/node_modules/*) return 1 ;;
    esac
    size="$(wc -c < "$p" 2>/dev/null | tr -d ' ')"
    [[ "$size" =~ ^[0-9]+$ && $size -le $_TUIDEV_SHELL_FOLLOW_MAX ]]
}

# _tuidev_shell_scan FILE WHERE STOPS [DEPTH] — FILE's findings on stdout.
# WHERE is before, local, split (before and after tuidev's block, whose lines
# are skipped; all before when FILE has none) or zdotdir (a $ZDOTDIR/.zshrc:
# before, and after once a line sources ~/.zshrc, where the block is). At
# DEPTH 0 the files FILE sources are scanned too, each with the position of
# the line that sources it.
_tuidev_shell_scan() {
    local file="$1" where="$2" stops="$3" depth="${4:-0}" b="" e="" rc=0 out line tok path
    [[ -f "$file" && -r "$file" ]] || return 0
    case "$where" in
        split)
            where=before
            b="$(tuidev_block_begin "$_TUIDEV_SHELL_BLOCK")"; e="$(tuidev_block_end "$_TUIDEV_SHELL_BLOCK")" ;;
        zdotdir) where=before rc=1 ;;
    esac
    out="$(TSC_F="$file" TSC_B="$b" TSC_E="$e" TSC_WHERE="$where" TSC_STOPS="$stops" TSC_RC="$rc" \
        TSC_AL="$_TSC_ALIASES" TSC_FN="$_TSC_FUNCS" TSC_UN="$_TSC_UNALIAS" TSC_UF="$_TSC_UNFUNC" TSC_OP="$_TSC_OPTS" \
        LC_ALL=C awk "$_TUIDEV_SHELL_SCAN_AWK" "$file" 2>/dev/null)" || return 0
    while IFS= read -r line; do
        case "$line" in
            "") ;;
            src$'\t'*)
                [[ "$depth" == 0 ]] || continue
                IFS=$'\t' read -r _ _ _ _ where tok _ <<EOF
$line
EOF
                path="$(_tuidev_shell_resolve "$tok")" || continue
                path="$(_tuidev_shell_follow "$path")" || continue
                _tuidev_shell_scan "$path" "$where" 0 1
                ;;
            *) printf '%s\n' "$line" ;;
        esac
    done <<EOF
$out
EOF
    return 0
}

# _tuidev_shell_target — findings about ~/.zshrc as a file, and about the
# directory zsh reads instead of $HOME (tuidev_zsh_dir must have run).
_tuidev_shell_target() {
    local rc="$HOME/.zshrc" state link d f base zrc
    _tsc_f() { printf '%s\ttarget\t%s\t0\tbefore\t%s\t%s\n' "$1" "$2" "$3" "${4:--}"; }
    if [[ -L "$rc" ]]; then
        link="$(readlink "$rc" 2>/dev/null || echo "?")"
        if [[ ! -e "$rc" ]]; then _tsc_f warn "$rc" dangling "$link"
        else _tsc_f note "$rc" symlink "$link"; fi
    fi
    if [[ -e "$rc" && ! -f "$rc" ]]; then
        _tsc_f warn "$rc" notfile
    elif tuidev_file_read_only "$rc"; then
        # Already in place: kept, said once as a note. Not a warning and not
        # a to-do (adding the source line as well would load it twice).
        if [[ "$(_tuidev_block_check "$rc" "$_TUIDEV_SHELL_BLOCK" 2>/dev/null)" == one ]]; then
            _tsc_f note "$rc" readonly-kept block
        elif _tuidev_shell_in_place; then
            _tsc_f note "$rc" readonly-kept line
        else
            _tsc_f warn "$rc" readonly
        fi
    elif [[ -f "$rc" ]] && ! state="$(_tuidev_block_check "$rc" "$_TUIDEV_SHELL_BLOCK" 2>/dev/null)"; then
        _tsc_f warn "$rc" markers "$state"
    fi

    case "$TUIDEV_ZSH_DIR_FROM" in
        unknown:*) printf 'warn\ttarget\t%s\t%s\tbefore\tzdotdir-unknown\t-\n' "$HOME/.zshenv" "${TUIDEV_ZSH_DIR_FROM#unknown:}" ;;
        "") ;;
        *)
            zrc="$TUIDEV_ZSH_DIR/.zshrc"
            # The same file as ~/.zshrc (one a link to the other, as dotfile
            # setups have it): the block in it is the block zsh reads, and
            # there is nothing to add. `source ~/.zshrc` in it would make it
            # source itself.
            # shellcheck disable=SC2016  # a pattern for the text of a zsh line
            if [[ "$zrc" -ef "$rc" ]]; then
                :
            elif [[ -r "$zrc" ]] && grep -Eq '^[[:space:]]*([^#]*(&&|;)[[:space:]]*)?(source|\.)[[:space:]]+["'\'']?(~|\$HOME|\$\{HOME\})/\.zshrc["'\'']?[[:space:]]*($|;|#)' "$zrc"; then
                _tsc_f note "$zrc" zdotdir-ok "$TUIDEV_ZSH_DIR"
            else
                _tsc_f warn "$zrc" zdotdir "$TUIDEV_ZSH_DIR"
            fi ;;
    esac

    # chezmoi keeps its own copy of ~/.zshrc and writes it back on apply.
    d="${XDG_DATA_HOME:-$HOME/.local/share}/chezmoi"
    if [[ -d "$d" ]]; then
        for f in "$d"/*dot_zshrc "$d"/*dot_zshrc.tmpl; do
            [[ -f "$f" ]] || continue
            base="$(basename "$f")"
            _tsc_f warn "$rc" chezmoi "$base"
            break
        done
    fi
    unset -f _tsc_f
    return 0
}

# tuidev_shell_probe SOURCE — every finding, on stdout. Nothing is written
# and nothing of the user's is run. Without SOURCE (not a file) it prints
# nothing. A file in $ZDOTDIR that is the same file as its namesake in $HOME
# (a link) is read once, as the one in $HOME: for .zshrc that is the scan
# that knows tuidev's markers.
tuidev_shell_probe() {
    local src="$1" zdir
    _tuidev_shell_names "$src" || return 0
    tuidev_zsh_dir
    zdir="$TUIDEV_ZSH_DIR"
    _tuidev_shell_target
    _tuidev_shell_scan "$HOME/.zshenv" before 0
    if [[ "$zdir" != "$HOME" ]]; then
        [[ "$zdir/.zshenv" -ef "$HOME/.zshenv" ]] || _tuidev_shell_scan "$zdir/.zshenv" before 0
        _tuidev_shell_scan "$zdir/.zprofile" before 0
        [[ "$zdir/.zshrc" -ef "$HOME/.zshrc" ]] || _tuidev_shell_scan "$zdir/.zshrc" zdotdir 1
    else
        _tuidev_shell_scan "$HOME/.zprofile" before 0
    fi
    _tuidev_shell_scan "$HOME/.zshrc" split 1
    _tuidev_shell_scan "$HOME/.zshrc.local" "local" 0
    return 0
}

# ---------------------------------------------------------------------------
# Saying it
# ---------------------------------------------------------------------------

# tuidev_shell_source_line SOURCE — the line that loads tuidev's shell setup
# from a file tuidev could not write its block into.
tuidev_shell_source_line() { printf 'source "%s"\n' "$1"; }

# _tuidev_shell_say CLASS WHERE SUBJECT DETAIL SOURCE — REPLY: what the
# finding is and what happens, in one sentence or two. This is the one place
# that says who wins: change it with the block.
# shellcheck disable=SC2088  # ~ is said, not expanded
_tuidev_shell_say() {
    local class="$1" where="$2" s="$3" d="$4" src="$5" L='~/.zshrc.local' what
    [[ "$d" != "-" ]] || d=""
    case "$class:$where" in
        target:*)
            case "$s" in
                symlink)  REPLY="is a link to $d: tuidev's block goes into that file, and the link stays a link" ;;
                dangling) REPLY="is a link to a file that is not there ($d): tuidev writes nothing. Fix or remove the link, then run tuidev install again" ;;
                notfile)  REPLY="is not a regular file: tuidev writes nothing to it" ;;
                readonly) REPLY="is read-only: tuidev leaves it as it is. To load tuidev's shell setup, add this line to it yourself: $(tuidev_shell_source_line "$src")" ;;
                readonly-kept)
                    if [[ "$d" == line ]]; then
                        REPLY="is read-only, and loads tuidev's shell setup with its own source line: tuidev leaves it as it is"
                    else
                        REPLY="is read-only: the tuidev block in it is kept, but not refreshed. To have updates refresh it: chmod u+w ~/.zshrc"
                    fi ;;
                markers)  REPLY="tuidev's block has $d: tuidev leaves the file as it is until one begin marker is followed by one end marker" ;;
                zdotdir)  REPLY="zsh reads this file, not ~/.zshrc (ZDOTDIR is $(tuidev_pretty_path "$d")). tuidev's block is in ~/.zshrc and loads only once this file has the line: source ~/.zshrc" ;;
                zdotdir-ok) REPLY="zsh reads this file (ZDOTDIR), and it sources ~/.zshrc, so tuidev's block loads" ;;
                zdotdir-unknown) REPLY="sets ZDOTDIR to a value tuidev does not work out (it never runs your files). zsh then reads \$ZDOTDIR/.zshrc, not ~/.zshrc, where tuidev's block is: that file needs the line: source ~/.zshrc" ;;
                chezmoi)  REPLY="is managed by chezmoi ($d): its next 'chezmoi apply' writes its own copy back, without tuidev's block. After this run: chezmoi re-add ~/.zshrc" ;;
                noblock)  REPLY="has no tuidev block, though tuidev wrote one into it before, so new shells do not load tuidev's setup. To put it back: tuidev install --core" ;;
                *)        REPLY="$s" ;;
            esac ;;
        framework:before) REPLY="$s loads before tuidev's block. Both run; where both set the same thing (prompt, aliases, keys), tuidev's comes later and wins" ;;
        framework:*)      REPLY="$s loads after tuidev's block. Both run; where both set the same thing (prompt, aliases, keys), ${s}'s comes later and wins" ;;
        compinit:before)  REPLY="compinit runs here and again in tuidev's block, which first adds Homebrew's completion directories: 20 to 100 ms more per new shell. Remove this one" ;;
        compinit:*)       REPLY="compinit runs again after tuidev's block: 20 to 100 ms more per new shell. Remove this one" ;;
        prompt:*)
            # The kind of line, not what is on it: which theme is not said.
            case "$s" in
                ZSH_THEME) what="a theme is set here (ZSH_THEME)" ;;
                prompt)    what="a prompt theme is chosen here (the prompt command)" ;;
                PROMPT)    what="a prompt is set here (PROMPT or PS1)" ;;
                *)         what="$s is set up here" ;;
            esac
            if [[ "$where" != before ]]; then
                REPLY="$what, after tuidev's block has started Starship: yours shows, and Starship still runs behind it. Keep one"
            elif [[ "$d" == redraws ]]; then
                REPLY="$what, and tuidev's block starts Starship after it. $s draws its prompt again before every command line, so the two fight over it: keep one (remove these lines for Starship)"
            else
                REPLY="$what; tuidev's block starts Starship after it, which replaces that prompt"
            fi ;;
        init:before)
            case "$s" in
                starship) REPLY="Starship is started here. tuidev's block starts it once per shell, sees this one and leaves it alone. Remove this line to get tuidev's cached start" ;;
                fnm)      REPLY="fnm env runs here and in tuidev's block (which skips its own only after one run with --use-on-cd): two per-shell links. Remove this line" ;;
                zoxide)
                    if [[ "$d" == cmd-cd ]]; then
                        REPLY="zoxide is set up here as cd (--cmd cd). tuidev's block sets zoxide up again as z and zi, and takes cd back: under the block, cd is the shell's own cd and never jumps. To keep zoxide as cd, move this line to $L"
                    else
                        REPLY="zoxide is set up here and again in tuidev's block, which sets it up as z and zi: a few ms more per new shell, and tuidev's wins. Remove this line"
                    fi ;;
                *)        REPLY="$s is set up here and again in tuidev's block: a few ms more per new shell, and tuidev's key bindings come later and win. Remove this line" ;;
            esac ;;
        init:*)
            case "$s" in
                starship) REPLY="Starship is started a second time here, after tuidev's block: each start wraps the one before. Remove this line" ;;
                fnm)      REPLY="fnm env runs again after tuidev's block: a second per-shell link and PATH entry. Remove this line" ;;
                atuin)    REPLY="atuin is set up again after tuidev's block, and takes Up for its full-screen search (tuidev keeps Up for history that starts with what you typed). Remove this line, unless that is what you want" ;;
                fzf)      REPLY="fzf's key bindings load again after tuidev's block and take Ctrl-R and Tab back from it. Remove this line, unless that is what you want" ;;
                *)        REPLY="$s is set up again after tuidev's block: harmless, a few ms more per new shell. Remove this line" ;;
            esac ;;
        plugin:*)         REPLY="$s is loaded here and in tuidev's block: harmless, but it starts twice in every new shell. Remove it here" ;;
        name:before)
            case "$d" in
                alias:function) REPLY="alias $s is set here; tuidev's block removes it and defines its own function $s. To keep yours, move this line to $L" ;;
                alias:removed)
                    if [[ "$s" == cd ]]; then
                        REPLY="alias cd is set here; tuidev's block removes it: under the block, cd is the shell's own cd and never jumps. To keep yours, move this line to $L"
                    else
                        REPLY="alias $s is set here; tuidev's block removes it, and $s is the command itself after it. To keep yours, move this line to $L"
                    fi ;;
                function:removed)
                    if [[ "$s" == cd ]]; then
                        REPLY="function cd is defined here. tuidev's block removes a cd function that hands over to z (zoxide), so that cd never jumps, and leaves any other cd function as it is. To keep one that runs z, move it to $L"
                    else
                        REPLY="function $s is defined here; tuidev's block may remove it. To keep yours, move it to $L"
                    fi ;;
                *:function)     REPLY="function $s is defined here, and tuidev's block defines its own after it: tuidev's runs. To keep yours, move it to $L" ;;
                *)              REPLY="${d%%:*} $s is defined here, and tuidev's block sets its own alias $s after it: tuidev's runs. To keep yours, move this line to $L" ;;
            esac ;;
        name:*)
            case "$d" in
                function-paren:*) REPLY="function $s is defined here as '$s()', after tuidev's block has set alias $s: zsh says \"defining function based on alias\" and reads no further in this file. Put this line above it: unalias $s 2>/dev/null" ;;
                *)                REPLY="function $s is defined here, but tuidev's alias $s still runs instead (an alias wins over a function). Put this line above it: unalias $s 2>/dev/null" ;;
            esac ;;
        key:*)
            case "$s" in
                "bindkey -v") REPLY="vi keys are selected here, and tuidev's block selects emacs keys after it. Move this line to $L, which is read last" ;;
                *)            REPLY="$s is bound here, and tuidev's block binds it again after: tuidev's wins. To keep yours, move this line to $L" ;;
            esac ;;
        option:*)
            case "$s" in
                HISTFILE) REPLY="HISTFILE is set here, and tuidev's block sets it to ~/.zsh_history after it, so new history goes there. To keep your file, move this line to $L" ;;
                *)        REPLY="$s is turned off here, and tuidev's block turns it on after it. To keep it off, move this line to $L" ;;
            esac ;;
        toolchain:*)      REPLY="$s is set up here, before tuidev's block, which then puts ~/.local/bin, ~/.cargo/bin and Homebrew first on PATH: a command both have (python, node, ruby, java) is then Homebrew's. To keep ${s}'s first, set it up in $L" ;;
        stop:*)           REPLY="this line can end the file early ($s): tuidev's block is below it and loads only when zsh gets past it" ;;
        *)                REPLY="$class: $s" ;;
    esac
}

# _tuidev_shell_lines FINDINGS SOURCE — FINDINGS as `LEVEL<TAB>WHERE: TEXT`
# lines, WHERE being ~/FILE:LINE.
_tuidev_shell_lines() {
    local findings="$1" src="$2" level class file line where subj detail loc
    while IFS=$'\t' read -r level class file line where subj detail; do
        [[ -n "$level" ]] || continue
        loc="$(tuidev_pretty_path "$file")"
        [[ "$line" == 0 ]] || loc="$loc:$line"
        _tuidev_shell_say "$class" "$where" "$subj" "$detail" "$src"
        printf '%s\t%s  %s\n' "$level" "$loc" "$REPLY"
    done <<EOF
$findings
EOF
}

# How many notes the installer lists before it folds the rest into a count
# (warnings are always listed; `tuidev check` lists everything).
: "${TUIDEV_SHELL_REPORT_MAX:=12}"

# tuidev_shell_report MODE SOURCE [BRIEF]
# Run the probe and say what it found. MODE install: before the block is
# written, each finding with what tuidev does about it. MODE check: the same
# list for `tuidev check` (a second compinit is left to its own count there,
# and BRIEF=true shows only the warnings). Sets TUIDEV_SHELL_FINDINGS (the
# probe's lines, as filtered for MODE), TUIDEV_SHELL_COUNT and
# TUIDEV_SHELL_WARNS. Prints nothing at all when there is nothing to say,
# except in a full check, which says so.
# shellcheck disable=SC2034  # the TUIDEV_SHELL_* results are the callers' to read
tuidev_shell_report() {
    local mode="$1" src="$2" brief="${3:-false}" all level text shown=0 notes=0 max="$TUIDEV_SHELL_REPORT_MAX"
    TUIDEV_SHELL_FINDINGS="" TUIDEV_SHELL_COUNT=0 TUIDEV_SHELL_WARNS=0
    all="$(tuidev_shell_probe "$src")"
    if [[ "$mode" == check ]]; then
        all="$(printf '%s\n' "$all" | awk -F'\t' '$2 != "compinit"')"
        # In place, as far as a file can say: the block, or the line that
        # sources the shipped file where the block could not be written. A
        # missing block is a finding only where tuidev wrote one before: a
        # ~/.zshrc kept as it was (--adopt-existing) has none on purpose,
        # and a file tuidev must not write has its own warning.
        if [[ -f "$TUIDEV_STATE_DIR/profile" ]] && _tuidev_shell_block_recorded && ! _tuidev_shell_in_place "$src"; then
            all="$(printf 'note\ttarget\t%s\t0\tbefore\tnoblock\t-\n%s\n' "$HOME/.zshrc" "$all")"
        fi
        max=100000
    else
        # write_managed_block says this itself, in full, when it refuses.
        all="$(printf '%s\n' "$all" | awk -F'\t' '!($2 == "target" && $6 == "markers")')"
    fi
    TUIDEV_SHELL_FINDINGS="$all"
    [[ -n "$all" ]] || {
        [[ "$mode" != check || "$brief" == true ]] || {
            print_header "Shell startup files"
            print_success "nothing in your zsh startup files clashes with tuidev's block"
        }
        return 0
    }
    TUIDEV_SHELL_COUNT="$(printf '%s\n' "$all" | grep -c .)"
    TUIDEV_SHELL_WARNS="$(printf '%s\n' "$all" | grep -c '^warn')" || true
    [[ "$brief" != true || $TUIDEV_SHELL_WARNS -gt 0 ]] || return 0

    if [[ "$mode" == check ]]; then
        print_header "Shell startup files"
    else
        print_step "Your zsh startup files, beside tuidev's block (read, never run; your lines stay as they are)"
    fi
    while IFS=$'\t' read -r level text; do
        [[ -n "$level" ]] || continue
        if [[ "$level" == warn ]]; then
            print_warning "$text"
        elif [[ "$brief" != true ]]; then
            notes=$((notes + 1))
            (( notes > max )) || { printf '  - %s\n' "$text"; shown=$((shown + 1)); }
        fi
    done <<EOF
$(_tuidev_shell_lines "$all" "$src")
EOF
    (( notes <= shown )) || printf '  - and %d more: tuidev check lists them all\n' "$((notes - shown))"
    [[ "$mode" != install ]] || print_info "tuidev check shows this list again; what each line means: tuidev docs profiles"
    return 0
}

# _tuidev_shell_in_place SOURCE — does ~/.zshrc carry tuidev's block, or a
# line that sources SOURCE's file (the by-hand form)?
_tuidev_shell_in_place() {
    local rc="$HOME/.zshrc"
    [[ -f "$rc" ]] || return 1
    grep -qxF "$(tuidev_block_begin "$_TUIDEV_SHELL_BLOCK")" "$rc" 2>/dev/null && return 0
    grep -Eq '^[[:space:]]*(source|\.)[[:space:]].*configs/zsh/\.zshrc' "$rc" 2>/dev/null
}

# _tuidev_shell_block_recorded — did tuidev write its block into a ~/.zshrc
# on this machine? The manifest's `block tuidev-zshrc PATH` record says so:
# it is written with the block, and never under --adopt-existing.
_tuidev_shell_block_recorded() {
    tuidev_manifest_values block 2>/dev/null | grep -q "^$_TUIDEV_SHELL_BLOCK "
}

# _tuidev_shell_has FINDINGS CLASS SUBJECT... — is one of them in FINDINGS?
_tuidev_shell_has() {
    local findings="$1" class="$2" s
    shift 2
    for s in "$@"; do
        printf '%s\n' "$findings" | awk -F'\t' -v c="$class" -v s="$s" '$2 == c && $6 == s { f = 1 } END { exit !f }' && return 0
    done
    return 1
}

# ---------------------------------------------------------------------------
# The installer's ~/.zshrc step
# ---------------------------------------------------------------------------

# tuidev_shell_install SOURCE WRITE_MODE
# Say what in the user's startup files meets the block, then write the block
# into ~/.zshrc (WRITE_MODE managed-block), as install.sh always did. Never
# asks, so it is the same with and without a terminal; DRY_RUN is honoured by
# the writers. A ~/.zshrc tuidev must not write (read-only, a link to a
# missing file, not a file) is left alone and the line that loads the shipped
# file from it becomes a to-do; so does the line a ZDOTDIR .zshrc needs. A
# read-only one that already loads it (the block, or that line) is only kept.
# WRITE_MODE adopt-existing with a ~/.zshrc already there stays what it was:
# the file is not touched, and nothing is reported about it.
# shellcheck disable=SC2034  # as above
tuidev_shell_install() {
    local src="$1" mode="$2" rc="$HOME/.zshrc" f
    [[ -f "$src" ]] || return 0
    TUIDEV_SHELL_FINDINGS="" TUIDEV_SHELL_COUNT=0 TUIDEV_SHELL_WARNS=0
    if [[ "$mode" == adopt-existing ]]; then
        install_config "$rc" "$src" --adopt-existing
        return 0
    fi
    tuidev_shell_report install "$src"
    f="$TUIDEV_SHELL_FINDINGS"
    if _tuidev_shell_has "$f" target readonly-kept; then
        tuidev_record_outcome cfg_kept "$(tuidev_pretty_path "$rc")"
    elif _tuidev_shell_has "$f" target readonly dangling notfile; then
        tuidev_record_outcome cfg_kept "$(tuidev_pretty_path "$rc")"
        print_todo "Load tuidev's shell setup (tuidev did not write your ~/.zshrc): add this line to the file zsh reads: $(tuidev_shell_source_line "$src")"
    else
        install_config "$rc" "$src" --managed-block "$_TUIDEV_SHELL_BLOCK"
    fi
    if _tuidev_shell_has "$f" target zdotdir zdotdir-unknown; then
        tuidev_zsh_dir
        if [[ "$TUIDEV_ZSH_DIR" != "$HOME" ]]; then
            print_todo "Load tuidev's block (zsh reads $(tuidev_pretty_path "$TUIDEV_ZSH_DIR")/.zshrc, not ~/.zshrc): add this line to that file: source ~/.zshrc"
        else
            print_todo "Load tuidev's block (ZDOTDIR is set in ~/.zshenv): add this line to \$ZDOTDIR/.zshrc: source ~/.zshrc"
        fi
    fi
    if _tuidev_shell_has "$f" target chezmoi; then
        print_todo "Keep tuidev's block when chezmoi next applies: chezmoi re-add ~/.zshrc"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# --agent-merge
# ---------------------------------------------------------------------------

# _tuidev_shell_merge_prompt SOURCE FINDINGS — the prompt body (its title,
# _TUIDEV_SHELL_MERGE_TITLE, is what agent_handoff_write puts first): what
# tuidev wrote, what it found, and the rules an agent adapting the user's files
# must keep. The file list and the findings name paths of the user's, so they
# go through agent_handoff_scrub; the rules do not (they name .env on purpose).
_TUIDEV_SHELL_MERGE_TITLE="Adapt my zsh startup files to tuidev's block"
_tuidev_shell_merge_prompt() {
    local src="$1" findings="$2" files level text
    files="$(printf '%s\n-\t-\t%s\n' "$findings" "$HOME/.zshrc.local" | awk -F'\t' '$3 != "" && !seen[$3]++ { print "- " $3 }' | agent_handoff_scrub)"
    cat <<EOF
tuidev (an agent-first terminal setup) keeps its zsh configuration in a managed
block in ~/.zshrc, between these two lines:

    $(tuidev_block_begin "$_TUIDEV_SHELL_BLOCK")
    $(tuidev_block_end "$_TUIDEV_SHELL_BLOCK")

The block is already installed and works as it is. Its installer also read my
own startup lines (it did not run them) and found the clashes listed at the
end. Go through them with me and propose the smallest edits that settle each.

## Rules

1. Never change anything between the two marker lines, or the marker lines
   themselves: tuidev rewrites that block on every update. The block's source,
   to read only, is $src
2. Edit only my own lines in the files listed under "Files", and
   ~/.zshrc.local (create it if a line has to move there: the block sources it
   last, so what is in it wins over the block).
3. Before the first edit to a file, copy it to FILE.before-tuidev-merge beside
   it. Never overwrite a copy that is already there.
4. Comment a line out instead of deleting it: prefix it with
   "# tuidev-merge: " so I can put it back.
5. Leave secrets alone. Do not open, print or move any file or line that holds
   a token, password or key (an "export NAME_TOKEN=..." line, a secrets file,
   an .env file, a history file), and never repeat such a value.
6. Show me each change as a diff and wait for my yes before you make it.
7. Where a clash is a matter of taste (which prompt, which key bindings, my
   alias or tuidev's), ask me which I want before you propose anything.
8. Nothing else: no other files, no installs, no network, no git commands.
9. When we are done, run "zsh -n FILE" on each file you changed, then
   "zsh -i -c exit" to see that a new shell starts without an error, and tell
   me to run "tuidev check".

## Files

$files

## What tuidev found

EOF
    while IFS=$'\t' read -r level text; do
        [[ -n "$level" ]] || continue
        printf -- '- %s\n' "$text"
    done <<EOF | agent_handoff_scrub
$(_tuidev_shell_lines "$findings" "$src")
EOF
}

# tuidev_shell_agent_merge SOURCE — `tuidev install --agent-merge`, called
# after tuidev_shell_install, so tuidev's own install is in place whatever
# happens here. The hand-over is scripts/lib/agent_handoff.sh's, as for
# `tuidev perf --agent`: agent_handoff_write puts the prompt in a 0600 file
# under $TUIDEV_STATE_DIR/handoff, and agent_handoff_print prints the command
# for each agent CLI on PATH (`CLI "$(cat FILE)"`, no flag), or the file's
# path when there is none. The installer only prints: it never calls
# agent_handoff_offer or agent_handoff_start, so it starts nothing and sends
# nothing. The agent the person starts is in its usual mode, where it asks
# before it edits, and the prompt tells it to show each diff and wait.
#
# TUIDEV_SHELL_MERGE_CMD is the first command printed (empty without an agent
# CLI) and TUIDEV_SHELL_MERGE_FILE the prompt file, for install.sh's Next
# steps. With nothing to merge it says so and writes nothing; under DRY_RUN it
# says what it would do and writes nothing.
# shellcheck disable=SC2034  # TUIDEV_SHELL_MERGE_CMD/_FILE are install.sh's to print
tuidev_shell_agent_merge() {
    local src="$1" findings="${TUIDEV_SHELL_FINDINGS:-}" clis first f handoff
    TUIDEV_SHELL_MERGE_CMD=""
    TUIDEV_SHELL_MERGE_FILE=""
    if [[ -z "$findings" ]]; then
        print_info "--agent-merge: nothing in your zsh startup files clashes with tuidev's block, so there is nothing to merge"
        return 0
    fi
    clis="$(agent_handoff_clis)"
    first="${clis%%$'\n'*}"
    handoff="$(tuidev_pretty_path "${TUIDEV_STATE_DIR:-$HOME/.config/tuidev}/handoff")"
    if [[ "${DRY_RUN:-false}" == true ]]; then
        if [[ -n "$first" ]]; then
            print_info "[DRY RUN] --agent-merge would write the prompt to $handoff/ and print the command that starts $first on it (nothing is started)"
        else
            print_info "[DRY RUN] --agent-merge would write the prompt to $handoff/ and print its path (no agent CLI, claude or codex, is on PATH)"
        fi
        return 0
    fi
    if ! f="$(_tuidev_shell_merge_prompt "$src" "$findings" | agent_handoff_write shell-merge "$_TUIDEV_SHELL_MERGE_TITLE")" || [[ -z "$f" ]]; then
        print_warning "--agent-merge: could not write the prompt to $handoff/, so nothing was handed over"
        return 0
    fi
    TUIDEV_SHELL_MERGE_FILE="$f"
    [[ -z "$first" ]] || TUIDEV_SHELL_MERGE_CMD="$(agent_handoff_command "$first" "$f")"
    print_success "--agent-merge: the prompt is in $(tuidev_pretty_path "$f") (the clashes above, and the rules: outside tuidev's markers only, a copy first, comment out, no secrets, a diff and your yes before each edit)"
    agent_handoff_print "$f"
    print_info "tuidev starts nothing and sends nothing. The agent starts in its usual mode, where it asks before it edits, and the prompt has it show each change as a diff and wait for your yes"
    return 0
}
