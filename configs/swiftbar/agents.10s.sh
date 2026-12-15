#!/bin/bash
# <xbar.title>agents</xbar.title>
# <xbar.version>v1.8</xbar.version>
# <xbar.desc>Who needs you: sessions by state (needs you, to review, running, parked), limits with their pace, what the day went to, stale helpers and hogs when there are any, keep-awake, fans and a compact system view, from tuidev's `agents` command.</xbar.desc>
# <xbar.dependencies>bash,agents</xbar.dependencies>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideSwiftBar>true</swiftbar.hideSwiftBar>
# <swiftbar.refreshOnOpen>true</swiftbar.refreshOnOpen>
#
# SwiftBar's own items (its menu, Updated…, Disable Plugin) are hidden: an
# Option-click on the menu-bar item shows them all.
#
# The menu is a glance: its top level answers "does anything need me, and is
# everything healthy?" in about ten rows, and everything else is one hover
# away. What needs you stays flat and first (Needs you, To review, Running
# while it is short, a flagged command or two); what informs is one row that
# says it all out loud (`Stale (2) · web.test, vite`), its detail in its
# submenu; a section of one row has no header. Four separators at most: the
# sessions, then limits and today, then what to keep an eye on (stale, hogs,
# machines), then the machine itself (awake, system), then the footer.
#
# The footer is the front door to tuidev itself: one small health line (the
# installed version and "all good", or the first thing that is not working,
# repaired by a click), Open agents watch, Settings… (a click opens
# agents.conf; its submenu has the few switches people flip), Guide (what the
# menu's words mean, the guide, the cheatsheet, a check of the install) and
# Refresh. The first run after an install adds one Welcome row at the top.
#
# SwiftBar plugin. Installed by `./install.sh --pack monitoring` (macOS) as
# agents.1m.sh: SwiftBar's timer is the interval in the installed file's name
# (AGENTS_BAR_REFRESH in ~/.config/agents.conf, applied by the pack; this
# source keeps its old name). Everything shown comes from one `agents tsv` call, every action runs `agents` (see `agents --help`), and the
# title and sections follow the AGENTS_BAR_* settings in that file. Windows
# open in your terminal via `agents open-term` (AGENTS_TERMINAL), never
# through SwiftBar's terminal=true, which always picks Terminal.app.
#
# It parses `agents tsv` row by row and ignores a row it doesn't know: during an
# update the plugin and `agents` can be a version apart, so whatever an older
# `agents` doesn't send (triage, pace, palette, glyph, swap, waitsum, map) has a
# fallback.
#
# It runs when it is needed, not all the time. Three states:
#   - Event: something changed, and something says so: Claude Code's hooks,
#     Herdr's agent events, Codex's notify (`agents bar poke`: at most one
#     refresh every 2 s, the last of a burst kept). While a command runs, or a
#     session works that nothing reports on (Codex, agy, grok outside Herdr),
#     a run asks for the next one in 10 s itself (bar_next_in); a keep-awake
#     countdown, at its end.
#   - Idle: on the timer, a backstop (1m). When the last full run found
#     nothing going on (no session, command, stale process, hog, warning,
#     keep-awake or lid sleep; an app that only holds memory is none of
#     these) and nothing has poked since, a timed run up to 5 minutes later
#     prints that output again without asking `agents` anything (the idle
#     fast path).
#   - Open: the timer reads what this machine alone can tell, and asks no other
#     machine for anything. When you open the menu (refreshOnOpen: SwiftBar
#     runs the plugin first, and waits for it) it prints its last output at
#     once, then loads the rest behind the open menu: `agents map --cache` asks
#     your other machines what runs there, and a poke puts that, and a fresh
#     reading of this machine, into the menu a moment later. Nothing remote is
#     ever polled.
# Each run under SwiftBar leaves bar.alive in the run directory (SwiftBar's
# pid), so a poke never launches a SwiftBar that is not running.

_bar_path_insert() {
    local _bp_add="$1" _bp_tier="$2" _bp_rest="$PATH" _bp_part _bp_norm _bp_an _bp_pre="" _bp_post="" _bp_split=0
    [[ -n "$_bp_add" ]] || return 0
    _bp_an="$_bp_add"
    while [[ "$_bp_an" == ?*/ ]]; do _bp_an="${_bp_an%/}"; done
    while [[ -n "$_bp_rest" ]]; do
        case "$_bp_rest" in
            *:*) _bp_part="${_bp_rest%%:*}"; _bp_rest="${_bp_rest#*:}" ;;
            *)   _bp_part="$_bp_rest"; _bp_rest="" ;;
        esac
        [[ -n "$_bp_part" ]] || continue
        _bp_norm="$_bp_part"
        while [[ "$_bp_norm" == ?*/ ]]; do _bp_norm="${_bp_norm%/}"; done
        [[ "$_bp_norm" != "$_bp_an" ]] || return 0
        if [[ $_bp_split -eq 0 ]]; then
            case "$_bp_tier:$_bp_norm" in
                first:*)
                    _bp_split=1 ;;
                cargo:/opt/homebrew/bin)
                    _bp_split=1 ;;
                cargo:/opt/homebrew/sbin|brew-bin:/opt/homebrew/sbin)
                    _bp_split=1 ;;
                cargo:/usr/local/bin|brew-bin:/usr/local/bin|brew-sbin:/usr/local/bin)
                    _bp_split=1 ;;
                cargo:/usr/local/sbin|brew-bin:/usr/local/sbin|brew-sbin:/usr/local/sbin|usr-local:/usr/local/sbin)
                    _bp_split=1 ;;
                *:/System/Cryptexes/App/usr/bin|*:/usr/bin|*:/bin|*:/usr/sbin|*:/sbin)
                    _bp_split=1 ;;
            esac
        fi
        if [[ $_bp_split -eq 0 ]]; then _bp_pre+="${_bp_pre:+:}$_bp_part"
        else _bp_post+="${_bp_post:+:}$_bp_part"; fi
    done
    if [[ -n "$_bp_pre" && -n "$_bp_post" ]]; then PATH="$_bp_pre:$_bp_add:$_bp_post"
    elif [[ -n "$_bp_post" ]]; then PATH="$_bp_add:$_bp_post"
    elif [[ -n "$_bp_pre" ]]; then PATH="$_bp_pre:$_bp_add"
    else PATH="$_bp_add"
    fi
}
[[ -n "${PATH//:/}" ]] || PATH="/usr/bin:/bin:/usr/sbin:/sbin"
_bar_path_insert "$HOME/.local/bin" first
[[ ! -d "$HOME/.cargo/bin" ]] || _bar_path_insert "$HOME/.cargo/bin" cargo
_bar_path_insert /opt/homebrew/bin brew-bin
_bar_path_insert /opt/homebrew/sbin brew-sbin
_bar_path_insert /usr/local/bin usr-local
_bar_path_insert /usr/local/sbin usr-sbin
export PATH
unset -f _bar_path_insert
# A refresh can come every few seconds, so the plugin forks as little as it
# can: one `agents tsv`, one awk for the jobs, a clock read, and one `mv` that
# keeps the output for the next open. Everything else is bash builtins
# (helpers set REPLY instead of printing).
if [[ -n "${SWIFTBAR_PLUGIN_PATH:-}" ]]; then SELF="$SWIFTBAR_PLUGIN_PATH"
else
    case "$0" in */*) SELF="${0%/*}" ;; *) SELF=. ;; esac
    SELF="$(cd "$SELF" && pwd)/${0##*/}"
fi

# Menu actions that are not `agents` subcommands call the plugin back, with
# fixed words only (and a numeric pid for copy).
case "${1:-}" in
    copy)
        [[ "${2:-}" =~ ^[0-9]+$ ]] && printf '%s' "$2" | pbcopy
        exit 0 ;;
    battery-settings)   # System Settings › Battery (Energy Mode lives there)
        open "x-apple.systempreferences:com.apple.Battery-Settings.extension" 2>/dev/null \
            || open -b com.apple.systempreferences
        exit 0 ;;
    activity-monitor)
        open -a "Activity Monitor"
        exit 0 ;;
esac

# The last full output, kept for the next time the menu opens. Opening must
# not wait: print it (a read loop, no process), start the loader, and leave.
# The loader asks no other machine anything when the last run found the
# machines section turned off ($LAST.nomap).
LAST=""
[[ -z "${SWIFTBAR_PLUGIN_CACHE_PATH:-}" ]] || LAST="$SWIFTBAR_PLUGIN_CACHE_PATH/last"
REASON="${SWIFTBAR_PLUGIN_REFRESH_REASON:-}"
OPENED=""
[[ "$REASON" != MenuOpen || $# -ne 0 ]] || OPENED=1
# agents' run directory, as `agents` and the shipped hooks spell it: the
# poke's files (lib/agents/bar.sh) and the Herdr sync's stamp.
BAR_RUN="${AGENTS_RUN_DIR:-${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}/run}"
BAR_IDLE_MAX=300   # the idle fast path keeps an output this many seconds at most
# load_on_open — start the loader (`open-load`, below) apart from this run.
load_on_open() {
    "$SELF" open-load </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
}
# print_last — the kept output, as it is.
print_last() { local l; while IFS= read -r l || [[ -n "$l" ]]; do printf '%s\n' "$l"; done < "$LAST"; }
# bar_alive EPOCH — tell `agents bar poke` that SwiftBar runs this plugin
# (bar.alive: EPOCH SWIFTBAR_PID NAME LAUNCH), only when SwiftBar runs it.
# SwiftBar's pid is this run's parent, or its parent's (SwiftBar wraps a
# plugin in a shell's -c): looked up by ps once per SwiftBar launch, then
# reused while it lives.
bar_alive() {
    local t="" pid="" name="" launch="" pp="" c=""
    [[ "${SWIFTBAR:-}" == 1 ]] || return 0
    [[ -d "$BAR_RUN" ]] || mkdir -p "$BAR_RUN" 2>/dev/null || return 0
    [[ ! -r "$BAR_RUN/bar.alive" ]] || read -r t pid name launch < "$BAR_RUN/bar.alive"
    if [[ ! "$pid" =~ ^[0-9]+$ || "$launch" != "${SWIFTBAR_LAUNCH_TIME:--}" ]] || ! kill -0 "$pid" 2>/dev/null; then
        pid=""
        read -r pp c <<<"$(ps -o ppid=,comm= -p "$PPID" 2>/dev/null)"
        if [[ "$c" == SwiftBar || "$c" == */SwiftBar ]]; then pid="$PPID"
        elif [[ "$pp" =~ ^[0-9]+$ ]]; then
            c="$(ps -o comm= -p "$pp" 2>/dev/null)"
            [[ "$c" != SwiftBar && "$c" != */SwiftBar ]] || pid="$pp"
        fi
        [[ -n "$pid" ]] || return 0
    fi
    name="${SELF##*/}"; name="${name%%.*}"
    printf '%s %s %s %s\n' "$1" "$pid" "$name" "${SWIFTBAR_LAUNCH_TIME:--}" > "$BAR_RUN/bar.alive" 2>/dev/null
}
if [[ -n "$OPENED" && -n "$LAST" && -s "$LAST" ]]; then
    print_last
    bar_alive "$(date +%s)"
    load_on_open
    exit 0
fi
# The idle fast path: a timed run, the last full run found nothing going on
# ($LAST.idle: its epoch) under BAR_IDLE_MAX ago, and no poke since (bar.dirty
# or a bar.poked as new as the mark): the kept output again, and no `agents`.
# A poke, the menu opening, a manual refresh or the mark's age all take the
# full path.
if [[ "$REASON" == Schedule && $# -eq 0 && -n "$LAST" && -s "$LAST" && -f "$LAST.idle" && ! -e "$BAR_RUN/bar.dirty" ]] \
    && { [[ ! -e "$BAR_RUN/bar.poked" ]] || [[ "$LAST.idle" -nt "$BAR_RUN/bar.poked" ]]; }; then
    _t=""; read -r _t < "$LAST.idle" 2>/dev/null || true
    NOW_S="$(date +%s)"
    if [[ "$_t" =~ ^[0-9]+$ && $NOW_S -ge $_t && $((NOW_S - _t)) -lt $BAR_IDLE_MAX ]]; then
        print_last
        bar_alive "$NOW_S"
        exit 0
    fi
    unset _t
fi

# AGENTS_BIN picks a specific agents (a checkout, while developing).
AGENTS="${AGENTS_BIN:-}"
if [[ -z "$AGENTS" ]]; then
    IFS=: read -r -a _path <<<"$PATH"
    for _d in ${_path[@]+"${_path[@]}"}; do
        [[ -n "$_d" && -f "$_d/agents" && -x "$_d/agents" ]] && { AGENTS="$_d/agents"; break; }
    done
    unset _path _d
fi
if [[ -z "$AGENTS" ]]; then
    echo ":exclamationmark.triangle: | sfcolor=#FF9F0A"
    echo "---"
    echo "The agents command is not on PATH | color=red"
    echo "Reinstall it: tuidev install --pack monitoring"
    echo "Or remove this plugin: $SELF | symbolize=false"
    [[ -z "$LAST" || ! -e "$LAST" ]] || rm -f "$LAST"
    exit 0
fi

# open-load — what an open menu waits for: the machines board (throttled and
# locked by `agents map --cache`; not while that section is off), then one
# refresh of this plugin (`agents bar poke`, which has the name SwiftBar
# knows it under from bar.alive).
if [[ "${1:-}" == open-load ]]; then
    [[ -n "$LAST" && -e "$LAST.nomap" ]] || "$AGENTS" map --cache >/dev/null 2>&1 || true
    "$AGENTS" bar poke >/dev/null 2>&1 || true
    exit 0
fi

# A window whose keeper is gone (a bar.busy 10 s old) would make every hook
# decline: let it go, and its mark with it, before the reading (which sees
# what the mark was for), so a poke that comes in during this run stays marked.
if [[ "${SWIFTBAR:-}" == 1 && -e "$BAR_RUN/bar.busy" ]]; then
    _t=""; read -r _t < "$BAR_RUN/bar.busy" 2>/dev/null || true
    NOW_S="$(date +%s)"
    if [[ ! "$_t" =~ ^[0-9]+$ ]] || [[ $(( NOW_S - _t )) -ge 10 ]]; then rm -f "$BAR_RUN/bar.busy" "$BAR_RUN/bar.dirty"; fi
    unset _t
fi
# Under SwiftBar, `agents` is told which file runs: its health row says when
# that is not the copy tuidev installed (run by hand, nothing is claimed).
[[ "${SWIFTBAR:-}" != 1 ]] || export AGENTS_BAR_SELF="$SELF"
if ! data="$("$AGENTS" tsv 2>/dev/null)"; then
    err="$("$AGENTS" tsv 2>&1 >/dev/null | head -1)"
    echo ":exclamationmark.triangle: | sfcolor=#FF9F0A"
    echo "---"
    echo "agents tsv failed: ${err//|//} | symbolize=false color=red"
    echo "Refresh | refresh=true"
    [[ -z "$LAST" || ! -e "$LAST" ]] || rm -f "$LAST"
    exit 0
fi
# Opened with no last output to show (the first open, or a SwiftBar without a
# cache directory): this run is the menu, and the loader starts all the same.
if [[ -n "$OPENED" ]]; then bar_alive "$(date +%s)"; load_on_open; fi

# From here on the output goes to a file first, which is printed when the run
# ends and kept for the next open only when the run reached its last line
# (OUT_DONE): a refusal's page or a run cut short is shown, never kept. The
# saved stdout is descriptor 3, which the background jobs below close.
OUT_DONE="" BAR_IDLE=""
keep_out() {
    local l
    exec 1>&3 3>&-
    [[ -f "$LAST.$$" ]] || return 0
    while IFS= read -r l || [[ -n "$l" ]]; do printf '%s\n' "$l"; done < "$LAST.$$"
    if [[ -n "$OUT_DONE" ]] && mv -f "$LAST.$$" "$LAST" 2>/dev/null; then
        # The idle mark (its epoch) goes with the output it describes.
        if [[ -n "$BAR_IDLE" ]]; then printf '%s\n' "$BAR_IDLE" > "$LAST.idle" 2>/dev/null
        elif [[ -e "$LAST.idle" ]]; then rm -f "$LAST.idle"; fi
        return 0
    fi
    rm -f "$LAST.$$" 2>/dev/null
}
if [[ -n "$LAST" ]] && { [[ -d "${LAST%/*}" ]] || mkdir -p "${LAST%/*}" 2>/dev/null; } && exec 3>&1 && : 2>/dev/null > "$LAST.$$"; then
    exec > "$LAST.$$"
    trap keep_out EXIT
else
    LAST=""
    exec 3>&- 2>/dev/null || true
fi

# The tints: Apple's system hues for the menu's appearance, until `agents tsv`'s
# palette row says otherwise (use_palette).
if [[ "${OS_APPEARANCE:-Dark}" == Light ]]; then HUE_NEED="#FF3B30" HUE_DONE="#007AFF" HUE_RUN="#34C759" HUE_WARN="#FF9500"
else HUE_NEED="#FF453A" HUE_DONE="#0A84FF" HUE_RUN="#30D158" HUE_WARN="#FF9F0A"; fi
HUE_IDLE="#8E8E93"
# A title symbol with no tint of its own, once another has one (title_params).
HUE_PLAIN="#1D1D1F,#F2F2F5"
# sfconfig HEX — REPLY: the item param that tints its sfimage. Menu-item symbols
# take their color only from sfconfig (base64 JSON, Palette mode); sfcolor colors
# inline :symbols: in titles, not an item's sfimage. The JSON is
# {"renderingMode":"Palette","colors":["#RRGGBB"]}, whose base64 only differs in
# the six digits, which fall on a 3-byte boundary: those are encoded here, in
# bash, since this runs on every refresh.
B64=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/
sfconfig() {
    local h="${1#\#}" o="" i a b c
    for i in 0 3; do
        printf -v a '%d' "'${h:$i:1}"; printf -v b '%d' "'${h:$((i + 1)):1}"; printf -v c '%d' "'${h:$((i + 2)):1}"
        o+="${B64:$((a >> 2)):1}${B64:$(( ((a & 3) << 4) | (b >> 4) )):1}${B64:$(( ((b & 15) << 2) | (c >> 6) )):1}${B64:$((c & 63)):1}"
    done
    REPLY="sfconfig=eyJyZW5kZXJpbmdNb2RlIjoiUGFsZXR0ZSIsImNvbG9ycyI6WyIj${o}Il19"
}
set_tints() {
    sfconfig "$HUE_NEED"; TINT_NEED="$REPLY"
    sfconfig "$HUE_DONE"; TINT_DONE="$REPLY"
    sfconfig "$HUE_RUN";  TINT_RUN="$REPLY"
    sfconfig "$HUE_WARN"; TINT_WARN="$REPLY"
    sfconfig "$HUE_IDLE"; TINT_IDLE="$REPLY"
}
set_tints
# use_palette NEED DONE RUN WARN BG — the theme's colors on the symbols, when it
# suits this menu: a dark palette's pastels wash out on a light menu, which then
# keeps the system's. Text stays the system's either way: SwiftBar colors symbols.
use_palette() {
    local dark=1 h
    if [[ "$5" =~ ^#[0-9a-fA-F]{6}$ ]]; then
        h="${5#\#}"
        [[ $(( (16#${h:0:2} * 299 + 16#${h:2:2} * 587 + 16#${h:4:2} * 114) / 1000 )) -lt 128 ]] || dark=""
        if [[ "${OS_APPEARANCE:-Dark}" == Light ]]; then [[ -z "$dark" ]] || return 0
        elif [[ -z "$dark" ]]; then return 0; fi
    fi
    [[ ! "$1" =~ ^#[0-9a-fA-F]{6}$ ]] || HUE_NEED="$1"
    [[ ! "$2" =~ ^#[0-9a-fA-F]{6}$ ]] || HUE_DONE="$2"
    [[ ! "$3" =~ ^#[0-9a-fA-F]{6}$ ]] || HUE_RUN="$3"
    [[ ! "$4" =~ ^#[0-9a-fA-F]{6}$ ]] || HUE_WARN="$4"
    set_tints
}
# Text keeps the system label color (no color=, which would also not adapt to
# light, dark and translucent menus). A row SwiftBar sees without an action
# (bash, href, refresh) and without a submenu renders disabled, i.e. secondary:
# that is what an info line is. A submenu's parent is drawn as usual with or
# without one. No row carries refresh=true alone: a click that only redraws
# the menu looks like a button and does nothing. A row that has more to say
# opens its view in your terminal (VIEW and TERM_OPEN, below); one that has
# none is plain text. The one exception is the footer's Refresh.

# --- Formatting ------------------------------------------------------------------

# Menu text must not contain "|" (SwiftBar's separator; shown as ¦) or start
# with "-" (a "--" prefix would turn a process name into a submenu or a
# separator). cl TEXT sets REPLY to it made safe, and $HOME shortened to ~.
cl() { local s="${1//|/¦}" t='~'; s="${s#"${s%%[!-[:space:]]*}"}"; REPLY="${s/#"$HOME"/$t}"; }
# sh60 TEXT — cl, then at most 60 characters.
sh60() { cl "$1"; [[ ${#REPLY} -le 60 ]] || { REPLY="${REPLY:0:57}"; utf8_whole; REPLY+="..."; }; }
# utf8_whole — REPLY without a UTF-8 character cut short at its end. Only where
# this shell counts bytes (U8_BYTES: no UTF-8 locale, as when SwiftBar starts
# the plugin without LANG), so a cut by length can fall inside a character: a
# session's task or a conversation's title is often not ASCII.
U8_BYTES=$'\303\251'; [[ ${#U8_BYTES} -eq 2 ]] || U8_BYTES=""
utf8_whole() {
    [[ -n "$U8_BYTES" ]] || return 0
    local n=${#REPLY} i b need
    for ((i = 1; i <= 4 && i <= n; i++)); do
        printf -v b '%d' "'${REPLY:n-i:1}"; b=$((b & 255))
        [[ $b -ge 128 ]] || return 0                  # ASCII: nothing was cut
        [[ $b -ge 192 ]] || continue                  # a continuation byte: its lead byte is before it
        need=2; [[ $b -lt 224 ]] || need=3; [[ $b -lt 240 ]] || need=4
        [[ $i -ge $need ]] || REPLY="${REPLY:0:n-i}"
        return 0
    done
    return 0
}
# in_tmp PATH — is it under a temp directory (a build's scratch, $TMPDIR)?
in_tmp() {
    # Home is where projects live; only a $TMPDIR inside it makes part of it scratch.
    if [[ -n "${HOME:-}" && "$1" == "$HOME"/* ]]; then
        [[ -n "${TMPDIR:-}" && "${TMPDIR%/}" == "$HOME"/* && "$1" == "${TMPDIR%/}"/* ]]
        return
    fi
    [[ "$1" == /var/folders/* || "$1" == /private/var/* || "$1" == /tmp/* || "$1" == /private/tmp/* ]] && return 0
    [[ -n "${TMPDIR:-}" && "$1" == "${TMPDIR%/}"/* ]]
}
# stale_label ARGS PROJECT CWD — REPLY: a stale process as a person knows it: its
# command with every absolute path cut to its base name (a go build's
# /var/folders/…/go-build315/b001/web.test is web.test), at most 48
# characters, then the project it started in when that is known and not a temp
# directory. The full command line is in the row's submenu.
stale_label() {
    local w t out="" p="$2"
    set -f
    for w in $1; do
        if [[ "$w" == /*/* ]]; then t="${w%/}"; t="${t##*/}"; [[ -z "$t" ]] || w="$t"; fi
        out+="${out:+ }$w"
    done
    set +f
    cl "$out"; out="$REPLY"
    [[ ${#out} -le 48 ]] || out="${out:0:45}..."
    if [[ -n "$p" && "$p" != - && "$p" != "~" ]] && ! in_tmp "$3"; then
        cl "$p"; [[ "$out" == *"$REPLY"* ]] || out+=" · $REPLY"
    fi
    REPLY="$out"
}
# short_name ARGS — REPLY: what a command is in one word, for a summary row:
# the first word that is not a runner (node, npm exec, uv run, python -m), an
# option or a VAR=value, its path cut to the base name, a package's @version
# and a script's extension dropped: `npm exec @playwright/mcp@latest` is
# @playwright/mcp (a long scope is dropped: @modelcontextprotocol/server-x is
# server-x), `node …/.bin/vite --port 5174` is vite, a go build's
# `/var/folders/…/b001/web.test -test.v` is web.test.
short_name() {
    local w first="" r
    REPLY=""
    set -f
    for w in $1; do
        if [[ "$w" == */* && "$w" != @*/* ]]; then w="${w%/}"; w="${w##*/}"; fi
        [[ -n "$first" || -z "$w" ]] || first="$w"
        case "$w" in
            ""|-*|*=*|node|nodejs|npm|npx|pnpm|yarn|bun|bunx|deno|python|python3|python3.*|uv|uvx|ruby|perl|sh|bash|zsh|env|exec|run|dlx|tsx|ts-node) continue ;;
        esac
        REPLY="$w"; break
    done
    set +f
    [[ -n "$REPLY" ]] || REPLY="$first"
    r="${REPLY:1}"; [[ "$r" != *@* ]] || REPLY="${REPLY:0:1}${r%@*}"
    case "$REPLY" in ?*.cjs|?*.mjs|?*.js|?*.ts|?*.py) REPLY="${REPLY%.*}" ;; esac
    # A long scoped package by its own name (@modelcontextprotocol/server-x).
    [[ "$REPLY" != @*/?* || ${#REPLY} -le 24 ]] || REPLY="${REPLY#*/}"
    cl "$REPLY"; [[ ${#REPLY} -le 30 ]] || REPLY="${REPLY:0:27}..."
}
# name_add VAR NAME — append NAME to the tab-ended list in VAR, once.
name_add() {
    local v="$1"
    [[ -n "$2" && $'\t'"${!v}" != *$'\t'"$2"$'\t'* ]] || return 0
    printf -v "$v" '%s%s\t' "${!v}" "$2"
}
# list_fit NAMES MAX — REPLY: " · " and the tab-ended NAMES joined with ", ",
# in their order, those that fit in MAX characters (a long one is skipped for
# a shorter one after it), then ", …" when any was left out; "" for none.
list_fit() {
    local rest="$1" n out="" cut=""
    while [[ -n "$rest" ]]; do
        n="${rest%%$'\t'*}"; rest="${rest#*$'\t'}"
        [[ -n "$n" ]] || continue
        if [[ -z "$out" ]]; then
            [[ ${#n} -le $2 ]] || { n="${n:0:$(($2 - 3))}..."; cut=1; }
            out="$n"
        elif [[ $(( ${#out} + 2 + ${#n} )) -le $2 ]]; then out+=", $n"
        else cut=1; fi
    done
    [[ -z "$cut" ]] || out+=", …"
    REPLY="${out:+ · $out}"
}
# indent TEXT — REPLY: menu lines one submenu level deeper. A read loop, never
# ${1//$'\n'/…}: under bash 3.2 in a UTF-8 locale a global substitution is
# quadratic in the string's length, and a section's lines run to tens of KB.
# Every line gains "--"; a last line without its newline keeps going without.
indent() {
    local l r=""
    REPLY=""
    [[ -n "$1" ]] || return 0
    while IFS= read -r l || [[ -n "$l" ]]; do r+="--$l"$'\n'; done <<<"${1%$'\n'}"
    [[ "$1" == *$'\n' ]] || r="${r%$'\n'}"
    REPLY="$r"
}
# Params carry only fixed words, PID@START tokens and the two trusted paths
# below (agents and this plugin), double-quoted. Nothing a process controls (a
# cwd, a name, Herdr's text) ever goes into a param as it is: SwiftBar
# unescapes backslashes there, a later key overrides an earlier one, and the
# params become words of a shell command line (unquoted before SwiftBar 2.0).
# Paths are resolved by `agents cwd|copy-path|reveal PID@START` when you
# click. The one name a click needs, a program's for `agents mem mute|unmute`,
# goes as itself only when it is plain (name_params), else as hex digits.
# tok PID START — REPLY = the action token PID@START; false (and REPLY empty)
# if either part looks odd.
tok() { REPLY=""; [[ "$1" =~ ^[0-9]+$ && "$2" =~ ^[A-Za-z0-9_:]+$ ]] && REPLY="$1@$2"; }
# memv KIB, agev SECS, longv SECS, cores PCPU — a size, an age, a long stretch
# (39 h) and a CPU share (8.4 cores) for people, in REPLY.
memv() { if [[ $1 -ge 1048576 ]]; then REPLY="$(($1 * 10 / 1048576 / 10)).$(($1 * 10 / 1048576 % 10))G"; else REPLY="$(($1 / 1024))M"; fi; }
agev() {
    local s="$1"
    if [[ $s -lt 3600 ]]; then REPLY="$((s / 60))m"
    elif [[ $s -lt 86400 ]]; then REPLY="$((s / 3600))h$(((s % 3600) / 60))m"
    else REPLY="$((s / 86400))d$(((s % 86400) / 3600))h"; fi
}
longv() {
    local s="$1"
    if [[ $s -lt 7200 ]]; then REPLY="$(( (s + 30) / 60 )) m"
    elif [[ $s -lt 259200 ]]; then REPLY="$(( (s + 1800) / 3600 )) h"
    else REPLY="$(( (s + 43200) / 86400 )) d"; fi
}
cores() {
    local i="${1%%.*}"
    num "$i" || { REPLY="$1"; return; }
    i=$(( (10#$i + 5) / 10 ))
    REPLY="$((i / 10)).$((i % 10)) cores"
}
# Action prefixes, built once.
if [[ "$AGENTS$SELF" == *[\"\\]* ]]; then
    echo ":exclamationmark.triangle: | sfcolor=#FF9F0A"
    echo "---"
    echo "Refusing to run: the agents or plugin path contains a quote or a backslash | color=red"
    exit 0
fi
ACT="bash=\"$AGENTS\" terminal=false refresh=true"
NOREF="bash=\"$AGENTS\" terminal=false"
TERM_OPEN="bash=\"$AGENTS\" param1=open-term terminal=false"
CALLBACK="bash=\"$SELF\" terminal=false"
# A one-shot view (`agents stale`, `agents why TOKEN`) in a window that stays
# until a key is pressed, and the live one (`agents watch`).
VIEW="$TERM_OPEN param2=--hold"
WATCH="$TERM_OPEN param2=watch"
num() { [[ "$1" =~ ^[0-9]+$ ]]; }

# Stopping a process follows its verdict (agents_assess's need rows, kept in
# N_act_<pid>: `agents tsv` sends them before the rows they are about).
#   - One click, no question (`agents kill -y`): only a stale tree flagged
#     "safe to stop", which is what `agents reap` takes without --all.
#   - A dialog (`--confirm-gui`): a live session's command flagged "safe to
#     stop" (a stuck polling loop), as it always asked.
#   - Everything else (check first, leave it, informational, or no verdict at
#     all: a session, a hog, a duplicate, an older agents) opens `agents
#     kill|term|reap …` in your terminal without -y: it prints the plan there
#     and asks y/N before it signals anything.
# safe_tok TOKEN [FLAG] — true when the item TOKEN (PID@START) names is
# flagged "safe to stop": a verdict on that very process (its start time is
# the token's) and, with FLAG, of that kind (stale: a stale tree).
safe_tok() {
    local a="N_act_${1%%@*}" o="N_of_${1%%@*}"
    [[ "${!a-}" == stop ]] || return 1
    o="${!o-}"
    [[ "${o#*@}" == "${1#*@}" ]] && [[ -z "${2-}" || "${o%%@*}" == "$2" ]]
}
# ASK_KILL param4=TOKEN… — the action that opens `agents kill TOKEN…` in a
# terminal window that stays: the plan, then the question.
ASK_KILL="$VIEW param3=kill"
# ask_kill TOKEN… — REPLY: that action, for several tokens (duplicates).
ask_kill() {
    local i=4 a
    REPLY="$ASK_KILL"
    for a in "$@"; do REPLY+=" param$i=$a"; i=$((i + 1)); done
}
# stop_cmd TOKEN — REPLY: the action of Stop command… for a session's command.
stop_cmd() {
    if safe_tok "$1"; then REPLY="$ACT param1=kill param2=--confirm-gui param3=--notify param4=$1"
    else REPLY="$ASK_KILL param4=$1"; fi
}
# kill_tree TOKEN — REPLY: a stale tree's Kill tree line, without its depth:
# "Kill tree" stops it at once, "Kill tree…" asks in a terminal first.
kill_tree() {
    if safe_tok "$1" stale; then REPLY="Kill tree | $ACT param1=kill param2=-y param3=--notify param4=--if-safe param5=$1 sfimage=xmark.octagon"
    else REPLY="Kill tree… | $ASK_KILL param4=$1 sfimage=xmark.octagon"; fi
}

# A program's name in `agents mem mute|unmute`'s click (a process chose it).
# name_params N NAME — REPLY: NAME as the action's params from paramN on:
# itself, quoted, when it is plain (PLAIN_NAME: an ASCII letter or digit, then
# at most 63 more of those and . _ + -; not digits alone, which would read as
# a PID): inert in SwiftBar's parser and in any shell, quoted or not. Any
# other printable ASCII name goes as `--hex` and its characters' codes, which
# `agents` turns back. False (REPLY empty) for a name with anything else in
# it, or over 120 characters: that one gets no click.
# (The characters are spelled out: a range like a-z takes in other letters
# under some locales.)
PLAIN_CH='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
PLAIN_NAME="^[$PLAIN_CH][$PLAIN_CH._+-]{0,63}\$"
name_params() {
    local s="$2" i n codes=()
    REPLY=""
    [[ -n "$s" && ${#s} -le 120 ]] || return 1
    if [[ "$s" =~ $PLAIN_NAME && "$s" == *[!0123456789]* ]]; then
        REPLY="param$1=\"$s\""; return 0
    fi
    for ((i = 0; i < ${#s}; i++)); do
        printf -v n '%d' "'${s:i:1}"
        [[ $n -ge 32 && $n -le 126 ]] || return 1
        codes[i]=$n
    done
    printf -v n '%02x' "${codes[@]}"
    REPLY="param$1=--hex param$(($1 + 1))=$n"
}
# A machine's label, as `agents` writes one (it goes into a menu action).
mlabel() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]]; }
# humanize N — a count for people, in REPLY: 950, 64.2k, 640k, 12.4M, 1.2B.
humanize() {
    local n="$1" u=1 s="" t
    if [[ $n -ge 999500000 ]]; then u=1000000000 s=B
    elif [[ $n -ge 999500 ]]; then u=1000000 s=M
    elif [[ $n -ge 1000 ]]; then u=1000 s=k
    else REPLY="$n"; return; fi
    t=$(( (n * 10 + u / 2) / u ))
    if [[ $t -lt 1000 ]]; then
        REPLY="$((t / 10))"; [[ $((t % 10)) -eq 0 ]] || REPLY+=".$((t % 10))"
    else REPLY="$(( (n + u / 2) / u ))"; fi
    REPLY+="$s"
}
# pctv PCPU — a %cpu for people, whole like Where the CPU goes, in REPLY:
# 102.4 -> 102, 6.8 -> 7, 0.3 -> <1, 0.0 -> 0 (anything else as it came).
pctv() {
    local i="${1%%.*}" f=0
    [[ "$1" == *.* ]] && { f="${1#*.}"; f="${f:0:1}"; f="${f:-0}"; }
    if ! num "$i" || ! num "$f" || [[ ${#i} -gt 9 ]]; then REPLY="$1"; return 0; fi
    if [[ $i -eq 0 && $f -gt 0 && $f -lt 5 ]]; then REPLY="<1"; return 0; fi
    [[ $f -ge 5 ]] && i=$((10#$i + 1))
    REPLY="$((10#$i))"
}
charging() { [[ "$1" == charging || "$1" == charged || "$1" == "AC attached" || "$1" == "finishing charge" ]]; }
# battery_symbol PERCENT STATE — its SF Symbol, in REPLY.
battery_symbol() {
    local p="$1"
    REPLY=battery.0percent
    if charging "$2"; then REPLY=battery.100percent.bolt; return; fi
    if [[ $p -ge 88 ]]; then REPLY=battery.100percent
    elif [[ $p -ge 63 ]]; then REPLY=battery.75percent
    elif [[ $p -ge 38 ]]; then REPLY=battery.50percent
    elif [[ $p -ge 13 ]]; then REPLY=battery.25percent; fi
}

# --- Read the snapshot -------------------------------------------------------------

me="${USER:-}"; [[ -n "$me" ]] || me="$(id -un)"
n_agents=0 n_blocked=0 n_stale=0 n_hogs=0 n_hogs_quiet=0 n_review=0 n_running=0 n_parked=0 n_unknown=0 n_warned=0 oldest=-1
needs_menu="" review_menu="" running_menu="" parked_menu="" unknown_menu="" daemon_menu="" stale_menu="" hogs_menu="" top_menu=""
# The stale trees flagged "safe to stop" (their PID@START tokens): the only
# ones a single click stops (section_stale).
stale_safe="" n_stale_safe=0
# The summary rows' names (tab-ended lists, each name once) and whether a
# memory hog is among the hogs (one in an agent tree: n_hogs_quiet counts
# those listed only for memory held outside every one).
stale_names="" hog_names="" hog_mem=""
awake_mode=off awake_until=0 thermal=- thermal_name=unknown power=unknown
lid_state=off lid_until=0 lid_max=28800 BAR_LID=1
# Fan control (--pack cooling): absent until the cool row says otherwise.
cool_state=absent cool_mode=- cool_soc=- cool_ctl=- cool_rpms=- cool_low=- cool_high=- cool_err=- cool_start=-
cpu=- load=- cores=- memfree=- mempress=- batt=- bstate=-
# The memory guard (the memg row): its state, warning and stop sizes, and the
# last incident. Hogs are rendered once it is known (hog_rows).
mem_state=none mem_warn=0 mem_stop=0 mem_last=0 mem_ev=- mem_what=- mem_proj=- mem_fp=0
hog_rows=()
# The mutes (the mutes and mute rows): mute_ok once this agents says it takes
# the menu's mute and unmute clicks (an older one sends neither row, and is
# offered neither); mutes_menu, Settings' lines for the mutes, made as their
# rows are read; mem_muted, once a mute of the program the guard last warned
# about was made after that warning (the memg row comes before the mute rows).
mute_ok="" mutes_menu="" mem_muted=""
G_ANY=""
BAR_TITLE="triage awake" BAR_SECTIONS="needs review running parked limits today stale hogs machines awake system" BAR_ICON=terminal
# Herdr's health (hhealth rows) is maintenance, at the bottom: never in Needs
# you, the tint or the title.
herdr_stale="" herdr_vers="" herdr_outdated=""
# herdr-core's phone status (the hc row): its own line in the footer, a warning
# when the core runs outside the desktop login. Never the title or Needs you.
hc_state="" hc_n=0
# A newer tuidev release (the release row): maintenance too, not activity, so
# it never changes the title, Needs you or the idle fast path.
rel_have="" rel_new=""
# Herdr sessions (in a Herdr pane), and whether one works or waits for you:
# a server restart restarts them all.
n_in_herdr=0 herdr_busy=""
job_rows="" mcp_cfg="" hist_state="" hist_total=0 hist_top=- hist_top_s=0 insight_view="" insight_text="" tok_total=0 tok_cache=0
# Usage: each CLI's limit windows ("name<TAB>window<TAB>pct<TAB>resets<TAB>
# cli<TAB>age" lines), the highest %, and today's denials and compactions.
usage_rows="" limit_max=-1 n_denials=0 denials_top=- n_compacts=0
# Swap, while it is high (the swap row); today's waits (the waitsum row).
swap_pct="" swap_used=0 swap_total=0 swap_bar="" wait_blocked=""
# The machines board (the map rows): loaded when the menu opens, never on the
# timer. map_at is when; the rest are its lines, as `agents map --cache` wrote
# them.
map_at="" map_mach="" map_ports="" map_left="" map_fwd="" n_map_mach=0 n_map_remote=0 n_map_ports=0 n_map_left=0 n_map_fwd=0

# Per-session activity, gathered from the act rows into variables named after
# the session's pid (bash 3.2 has no associative arrays): A_<what>_<pid>.
aget() { local v="A_$1_$2"; REPLY="${!v-}"; }
aadd() { local v="A_$1_$2"; printf -v "$v" '%s%s' "${!v-}" "$3"; }
anum() { local v="A_$1_$2"; printf -v "$v" '%d' $(( ${!v:-0} + $3 )); }

# The mark of each kind of session comes in the glyph rows (glyph KIND GLYPH:
# the one table in lib/agents/glyph.sh, which this file reads and never sources),
# kept in G_<kind> with the kind reduced to [A-Za-z0-9_]. A glyph is text from
# the user's config: cleaned like any other, and at most 8 characters.
# glyph_set KIND GLYPH — keep one.
glyph_set() {
    local k="${1//[!A-Za-z0-9_]/_}"
    [[ -n "$k" ]] || return 0
    cl "$2"
    printf -v "G_$k" '%s' "${REPLY:0:8}"; G_ANY=1
}
# glyph_of KIND — REPLY: the mark and a space, for the front of a session row;
# "" when no marks came (an older agents, or AGENTS_GLYPHS=off). A kind with no
# mark of its own takes the "agent" one.
glyph_of() {
    local v="G_${1//[!A-Za-z0-9_]/_}"
    REPLY=""
    [[ -n "$G_ANY" ]] || return 0
    REPLY="${!v-}"
    [[ -n "$REPLY" ]] || REPLY="${G_agent-}"
    [[ -z "$REPLY" ]] || REPLY+=" "
}

# dup_groups LINES — for "cwd\037cmd<TAB>age<TAB>token" lines, one line per
# command running more than once in one directory, in DUPS: "count<TAB>
# cwd\037cmd<TAB>tokens of all but the newest". Sorts only when there are any.
dup_groups() {
    local cmd tk prev="" n=0 toks=""
    DUPS=""
    [[ -n "$1" ]] || return 0
    while IFS=$'\t' read -r cmd _ tk; do
        [[ -n "$tk" ]] || continue
        if [[ $n -gt 0 && "$cmd" == "$prev" ]]; then
            n=$((n + 1)); toks+=" $tk"
        else
            [[ $n -gt 1 ]] && DUPS+="$n"$'\t'"$prev"$'\t'"$toks"$'\n'
            prev="$cmd"; n=1; toks=""
        fi
    done < <(printf '%s' "$1" | sort -t $'\t' -k1,1 -k2,2n)
    [[ $n -gt 1 ]] && DUPS+="$n"$'\t'"$prev"$'\t'"$toks"$'\n'
    return 0
}

# What a session runs, in its submenu: each command with Stop command…, the
# MCP servers on one line, and Stop duplicates when a command runs twice
# (duplicates are "check first": the terminal asks, ask_kill).
# Appends to SUB (no subshells: this runs for every session on every refresh).
activity_submenu() {   # PID
    local r="$1" n m g cmd toks v
    v="A_ntools_$r"; n="${!v-}"; v="A_mcpn_$r"; m="${!v-}"
    if [[ -n "$n" ]]; then
        v="A_tools_$r"
        SUB+="--Running ($n) | size=11"$'\n'"${!v}"
    fi
    if [[ -n "$m" ]]; then
        local s=""; [[ $m -gt 1 ]] && s=s
        v="A_mcprss_$r"; memv "${!v:-0}"; v="A_mcpprocs_$r"
        SUB+="--MCP: $m server$s · ${!v:-0} procs · $REPLY | size=11"$'\n'
    fi
    v="A_dups_$r"
    [[ -n "${!v-}" ]] || return 0
    dup_groups "${!v}"
    while IFS=$'\t' read -r g cmd toks; do
        [[ -n "$g" ]] || continue
        sh60 "${cmd#*$'\037'}"; cmd="$REPLY"
        # shellcheck disable=SC2086  # one token per word, none has spaces
        ask_kill $toks
        SUB+="--Stop duplicates: ${g}× $cmd (keep newest)… | $REPLY sfimage=xmark.octagon symbolize=false"$'\n'
    done <<<"$DUPS"
}

# --- Going to a session ---------------------------------------------------------------
# Where each session lives comes with the snapshot (where rows: W_how_<pid>,
# W_place_<pid>) for its summary only: Jump to session, Peek and Details run
# `agents jump|peek|show`, which find it again when you click (a Herdr pane,
# a tmux pane, the terminal tab that shows it), never on a refresh.

# where_text PID — REPLY: where session PID lives, for people ("" unknown).
where_text() {
    local v="W_how_$1" h p
    h="${!v-}"; v="W_place_$1"; p="${!v-}"
    REPLY=""
    case "$h" in
        tmux)  cl "$p"; REPLY="in tmux pane $REPLY" ;;
        herdr) REPLY="in Herdr"; [[ -z "$p" || "$p" == - ]] || { cl "$p"; REPLY="in Herdr (in $REPLY)"; } ;;
        app)   cl "$p"; REPLY="in $REPLY" ;;
        ssh)   REPLY="over ssh" ;;
    esac
}
# jump_item TOKEN — REPLY: the Jump to session line (the first of a submenu).
jump_item() { REPLY="--Jump to session | $NOREF param1=jump param2=--notify param3=$1 sfimage=arrow.up.forward.app"; }
# look_items TOKEN SESSION — Peek (when SESSION lives in a tmux or Herdr
# pane) and Details (agents show, live). Appends to SUB.
look_items() {
    local v h=""
    if num "$2"; then v="W_how_$2"; h="${!v-}"; fi
    case "$h" in
        tmux|herdr) SUB+="--Peek | $TERM_OPEN param2=--hold param3=peek param4=$1 param5=60 sfimage=eye"$'\n' ;;
    esac
    SUB+="--Details | $TERM_OPEN param2=show param3=--watch param4=$1 sfimage=info.circle"$'\n'
}

# The submenu under a session: Jump to session first, then where it is, what
# it is and does, and what you can do. Sets SUB.
session_submenu() {   # PID START KIND AGE KIDS PORTS CWD [STATUS]
    local pid="$1" start="$2" kind="$3" age_s="$4" kids="$5" ports="$6" cwd="$7" status="${8:--}" t="" pl="" s v
    SUB=""
    [[ "$pid" =~ ^[0-9]+$ && "$start" =~ ^[A-Za-z0-9_:]+$ ]] && t="$pid@$start"
    if [[ -n "$t" && "$kind" != daemon ]]; then jump_item "$t"; SUB+="$REPLY"$'\n'; fi
    if [[ "$cwd" != - ]]; then cl "$cwd"; SUB+="--$REPLY | symbolize=false"$'\n'; fi
    if [[ "$ports" != - ]]; then cl "$ports"; pl=" · ports $REPLY"; fi
    agev "$age_s"; s="$REPLY"; cl "$kind"
    SUB+="--$REPLY · pid $pid · up $s · $kids children$pl | symbolize=false"$'\n'
    # Its state, where it lives, and the busiest command it runs.
    s=""
    case "$status" in
        blocked) s="blocked: waiting for you" ;;
        -|"")    ;;
        *)       cl "$status"; s="$REPLY" ;;
    esac
    where_text "$pid"; [[ -z "$REPLY" ]] || s+="${s:+ · }$REPLY"
    [[ -z "$s" ]] || SUB+="--$s | symbolize=false"$'\n'
    v="A_bcpu_$pid"; if [[ "${!v:-0}" -ge 1 ]]; then v="A_busy_$pid"; SUB+="--busiest: ${!v} | symbolize=false"$'\n'; fi
    [[ -n "$t" ]] || return 0
    activity_submenu "$pid"
    SUB+="-----"$'\n'
    look_items "$t" "$pid"
    local what=session; [[ "$kind" == daemon ]] && what=daemon
    # A live session is never "safe to stop": its plan and the question are
    # in your terminal.
    SUB+="--Kill ${what}… | $ASK_KILL param4=$t sfimage=xmark.octagon"$'\n'
    if [[ "$cwd" != - ]]; then
        SUB+="--Copy path | $NOREF param1=copy-path param2=$t sfimage=doc.on.doc"$'\n'
        SUB+="--Open in Finder | $NOREF param1=reveal param2=$t sfimage=folder"$'\n'
    fi
    SUB+="--Copy PID | $CALLBACK param1=copy param2=$pid sfimage=number"$'\n'
}

# desk_submenu DKEY APP STATUS UPDATED CWD PROJECT — submenu for a watch-only
# desktop conversation (no PID, no Kill; click opens the app). Sets SUB.
desk_submenu() {
    local dkey="$1" app="$2" status="$3" upd="$4" cwd="$5" proj="$6" s=""
    SUB="--Open $app | $NOREF param1=jump param2=--notify param3=--app param4=$app sfimage=arrow.up.forward.app"$'\n'
    if [[ "$cwd" != - ]]; then cl "$cwd"; SUB+="--$REPLY | symbolize=false"$'\n'; fi
    cl "${proj:--}"; s="$REPLY · $app"
    if [[ "$status" == blocked ]]; then s+=" · blocked: waiting for you"
    elif [[ -n "$status" && "$status" != - ]]; then cl "$status"; s+=" · $REPLY"; fi
    if num "$upd"; then
        [[ -n "${NOW_S:-}" ]] || NOW_S="$(date +%s)"
        local dt=$((NOW_S - upd)); [[ $dt -ge 0 ]] || dt=0
        agev "$dt"; s+=" · updated ${REPLY} ago"
    fi
    SUB+="--$s | symbolize=false"$'\n'
    SUB+="--Watch-only: desktop conversation | size=11"$'\n'
    if [[ "$cwd" != - && "$dkey" =~ ^(codex|agy):[A-Za-z0-9_-]{1,64}$ ]]; then
        SUB+="-----"$'\n'
        SUB+="--Copy path | $NOREF param1=copy-path param2=$dkey sfimage=doc.on.doc"$'\n'
        SUB+="--Open in Finder | $NOREF param1=reveal param2=$dkey sfimage=folder"$'\n'
    fi
}

# --- Flagged items: verdicts ----------------------------------------------------------
# `agents tsv` starts with a verdict for each flagged item (need rows,
# from agents_assess) and its evidence (evid rows), kept here in N_<what>_<pid>
# and A_ev_<pid>. An item without one (an older agents) keeps the plain menu.

# need_submenu PID TOKEN STOP_LINE — under an item: while its session runs,
# Jump to session first (to where it runs: you can answer it there); then the
# verdict (a click opens `agents why TOKEN`: the evidence and what to do
# next), the evidence, Stop (STOP_LINE), Copy details (`agents why
# --copy`), Show session (`agents ps` of that session in your terminal),
# Peek and Details. Sets SUB.
need_submenu() {
    local p="$1" v o look=info.circle
    SUB=""
    v="N_owner_$p"; o="${!v-}"
    if num "$o"; then jump_item "$2"; SUB+="$REPLY"$'\n'; fi
    v="N_act_$p"
    case "${!v-}" in
        stop)  look=checkmark.circle ;;
        check) look=questionmark.circle ;;
        leave) look=hand.raised ;;
    esac
    v="N_text_$p"; cl "${!v-}"
    SUB+="--$REPLY | $VIEW param3=why param4=$2 sfimage=$look symbolize=false"$'\n'
    v="A_ev_$p"; SUB+="${!v-}"
    SUB+="-----"$'\n'"$3"$'\n'
    SUB+="--Copy details | $NOREF param1=why param2=--copy param3=$2 sfimage=doc.on.doc"$'\n'
    if num "$o"; then SUB+="--Show session | $TERM_OPEN param2=--hold param3=ps param4=$o sfimage=terminal"$'\n'; fi
    look_items "$2" "${o:--}"
}

# warn_item TEXT SYMBOL CMD TOKEN — one flagged command: its verdict at a glance
# on the line (the warn tint for safe to stop and check first, gray for leave it
# and informational), the command and the rest in its submenu. A click on the
# line opens `agents why TOKEN`. Adds a W row.
warn_item() {
    local p="${4%%@*}" v dot="$TINT_WARN" stop text="$1" head
    stop_cmd "$4"
    stop="--Stop command… | $REPLY sfimage=xmark.octagon"
    WN=$((WN + 1)); WS[WN]="$2"; WA[WN]="$VIEW param3=why param4=$4"
    sh60 "$3"; head="--$REPLY | symbolize=false"$'\n'
    v="N_short_$p"
    if [[ -z "${!v-}" ]]; then
        WT[WN]="$text"; WD[WN]="$dot"; WB[WN]="$head$stop"$'\n'
        return 0
    fi
    cl "${!v}"; text+=" · $REPLY"; v="N_act_$p"
    [[ "${!v-}" == stop || "${!v-}" == check ]] || dot="$TINT_IDLE"
    need_submenu "$p" "$4" "$stop"
    WT[WN]="$text"; WD[WN]="$dot"; WB[WN]="$head$SUB"
}

# warn_rows PID WHO — what is flagged under a session: W rows, WN of them: each
# text (WT), symbol (WS), tint (WD), what a click on it opens (WA: `agents why`
# for a command, the session's commands for duplicates) and submenu (WB).
warn_rows() {
    local p="$1" who="$2" g cmd toks tk lage c
    WN=0
    aget dups "$p"; dup_groups "$REPLY"
    while IFS=$'\t' read -r g cmd toks; do
        [[ -n "$g" ]] || continue
        sh60 "${cmd#*$'\037'}"
        WN=$((WN + 1)); WT[WN]="$who · ${g}× $REPLY running"; WS[WN]=square.stack.3d.up; WD[WN]="$TINT_WARN"
        WA[WN]=""; ! num "$p" || WA[WN]="$VIEW param3=ps param4=$p"
        # shellcheck disable=SC2086  # one token per word, none has spaces
        ask_kill $toks
        WB[WN]="--Stop duplicates (keep newest)… | $REPLY sfimage=xmark.octagon"$'\n'
    done <<<"$DUPS"
    aget longs "$p"
    while IFS=$'\t' read -r cmd lage tk; do
        [[ -n "$tk" ]] || continue
        sh60 "$cmd"; c="$REPLY"; agev "$lage"
        warn_item "$who · $c · running $REPLY" clock "$cmd" "$tk"
    done <<<"$REPLY"
    aget stucks "$p"
    while IFS=$'\t' read -r cmd lage tk; do
        [[ -n "$tk" ]] || continue
        agev "$lage"
        warn_item "$who · wait-loop stuck $REPLY" hourglass "$cmd" "$tk"
    done <<<"$REPLY"
}

n_auto=0 BAR_AUTO=0 BAR_SERVICE="" BAR_REFRESH=1m
# What Settings' switches show: empty until `agents` sends the setting (an
# older one sends neither these nor a health row, and gets no switches).
BAR_GUARD="" BAR_DESKTOP="" BAR_LOGIN=""
# The health line (the health rows): the installed tuidev, whether SwiftBar
# starts at login, and the first thing that is not working, with how many.
health_have="" health_ver="" health_login=- health_name="" health_text="" n_health=0
# Live commands (act tool rows) and working sessions nothing reports on: what
# brings the next refresh forward (bar_next_in).
n_tools=0 n_unhooked=0
agent_rows=()
desk_rows=()
while IFS=$'\t' read -r type pid kind age_s pcpu avg rss kids start ports user herdr cwd args project aflags adup; do
    case "$type" in
        # palette NAME NEED DONE RUN WARN ACCENT BG: first, before anything tinted
        palette) use_palette "$kind" "$age_s" "$pcpu" "$avg" "$kids" ;;
        # glyph KIND GLYPH: the mark of a kind of session
        glyph)   glyph_set "$pid" "$kind" ;;
        # triage PID STATE AGE LABEL: what the session is, as `agents` says it
        triage) if num "$pid"; then
                    printf -v "T_state_$pid" '%s' "$kind"; printf -v "T_age_$pid" '%s' "$age_s"; printf -v "T_label_$pid" '%s' "$pcpu"
                elif [[ "$pid" =~ ^(codex|agy):[A-Za-z0-9_-]+$ ]]; then
                    dk="d_${pid//[!A-Za-z0-9_]/_}"
                    printf -v "T_state_$dk" '%s' "$kind"; printf -v "T_age_$dk" '%s' "$age_s"; printf -v "T_label_$dk" '%s' "$pcpu"
                fi ;;
        swap)   num "$pid" && { swap_pct="$pid"; swap_used="$kind"; swap_total="$age_s"; swap_bar="$pcpu"; } ;;
        waitsum) num "$pid" && wait_blocked="$pid" ;;   # waitsum BLOCKED_S FRESH_S PARKED_S
        need)   # need PID START FLAG ACTION CONF CODE AUTO OWNER SHORT VERDICT …
            num "$pid" || continue
            # A pid's first row is its verdict, as `agents reap` reads them.
            v="N_act_$pid"; [[ -z "${!v-}" ]] || continue
            printf -v "N_short_$pid" '%s' "$ports"; printf -v "N_text_$pid" '%s' "$user"
            printf -v "N_act_$pid" '%s' "$pcpu"; printf -v "N_owner_$pid" '%s' "$start"
            # What it is a verdict on (FLAG@START), for safe_tok.
            printf -v "N_of_$pid" '%s' "$age_s@$kind"
            [[ "$kids" == 1 ]] && n_auto=$((n_auto + 1))
            ;;
        evid)   # evid PID fact|next|auto TEXT: the facts and the auto-reap note
            num "$pid" || continue
            [[ "$kind" == fact || "$kind" == auto ]] || continue
            cl "$age_s"; aadd ev "$pid" "--$REPLY | symbolize=false"$'\n'
            ;;
        agent) agent_rows+=("$pid"$'\t'"$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$rss"$'\t'"$kids"$'\t'"$start"$'\t'"$ports"$'\t'"$herdr"$'\t'"$cwd"$'\t'"$project") ;;
        desk)  desk_rows+=("$pid"$'\t'"$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$avg"$'\t'"$rss"$'\t'"$kids"$'\t'"$start"$'\t'"$ports"$'\t'"$user") ;;
        act)   # act PID CLASS AGE CPU AVG RSS KIDS START PORTS ROOT LABEL CWD CMD ORIGIN FLAGS DUPS
            r="$user"; { num "$r" && num "$pid"; } || continue
            printf -v "U_start_$pid" '%s' "$start"      # an MCP server's token (Where the CPU goes)
            case "$kind" in
                tool)
                    n_tools=$((n_tools + 1))
                    [[ "$pid" =~ ^[0-9]+$ && "$start" =~ ^[A-Za-z0-9_:]+$ ]] || continue
                    t="$pid@$start" fl=""
                    [[ ",$aflags," == *,dup,* ]] && fl+=" · ${adup}× dup"
                    [[ ",$aflags," == *,long,* ]] && fl+=" · long"
                    [[ ",$aflags," == *,hot,* ]] && fl+=" · hot"
                    # A polling loop the agent waits on: marked, and attention
                    # only once it is stuck (it has waited too long).
                    look=""
                    if [[ ",$aflags," == *,stuck,* ]]; then fl+=" · stuck"; look=" sfimage=hourglass $TINT_WARN"
                    elif [[ ",$aflags," == *,wait,* ]]; then fl+=" · waiting"; look=" sfimage=hourglass $TINT_IDLE"; fi
                    sh60 "$args"; c="$REPLY"; agev "$age_s"; a="$REPLY"; cl "$project"; vs="$REPLY"
                    # The line opens the command's details; Stop command…
                    # follows its verdict (stop_cmd).
                    stop_cmd "$t"
                    aadd tools "$r" "--$c · $a · ${pcpu%%.*}% · $vs$fl | $TERM_OPEN param2=show param3=--watch param4=$t$look symbolize=false"$'\n'"----Stop command… | $REPLY sfimage=xmark.octagon"$'\n'
                    anum ntools "$r" 1
                    v="A_bcpu_$r"   # the busiest command, for the session's summary
                    if [[ -z "${!v-}" || ${pcpu%%.*} -gt ${!v} ]]; then
                        printf -v "$v" '%d' "${pcpu%%.*}"; printf -v "A_busy_$r" '%s' "$c · $a · ${pcpu%%.*}%"
                    fi
                    # Duplicates are the same command in the same directory.
                    [[ ",$aflags," == *,dup,* ]] && aadd dups "$r" "$cwd"$'\037'"$args"$'\t'"$age_s"$'\t'"$t"$'\n'
                    [[ ",$aflags," == *,long,* ]] && aadd longs "$r" "$args"$'\t'"$age_s"$'\t'"$t"$'\n'
                    [[ ",$aflags," == *,stuck,* ]] && aadd stucks "$r" "$args"$'\t'"$age_s"$'\t'"$t"$'\n'
                    ;;
                mcp)
                    v="A_mcpnames_$r"
                    [[ " ${!v-} " == *" $herdr "* ]] || { aadd mcpnames "$r" " $herdr"; anum mcpn "$r" 1; }
                    anum mcpprocs "$r" $((kids + 1)); anum mcprss "$r" "$rss"
                    ;;
            esac
            ;;
        where)  # where PID tmux|herdr|ssh|app|- PLACE
            num "$pid" || continue
            printf -v "W_how_$pid" '%s' "$kind"; printf -v "W_place_$pid" '%s' "$age_s" ;;
        herdr)  # herdr PID PANE TITLE: the session's Herdr pane and task title
            num "$pid" || continue
            [[ "$age_s" == - ]] || printf -v "H_title_$pid" '%s' "$age_s" ;;
        hhealth)   # hhealth server stale [SERVER_VERSION CLIENT_VERSION] | hhealth outdated NAME…
            case "$pid" in
                server)   if [[ "$kind" == stale ]]; then
                              herdr_stale=1
                              [[ "$age_s" =~ ^[0-9][0-9A-Za-z.+-]{0,30}$ && "$pcpu" =~ ^[0-9][0-9A-Za-z.+-]{0,30}$ ]] \
                                  && herdr_vers="$age_s → $pcpu"
                          fi ;;
                outdated) herdr_outdated="$kind" ;;
            esac ;;
        hc)        # hc down|headless|core|up GUI MIRRORS: herdr-core's phone status
            case "$pid" in down|headless|core|up) ! num "$age_s" || { hc_state="$pid"; hc_n="$age_s"; } ;; esac ;;
        release)   # release INSTALLED LATEST: both X.Y.Z, else the row is ignored
            if [[ "$pid" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$kind" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then rel_have="$pid" rel_new="$kind"; fi ;;
        health)    # health version X.Y.Z LOGIN · health problem NAME TEXT
            case "$pid" in
                version) health_have=1 health_ver=""
                         [[ ! "$kind" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || health_ver="$kind"
                         case "$age_s" in on|off|missing) health_login="$age_s" ;; *) health_login=- ;; esac ;;
                problem) [[ "$kind" =~ ^[a-z]+$ && -n "$age_s" ]] || continue
                         n_health=$((n_health + 1))
                         [[ -n "$health_name" ]] || { health_name="$kind"; health_text="$age_s"; } ;;
            esac ;;
        stale)
            n_stale=$((n_stale + 1))
            short_name "$args"; name_add stale_names "$REPLY"
            v="N_short_$pid"; vs=""; [[ -n "${!v-}" ]] && { cl "${!v}"; vs=" · $REPLY"; }
            stale_label "$args" "$project" "$cwd"; c="$REPLY" lbl="$REPLY"; agev "$age_s"; a="$REPLY"; memv "$rss"; m="$REPLY"
            look=puzzlepiece.extension; [[ "$kind" == server ]] && look=network
            # The line opens `agents why`: is it safe to stop, and why.
            t="" click=""
            if tok "$pid" "$start"; then t="$REPLY" click="$VIEW param3=why param4=$REPLY "; fi
            stale_menu+="$c · $a · $m$vs | ${click}symbolize=false sfimage=$look"$'\n'
            c="--$kind · pid $pid"
            [[ "$cwd" != - ]] && { cl "$cwd"; c+=" · $REPLY"; }
            [[ "$ports" != - ]] && { cl "$ports"; c+=" · ports $REPLY"; }
            stale_menu+="$c | symbolize=false"$'\n'
            # The command as it ran, when the label shortened it.
            if [[ "$args" != "${lbl%% · *}" ]]; then cl "${args:0:300}"; stale_menu+="--$REPLY | symbolize=false size=11"$'\n'; fi
            if [[ -n "$t" ]]; then
                # Kill tree at once only when it is safe to stop (kill_tree);
                # those are the ones the section's one-click reap takes.
                kill_tree "$t"; kl="--$REPLY"
                [[ "$kl" != "--Kill tree | "* ]] || { stale_safe+=" $t"; n_stale_safe=$((n_stale_safe + 1)); }
                if [[ -n "$vs" ]]; then need_submenu "$pid" "$t" "$kl"; stale_menu+="$SUB"
                else stale_menu+="$kl"$'\n'"--Details | $TERM_OPEN param2=show param3=--watch param4=$t sfimage=info.circle"$'\n'; fi
            fi
            ;;
        hog)     hog_rows+=("$pid"$'\t'"$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$avg"$'\t'"$rss"$'\t'"$start"$'\t'"$user"$'\t'"${herdr:--}"$'\t'"$args") ;;
        # memg STATE GUARD_PID WARN_KIB STOP_KIB LAST_EPOCH LAST_EVENT LAST_WHAT LAST_PROJECT LAST_FP_KIB
        memg)    mem_state="$pid"; mem_warn="$age_s"; mem_stop="$pcpu"; mem_last="$avg"
                 mem_ev="$rss"; mem_what="$kids"; mem_proj="$start"; mem_fp="$ports" ;;
        # mutes COUNT, then mute NAME LEVEL_KIB CEIL_KIB MUTED_EPOCH for each
        # program whose size warnings are held back (`agents mem mute`). The
        # mutes row comes even with none: this agents takes the mute clicks.
        # Settings lists each (mutes_menu): the size it stays quiet up to and
        # Unmute under it (`agents mem unmute`, the name as name_params
        # carries it).
        mutes)   mute_ok=1 ;;
        mute)    if [[ -z "$pid" ]] || ! num "$kind" || ! num "$age_s" || ! num "$pcpu"; then continue; fi
                 if [[ "$pid" == "$mem_what" ]] && num "$mem_last" && [[ $pcpu -ge $mem_last ]]; then mem_muted=1; fi
                 sh60 "$pid"; c="$REPLY"; memv "$age_s"
                 mutes_menu+="--$c · quiet up to $REPLY | symbolize=false"$'\n'
                 if name_params 4 "$pid"; then
                     mutes_menu+="----Unmute | $ACT param1=mem param2=unmute param3=--notify $REPLY sfimage=bell"$'\n'
                 else
                     # A name no click can carry: the list, and what to type, in your terminal.
                     mutes_menu+="----Unmute it in a terminal (agents mem mutes) | $VIEW param3=mem param4=mutes sfimage=terminal"$'\n'
                 fi ;;
        top)     cl "$kind"; c="$REPLY"; pctv "$pcpu"; a="$REPLY"; memv "$rss"
                 top_menu+="--$c · $a% · $REPLY | $CALLBACK param1=activity-monitor symbolize=false"$'\n' ;;
        sys)     cpu="$pid"; load="$kind"; cores="$age_s"; memfree="$pcpu"; mempress="$avg"; batt="$rss"; bstate="$kids" ;;
        awake)   awake_mode="$pid"; awake_until="$age_s" ;;   # awake MODE PID UNTIL
        thermal) thermal="$pid"; thermal_name="$kind" ;;
        power)   power="$pid" ;;
        lid)     lid_state="$pid"; lid_until="$age_s"; lid_max="$pcpu" ;;   # lid STATE PID UNTIL MAX
        # cool STATE MODE SOC CONTROL RPMS LOW HIGH PRESSURE ERROR STARTING (fan
        # control; ERROR: "-", the daemon's own words, or old-daemon;
        # STARTING: each fan's target while it spins up, else "-": lib/agents/tsv.sh)
        cool)    cool_state="$pid"; cool_mode="$kind"; cool_soc="$age_s"; cool_ctl="$pcpu"
                 cool_rpms="$avg"; cool_low="$rss"; cool_high="$kids"; cool_err="${ports:--}"; cool_start="${user:--}" ;;
        # job ROOT JOB 0 CPU 0 RSS PROCS START own|sub UNIT KIND CWD NAME PROJECT VIA
        # (NAME and VIA: the MCP server's name and launcher for the mcp job, else "-")
        job)     job_rows+="$kind"$'\t'"$pcpu"$'\t'"$rss"$'\t'"$kids"$'\t'"$herdr"$'\t'"$project"$'\t'"$pid"$'\t'"$start"$'\t'"$cwd"$'\t'"$args"$'\t'"$user"$'\t'"${aflags:--}"$'\n' ;;
        # mcpcfg CLI SCOPE NAME SOURCE PROJECT: who configured each MCP server
        mcpcfg)  mcp_cfg+="$pid"$'\t'"$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$avg"$'\n' ;;
        hist)    hist_state="$pid"; hist_total="$kind"; hist_top="$age_s"; hist_top_s="$pcpu" ;;   # hist STATE TODAY_S TOP TOP_S
        insight) insight_view="$pid"; insight_text="$kind" ;;   # insight VIEW TEXT
        tokens)  tok_total="$pid"; tok_cache="$kind" ;;         # tokens TOTAL CACHE_PCT (today)
        # limit NAME WINDOW PCT RESETS CLI AGE, then its pace ELAPSED PACE LEFT BAR ·
        # denials COUNT TOP · compacts COUNT
        limit)   if num "$age_s"; then
                     usage_rows+="$pid"$'\t'"$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$avg"$'\t'"$rss"$'\n'
                 fi ;;
        pace)    [[ -z "$usage_rows" ]] || usage_rows="${usage_rows%$'\n'}"$'\t'"$pid"$'\t'"$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\n' ;;
        denials)  num "$pid" && { n_denials="$pid"; denials_top="$kind"; } ;;
        compacts) num "$pid" && n_compacts="$pid" ;;
        # map at EPOCH · mach LABEL SUMMARY · port LABEL PORT COMMAND PROJECT
        # LOCALPORT STALE · left LABEL COUNT · fwd LOCALPORT LABEL PORT STATE
        map)
            case "$pid" in
                at)   num "$kind" && map_at="$kind" ;;
                mach) mlabel "$kind" && { map_mach+="$kind"$'\t'"$age_s"$'\n'; n_map_mach=$((n_map_mach + 1)); [[ "$kind" == local ]] || n_map_remote=$((n_map_remote + 1)); } ;;
                port) mlabel "$kind" && num "$age_s" && { map_ports+="$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$avg"$'\t'"$rss"$'\t'"$kids"$'\n'; n_map_ports=$((n_map_ports + 1)); } ;;
                left) mlabel "$kind" && [[ "$kind" != local ]] && num "$age_s" && [[ ${#age_s} -le 6 ]] && { map_left+="$kind"$'\t'"$age_s"$'\n'; n_map_left=$((n_map_left + age_s)); } ;;
                fwd)  num "$kind" && mlabel "$age_s" && num "$pcpu" && { map_fwd+="$kind"$'\t'"$age_s"$'\t'"$pcpu"$'\t'"$avg"$'\n'; n_map_fwd=$((n_map_fwd + 1)); } ;;
            esac ;;
        conf)
            [[ "$kind" == - ]] && kind=""
            case "$pid" in
                AGENTS_BAR_TITLE)    BAR_TITLE="$kind" ;;
                AGENTS_BAR_SECTIONS) BAR_SECTIONS="$kind" ;;
                AGENTS_BAR_ICON)     BAR_ICON="${kind:-terminal}" ;;
                AGENTS_LID)          BAR_LID="${kind:-1}" ;;
                AGENTS_AUTO_REAP)    BAR_AUTO="${kind:-0}" ;;
                AGENTS_MEM_GUARD)    BAR_GUARD="$kind" ;;
                AGENTS_DESKTOP)      BAR_DESKTOP="${kind:-1}" ;;
                AGENTS_BAR_LOGIN)    BAR_LOGIN="${kind:-1}" ;;
                AGENTS_SERVICE_PATH) BAR_SERVICE="$kind" ;;
                AGENTS_BAR_REFRESH)  BAR_REFRESH="${kind:-1m}" ;;
            esac
            ;;
    esac
done <<<"$data"

# Hogs: a memory hog (RSS past the guard's warning, listed first) by its
# memory, the others by their CPU. Where a hog runs is the row's 12th field
# (the session it runs under, or outside every agent tree cpu or mem; "-"
# from an older agents). Outside every agent tree memory is nobody's alarm:
# a process there only for what it holds (mem: an IDE, a browser, a system
# service) is listed by it on a plain row, last, and one there for its CPU
# (cpu) never reads as a memory hog.
num "$mem_warn" || mem_warn=0
for row in ${hog_rows[@]+"${hog_rows[@]}"}; do
    IFS=$'\t' read -r pid kind age_s pcpu avg rss start user scope args <<<"$row"
    num "$rss" || rss=0
    n_hogs=$((n_hogs + 1))
    cl "$kind"; c="$REPLY" name="$REPLY"; name_add hog_names "$c"
    # The line opens `agents why`: what it is, and what to do about it.
    t="" click=""
    if tok "$pid" "$start"; then t="$REPLY" click="$VIEW param3=why param4=$REPLY "; fi
    by_mem="" warned=""
    [[ "$scope" == cpu || $mem_warn -le 0 || $rss -lt $mem_warn ]] || by_mem=1
    if [[ "$scope" == mem ]]; then
        by_mem=1; n_hogs_quiet=$((n_hogs_quiet + 1)); memv "$rss"
        hogs_menu+="$c · $REPLY memory | ${click}symbolize=false sfimage=memorychip"$'\n'
    elif [[ -n "$by_mem" ]]; then
        hog_mem=1 warned=1; memv "$rss"
        hogs_menu+="$c · $REPLY memory | ${click}symbolize=false sfimage=memorychip $TINT_NEED"$'\n'
    else
        pctv "$pcpu"; a="$REPLY"; pctv "$avg"
        hogs_menu+="$c · $a% now · $REPLY% avg | ${click}symbolize=false sfimage=flame"$'\n'
    fi
    cl "$user"; c="$REPLY"; agev "$age_s"; a="$REPLY"; memv "$rss"
    hogs_menu+="--pid $pid · $c · up $a · $REPLY | symbolize=false"$'\n'
    # A system service: nothing to stop, its manager would only restart it.
    # Past the memory warning it has no "settles" to promise.
    if [[ -n "$BAR_SERVICE" && "$args" =~ $BAR_SERVICE ]]; then
        [[ -n "$by_mem" ]] || hogs_menu+="--A system service: it usually settles on its own | symbolize=false"$'\n'
    elif [[ "$user" == "$me" && -n "$t" ]]; then
        # A hog is "check first" at best: the terminal shows it and asks.
        hogs_menu+="--Terminate (SIGTERM)… | $VIEW param3=term param4=$t sfimage=xmark.octagon"$'\n'
    elif [[ "$user" != "$me" ]]; then
        hogs_menu+="--Owned by $c: run sudo kill $pid in a terminal | symbolize=false"$'\n'
    fi
    # Past the guard's warning in an agent tree: the guard warns about it, and
    # `agents mem mute` holds those warnings back. By PID@START: `agents`
    # finds the program's name itself (never the stop, never the growth
    # warning: docs/agent-workflows.md).
    if [[ -n "$warned" && -n "$mute_ok" && -n "$t" ]]; then
        hogs_menu+="--Mute warnings for $name | $ACT param1=mem param2=mute param3=--notify param4=$t sfimage=bell.slash symbolize=false"$'\n'
    fi
done
# A memory incident in the last 15 minutes (warn, grow, stop, refused,
# pressure) needs a look, and so does a guard that should run but doesn't.
mem_recent=0
if num "$mem_last" && [[ $mem_last -gt 0 ]]; then
    NOW_S="$(date +%s)"   # now_s, defined with the sections below
    [[ $((NOW_S - mem_last)) -lt 900 ]] && mem_recent=1
fi

# Auto-reap (AGENTS_AUTO_REAP=1): when something here is safe to stop on its
# own, `agents reap --auto` runs in the background, at most once a minute
# (--throttle), and never holds up the menu.
if [[ "$BAR_AUTO" == 1 && $n_auto -gt 0 ]]; then
    ( "$AGENTS" reap --auto --throttle --notify </dev/null >/dev/null 2>&1 3>&- & )
fi
# `sys` packs battery state into the kids column, which can hold spaces.
[[ "$bstate" == - ]] && bstate=""
# History: a sample a minute (`agents sample`), in the background, never waited on.
if [[ "$hist_state" == due ]]; then
    ( trap '' HUP; exec "$AGENTS" sample ) </dev/null >/dev/null 2>&1 3>&- &
fi

# Second pass: sessions, now that their activity is known. Each goes in the
# section of its state; a flagged command takes over a running session's row, and
# gets a row of its own in Running under a session in any other state. Running
# is kept twice: as it reads flat (running_menu, then running_extra), and split
# for when it folds (run_lead: the flagged rows that took over a session's,
# run_plain: the rest), with n_flag flagged rows, n_flag_act of them in the
# warn tint (safe to stop, check first).
n_attn=0
running_extra="" run_lead="" run_plain="" n_flag=0 n_flag_act=0
for row in ${agent_rows[@]+"${agent_rows[@]}"}; do
    IFS=$'\t' read -r pid kind age_s pcpu rss kids start ports herdr cwd project <<<"$row"
    if [[ "$kind" == daemon ]]; then
        pctv "$pcpu"; pc="$REPLY"; memv "$rss"; m="$REPLY"
        # A daemon has no session to go to: the line opens its details.
        click=""; ! tok "$pid" "$start" || click=" $TERM_OPEN param2=show param3=--watch param4=$REPLY"
        daemon_menu+="codex daemon · $pc% · $m | sfimage=gearshape$click symbolize=false"$'\n'
        session_submenu "$pid" "$start" daemon "$age_s" "$kids" "$ports" -
        daemon_menu+="$SUB"
        continue
    fi
    n_agents=$((n_agents + 1))
    # In Herdr and not idle or done (or its state unknown): not a time to
    # restart Herdr's server.
    v="W_how_$pid"
    if [[ "$herdr" != - || "${!v-}" == herdr ]]; then
        n_in_herdr=$((n_in_herdr + 1))
        [[ "$herdr" == idle || "$herdr" == "done" ]] || herdr_busy=1
    fi
    glyph_of "$kind"; mark="$REPLY"
    cl "${project:--}"; name="$REPLY"; [[ "$name" == - || -z "$name" ]] && { cl "$kind"; name="$REPLY"; }
    # Herdr's task title for the pane, when it has one, says it better than the
    # project (two sessions of a project are told apart by it); the project and
    # the kind are the first lines of its submenu.
    v="H_title_$pid"; who="$name"
    if [[ -n "${!v-}" ]]; then sh60 "${!v}"; who="$REPLY"; fi
    # An older `agents` sends no triage row: Herdr's status alone, then.
    v="T_state_$pid"; state="${!v-}"
    v="T_age_$pid"; tage="${!v-}"
    v="T_label_$pid"; cl "${!v-}"; label="$REPLY"
    if [[ -z "$state" ]]; then
        tage=-
        case "$herdr" in
            blocked) state=need label=blocked ;;
            "done")  state=review label="done" ;;
            idle)    state=parked label=idle ;;
            working) state=run label=working ;;
            *)       state=unknown label="no signal" ;;
        esac
    fi
    # Clicking the row itself goes to the session (agents jump, by PID@START);
    # its folder and everything else are in its submenu. (A row whose token
    # is odd has no click: its submenu still opens.)
    click=""
    tok "$pid" "$start" && click="$NOREF param1=jump param2=--notify param3=$REPLY"
    session_submenu "$pid" "$start" "$kind" "$age_s" "$kids" "$ports" "$cwd" "$herdr"; sub="$SUB"
    warn_rows "$pid" "$mark$who"
    i=1
    case "$state" in
        need)
            n_blocked=$((n_blocked + 1))
            t=""; if num "$tage"; then agev "$tage"; t=" · $REPLY"; fi
            needs_menu+="$mark$who · $label$t | sfimage=exclamationmark.circle.fill $TINT_NEED $click symbolize=false"$'\n'"$sub" ;;
        review)
            n_review=$((n_review + 1))
            t=""; if num "$tage"; then agev "$tage"; t=" $REPLY"; fi
            review_menu+="$mark$who · $label$t | sfimage=checkmark.circle $TINT_DONE $click symbolize=false"$'\n'"$sub" ;;
        parked)
            n_parked=$((n_parked + 1))
            t=""; if num "$tage"; then longv "$tage"; t=" · $REPLY"; [[ $tage -le $oldest ]] || oldest="$tage"; fi
            indent "$sub"
            parked_menu+="--$mark$who · $label$t | sfimage=circle $TINT_IDLE $click symbolize=false"$'\n'"$REPLY" ;;
        unknown)
            n_unknown=$((n_unknown + 1))
            memv "$rss"; m="$REPLY"; cores "$pcpu"
            unknown_menu+="$mark$who · $label · $REPLY · $m | sfimage=questionmark.circle $TINT_IDLE $click symbolize=false"$'\n'"$sub" ;;
        *)
            n_running=$((n_running + 1))
            # Claude Code's hooks poke when it stops, and Herdr's events for a
            # session in one of its panes; nothing tells of any other's end.
            v="W_how_$pid"
            [[ "$kind" == claude || "$herdr" != - || "${!v-}" == herdr ]] || n_unhooked=$((n_unhooked + 1))
            if [[ $WN -gt 0 ]]; then
                # The flag is what you'd want to read; the session is one level down.
                v="${WT[1]} | sfimage=${WS[1]} ${WD[1]} ${WA[1]} symbolize=false"$'\n'"${WB[1]}"$'-----\n'"$sub"
                running_menu+="$v"; run_lead+="$v"
                n_flag=$((n_flag + 1)); [[ "${WD[1]}" != "$TINT_WARN" ]] || n_flag_act=$((n_flag_act + 1))
                i=2
            else
                memv "$rss"; m="$REPLY"; cores "$pcpu"
                v="$mark$who · $label · $REPLY · $m | sfimage=circle.fill $TINT_RUN $click symbolize=false"$'\n'"$sub"
                running_menu+="$v"; run_plain+="$v"
            fi ;;
    esac
    while [[ $i -le $WN ]]; do
        n_warned=$((n_warned + 1)); n_flag=$((n_flag + 1))
        [[ "${WD[i]}" != "$TINT_WARN" ]] || n_flag_act=$((n_flag_act + 1))
        running_extra+="${WT[i]} | sfimage=${WS[i]} ${WD[i]} ${WA[i]} symbolize=false"$'\n'"${WB[i]}"
        i=$((i + 1))
    done
done

# Desktop app conversations (watch-only: Codex Desktop, Antigravity IDE).
for row in ${desk_rows[@]+"${desk_rows[@]}"}; do
    IFS=$'\t' read -r dkey kind app status _ upd cwd project title dlabel <<<"$row"
    case "$app" in
        Codex|Antigravity|Claude) ;;
        *) continue ;;
    esac
    dk="d_${dkey//[!A-Za-z0-9_]/_}"
    v="T_state_$dk"; state="${!v-}"
    v="T_age_$dk"; tage="${!v-}"
    v="T_label_$dk"; cl "${!v-}"; label="$REPLY"
    if [[ -z "$state" ]]; then
        tage=-
        case "$status" in
            blocked) state=need label=approval ;;
            "done")  state=review label="done" ;;
            idle)    state=parked label=idle ;;
            working) state=run label=working ;;
            *)       state=unknown label="${dlabel:-no signal}" ;;
        esac
    fi
    [[ "$state" != parked ]] || continue
    n_agents=$((n_agents + 1))
    glyph_of "$kind"; mark="$REPLY"
    cl "${project:--}"; name="$REPLY"; [[ "$name" == - || -z "$name" ]] && name="$app"
    who="$name"
    if [[ -n "$title" && "$title" != - ]]; then
        if [[ "$name" != "$app" && "${title#"$name"}" == "$title" ]]; then
            sh60 "$name · $title"
        else
            sh60 "$title"
        fi
        who="$REPLY"
    fi
    click="$NOREF param1=jump param2=--notify param3=--app param4=$app"
    desk_submenu "$dkey" "$app" "$status" "$upd" "$cwd" "$project"; sub="$SUB"
    case "$state" in
        need)
            n_blocked=$((n_blocked + 1))
            t=""; if num "$tage"; then agev "$tage"; t=" · $REPLY"; fi
            needs_menu+="$mark$who · $label$t | sfimage=exclamationmark.circle.fill $TINT_NEED $click symbolize=false"$'\n'"$sub" ;;
        review)
            n_review=$((n_review + 1))
            t=""; if num "$tage"; then agev "$tage"; t=" $REPLY"; fi
            review_menu+="$mark$who · $label$t | sfimage=checkmark.circle $TINT_DONE $click symbolize=false"$'\n'"$sub" ;;
        unknown)
            n_unknown=$((n_unknown + 1))
            unknown_menu+="$mark$who · $label · $app | sfimage=questionmark.circle $TINT_IDLE $click symbolize=false"$'\n'"$sub" ;;
        *)
            n_running=$((n_running + 1))
            n_unhooked=$((n_unhooked + 1))
            v="$mark$who · $label · $app | sfimage=circle.fill $TINT_RUN $click symbolize=false"$'\n'"$sub"
            running_menu+="$v"; run_plain+="$v" ;;
    esac
done

# Sleep disabled with no guard to restore it (a reboot killed it): a Mac in a
# bag would never sleep. First in Needs you, and the icon turns red.
if [[ "$lid_state" == stale ]]; then
    n_attn=$((n_attn + 1))
    needs_menu="Restore lid sleep (disabled, nothing restores it)… | sfimage=exclamationmark.triangle.fill $TINT_NEED $ACT param1=awake param2=restore param3=--notify symbolize=false"$'\n'"$needs_menu"
fi

# Maintenance: Herdr after an upgrade (an hourly check, hhealth rows). A
# server older than its client is fine (Herdr supports the mismatch) and
# restarting it restarts every Herdr session, losing their context: so it
# waits for the next restart, never nags, and offers the commands only
# while no Herdr session works or waits for you. Integrations older than
# the client reinstall without a restart. One dim line near the bottom,
# its submenu holding the rest; never Needs you, the tint or the title.
# Nothing is run from here.
maint_menu="" n_maint=0
if [[ -n "$herdr_stale" ]]; then
    n_maint=$((n_maint + 1))
    if [[ -n "$herdr_vers" ]]; then cl "$herdr_vers"; v="Herdr server $REPLY on next restart"
    else v="Herdr server update on next restart"; fi
    maint_menu+="--$v | sfimage=arrow.triangle.2.circlepath $TINT_IDLE symbolize=false"$'\n'
    maint_menu+="----The version difference is fine; restarting the server restarts every Herdr session | size=11"$'\n'
    if [[ -z "$herdr_busy" ]]; then
        v="No agents running"; [[ $n_in_herdr -eq 0 ]] || v="Its agents are idle"
        maint_menu+="----$v: restart now (it also stops shells and servers in its panes) | sfimage=checkmark.circle $TINT_IDLE symbolize=false"$'\n'
        # What to type, as text: nothing here is a button.
        maint_menu+="------In a terminal outside Herdr: | size=11"$'\n'
        maint_menu+="------herdr server stop | sfimage=terminal symbolize=false"$'\n'"------then: herdr | sfimage=terminal symbolize=false"$'\n'
    fi
fi
herdr_names=""
for v in $herdr_outdated; do [[ "$v" =~ ^[A-Za-z0-9_.-]+$ ]] && herdr_names+=" $v"; done
if [[ -n "$herdr_names" ]]; then
    n_maint=$((n_maint + 1))
    maint_menu+="--Herdr integrations outdated:$herdr_names | sfimage=puzzlepiece.extension $TINT_IDLE symbolize=false"$'\n'
    maint_menu+="----Reinstall each, in a terminal: | size=11"$'\n'
    for v in $herdr_names; do maint_menu+="----herdr integration install $v | sfimage=terminal symbolize=false"$'\n'; done
fi
# A newer tuidev release: one row, its submenu the update (in your terminal,
# which asks first) and the release notes.
if [[ -n "$rel_new" ]]; then
    n_maint=$((n_maint + 1))
    maint_menu+="--tuidev $rel_new is out · you have $rel_have | sfimage=arrow.down.circle $TINT_IDLE symbolize=false"$'\n'
    maint_menu+="----Update now… | $TERM_OPEN param2=--hold param3=tuidev param4=update param5=--ask sfimage=arrow.down.circle"$'\n'
    maint_menu+="----What changed | href=https://github.com/spfr/tuidev/releases/tag/v$rel_new sfimage=safari"$'\n'
fi

# --- Title -------------------------------------------------------------------------
# It counts only what needs you: how many sessions are blocked (the need tint, the
# most weight anything here carries), then how many finished ones you have not
# looked at (the done tint), and is calm otherwise: the icon alone, in the menu
# bar's colors. Stale processes, hogs and flagged commands wait in the menu. The
# icon comes back, tinted, for what the machine itself can't take much more of:
# the warn tint for memory pressure, a recent memory incident, a guard that isn't
# running or a usage limit at 95%; the need tint for heavy thermal or critical
# memory pressure, or sleep disabled with nothing to restore it.

machine_attention=""
if [[ "$mempress" == warn || $mem_recent -eq 1 || "$mem_state" == stopped || "$mem_state" == stalled ]]; then machine_attention="$HUE_WARN"; fi
if { num "$thermal" && [[ $thermal -ge 2 ]]; } || [[ "$mempress" == critical || "$lid_state" == stale ]]; then machine_attention="$HUE_NEED"; fi
attention="$machine_attention"

# title_sym NAME [TINT] — a symbol in the title. SwiftBar colors them by position,
# and one past the last color takes the last: so with any tint, each has its own.
title_sym() { TITLE+=" :$1:"; TITLE_TINT+=("${2:-}"); [[ -z "${2:-}" ]] || TITLE_TINTED=1; }
# title_params — the sfcolor parameters: sfcolor, sfcolor1, sfcolor2...
title_params() {
    local i=0 c
    [[ -n "$TITLE_TINTED" ]] || return 0
    for c in ${TITLE_TINT[@]+"${TITLE_TINT[@]}"} END; do
        [[ "$c" == END ]] && break
        if [[ $i -eq 0 ]]; then printf ' |'; printf ' sfcolor=%s' "${c:-$HUE_PLAIN}"
        else printf ' sfcolor%d=%s' "$i" "${c:-$HUE_PLAIN}"; fi
        i=$((i + 1))
    done
}
bar_title() {
    local tok g
    TITLE="" TITLE_TINT=() TITLE_TINTED=""
    # Under the triage token, what needs you stands in for the icon, unless the
    # machine has something to say too.
    if [[ " $BAR_TITLE " != *" triage "* || $((n_blocked + n_review)) -eq 0 || -n "$attention" ]]; then
        title_sym "$BAR_ICON" "$attention"
    fi
    for tok in $BAR_TITLE; do
        case "$tok" in
            triage)  if [[ $n_blocked -gt 0 ]]; then title_sym exclamationmark.circle.fill "$HUE_NEED"; TITLE+=" $n_blocked"; fi
                     if [[ $n_review -gt 0 ]]; then title_sym checkmark.circle "$HUE_DONE"; TITLE+=" $n_review"; fi ;;
            count)   [[ $n_agents -gt 0 ]] && TITLE+=" $n_agents"
                     [[ $n_blocked -gt 0 ]] && TITLE+=" · $n_blocked blocked"
                     [[ $n_review -gt 0 ]] && TITLE+=" · $n_review done" ;;
            cpu)     num "$cpu" && { title_sym cpu; TITLE+=" ${cpu}%"; } ;;
            mem)     num "$memfree" && { title_sym memorychip; TITLE+=" $((100 - memfree))%"; } ;;
            load)    [[ "$load" != - ]] && { title_sym gauge.medium; TITLE+=" $load"; } ;;
            battery) num "$batt" && { battery_symbol "$batt" "$bstate"; title_sym "$REPLY"; TITLE+=" ${batt}%"; } ;;
            thermal) num "$thermal" && [[ $thermal -ge 1 ]] && { title_sym thermometer.medium; TITLE+=" $thermal_name"; } ;;
            temp)    num "$cool_soc" && { title_sym thermometer.medium; TITLE+=" ${cool_soc}°"; } ;;
            awake)   [[ "$awake_mode" != off ]] && title_sym cup.and.saucer.fill ;;
            warn)    [[ -n "$attention" ]] && title_sym exclamationmark.triangle.fill ;;
            limit)   [[ $limit_max -ge 0 ]] && { gauge "$limit_max" -; g="${REPLY%% *}"; title_sym "${g#sfimage=}"; TITLE+=" ${limit_max}%"; } ;;
        esac
    done
    printf '%s' "${TITLE# }"
    title_params
    printf '\n'
}

# --- Sections (each adds nothing when it has nothing to say) -------------------------
# A section appends its lines to OUT (put LINE), in this shell: no subshell
# per section.

put() { OUT+="$1"$'\n'; }

# Needs you: blocked sessions (and sleep left disabled), the most weight here.
# Flat, like To review: they are what the menu is for.
section_needs() {
    local n=$((n_blocked + n_attn))
    [[ $n -gt 0 ]] || return 0
    put "Needs you ($n) | size=12"
    OUT+="$needs_menu"
}

section_review() {
    [[ $n_review -gt 0 ]] || return 0
    put "To review ($n_review) | size=12"
    OUT+="$review_menu"
}

# Running: working sessions, and what is flagged under any session. Flat while
# it is short (RUN_FLAT rows or fewer; a header only over two or more). Longer,
# it folds into one row, `Running (7) · 2 flagged`, the sessions in its
# submenu; a flagged command or two (FLAG_FLAT) stay flat above it, since they
# may want you. More than that would bring the long list back: they lead the
# submenu instead, and the row takes the warn tint while one of them is safe to
# stop or to check.
RUN_FLAT=4 FLAG_FLAT=2
section_running() {
    local n=$((n_running + n_warned)) head sub look="$TINT_RUN" open
    if [[ $n_agents -eq 0 ]]; then put "No agent sessions"; return 0; fi
    if [[ $n -gt 0 && $n -le $RUN_FLAT ]]; then
        [[ $n -eq 1 ]] || put "Running ($n) | size=12"
        OUT+="$running_menu$running_extra"
    elif [[ $n -gt 0 ]]; then
        if [[ $n_flag -le $FLAG_FLAT ]]; then
            OUT+="$run_lead$running_extra"; indent "$run_plain"
        else
            indent "$run_lead$running_extra$run_plain"
            [[ $n_flag_act -eq 0 ]] || look="$TINT_WARN"
        fi
        sub="$REPLY"
        # The folded row opens the live view of the sessions (agents watch);
        # with only flagged commands under it, the list of them (agents why).
        if [[ $n_running -eq 0 ]]; then head="Flagged commands ($n_flag)" open="$VIEW param3=why"
        else head="Running ($n_running)" open="$WATCH"; [[ $n_flag -eq 0 ]] || head+=" · $n_flag flagged"; fi
        put "$head | sfimage=circle.fill $look $open symbolize=false"
        OUT+="$sub"
    fi
    # Then those nothing says anything about: not running for sure, and not
    # parked either. One gray row, like Parked under it.
    if [[ $n_unknown -gt 0 ]]; then
        put "No signal ($n_unknown) | sfimage=questionmark.circle $TINT_IDLE $WATCH symbolize=false"
        indent "$unknown_menu"; OUT+="$REPLY"
    fi
}

# Parked: one row; the sessions, with all they can do, in its submenu. Like
# the other folded rows of sessions, it opens agents watch.
section_parked() {
    local t=""
    [[ $n_parked -gt 0 ]] || return 0
    if [[ $oldest -ge 0 ]]; then longv "$oldest"; t=" · oldest $REPLY"; fi
    put "Parked ($n_parked)$t | sfimage=archivebox $TINT_IDLE $WATCH symbolize=false"
    OUT+="$parked_menu"
}

# Where the CPU goes: CPU now by job type, busiest first, each with the
# sessions behind it (clicking one shows its project in Finder). In Today's
# submenu.
job_label() {
    case "$1" in
        test) REPLY=tests ;; build) REPLY=builds ;; server) REPLY="dev servers" ;;
        browser) REPLY=browsers ;; mcp) REPLY="MCP servers" ;; agent) REPLY=agents ;;
        wait) REPLY="polling loops" ;; *) REPLY=other ;;
    esac
}
job_symbol() {
    case "$1" in
        test) REPLY=checkmark.seal ;; build) REPLY=hammer ;; server) REPLY=server.rack ;;
        browser) REPLY=globe ;; mcp) REPLY=puzzlepiece.extension ;; agent) REPLY=sparkles ;;
        wait) REPLY=hourglass ;; *) REPLY=ellipsis.circle ;;
    esac
}
# job_lines — job_rows summed per job ("J job cpu rss procs"), then per job
# and session ("S job cpu rss procs project kind root start cwd name unit
# about via", unit its first process), busiest first. MCP servers go by
# server: one running once is an S row with its name, about (who configured
# it, in words, from the mcpcfg rows in MCP_CFG) and via (the launcher its
# command line shows); one running in several sessions is a "G mcp cpu rss
# procs copies stale - - - name - about via" row, then a C row (S's
# columns) per copy. Elsewhere name, about and via are "-".
job_lines() {
    printf '%s' "$job_rows" | MCP_CFG="$mcp_cfg" LC_ALL=C awk -F '\t' -v OFS='\t' '
        function pc(x) { return (x > 0 && x < 0.5) ? "<1" : sprintf("%.0f", x) }
        function sortk(arr, keys, n,   i, j, b, t) {
            for (i = 1; i <= n; i++) { b = i; for (j = i + 1; j <= n; j++) if (arr[keys[j]] > arr[keys[b]]) b = j; t = keys[i]; keys[i] = keys[b]; keys[b] = t }
        }
        function tilde(s,   i, h) {
            h = ENVIRON["HOME"]; if (h == "" || h == "/") return s
            while ((i = index(s, h)) > 0) s = substr(s, 1, i - 1) "~" substr(s, i + length(h))
            return s
        }
        # cfg(name, kind, cwd): the mcpcfg row that starts server name in a
        # session of kind (any CLI for a stale tree) started in cwd: local
        # scope there, then project scope there, then user or plugin; a row
        # for another project only when nothing else names it; 0 for none.
        function cfg(nm, kd, cwd,   i, r, b, br) {
            b = 0; br = -1
            for (i = 1; i <= nc; i++) {
                if (Cn[i] != nm || ((kd == "claude" || kd == "codex") && Cc[i] != kd)) continue
                r = 1
                if (Cs[i] == "local" || Cs[i] == "project") r = (Cp[i] != cwd) ? 0 : (Cs[i] == "local") ? 3 : 2
                if (r > br) { br = r; b = i }
            }
            return b
        }
        # about(i): what config row i means, in words: a scope and a path,
        # never a command line.
        function about(i,   f) {
            if (!i) return "not found in the configs agents reads"
            if (Cc[i] == "codex") return "Codex config (" tilde(Csrc[i]) ") — starts in every Codex session"
            if (Cs[i] == "user") return "user scope (" tilde(Csrc[i]) ") — starts in every session"
            if (Cs[i] == "plugin") { f = Csrc[i]; sub(/@.*/, "", f); return "plugin " f " — starts in every session" }
            if (Cs[i] == "local") { f = substr(Csrc[i], 1, length(Csrc[i]) - length(Cp[i]) - 1); return "local scope (" tilde(f) ") — starts in sessions in " tilde(Cp[i]) }
            if (Cs[i] == "project") return "project scope (" tilde(Csrc[i]) ") — starts in sessions in " tilde(Cp[i])
            return Cs[i] " scope (" tilde(Csrc[i]) ")"
        }
        function srow(tag, j, k, ab, via,   r) {
            split(k, r, SUBSEP)
            print tag, j, pc(sc[k]), sm[k], sx[k], sp[k], sd[k], r[2], ss[k], sw[k], r[3], su[k], ab, via
        }
        BEGIN {
            n = split(ENVIRON["MCP_CFG"], t, "\n")
            for (i = 1; i <= n; i++) if (split(t[i], f, "\t") >= 5) { nc++; Cc[nc] = f[1]; Cs[nc] = f[2]; Cn[nc] = f[3]; Csrc[nc] = f[4]; Cp[nc] = f[5] }
        }
        NF >= 9 {
            if (!($1 in jc)) jo[++nj] = $1
            jc[$1] += $2 + 0.001 * ($3 / 1048576); jcpu[$1] += $2; jm[$1] += $3; jn[$1] += $4
            nm = ($1 == "mcp" && $10 != "" && $10 != "-") ? $10 : "-"
            k = $1 SUBSEP $7 SUBSEP nm
            if (!(k in sc)) {
                sn[$1]++; sk[$1, sn[$1]] = k; sp[k] = $6; sd[k] = $5; ss[k] = $8; sw[k] = $9; su[k] = ($11 == "" ? "-" : $11); sv[k] = "-"
                if (nm != "-") { sa[k] = cfg(nm, $5, $9); if (!(nm in gn)) go[++ng] = nm; gn[nm]++; if ($5 == "-") gst[nm]++ }
            }
            if (sv[k] == "-" && NF >= 12 && $12 != "") sv[k] = $12
            sc[k] += $2; sm[k] += $3; sx[k] += $4
            so[k] += $2 + 0.000000001 * $3          # the sort key: ties go to more memory
            if (nm != "-") { gc[nm] += $2; gm[nm] += $3; gx[nm] += $4; gso[nm] += $2 + 0.000000001 * $3 }
        }
        END {
            sortk(jc, jo, nj)
            sortk(gso, go, ng)
            for (i = 1; i <= nj; i++) {
                j = jo[i]; print "J", j, pc(jcpu[j]), jm[j], jn[j]
                m = sn[j]; for (q = 1; q <= m; q++) l[q] = sk[j, q]
                sortk(so, l, m)
                if (j != "mcp") { for (q = 1; q <= m; q++) srow("S", j, l[q], "-", "-"); continue }
                for (g = 1; g <= ng; g++) {
                    nm = go[g]; a = -1; v = ""
                    for (q = 1; q <= m; q++) {
                        split(l[q], r, SUBSEP); if (r[3] != nm) continue
                        a = (a == -1 || a == sa[l[q]]) ? sa[l[q]] : -2
                        # Copies behind mcp-lazy, some started: lazy.
                        v = (v == "" || v == sv[l[q]]) ? sv[l[q]] : (v ~ /^lazy/ && sv[l[q]] ~ /^lazy/) ? "lazy" : "-"
                    }
                    ab = (a == -2) ? "configured in more than one place (agents mcp lists them)" : about(a)
                    if (gn[nm] > 1) print "G", j, pc(gc[nm]), gm[nm], gx[nm], gn[nm], gst[nm] + 0, "-", "-", "-", nm, "-", ab, v
                    for (q = 1; q <= m; q++) {
                        split(l[q], r, SUBSEP); if (r[3] != nm) continue
                        if (gn[nm] > 1) srow("C", j, l[q], "-", "-"); else srow("S", j, l[q], ab, v)
                    }
                }
                for (q = 1; q <= m; q++) { split(l[q], r, SUBSEP); if (r[3] == "-") srow("S", j, l[q], "-", "-") }
            }
        }'
}
# mcp_about PREFIX ABOUT VIA — REPLY = an MCP server's info lines (gray, at
# PREFIX's depth): who configured it and how it starts; "-" leaves one out.
mcp_about() {
    local p="$1" out=""
    if [[ "$2" != - ]]; then cl "$2"; out+="$p$REPLY | symbolize=false"$'\n'; fi
    if via_text "$3"; then out+="$p$REPLY | symbolize=false"$'\n'; fi
    REPLY="$out"
}
# via_text VIA — REPLY = how an MCP server is started, from the launcher its
# command line shows (job rows' via); false when it shows none.
via_text() {
    case "$1" in
        lazy-idle)     REPLY="via mcp-lazy: not started, starts on its first tool call" ;;
        lazy)          REPLY="via mcp-lazy: starts on its first tool call" ;;
        npx)           REPLY="via npx (adds an npm wrapper process)" ;;
        pnpm)          REPLY="via pnpm dlx" ;;
        bunx|uvx)      REPLY="via $1" ;;
        docker|podman) REPLY="via $1 run (the container's own memory is not counted)" ;;
        *)             REPLY=""; return 1 ;;
    esac
}
# job_submenu JOB PROCS KIND ROOT START NAME UNIT [ABOUT VIA] — under a
# session's share of a job (or one MCP server): Jump to session, what it is
# and where (and for an MCP server, who configured it and how it starts:
# mcp_about), Peek and Details (of the MCP server itself, else of the
# session), and Kill tree for a stale one. Sets SUB, one level deeper
# ("----").
job_submenu() {
    local job="$1" n="$2" kind="$3" root="$4" start="$5" name="$6" unit="$7" t="" d v s es=es
    SUB=""
    tok "$root" "$start" && t="$REPLY"
    [[ -n "$t" ]] || return 0
    d="$t"
    if [[ "$name" != - && "$unit" != "$root" ]] && num "$unit"; then
        v="U_start_$unit"; d="$unit"; tok "$unit" "${!v-}" && d="$REPLY"
    fi
    if [[ "$kind" != - && "$kind" != daemon ]]; then jump_item "$t"; SUB+="--$REPLY"$'\n'; fi
    job_label "$job"; s="$REPLY"
    [[ "$name" == - ]] || { cl "$name"; s="MCP server $REPLY"; }
    [[ "$n" == 1 ]] && es=""
    s+=" · $n process$es"
    case "$kind" in
        -)      s+=" · stale: its session ended" ;;
        daemon) s+=" · the codex daemon" ;;
        *)      cl "$kind"; s+=" · $REPLY $root"; where_text "$root"; [[ -z "$REPLY" ]] || s+=" · $REPLY" ;;
    esac
    SUB+="----$s | symbolize=false"$'\n'
    mcp_about "----" "${8:--}" "${9:--}"; SUB+="$REPLY"
    local keep="$SUB"
    SUB=""; look_items "$d" "$root"
    indent "$SUB"; SUB="$keep$REPLY"
    # A stale one: at once when it is safe to stop, else asked in a terminal.
    [[ "$kind" != - ]] || { kill_tree "$t"; SUB+="----$REPLY"$'\n'; }
}
job_rows_menu() {
    local tag job cpu rss n proj kind root start cwd name unit about via line sym click d named
    while IFS=$'\t' read -r tag job cpu rss n proj kind root start cwd name unit about via; do
        case "$tag" in
            J)  job_symbol "$job"; sym="$REPLY"; job_label "$job"; line="$REPLY · ${cpu}%"; memv "${rss:-0}"
                # A job's total is a heading over its sessions; the MCP
                # servers' has a view of its own (agents mcp).
                click=""; [[ "$job" != mcp ]] || click=" $VIEW param3=mcp"
                put "$line · $REPLY | sfimage=$sym$click symbolize=false"
                # The size is memory, which "1.2G" alone does not say.
                [[ "$job" != mcp ]] || put "--memory in use now (RSS), not data sent | size=11 symbolize=false" ;;
            G)  # An MCP server in several sessions (proj: its copies, kind:
                # the stale ones), who configured it and how it starts, then
                # its copies (C).
                # Every copy an mcp-lazy proxy whose server never started:
                # proxies, not copies of the server.
                cl "$name"; line="$REPLY · $proj copies"
                [[ "$via" != lazy-idle ]] || line="$REPLY · $proj lazy proxies"
                [[ "$kind" == 0 ]] || line+=", $kind stale"
                [[ "$via" != lazy-idle ]] || line+=" · server not started"
                memv "${rss:-0}"; put "--$line · ${cpu}% · $REPLY | $VIEW param3=mcp symbolize=false"
                mcp_about "----" "${about:--}" "${via:--}"; OUT+="$REPLY"
                put "-------" ;;
            S|C) # An MCP server running once: server · project; a copy of
                # one (C, a level deeper) or anything else: project · kind.
                d="--" named=""
                [[ "$tag" == C ]] && d="----"
                [[ "$tag" == S && -n "$name" && "$name" != - ]] && named=1
                line=""
                [[ -z "$named" ]] || { cl "$name"; line="$REPLY · "; }
                cl "${proj:--}"; line+="$REPLY"
                case "$kind" in
                    -)      line+=" · stale" ;;
                    daemon) line+=" · codex daemon" ;;
                    *)      [[ -n "$named" ]] || { cl "$kind"; line+=" · $REPLY"; } ;;
                esac
                memv "${rss:-0}"; line+=" · ${cpu}% · $REPLY"
                # A session's share goes to the session; what no session
                # owns (stale) or a daemon shows its folder (no click when
                # that is not known: the row's submenu still opens).
                click=""
                if tok "$root" "$start"; then
                    case "$kind" in
                        -|daemon) [[ "$cwd" == - ]] || click="$NOREF param1=reveal param2=$REPLY" ;;
                        *)        click="$NOREF param1=jump param2=--notify param3=$REPLY" ;;
                    esac
                fi
                put "$d$line | $click symbolize=false"
                job_submenu "$job" "$n" "$kind" "$root" "$start" "$name" "${unit:--}" "${about:--}" "${via:--}"
                [[ "$tag" == S ]] || { indent "$SUB"; SUB="$REPLY"; }
                OUT+="$SUB" ;;
        esac
    done < <(job_lines)
}

# indent_out — OUT, one submenu level down.
indent_out() { indent "$OUT"; OUT="$REPLY"; }

# today_summary — REPLY: Today's row: the time sessions blocked, the CPU-hours and
# the job they went to, each when there is any; "" when nothing is known yet.
today_summary() {
    local line="" t
    if num "$wait_blocked" && [[ $wait_blocked -ge 60 ]]; then
        if [[ $wait_blocked -lt 5400 ]]; then line="$((wait_blocked / 60)) min blocked"
        else t=$(( (wait_blocked + 180) / 360 )); line="$((t / 10)).$((t % 10)) h blocked"; fi
    fi
    if num "$hist_total" && [[ $hist_total -gt 0 ]]; then
        if [[ $hist_total -ge 3600 ]]; then
            t=$(( (hist_total + 180) / 360 )); line+="${line:+ · }$((t / 10)).$((t % 10)) CPU-h"
        elif [[ $hist_total -ge 60 ]]; then line+="${line:+ · }$((hist_total / 60)) CPU-min"
        else line+="${line:+ · }<1 CPU-min"; fi
        if num "$hist_top_s" && [[ "$hist_top" =~ ^[a-z]+$ ]]; then
            job_label "$hist_top"; line+=" · $REPLY $(( (hist_top_s * 100 + hist_total / 2) / hist_total ))%"
        fi
    fi
    REPLY="$line"
}

# Today: one row, its submenu the day and the moment: where the CPU goes now,
# today's tokens, denials and compactions, the top insight, and the report.
section_today() {
    local line sub="" tip q="'" keep
    today_summary; line="$REPLY"
    if [[ -n "$job_rows" ]]; then
        put "Where the CPU goes | size=11"
        job_rows_menu
    fi
    today_lines
    # Today's top insight (from insight.txt, which `agents sample` refreshes):
    # what it found as the label (the text before " — ", at most 70
    # characters, cut at a word), the whole sentence with its advice as the
    # tooltip; a click opens its view of the report (one of the fixed views),
    # for today, as the insight is.
    case "$hist_state:$insight_view" in
        ok:summary|ok:runs|ok:waste|ok:trends|ok:agents|ok:tokens|ok:denials|ok:waits|due:summary|due:runs|due:waste|due:trends|due:agents|due:tokens|due:denials|due:waits)
            if [[ -n "$insight_text" ]]; then
                cl "${insight_text//\`/}"
                tip="${REPLY//\"/$q}" sub="${REPLY%% — *}"
                [[ ${#sub} -le 70 ]] || { sub="${sub:0:67}"; sub="${sub% *}..."; }
                put "$sub | $TERM_OPEN param2=--hold param3=report param4=--view param5=$insight_view param6=--since param7=today tooltip=\"$tip\" sfimage=lightbulb symbolize=false"
            fi ;;
    esac
    [[ -n "$OUT" || "$hist_state" == ok || "$hist_state" == due ]] || return 0
    # Today's, like the rows above it (agents report alone covers the last 24h).
    if [[ "$hist_state" == ok || "$hist_state" == due ]]; then
        put "Open report | $TERM_OPEN param2=--hold param3=report param4=--since param5=today sfimage=doc.text.magnifyingglass"
    fi
    indent_out; keep="$OUT"; OUT=""
    put "Today: ${line:-nothing recorded yet (a sample a minute)} | sfimage=chart.bar.xaxis $TERM_OPEN param2=--hold param3=report param4=--since param5=today symbolize=false"
    OUT+="$keep"
}

# --- Limits and memory ---------------------------------------------------------------
# One row per CLI window that has not reset, a gauge drawn in a monospaced font
# (`Claude 5h ██▎░░░░░│░░░ 23%`), the marker where the time gone in that window
# is, from the limit and pace rows (`agents limits` has them all, with how old
# each reading is). Each account is a CLI of its own (Claude, then Claude (work):
# cli claude:work), and a CLI whose quotas go by model (USAGE_BY_MODEL) has one
# row per window showing its least-spent model's bar (what headroom remains) and
# the range across models when they differ (`53–100%`), with every model in the
# row's submenu. The symbol turns the warn tint from 80% or over pace, the need
# tint from 95% (and the icon with it: bar_title), gray while nothing is used.
# Swap joins them only while it is high. The top level shows one of these rows
# (section_limits), the rest one hover away.
MONO="font=Menlo size=12"

# CLIs (limits.tsv's family, the cli before its ":") whose cli FAMILY:NAME
# rows are quotas per model, not accounts.
USAGE_BY_MODEL="agy"
LIMITS="$TERM_OPEN param2=--hold param3=limits"
TODAY_VIEW="$TERM_OPEN param2=--hold param3=report param4=--view"

# wmin WINDOW — REPLY: a window's length in minutes (5h, day, week, month,
# 3d, 2h, 90m), to order a line's windows; anything else sorts last.
wmin() {
    local n="${1%?}" u=0
    case "$1" in
        day)   REPLY=1440; return ;;
        week)  REPLY=10080; return ;;
        month) REPLY=43200; return ;;
        *d) u=1440 ;; *h) u=60 ;; *m) u=1 ;;
    esac
    if [[ $u -gt 0 && ${#n} -le 6 ]] && num "$n"; then REPLY=$((n * u)); else REPLY=99999999; fi
}
# wshort WINDOW — REPLY: the window as a CLI's line names it (wk, mo).
wshort() { case "$1" in week) REPLY=wk ;; month) REPLY=mo ;; *) REPLY="$1" ;; esac; }
# gauge PCT PACE — REPLY: the gauge for a share used, as item params: its needle
# (the nearest of 0, 33, 50, 67 and 100%), tinted warn from 80% or over pace, need
# from 95%, gray at 0%.
gauge() {
    local p="$1" s=0
    if [[ $p -ge 84 ]]; then s=100
    elif [[ $p -ge 59 ]]; then s=67
    elif [[ $p -ge 42 ]]; then s=50
    elif [[ $p -ge 17 ]]; then s=33; fi
    REPLY="sfimage=gauge.with.dots.needle.${s}percent"
    if [[ $p -ge 95 ]]; then REPLY+=" $TINT_NEED"
    elif [[ $p -ge 80 || "${2:-}" == over ]]; then REPLY+=" $TINT_WARN"
    elif [[ $p -eq 0 && ${3:-0} -eq 0 ]]; then REPLY+=" $TINT_IDLE"; fi
}

# usage_lines — the limit rows. Groups go by index (U*_N: key, title, how many
# windows, the oldest reading), each window by group and index (UW/UP/UH/UC/UR/
# UV/UL/UB/US_N_M: its name, lowest %, highest %, model count, the least-spent
# model's reset, its pace, seconds left, bar and the submenu); bash 3.2 has no
# associative arrays. Sets limit_max to the highest effective window % (for the
# title and attention). One pass over the rows, then one over the groups: no
# subshell, no fork.
usage_lines() {
    local name win pct rst cli age pv left bar fam key title model i j k n x ng=0 v vh vc p hi cnt w line used best bm lw=0 lab sub
    U_ROWS=0 PICK_P=-1 PICK_TEXT="" PICK_PARAMS="" PICK_OVER="" limit_max=-1
    while IFS=$'\t' read -r name win pct rst cli age _ pv left bar; do
        num "$pct" || continue
        [[ -n "$win" ]] || continue
        fam="${cli%%:*}" key="$cli"
        [[ -n "$cli" && "$cli" != - ]] || { fam="$name" key="$name"; }
        case " $USAGE_BY_MODEL " in *" $fam "*) key="$fam" ;; esac
        # A model's quota (agy:gemini, named "Antigravity · Gemini").
        model=""
        [[ "$key" != "$cli" && "$name" == *" · "* ]] && model="${name#* · }"
        i=0
        for ((j = 1; j <= ng; j++)); do v="UK_$j"; [[ "${!v}" == "$key" ]] && { i=$j; break; }; done
        if [[ $i -eq 0 ]]; then
            ng=$((ng + 1)); i=$ng
            # Claude · work (cli claude:work) reads Claude (work).
            title="$name"
            if [[ "$key" != "$cli" ]]; then title="${name%% · *}"
            elif [[ "$key" == *:* && "$name" == *" · "* ]]; then title="${name%% · *} (${name#* · })"; fi
            cl "$title"
            printf -v "UK_$i" '%s' "$key"; printf -v "UT_$i" '%s' "$REPLY"
            printf -v "UN_$i" '%d' 0; printf -v "UA_$i" '%d' 0
        fi
        v="UN_$i"; n="${!v}"; k=0
        for ((j = 1; j <= n; j++)); do v="UW_${i}_$j"; [[ "${!v}" == "$win" ]] && { k=$j; break; }; done
        if [[ $k -eq 0 ]]; then
            n=$((n + 1)); k=$n
            printf -v "UN_$i" '%d' "$n"; printf -v "UW_${i}_$k" '%s' "$win"
            printf -v "UP_${i}_$k" '%d' -1; printf -v "UH_${i}_$k" '%d' -1; printf -v "UC_${i}_$k" '%d' 0
            printf -v "US_${i}_$k" '%s' ""
        fi
        vc="UC_${i}_$k"; printf -v "$vc" '%d' "$(( ${!vc} + 1 ))"
        v="UP_${i}_$k"
        if [[ ${!v} -lt 0 || $pct -lt ${!v} ]]; then
            printf -v "$v" '%d' "$pct"; printf -v "UR_${i}_$k" '%s' "$rst"
            printf -v "UV_${i}_$k" '%s' "${pv:--}"; printf -v "UL_${i}_$k" '%s' "${left:--}"; printf -v "UB_${i}_$k" '%s' "$bar"
        fi
        vh="UH_${i}_$k"
        if [[ $pct -gt ${!vh} ]]; then printf -v "$vh" '%d' "$pct"; fi
        v="UA_$i"; if num "$age" && [[ $age -gt ${!v} ]]; then printf -v "$v" '%d' "$age"; fi
        # A model's line in the window's submenu.
        if [[ -n "$model" ]]; then
            cl "$model"; line="$REPLY $pct%"
            [[ "$rst" == - || -z "$rst" ]] || { cl "$rst"; line+=" · resets $REPLY"; }
            case "$pv" in
                under) line+=" · under pace" ;;
                over)  line+=" · over pace"
                       if num "$left"; then
                           if [[ $left -eq 0 ]]; then line+=", at the limit"
                           else longv "$left"; line+=", $REPLY left"; fi
                       fi ;;
            esac
            gauge "$pct" "$pv"; v="US_${i}_$k"
            printf -v "$v" '%s%s' "${!v}" "--$line | $REPLY $LIMITS symbolize=false"$'\n'
        fi
        v="UT_$i"; wshort "$win"; cl "${!v} $REPLY"; [[ ${#REPLY} -le $lw ]] || lw=${#REPLY}
    done <<<"$usage_rows"
    [[ -z "$swap_pct" || $lw -ge 9 ]] || lw=9
    for ((i = 1; i <= ng; i++)); do
        v="UN_$i"; n="${!v}"; used=" "
        for ((x = 1; x <= n; x++)); do   # its windows, shortest first
            best=0 bm=0
            for ((j = 1; j <= n; j++)); do
                [[ "$used" == *" $j "* ]] && continue
                v="UW_${i}_$j"; wmin "${!v}"
                if [[ $best -eq 0 || $REPLY -lt $bm ]]; then best=$j bm=$REPLY; fi
            done
            used+="$best "
            v="UT_$i"; w="${!v}"; v="UW_${i}_$best"; win="${!v}"; wshort "$win"; cl "$w $REPLY"; lab="$REPLY"
            v="UP_${i}_$best"; p="${!v}"; vh="UH_${i}_$best"; hi="${!vh}"; vc="UC_${i}_$best"; cnt="${!vc}"
            v="UV_${i}_$best"; pv="${!v}"; v="UL_${i}_$best"; left="${!v}"; v="UB_${i}_$best"; bar="${!v}"
            [[ $p -le $limit_max ]] || limit_max="$p"
            gauge "$p" "$pv" "$hi"; sub="$REPLY"
            if [[ -n "$bar" ]]; then
                if [[ $cnt -gt 1 && $p -lt $hi ]]; then printf -v line '%-*s %s %3d–%d%%' "$lw" "$lab" "$bar" "$p" "$hi"
                else printf -v line '%-*s %s %3d%%' "$lw" "$lab" "$bar" "$p"; fi
                sub+=" $MONO"
            else
                # An older `agents`: no bar to draw.
                if [[ $cnt -gt 1 && $p -lt $hi ]]; then line="$lab ${p}–${hi}%"
                else line="$lab $p%"; fi
            fi
            put "$line | $sub $LIMITS symbolize=false"
            # The closest to its limit: the highest share, over pace first.
            U_ROWS=$((U_ROWS + 1))
            if [[ $p -gt $PICK_P || ( $p -eq $PICK_P && "$pv" == over && -z "$PICK_OVER" ) ]]; then
                PICK_P="$p" PICK_TEXT="$line" PICK_PARAMS="$sub $LIMITS symbolize=false" PICK_OVER=""
                [[ "$pv" != over ]] || PICK_OVER=1
            fi
            # Its reset and pace (for a single-model window; multi-model windows
            # carry each pool's reset and pace on its own line), then what it
            # folds, then how old the reading is.
            if [[ $cnt -eq 1 ]]; then
                v="UR_${i}_$best"; line=""
                [[ "${!v}" == - || -z "${!v}" ]] || { cl "${!v}"; line="resets $REPLY"; }
                case "$pv" in
                    under) line+="${line:+ · }under pace" ;;
                    over)  line+="${line:+ · }over pace"
                           if num "$left"; then
                               if [[ $left -eq 0 ]]; then line+=", at the limit"
                               else longv "$left"; line+=", $REPLY left at this rate"; fi
                           fi ;;
                esac
                [[ -z "$line" ]] || put "--$line | $LIMITS symbolize=false"
            fi
            v="US_${i}_$best"; OUT+="${!v}"
            v="UA_$i"
            if [[ ${!v} -lt 60 ]]; then put "--updated just now | size=11"
            else agev "${!v}"; put "--updated $REPLY ago | size=11"; fi
        done
    done
    [[ -n "$swap_pct" ]] || return 0
    U_ROWS=$((U_ROWS + 1))
    printf -v line '%-*s %s %3d%%' "$lw" Swap "$swap_bar" "$swap_pct"
    put "$line | sfimage=memorychip $TINT_WARN $MONO $TERM_OPEN param2=--hold param3=mem symbolize=false"
    memv "$swap_used"; line="$REPLY"; memv "$swap_total"
    put "--$line of $REPLY in use: what fills up before a guard stop | size=11"
}

# today_lines — today's tokens, denials and compactions, each opening its view of
# today's report. Nothing when there is none of them.
today_lines() {
    local s top=""
    if num "$tok_total" && num "$tok_cache" && [[ $tok_total -gt 0 ]]; then
        humanize "$tok_total"
        put "$REPLY tokens · ${tok_cache}% read from the prompt cache | $TODAY_VIEW param5=tokens param6=--since param7=today sfimage=text.bubble symbolize=false"
    fi
    if [[ $n_denials -gt 0 ]]; then
        s=s; [[ $n_denials -eq 1 ]] && s=""
        [[ "$denials_top" == - || -z "$denials_top" ]] || { cl "$denials_top"; top=" · top: $REPLY"; }
        put "$n_denials denial$s$top | $TODAY_VIEW param5=denials param6=--since param7=today sfimage=hand.raised symbolize=false"
    fi
    if [[ $n_compacts -gt 0 ]]; then
        s=s; [[ $n_compacts -eq 1 ]] && s=""
        put "$n_compacts context compaction$s | $TODAY_VIEW param5=tokens param6=--since param7=today sfimage=arrow.down.right.and.arrow.up.left symbolize=false"
    fi
}

# Limits: one row, the window closest to its limit as its gauge, with how many
# more rows its submenu holds (`Claude 5h ████████▌░│░  86% +5`); the
# submenu: every window as usage_lines draws them, then swap. A single row
# (one window, or swap alone) is shown as it is.
section_limits() {
    [[ -n "$LIMITS_OUT" ]] || return 0
    OUT="$LIMITS_OUT"
    [[ $U_ROWS -gt 1 && $PICK_P -ge 0 ]] || return 0
    indent_out
    OUT="$PICK_TEXT +$((U_ROWS - 1)) | $PICK_PARAMS"$'\n'"$OUT"
}

# Stale: one row that names them (`Stale (3) · web.test, vite`), which opens
# `agents stale`; its submenu the processes, each as it has always read, then
# the two ways to reap:
#   Reap safe to stop (N)   one click, no question: `agents kill -y
#                           --if-safe` with exactly the listed trees flagged
#                           "safe to stop" (stale_safe), which is what `agents
#                           reap` takes without --all. Verdicts are taken
#                           again at the click: a listed tree that is now to
#                           "check first" (or gone) is skipped, and the answer
#                           says how many. Never one the menu did not list.
#   Reap all stale (M)…     only while some are not safe to stop: `agents reap
#                           --all` in your terminal, which prints every tree
#                           with its verdict and asks y/N.
section_stale() {
    [[ $n_stale -gt 0 ]] || return 0
    OUT+="$stale_menu"
    local params="param1=kill param2=-y param3=--notify param4=--if-safe" i=5 tk
    put "---"
    if [[ $n_stale_safe -gt 0 ]]; then
        for tk in $stale_safe; do params+=" param$i=$tk"; i=$((i + 1)); done
        put "Reap safe to stop ($n_stale_safe) | $ACT $params sfimage=trash"
    fi
    if [[ $n_stale_safe -lt $n_stale ]]; then
        put "Reap all stale ($n_stale)… | $VIEW param3=reap param4=--all sfimage=trash"
    fi
    indent_out
    list_fit "$stale_names" 40
    OUT="Stale ($n_stale)$REPLY | sfimage=xmark.bin $VIEW param3=stale symbolize=false"$'\n'"$OUT"
}

# Hogs: the same shape, `Hogs (2) · Messages, yes`, which opens `agents
# hogs`; a red memory chip while a memory hog in an agent tree is among them,
# a plain one when all it lists is memory held outside every agent tree.
section_hogs() {
    local look="sfimage=flame"
    [[ $n_hogs -gt 0 ]] || return 0
    [[ $n_hogs_quiet -lt $n_hogs ]] || look="sfimage=memorychip"
    [[ -z "$hog_mem" ]] || look="sfimage=memorychip $TINT_NEED"
    list_fit "$hog_names" 40
    put "Hogs ($n_hogs)$REPLY | $look $VIEW param3=hogs symbolize=false"
    indent "$hogs_menu"; OUT+="$REPLY"
}

# Machines: what the menu loaded the last time it was opened, as one row that
# says it (`Machines (3) · 1 dev server · 1 left behind`; `Dev servers (2)`
# with no other machine), in the warn tint while something is left behind or
# a machine does not answer. Its submenu: the dev servers and previews first,
# each a click from your browser (one on another machine through a forward
# `agents forward open` makes), then a line a machine with what it left
# behind, then the forwards open here (a dead one closes on a click; one
# where the link watcher found nothing answering lately still opens, with a
# Close item under it), Open the map, and when it was checked.
# Shown once there is something beyond this machine's own summary. Stopping
# and sweeping stay in `agents map`, which asks before it does either.
section_machines() {
    [[ -n "$map_at" ]] || return 0
    [[ $n_map_remote -gt 0 || $n_map_ports -gt 0 || $n_map_fwd -gt 0 ]] || return 0
    local m port cmd proj lport stale sum n line where look head sym lp rp st others=$n_map_remote noans=0
    if [[ $others -gt 0 ]]; then
        head="Machines ($others)" sym=desktopcomputer
        [[ $n_map_ports -eq 0 ]] || { head+=" · $n_map_ports dev server"; [[ $n_map_ports -eq 1 ]] || head+="s"; }
    elif [[ $n_map_ports -gt 0 ]]; then
        head="Dev servers ($n_map_ports)" sym=globe
    else
        head="Forwards ($n_map_fwd)" sym=arrow.left.arrow.right
    fi
    [[ $n_map_left -eq 0 ]] || head+=" · $n_map_left left behind"
    while IFS=$'\t' read -r m port cmd proj lport stale; do
        [[ -n "$m" ]] || continue
        cl "$proj"; line="$REPLY"; [[ "$line" != - && -n "$line" ]] || line="port"
        line+=" :$port"
        cl "$cmd"; [[ "$REPLY" == - || -z "$REPLY" ]] || line+=" · $REPLY"
        look="sfimage=globe"
        if [[ "$m" == local ]]; then
            where="href=http://localhost:$port"
        else
            line+=" · on $m"
            num "$lport" && line+=" · forwarded"
            where="$NOREF param1=forward param2=open param3=$m param4=$port"
        fi
        [[ "$stale" != stale ]] || { line+=" · left behind"; look="sfimage=globe $TINT_WARN"; }
        put "$line | $look $where symbolize=false"
    done <<<"$map_ports"
    while IFS=$'\t' read -r m sum; do
        [[ -n "$m" && "$m" != local ]] || continue
        sh60 "$sum"; line="$m · $REPLY"
        look="sfimage=desktopcomputer"
        case "$sum" in "no answer"*|"needs tuidev"*) look="sfimage=desktopcomputer.trianglebadge.exclamationmark $TINT_IDLE" ;; esac
        case "$sum" in "no answer"*) noans=$((noans + 1)) ;; esac
        put "$line | $look $TERM_OPEN param2=map param3=$m symbolize=false"
    done <<<"$map_mach"
    [[ $n_map_fwd -eq 0 ]] || put "Forwards open here ($n_map_fwd) | sfimage=arrow.left.arrow.right $VIEW param3=forward param4=ls"
    while IFS=$'\t' read -r lp m rp st; do
        [[ -n "$lp" ]] || continue
        if [[ "$st" == dead ]]; then put "--localhost:$lp → $m:$rp · dead | $ACT param1=forward param2=close param3=$lp sfimage=xmark.circle symbolize=false"
        elif [[ "$st" == unanswered ]]; then
            # The watcher's mark may be wrong by now: a click still opens it, and closing is its own item.
            put "--localhost:$lp → $m:$rp · nothing answers | href=http://localhost:$lp sfimage=arrow.left.arrow.right symbolize=false"
            put "--Close localhost:$lp | $ACT param1=forward param2=close param3=$lp sfimage=xmark.circle symbolize=false"
        else put "--localhost:$lp → $m:$rp | href=http://localhost:$lp sfimage=arrow.left.arrow.right symbolize=false"; fi
    done <<<"$map_fwd"
    [[ $n_map_fwd -eq 0 ]] || put "--Close every forward | $ACT param1=forward param2=close param3=--all sfimage=xmark.circle"
    now_s; n=$((NOW_S - map_at)); [[ $n -ge 0 ]] || n=0
    if [[ $n -lt 60 ]]; then REPLY="just now"; else agev "$n"; REPLY+=" ago"; fi
    put "---"
    put "Open the map: go, stop, sweep | $TERM_OPEN param2=map sfimage=map"
    put "Checked $REPLY · loads when this menu opens | size=11"
    indent_out
    [[ $noans -eq 0 ]] || head+=" · $noans not answering"
    look="sfimage=$sym"
    [[ $n_map_left -eq 0 && $noans -eq 0 ]] || look+=" $TINT_WARN"
    # The row itself opens the map, like the item in its submenu.
    OUT="$head | $look $TERM_OPEN param2=map symbolize=false"$'\n'"$OUT"
}

# now_s — the epoch in NOW_S, read once (bash 3.2 has no $EPOCHSECONDS).
now_s() { [[ -n "${NOW_S:-}" ]] || NOW_S="$(date +%s)"; }
# left_text SECS PREFIX — REPLY = "PREFIX<1m left" or "PREFIX2h5m left".
left_text() { if [[ $1 -lt 60 ]]; then REPLY="$2<1m left"; else agev "$1"; REPLY="$2$REPLY left"; fi; }
# ck MODE — REPLY = " checked=true" for the active keep-awake mode.
ck() { REPLY=""; [[ "$awake_mode" == "$1" ]] && REPLY=" checked=true"; return 0; }

# Awake: one row, the state; its submenu what changes it: End lid mode now…
# while lid mode is on, the choices (a check on the active one), Lid closed
# too…, and who holds the Mac awake. Sleep left disabled with nothing to
# restore it leads Needs you (section_needs, flat); here the row says so in
# red, and Restore lid sleep… leads its submenu.
section_awake() {
    local text sym=cup.and.saucer look
    case "$awake_mode" in
        off)    text="Awake: off" ;;
        agents) text="Awake: while agents run" ;;
        timed|lid) num "$awake_until" || awake_until=0
                now_s; left_text $((awake_until - NOW_S)) "Awake: "; text="$REPLY" ;;
        *)      text="Awake: on until turned off" ;;
    esac
    # Lid mode reads its time from the guard's record.
    if [[ "$lid_state" == on ]]; then
        num "$lid_until" || lid_until=0
        now_s; left_text $((lid_until - NOW_S)) "Awake: lid closed · "; text="$REPLY"; sym=laptopcomputer
    fi
    look="sfimage=$sym"
    [[ "$lid_state" != stale ]] || { text+=" · lid sleep disabled, nothing restores it"; look="sfimage=exclamationmark.triangle.fill $TINT_NEED"; }
    # The row opens who holds the Mac awake, like the last item of its submenu.
    put "$text | $look $VIEW param3=awake param4=status"
    if [[ "$lid_state" == stale ]]; then
        put "--Restore lid sleep… | $ACT param1=awake param2=restore param3=--notify sfimage=lock.open"
        put "-----"
    elif [[ "$lid_state" == on ]]; then
        put "--End lid mode now… | $ACT param1=awake param2=off param3=--notify sfimage=laptopcomputer.slash"
        put "-----"
    fi
    ck on; put "--Until turned off | $ACT param1=awake param2=on$REPLY"
    put "--For 1 hour | $ACT param1=awake param2=on param3=1h"
    put "--For 3 hours | $ACT param1=awake param2=on param3=3h"
    ck agents; put "--While agents run | $ACT param1=awake param2=agents$REPLY"
    # Lid mode (AGENTS_LID=0 hides it): disables lid sleep as root, time-boxed,
    # after a password dialog. Results come back as notifications (--notify):
    # a menu action has no terminal.
    if [[ "$BAR_LID" == 1 ]]; then
        put "--Lid closed too… | sfimage=laptopcomputer"
        num "$lid_max" || lid_max=28800
        [[ $lid_max -ge 3600 ]] && put "----For 1 hour | $ACT param1=awake param2=lid param3=1h param4=--notify"
        [[ $lid_max -ge 10800 ]] && put "----For 3 hours | $ACT param1=awake param2=lid param3=3h param4=--notify"
        [[ $lid_max -ge 28800 ]] && put "----For 8 hours | $ACT param1=awake param2=lid param3=8h param4=--notify"
        put "----Asks for your password; restores on timeout or low battery | size=11"
    fi
    ck off; put "--Off | $ACT param1=awake param2=off$REPLY"
    put "-----"
    put "--Who holds the Mac awake? | $TERM_OPEN param2=--hold param3=awake param4=status"
}

# System: one row, CPU, memory and thermal pressure, opening agents watch. A
# warning tints its symbol, and says so on the row; the rest is in its submenu:
# the load, the busiest processes (each opens Activity Monitor), battery and energy
# mode (opens System Settings › Battery, where Energy Mode lives), the Codex
# daemon, the memory guard and the fans.
section_system() {
    local used="" line look="sfimage=cpu" bolt="" keep s
    num "$memfree" && used=" · Mem $((100 - memfree))%"
    line="CPU ${cpu}%$used · Thermal $thermal_name"
    if num "$thermal" && [[ $thermal -ge 2 ]]; then look="sfimage=thermometer.medium $TINT_NEED"; fi
    case "$mempress" in
        warn)     line+=" · memory pressure"; look="sfimage=memorychip $TINT_WARN" ;;
        critical) line+=" · memory pressure critical"; look="sfimage=memorychip $TINT_NEED" ;;
    esac
    case "$mem_state" in
        stopped) line+=" · guard not running"; look="sfimage=shield.slash $TINT_WARN" ;;
        stalled) line+=" · guard stalled"; look="sfimage=shield.slash $TINT_WARN" ;;
    esac
    if [[ "$cool_state" == stale ]]; then line+=" · fan control stopped"; look="sfimage=fan $TINT_WARN"
    elif [[ "$cool_state" == on && "$cool_err" != - && "$cool_err" != old-daemon ]]; then line+=" · fan control failing"; look="sfimage=fan $TINT_WARN"; fi
    put "$line | $look $TERM_OPEN param2=watch"
    put "--Load $load/$cores | size=11"
    if [[ -n "$top_menu" ]]; then
        put "--Busiest processes | size=11"
        OUT+="$top_menu"
    fi
    put "-----"
    s=thermometer.medium
    if num "$batt"; then
        charging "$bstate" && bolt=" :bolt.fill:"
        battery_symbol "$batt" "$bstate"; s="$REPLY"
        put "--Battery ${batt}%$bolt · Energy $power | sfimage=$s $CALLBACK param1=battery-settings"
    else
        put "--Energy $power | sfimage=$s $CALLBACK param1=battery-settings"
    fi
    keep="$OUT"; OUT="$daemon_menu"
    section_memguard
    section_fans
    indent_out
    OUT="$keep$OUT"
}

# The memory guard: on (with the size it stops a runaway at), not running
# (with Start), stalled (with Restart), unknown (read inside a sandbox), or
# off; then its last incident, and the memory view.
section_memguard() {
    local line ago=""
    case "$mem_state" in
        on)      memv "${mem_stop:-0}"; line="Memory guard: on · stops agent runaways at $REPLY | sfimage=shield.lefthalf.filled $TERM_OPEN param2=--hold param3=mem" ;;
        stopped) line="Memory guard not running | sfimage=shield.slash $TINT_WARN $TERM_OPEN param2=--hold param3=mem" ;;
        stalled) line="Memory guard stalled: no look in three polls | sfimage=shield.slash $TINT_WARN $TERM_OPEN param2=--hold param3=mem" ;;
        unknown) line="Memory guard: unknown (the process table can't be read here) | sfimage=shield.lefthalf.filled $TINT_IDLE $TERM_OPEN param2=--hold param3=mem" ;;
        off)     line="Memory guard: off (AGENTS_MEM_GUARD) | sfimage=shield.slash $TINT_IDLE $TERM_OPEN param2=--hold param3=mem" ;;
        *)       line="Memory guard: not set up (agents mem guard) | sfimage=shield.slash $TINT_IDLE $TERM_OPEN param2=--hold param3=mem" ;;
    esac
    put "$line"
    case "$mem_state" in
        stopped) put "--Start it | $ACT param1=mem param2=restart sfimage=play.circle" ;;
        stalled) put "--Restart it | $ACT param1=mem param2=restart sfimage=arrow.clockwise" ;;
    esac
    if num "$mem_last" && [[ $mem_last -gt 0 ]]; then
        now_s; agev $((NOW_S - mem_last)); ago="$REPLY"
        cl "$mem_what"; line="$REPLY"
        [[ "$mem_proj" == - ]] || { cl "$mem_proj"; line+=" in $REPLY"; }
        num "$mem_fp" && { memv "$mem_fp"; line+=" · $REPLY"; }
        case "$mem_ev" in
            stop)     line="Stopped $line" ;;
            refused)  line="Could not stop $line" ;;
            grow)     line="Growing fast: $line" ;;
            pressure) line="Pressure critical, biggest: $line" ;;
            *)        line="Warned: $line" ;;
        esac
        put "--$line · $ago ago | symbolize=false size=11"
        # A size warning is the one thing a mute holds back: offered for the
        # program it named, unless a mute made since covers it already.
        if [[ "$mem_ev" == warn && -n "$mute_ok" && -z "$mem_muted" && "$mem_what" != - ]] && name_params 4 "$mem_what"; then
            line="$REPLY"; sh60 "$mem_what"
            put "--Mute warnings for $REPLY | $ACT param1=mem param2=mute param3=--notify $line sfimage=bell.slash symbolize=false"
        fi
    fi
    put "--Memory view (agents mem) | $TERM_OPEN param2=--hold param3=mem sfimage=memorychip"
}

# Fans (--pack cooling only): the speed, the SoC's temperature and the mode,
# with Cool, Balanced, Quiet, Max and Off. Changing the mode needs no password: the root
# daemon reads a file you can write, and clamps what it holds.
cool_ck() { REPLY=""; [[ "$cool_mode" == "$1" ]] && REPLY=" checked=true"; return 0; }
section_fans() {
    local line rpm="" r s m i=0 starting="" look="" failing=false
    case "$cool_state" in
        on) ;;
        stale) put "Fan control stopped (the daemon isn't running) | sfimage=fan $TINT_WARN $VIEW param3=cool param4=status"
               put "--Start it: sudo launchctl bootstrap system /Library/LaunchDaemons/dev.tuidev.fan.plist | size=11"
               put "--Its log: /var/log/tuidev-fan.log | size=11"
               return ;;
        *)  return ;;
    esac
    # The fastest fan stands for them all (a MacBook Pro's two run together).
    # One the daemon has just taken from rest reads 0 until it spins up: with
    # none turning yet, the line says starting and the speed asked for.
    IFS=, read -r -a r <<<"$cool_rpms"
    # agents sends no STARTING with an error; a row that did is read as none.
    s=()
    [[ "$cool_err" == - ]] && IFS=, read -r -a s <<<"$cool_start"
    for m in ${r[@]+"${r[@]}"}; do
        if num "${s[$i]:-}"; then [[ -z "$starting" || ${s[$i]} -gt $starting ]] && starting="${s[$i]}"
        elif num "$m"; then [[ -z "$rpm" || $m -gt $rpm ]] && rpm="$m"; fi
        i=$((i + 1))
    done
    if [[ -z "$rpm" && -n "$starting" ]]; then line="Fans starting (target $starting rpm)"
    else line="Fans ${rpm:-?} rpm"; fi
    num "$cool_soc" && line+=" · SoC ${cool_soc} °C"
    # The daemon's own error: the mode is set, and not applied. An older
    # daemon's error line is never read (old-daemon): nothing fails, a plain
    # row says how to rebuild it.
    [[ "$cool_err" != - && "$cool_err" != old-daemon ]] && failing=true
    local name
    case "$cool_mode" in
        cool|auto|quiet)
              name="$cool_mode"; [[ "$name" == auto ]] && name=balanced
              if [[ "$cool_ctl" == tuidev || $failing == true ]]; then line+=" · $name"; else line+=" · $name (macOS below ${cool_low} °C)"; fi ;;
        max)  line+=" · max" ;;
        off)  line+=" · macOS" ;;
    esac
    if [[ $failing == true ]]; then line+=" · not applied"; look=" $TINT_WARN"; fi
    put "$line | sfimage=fan$look $VIEW param3=cool param4=status"
    if [[ $failing == true ]]; then
        # Still tuidev's with an error: what failed is handing them back.
        if [[ "$cool_ctl" == tuidev ]]; then put "--The daemon can't hand the fans back to macOS | size=11"
        else put "--The daemon can't run the fans: macOS runs them | size=11"; fi
        cl "${cool_err:0:200}"
        put "--$REPLY | symbolize=false size=11"
    fi
    [[ "$cool_err" == old-daemon ]] && put "--Update the fan daemon (older than this tuidev): tuidev install --pack cooling | size=11"
    # checked=true is a parameter (after the |): SwiftBar draws the checkmark.
    cool_ck cool;  put "--Cool: palms first (from 55 °C) | $ACT param1=cool param2=cool param3=--notify$REPLY"
    cool_ck auto;  put "--Balanced (from 60 °C) | $ACT param1=cool param2=auto param3=--notify$REPLY"
    cool_ck quiet; put "--Quiet (from 70 °C) | $ACT param1=cool param2=quiet param3=--notify$REPLY"
    cool_ck max;   put "--Max: full speed | $ACT param1=cool param2=max param3=--notify$REPLY"
    cool_ck off;   put "--Off: macOS runs them | $ACT param1=cool param2=off param3=--notify$REPLY"
    put "--Fans follow the chip's temperature averaged over minutes, as your palms feel it | size=11"
    case "$cool_mode" in cool|auto|quiet) put "--Now: minimum at ${cool_low} °C, full speed at ${cool_high} °C | size=11" ;; esac
    put "-----"
    put "--Fan status | $TERM_OPEN param2=--hold param3=cool param4=status"
}

# sections_now — BAR_SECTIONS as sections today: the names before the triage still
# work (agents is running and parked, usage is limits, jobs is today), and a list
# of only those, the old default among them, reads as the new layout: Needs you
# held the finished sessions too, and Agents every session.
sections_now() {
    local s a out=" " names=" $BAR_SECTIONS " old=1 add
    case "$names" in *" review "*|*" running "*|*" parked "*|*" limits "*|*" today "*) old="" ;; esac
    for s in $BAR_SECTIONS; do
        add="$s"
        case "$s" in
            agents) add="running parked"
                    [[ -z "$old" || "$names" == *" needs "* ]] || add="needs review running parked" ;;
            usage)  add=limits ;;
            jobs)   add=today ;;
            needs)  [[ -z "$old" ]] || add="needs review" ;;
        esac
        for a in $add; do [[ "$out" == *" $a "* ]] || out+="$a "; done
    done
    REPLY="$out"
}

# --- Refreshes ---------------------------------------------------------------------
# What the next refresh needs, decided once the reading is in (the top of this
# file says how the plugin runs: event, idle, open).

BAR_FAST=10   # seconds between refreshes while something nothing reports on goes on
# bar_secs INTERVAL — REPLY: AGENTS_BAR_REFRESH's shape (10s, 1m, 2h, 1d) in
# seconds; 60 for anything else (lib/agents/bar.sh's _agents_bar_secs).
bar_secs() {
    local n="${1%[smhd]}"
    REPLY=60
    [[ "$1" =~ ^[1-9][0-9]{0,6}[smhd]$ ]] || return 0
    case "$1" in
        *s) REPLY="$n" ;;
        *m) REPLY=$((n * 60)) ;;
        *h) REPLY=$((n * 3600)) ;;
        *d) REPLY=$((n * 86400)) ;;
    esac
}
# bar_next_in TOOLS UNHOOKED ENDS_IN BACKSTOP — REPLY: in how many seconds this
# menu must refresh again, ahead of its timer; 0 when the timer does.
#   TOOLS     live commands (act tool rows): BAR_FAST, for their flags (long,
#             dup, stuck) and for the run ledger, which records a command
#             shorter than the minute between samples from these readings
#   UNHOOKED  working sessions nothing reports on (no hooks, not in a Herdr
#             pane: Codex, agy, grok): BAR_FAST, to see them finish
#   ENDS_IN   seconds until a keep-awake or lid countdown ends, -1 for none:
#             then (the title's cup goes with it), when that is within the
#             backstop (min(ENDS_IN + 1, BACKSTOP)); a later one is the timer's
#   BACKSTOP  the timer's interval in seconds: no fast refresh it already
#             matches is asked for. A hog's streak needs no more: it is read
#             every 30 s at best.
bar_next_in() {
    local n=0 e
    [[ $1 -eq 0 && $2 -eq 0 ]] || n=$BAR_FAST
    [[ $n -lt $4 ]] || n=0
    # A countdown ending within the backstop gets its own refresh, at its end
    # (the backstop's at the latest): the timer alone may come just before it.
    if [[ $3 -ge 0 && $3 -le $4 ]]; then
        e=$(($3 + 1)); [[ $e -ge 2 ]] || e=2
        [[ $e -le $4 ]] || e=$4
        [[ $n -gt 0 && $n -le $e ]] || n=$e
    fi
    REPLY=$n
}
# bar_schedule SECS — the next refresh in SECS: a detached sleep, then `agents
# bar poke`. One pending at a time (bar.next: DUE TOKEN): one due as soon
# stands; a later one is replaced, and its sleeper, finding another token,
# does nothing. Every descriptor is redirected, 3 too: SwiftBar's pipe must
# close when this run ends.
bar_schedule() {
    local due=$((NOW_S + $1)) cur="" tok="$((NOW_S + $1)).$$"
    [[ -d "$BAR_RUN" ]] || return 0
    [[ ! -r "$BAR_RUN/bar.next" ]] || read -r cur _ < "$BAR_RUN/bar.next"
    if [[ "$cur" =~ ^[0-9]+$ && $cur -ge $((NOW_S - 1)) && $cur -le $((due + 1)) ]]; then return 0; fi
    printf '%s %s\n' "$due" "$tok" > "$BAR_RUN/bar.next" 2>/dev/null || return 0
    ( trap '' HUP
      sleep "$1"
      t=""; read -r _ t < "$BAR_RUN/bar.next" 2>/dev/null
      [[ "$t" == "$tok" ]] || exit 0
      rm -f "$BAR_RUN/bar.next"
      exec "$AGENTS" bar poke ) </dev/null >/dev/null 2>&1 3>&- &
}

now_s
ends=-1
for v in awake lid; do
    case "$v" in
        awake) [[ "$awake_mode" == timed || "$awake_mode" == lid ]] || continue; t="$awake_until" ;;
        lid)   [[ "$lid_state" == on ]] || continue; t="$lid_until" ;;
    esac
    num "$t" && [[ $t -gt $NOW_S ]] || continue
    [[ $ends -ge 0 && $ends -le $((t - NOW_S)) ]] || ends=$((t - NOW_S))
done
bar_secs "$BAR_REFRESH"
bar_next_in "$n_tools" "$n_unhooked" "$ends" "$REPLY"; next="$REPLY"
# Only under SwiftBar (by hand or in a test, nothing is started or touched).
if [[ "${SWIFTBAR:-}" == 1 ]]; then
    bar_alive "$NOW_S"
    [[ $next -eq 0 ]] || bar_schedule "$next"
fi
# Build the limits rows once before the title so limit_max (and attention) uses
# each multi-model window's effective share (least-spent model), not one spent
# pool when another still has headroom.
LIMITS_OUT=""
if [[ -n "$usage_rows" || -n "$swap_pct" ]]; then
    OUT=""
    usage_lines
    LIMITS_OUT="$OUT"
    OUT=""
fi
[[ -n "$attention" || $limit_max -lt 95 ]] || attention="$HUE_WARN"

# Idle: nothing that changes on its own, so the next timed runs may print this
# output again (the idle fast path). Not with a session (a daemon is none), a
# live command, a run the ledger has open or a reading of one waiting for the
# sample, a stale process, a hog or a hot streak toward one, a machine warning
# in the title (a usage limit alone does not move while idle), an earlier
# refresh asked for, or keep-awake or lid sleep on (the cup and its countdown
# must go when it ends, not up to BAR_IDLE_MAX later).
# Memory held outside every agent tree (n_hogs_quiet) is not going on: its
# row waits, as it was read, like the rest of an idle menu.
f="${AGENTS_DATA_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tuidev/agents}/runs.state"
if [[ $n_agents -eq 0 && $n_tools -eq 0 && $n_stale -eq 0 && $n_hogs -eq $n_hogs_quiet && -z "$machine_attention" && $next -eq 0 \
      && $ends -lt 0 && "$awake_mode" == off && "$lid_state" == off \
      && ! -s "$f" && ! -s "$BAR_RUN/hog.state" ]]; then
    BAR_IDLE="$NOW_S"
    for f in "$BAR_RUN"/runs.feed/*; do [[ ! -e "$f" ]] || BAR_IDLE=""; break; done
fi
# Herdr's labels: Herdr's events keep them current, but a pane's title changes
# with no event; while an agent runs in Herdr, a sync at most every 30 s
# (`--throttle`; its stamp is read here first, so no process starts to decline).
if [[ "${SWIFTBAR:-}" == 1 && $n_in_herdr -gt 0 ]]; then
    t=""; [[ ! -r "$BAR_RUN/herdr-labels.stamp" ]] || read -r t < "$BAR_RUN/herdr-labels.stamp"
    if ! num "$t" || [[ $((NOW_S - t)) -ge 30 ]]; then
        ( trap '' HUP; exec "$AGENTS" herdr sync --throttle -q ) </dev/null >/dev/null 2>&1 3>&- &
    fi
fi

bar_title
# The guide opens in your terminal when tuidev is installed beside agents (its
# own copy of the docs, read with `tuidev docs`); else it is the page on
# GitHub, which needs no window.
# guide_item TOPIC [--welcome] — REPLY: the action that opens it.
guide_item() {
    if [[ -x "${AGENTS%/*}/tuidev" ]]; then REPLY="$TERM_OPEN param2=bar param3=guide param4=$1${2:+ param5=$2}"
    else REPLY="$NOREF param1=bar param2=guide param3=$1${2:+ param4=$2}"; fi
}
# The first run after an install (bar.welcome, which the monitoring pack
# leaves once): one row above everything, gone with the click that opens the
# guide (`agents bar guide --welcome` removes the mark and refreshes).
if [[ -e "$BAR_RUN/bar.welcome" ]]; then
    guide_item menu --welcome
    echo "---"
    echo "Welcome: start with the guide | sfimage=hand.wave $TINT_DONE $REPLY"
fi
sections_now
# Tell the next open whether to load the machines board (a file's presence:
# changed only when the setting is).
if [[ -n "$LAST" ]]; then
    if [[ "$REPLY" == *" machines "* ]]; then [[ ! -e "$LAST.nomap" ]] || rm -f "$LAST.nomap"
    else [[ -e "$LAST.nomap" ]] || : > "$LAST.nomap"; fi
fi
last_group=""
for section in $REPLY; do
    OUT=""
    case "$section" in
        needs|review|running|parked|limits|today|stale|hogs|machines|awake|system) "section_$section" ;;
    esac
    while [[ "$OUT" == *$'\n' ]]; do OUT="${OUT%$'\n'}"; done
    [[ -n "$OUT" ]] || continue
    # Four blocks, a separator between them: the sessions; limits and today;
    # what to keep an eye on; the machine itself. A section a user moved
    # elsewhere still joins its own block's neighbours only.
    case "$section" in
        needs|review|running|parked) group=sessions ;;
        limits|today) group=glance ;;
        stale|hogs|machines) group=watch ;;
        awake|system) group=machine ;;
        *) group="$section" ;;
    esac
    [[ "$group" == "$last_group" ]] || echo "---"
    last_group="$group"
    printf '%s\n' "$OUT"
done
echo "---"
# Herdr's phone app, from the hc row (nothing without herdr-core). A click
# opens a command that only reports or starts the core; the restart that fixes
# a core outside the desktop login is never run from here.
case "$hc_state" in
    core)
        echo "Phone: herdr-core is up | size=12 sfimage=iphone $TINT_IDLE $TERM_OPEN param2=--hold param3=hc symbolize=false" ;;
    up)
        if [[ $hc_n -gt 0 ]]; then v="Phone: $hc_n agent"; [[ $hc_n -eq 1 ]] || v+="s"; v+=" mirrored"
        else v="Phone: herdr-core is up, no agent panes"; fi
        echo "$v | size=12 sfimage=iphone $TINT_IDLE $TERM_OPEN param2=--hold param3=hc param4=mirror symbolize=false" ;;
    headless)
        echo "Phone: herdr-core runs outside your desktop login | size=12 sfimage=exclamationmark.triangle $TINT_WARN $VIEW param3=hc symbolize=false"
        echo "--Its agents cannot reach the Keychain (Claude Code says \"Not logged in\") | size=11"
        echo "--At the Mac's own terminal, not over SSH: | size=11"
        echo "--agents hc up --restart | sfimage=terminal symbolize=false"
        echo "--It ends the core's terminals, so it is not run from here | size=11" ;;
    down)
        echo "Phone: herdr-core is not running | size=12 sfimage=iphone $TINT_IDLE $TERM_OPEN param2=--hold param3=hc param4=up symbolize=false" ;;
esac
# Maintenance first in the footer: small and gray, everything in its submenu.
if [[ $n_maint -gt 0 ]]; then
    echo "Maintenance ($n_maint) | size=12 sfimage=wrench.and.screwdriver $TINT_IDLE"
    printf '%s' "$maint_menu"
fi
# Health, one small line: the installed tuidev and "all good", or the first
# thing that is not working, with the click that repairs it. The memory
# guard's state comes with its own row (memg); the rest are the health rows
# (the sampler, Claude Code's hooks, this plugin, SwiftBar at login). Each
# repair is a fixed command: restart the guard, `agents doctor --fix` or
# `agents bar fix` (tuidev update --configs) in your terminal. Nothing
# without a health row (an older agents): no claim it cannot back.
if [[ -n "$health_have" ]]; then
    v="tuidev${health_ver:+ $health_ver}" fix="" t=""
    case "$mem_state" in
        stopped) n_health=$((n_health + 1)); t="the memory guard is not running" ;;
        stalled) n_health=$((n_health + 1)); t="the memory guard has stalled" ;;
    esac
    if [[ -n "$t" ]]; then fix="$ACT param1=mem param2=restart" a="Restart the memory guard"
    elif [[ -n "$health_name" ]]; then
        cl "$health_text"; t="$REPLY"
        case "$health_name" in
            sampler) fix="$TERM_OPEN param2=--hold param3=doctor param4=--fix" a="Repair it (agents doctor --fix)" ;;
            *)       fix="$TERM_OPEN param2=--hold param3=bar param4=fix" a="Repair it (tuidev update --configs)" ;;
        esac
    fi
    if [[ -n "$t" ]]; then
        [[ $n_health -le 1 ]] || t+=" (+$((n_health - 1)) more)"
        echo "$v · $t | size=12 sfimage=exclamationmark.triangle $TINT_WARN $fix symbolize=false"
        echo "--$a | $fix sfimage=wrench.and.screwdriver"
        echo "--Check this install | $TERM_OPEN param2=--hold param3=bar param4=check sfimage=stethoscope"
    else
        case "$health_login" in
            on)  t=" · starts at login" ;;
            off) t=" · not started at login by tuidev" ;;
        esac
        echo "$v · all good$t | size=12 sfimage=checkmark.seal $TINT_IDLE $TERM_OPEN param2=--hold param3=bar param4=check symbolize=false"
    fi
fi
echo "Open agents watch | $TERM_OPEN param2=watch sfimage=rectangle.and.text.magnifyingglass"
echo "--Full table (agents ls) | $TERM_OPEN param2=--hold param3=ls sfimage=tablecells"
# Settings: a click opens agents.conf in your editor (`agents config --edit`
# writes a commented one first when there is none). Its submenu has the few
# switches people flip, each showing what is in effect and changing it through
# `agents config set`, which edits that one line of the file; --notify: a
# change that fails (a read-only file, the environment overriding it) says
# so in a notification, as the click has no terminal.
# sw LABEL KEY NOW — a switch for a 0/1 setting: checked at 1, a click flips it.
sw() {
    if [[ "$3" == 1 ]]; then echo "--$1 | $ACT param1=config param2=set param3=$2 param4=0 param5=--notify checked=true"
    else echo "--$1 | $ACT param1=config param2=set param3=$2 param4=1 param5=--notify"; fi
}
# guard_ck MODE — REPLY: the check mark of the memory guard's mode in effect.
guard_ck() { REPLY=""; [[ "$BAR_GUARD" == "$1" ]] && REPLY=" checked=true"; return 0; }
echo "Settings… | $NOREF param1=config param2=--edit sfimage=slider.horizontal.3"
if [[ -n "$health_have" ]]; then
    if [[ -n "$BAR_GUARD" ]]; then
        echo "--Memory guard | size=11"
        guard_ck kill; echo "--Stop runaway processes | $ACT param1=config param2=set param3=AGENTS_MEM_GUARD param4=kill param5=--notify$REPLY"
        guard_ck warn; echo "--Warn only | $ACT param1=config param2=set param3=AGENTS_MEM_GUARD param4=warn param5=--notify$REPLY"
        guard_ck off;  echo "--Off | $ACT param1=config param2=set param3=AGENTS_MEM_GUARD param4=off param5=--notify$REPLY"
        echo "-----"
    fi
    [[ -z "$BAR_DESKTOP" ]] || sw "Watch desktop apps (Codex, Antigravity)" AGENTS_DESKTOP "$BAR_DESKTOP"
    sw "Clean up leftovers automatically" AGENTS_AUTO_REAP "$BAR_AUTO"
    [[ -z "$BAR_LOGIN" ]] || sw "Start at login" AGENTS_BAR_LOGIN "$BAR_LOGIN"
    echo "-----"
fi
# The programs whose memory warnings are muted (`agents mem mute`), each with
# Unmute under it (mutes_menu). Nothing while none is muted.
if [[ -n "$mutes_menu" ]]; then
    echo "--Muted memory warnings | size=11"
    printf '%s' "$mutes_menu"
    echo "-----"
fi
echo "--Edit all settings… | $NOREF param1=config param2=--edit sfimage=square.and.pencil"
# Guide: what the menu's words mean, the guide itself, the cheatsheet, and
# the check of this install.
guide_item menu
echo "Guide | sfimage=book $REPLY"
# (These say the sections' names in lower case on purpose: a line that reads
# "Needs you", "To review" or "Maintenance" is a section's own, here and in
# the tests that look for one.)
echo "--What this menu shows | size=11"
echo "--A session needs you: it waits for your answer or a permission | symbolize=false"
echo "--A session is to review: it finished, and you have not looked yet | symbolize=false"
echo "--A session is running: it works; a flagged command takes its row | symbolize=false"
echo "--A session is parked: it finished a while ago, or idles; nothing to do | symbolize=false"
echo "--A maintenance line: an update is waiting; nothing urgent | symbolize=false"
echo "--Click a session to go to it; its submenu has the folder and actions | symbolize=false"
echo "-----"
guide_item menu;       echo "--Open the guide | $REPLY sfimage=book"
guide_item cheatsheet; echo "--Cheatsheet | $REPLY sfimage=keyboard"
echo "--Check this install | $TERM_OPEN param2=--hold param3=bar param4=check sfimage=stethoscope"
echo "Refresh | refresh=true sfimage=arrow.clockwise"
OUT_DONE=1
