#!/bin/bash

# ============================================================================
# notify.sh — one notification helper for agent hooks, on any host
# ============================================================================
# Called from Claude Code hooks (configs/claude/settings.json) and, opt-in,
# Codex's `notify` (configs/codex/config.toml). The channels:
#
#   1. herdr toast          inside a herdr pane (HERDR_ENV=1)
#   2. tmux status line     inside tmux ($TMUX)
#   3. macOS banner         terminal-notifier (clickable); osascript as a fallback
#   4. Linux desktop        notify-send, when installed
#   5. ntfy push            only when NTFY_URL is set (e.g. https://ntfy.sh/topic)
#   6. nothing              silent no-op
#
# 3 and 4 need a desktop session: without one (an SSH-only account on a
# Mac, a headless Linux box) they are skipped at once (no_desktop).
#
# The first of 1 and 2 that works shows it in the terminal. On a Mac the
# banner (3) shows it too, because a toast or a status line can't be seen
# from another app, unless the session is one you reach over ssh
# (is_remote) or, inside Herdr, you are at the Mac looking at the session's
# own pane (at_terminal: its terminal app in front, its pane Herdr's focused
# one): then the toast, with Herdr's own sound, is the one alert. tmux's
# status line is silent and brief, so tmux keeps the banner. Otherwise the
# first of 3 to 5 that works does. Pushing to a phone when nobody reacts is
# left to whatever escalates for you; ntfy (5) is for setups without one.
#
# The banner is terminal-notifier's. osascript's is the fallback, for when
# terminal-notifier is missing or failed and nothing else showed the
# notification: it belongs to Script Editor (a click opens that, not the
# session), can't be grouped or replaced, and piles up in Notification
# Center, so it never repeats a Herdr toast. tmux's status line is silent
# and brief, so tmux alone still gets it.
#
# Clicking the banner takes you to the session that asked. When this runs
# under a claude or codex process and the `agents` command is installed
# (the monitoring pack), `agents root-of` names that session as PID@START
# now (the hook is long gone by the click) and hands over the command a
# click runs, `agents jump PID@START`, built and quoted by agents itself:
# its Herdr pane, tmux pane, or Ghostty, iTerm, Terminal or Rex tab, refused if
# the pid has since been reused. The banner also brings that terminal app
# forward, and a newer notification from the same session replaces the
# older one. Without terminal-notifier the banner (when there is one) is
# osascript's, which a click can't take anywhere; without agents it is a
# plain banner.
#
# A terminal-notifier that is installed and fails (macOS has its
# notifications turned off, a broken install) would go unnoticed behind the
# fallback, so the failure is recorded for `tuidev check`: one line in
# run/notifier.fail under tuidev's state directory (TUIDEV_STATE_DIR, else
# ~/.config/tuidev; only when that directory already exists):
#   epoch status stderr stdout
# status: its exit status; stderr and stdout: the first line it wrote to
# each, control characters as spaces, at most 160 characters, "-" for none
# and for a line that repeats the notification's message. The next banner
# it posts removes the file, and so does finding no terminal-notifier; a
# timeout (124) leaves it as it is.
#
# With the monitoring pack (its data directory, AGENTS_DATA_DIR, already
# exists; this never creates it), each notification is logged for `agents
# report --view waits`, one line appended to notify.tsv there:
#   epoch session project kind channels banner_skipped
# session: the agent session's PID@START, "-" when agents knows none;
# project: the session's directory as agents names it (CLAUDE_PROJECT_DIR,
# else the working directory); kind: the subtitle (Permission, Idle…) or
# "-"; channels: those that showed it (herdr, tmux, banner, osascript,
# notify-send, ntfy) or none; banner_skipped: present (you were at the Mac,
# in front of the session), remote (a session reached over ssh) or nodesktop
# (this account has no desktop session), else "-".
# Never the message. AGENTS_HISTORY=0, in the environment or agents.conf,
# logs nothing; `agents sample` drops lines older than AGENTS_HISTORY_DAYS.
#
# A session that waits for a command of its own is not waiting for you.
# Claude Code sends its idle notification ("Claude is waiting for your
# input") a minute after every turn end, also when the turn ended with a
# background command the session started (the Bash tool's
# run_in_background) still running: Claude Code wakes the session by
# itself when that command ends, and the next turn end brings the
# notification that counts. So `notify.sh --turn-end`, from the Stop and
# StopFailure hooks, notes what the hook's JSON lists as in flight
# (background_tasks, type "shell"), one file per session,
# run/bgwait/SESSION_ID under tuidev's state directory (AGENTS_RUN_DIR,
# else TUIDEV_STATE_DIR/run; only when its parent already exists):
#   until turn_end        epochs: the idle notification is held back before
#                         `until`
#   task_id first_seen    one line per shell task, with the turn end that
#                         first found it in flight
# `until` is TUIDEV_NOTIFY_BG_WAIT seconds (600) after the youngest task
# was first seen, and at most 5 minutes after this turn end: a command
# that has run longer (a dev server) holds nothing back, and a note left by
# an earlier turn (a turn you interrupted runs no Stop hook) soon counts
# for nothing. A turn end with no shell task in flight, a last message that
# ends in a question, a failed turn (StopFailure), no jq or
# TUIDEV_NOTIFY_BG_WAIT=0 removes the note: the notification shows. An
# idle_prompt that arrives before `until` shows nothing and logs nothing
# then, and `agents hook wait-start` reads the same file and opens no wait
# for it (lib/agents/hooks.sh). It is held, not dropped: when `until` comes
# and the note is unchanged and the session's transcript has not grown (no
# command's end woke it: a dev server it started for you to look at never
# ends), the notification shows and the wait opens then (held_later).
# Permission prompts and questions are never held back.
#
# It never prints and always exits 0: hook stdout is parsed by the calling CLI,
# and a failed notification must not surface as a hook error. Every outside
# command it waits for is bounded by a timeout, with every process it starts.
#
# Usage:
#   notify.sh <title> <message> [subtitle] [sound]
#   notify.sh --turn-end      (a Stop or StopFailure hook's JSON on stdin)
#
# Under a Claude Code hook (CLAUDE_PROJECT_DIR is set), the hook's JSON on
# stdin replaces <message> with its own "message" when jq can read one, so
# the banner says what the session is waiting for. Any other caller's stdin
# is left alone.
#
# Examples:
#   notify.sh "Claude Code" "Task completed"
#   notify.sh "Claude Code" "Needs your approval" "Permission"
#   notify.sh "Build" "Tests passed" "CI" "Glass"
#
# Sounds (macOS only): Basso, Blow, Bottle, Frog, Funk, Glass, Hero, Morse,
#   Ping, Pop, Purr, Sosumi, Submarine, Tink
#
# Environment: TUIDEV_TERMINAL_NOTIFIER names the terminal-notifier to use
# (empty: none); it is otherwise Homebrew's, then the one on PATH.
# TUIDEV_NOTIFY_PRESENT_IDLE (seconds, default 120) is how long since the
# last key or mouse move you still count as at the Mac; 0 or
# TUIDEV_NOTIFY_BANNER=always shows the banner inside Herdr whether you are
# there or not. TUIDEV_NOTIFY_BG_WAIT (seconds, default 600) is how long
# after a background command was first seen running the idle notification
# is held back for it; 0 never holds one back.
#
# Each notification names the project its session works in, after the
# subtitle ("Permission in billing"): the name agents gives
# CLAUDE_PROJECT_DIR, else the working directory. TUIDEV_NOTIFY_PROJECT
# names another, and empty names none.
#
# Two agents settings, from the environment, else agents.conf (read here
# without the monitoring pack), silence a notification on every channel,
# and nothing is logged for it: AGENTS_NOTIFY_QUIET="22:00-07:00", the
# hours nothing is shown in, and AGENTS_NOTIFY_OFF, the kinds never shown
# (permission, idle, teammate, done, update: kind_of).
# ============================================================================

TITLE="${1:-}"
MESSAGE="${2:-}"
SUBTITLE="${3:-}"
SOUND="${4:-Glass}"

[[ "$TITLE" == --turn-end || ( -n "$TITLE" && -n "$MESSAGE" ) ]] || exit 0

have() { command -v "$1" >/dev/null 2>&1; }

# The subtitle as shown, with the project (name_project), and the message
# with that folded in, for channels that have no subtitle field.
SHOWN="" BODY=""

# with_timeout SECS CMD... — CMD (stdin from /dev/null), killed after SECS
# seconds with every process it started: 124 then. Job control gives CMD
# and the watcher a process group each, so the kill reaches grandchildren
# (which would hold a $( ) open) and the watcher's sleep goes when CMD ends
# first. lib/agents/util.sh's _agents_timeout is the same; this script
# stands alone (it runs without the monitoring pack).
with_timeout() {
    local secs="$1"; shift
    (
        # The subshell's own stderr is closed and CMD gets the caller's back
        # (fd 9): under load bash writes "child setpgid ...: Operation not
        # permitted" there, which would pass for something CMD said.
        exec 9>&2 2>/dev/null
        set +e -m
        "$@" </dev/null 2>&9 9>&- &
        pid=$!
        ( sleep "$secs"; kill -TERM -- "-$pid" ) >/dev/null 2>&1 9>&- &
        watcher=$!
        wait "$pid" 2>/dev/null; rc=$?
        kill -TERM -- "-$watcher" 2>/dev/null || [[ $rc -lt 128 ]] || rc=124
        # A watcher that has just fired may still be alive for that kill to
        # reach; CMD ended by SIGTERM (143) is the cut-off all the same.
        [[ $rc -ne 143 ]] || rc=124
        exit "$rc"
    )
}

# hook_read — a Claude Code hook's JSON on stdin, when there is one (read
# for at most 2 s) and jq can read it: HOOK_MESSAGE its "message", cut to
# 200 characters, HOOK_TYPE its notification_type and HOOK_SID its
# session_id (each "" when absent or not a plain name), HOOK_LOG its
# transcript_path ("" unless an absolute path of one line) and HOOK_INPUT
# the JSON itself.
HOOK_MESSAGE="" HOOK_TYPE="" HOOK_SID="" HOOK_LOG="" HOOK_INPUT=""
hook_read() {
    local input="" out rest
    [[ -n "${CLAUDE_PROJECT_DIR:-}" && ! -t 0 ]] && have jq || return 0
    IFS= read -r -d '' -t 2 input || true
    [[ "$input" == *'"message"'* || "$input" == *'"notification_type"'* ]] || return 0
    # Three marked lines, then the message: a blank value can't be lost.
    # shellcheck disable=SC2016  # jq's own $in
    out="$(with_timeout 2 jq -rn --arg in "$input" '$in | fromjson? | objects
        | "t:" + ((.notification_type | strings) // ""), "s:" + ((.session_id | strings) // ""),
          "p:" + ((.transcript_path | strings | select(test("^/[^\\n]{1,1024}$"))) // ""), (.message | strings)' 2>/dev/null)"
    [[ "$out" == t:*$'\n's:*$'\n'p:* ]] || return 0
    HOOK_INPUT="$input"
    HOOK_TYPE="${out%%$'\n'*}"; HOOK_TYPE="${HOOK_TYPE#t:}"
    rest="${out#*$'\n'}"
    HOOK_SID="${rest%%$'\n'*}"; HOOK_SID="${HOOK_SID#s:}"
    rest="${rest#*$'\n'}"
    HOOK_LOG="${rest%%$'\n'*}"; HOOK_LOG="${HOOK_LOG#p:}"
    [[ "$rest" != *$'\n'* ]] || { rest="${rest#*$'\n'}"; HOOK_MESSAGE="${rest:0:200}"; }
    [[ "$HOOK_TYPE" =~ ^[a-z_]{1,64}$ ]] || HOOK_TYPE=""
    [[ "$HOOK_SID" =~ ^[A-Za-z0-9_-]{1,128}$ ]] || HOOK_SID=""
}

# bgwait_file VAR SID — set VAR to the file that notes the background
# commands session SID waits for (see the top); false for an id unfit to
# name a file, or when the run directory's parent (tuidev's state
# directory) is not there.
bgwait_file() {
    local run="${AGENTS_RUN_DIR:-${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}/run}"
    [[ "$2" =~ ^[A-Za-z0-9_-]{1,128}$ && -d "${run%/*}" ]] || return 1
    printf -v "$1" '%s' "$run/bgwait/$2"
}

# bg_waiting SID — true while session SID waits for a background command of
# its own: its note's `until` (the first field) is still ahead.
bg_waiting() {
    local f upto="" now
    bgwait_file f "$1" && [[ -f "$f" ]] || return 1
    IFS=$'\t' read -r upto _ < "$f" 2>/dev/null
    now="$(date +%s)"
    [[ "$upto" =~ ^[0-9]{1,12}$ && "$now" =~ ^[0-9]+$ && $now -lt $upto ]]
}

# How long after a turn end its note still counts for the idle notification
# that follows it (Claude Code sends that one a minute later).
BG_TURN=300

# turn_end — `notify.sh --turn-end`: note the shell tasks the Stop hook's
# JSON on stdin lists as in flight, or remove the session's note (see the
# top). A task keeps the time it was first seen at, so one that outlasts
# TUIDEV_NOTIFY_BG_WAIT stops counting; payloads over 200 kB are not parsed.
turn_end() {
    local input="" sid f out ids="" id a b first now upto=0 old="" lines="" max="${TUIDEV_NOTIFY_BG_WAIT:-600}"
    [[ ! -t 0 ]] || return 0
    IFS= read -r -d '' -t 2 input || true
    [[ "$input" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]] || return 0
    sid="${BASH_REMATCH[1]}"
    bgwait_file f "$sid" || return 0
    if [[ "$max" =~ ^[0-9]{1,9}$ && $max -gt 0 && ${#input} -le 200000 && "$input" == *'"background_tasks"'*'{'* ]] && have jq; then
        # "ask" for a last message that ends in a question (nothing but
        # punctuation after its last "?"), else "wait"; then the shell tasks.
        # shellcheck disable=SC2016  # jq's own $in
        out="$(with_timeout 2 jq -rn --arg in "$input" '$in | fromjson? | objects
            | (if (((.last_assistant_message | strings) // "") | test("\\?[^\\p{L}\\p{N}]*$")) then "ask" else "wait" end),
              (.background_tasks | arrays | .[] | objects | select(.type == "shell") | .id | strings
               | select(test("^[A-Za-z0-9_-]{1,64}$")))' 2>/dev/null)"
        [[ "$out" != wait$'\n'* ]] || ids="${out#*$'\n'}"
    fi
    now="$(date +%s)"
    if [[ -z "$ids" || ! "$now" =~ ^[0-9]+$ ]]; then
        [[ ! -e "$f" ]] || rm -f "$f"
        return 0
    fi
    [[ ! -r "$f" ]] || old="$(< "$f")"
    while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        first="$now"
        while IFS=$'\t' read -r a b; do
            [[ "$a" != "$id" || ! "$b" =~ ^[0-9]{1,12}$ || $b -gt $now ]] || first="$b"
        done <<<"${old#*$'\n'}"
        [[ $((first + max)) -le $upto ]] || upto=$((first + max))
        lines+="$id"$'\t'"$first"$'\n'
    done <<<"$ids"
    [[ $upto -le $((now + BG_TURN)) ]] || upto=$((now + BG_TURN))
    umask 077
    mkdir -p "${f%/*}" || return 0
    # Notes of sessions long gone (none ends a turn for a day with one open).
    with_timeout 2 find "${f%/*}" -type f -mtime +1 -delete
    if ! { printf '%s\t%s\n%s' "$upto" "$now" "$lines" > "$f.$$" && mv -f "$f.$$" "$f"; }; then
        rm -f "$f.$$" "$f"
    fi
}

notify_herdr() {
    [[ "${HERDR_ENV:-}" == 1 ]] && have herdr || return 1
    with_timeout 3 herdr notification show "$TITLE" --body "$BODY"
}

notify_tmux() {
    [[ -n "${TMUX:-}" ]] && have tmux || return 1
    local text="[$TITLE] $BODY"
    # -l prints the text literally (tmux >= 3.4). Older tmux: escape `#` so a
    # message cannot expand formats such as #(command).
    with_timeout 2 tmux display-message -l "$text" || with_timeout 2 tmux display-message "${text//#/##}"
}

is_macos() { [[ "$(uname -s 2>/dev/null)" == Darwin ]]; }

# in_focused_pane — true when Herdr says the pane this session runs in
# (HERDR_PANE_ID, which Herdr sets in each pane and the hook inherits) is
# the focused one: `herdr pane get`, over its socket, bounded to a second
# (it takes 10-30 ms). Its "focused" is Herdr's own focus, one pane across
# every workspace and tab. False when the pane is unknown, Herdr can't
# answer or names another pane: the banner shows.
in_focused_pane() {
    local pane="${HERDR_PANE_ID:-}" out
    [[ "$pane" =~ ^[A-Za-z0-9:_-]+$ ]] || return 1
    out="$(with_timeout 1 herdr pane get "$pane" 2>/dev/null)" || return 1
    # JSON escapes every quote inside a string, so these match keys only.
    [[ "$out" =~ \"pane_id\"[[:space:]]*:[[:space:]]*\"$pane\" && "$out" =~ \"focused\"[[:space:]]*:[[:space:]]*true ]]
}

# at_terminal — true when you are at this Mac looking at the session's
# pane: the screen is unlocked, a key or the mouse moved within
# TUIDEV_NOTIFY_PRESENT_IDLE seconds, the app in front is the one that
# shows the session, as agents names it (a Herdr session no client shows,
# or one whose clients run in different apps, has none), and Herdr's
# focused pane is the session's (in_focused_pane): another pane or tab of
# the same Herdr is somewhere else. Asked once, at notify time, each probe
# bounded (they take about 10-30 ms): ioreg and lsappinfo need no
# permission prompt. A probe that fails or can't tell says no, so the
# banner shows as it always did.
at_terminal() {
    local idle="${TUIDEV_NOTIFY_PRESENT_IDLE:-120}" v front
    [[ "${TUIDEV_NOTIFY_BANNER:-}" != always && "$idle" =~ ^[0-9]+$ && $idle -gt 0 ]] || return 1
    have ioreg && have lsappinfo && session && [[ -n "$BUNDLE" && "$BUNDLE" != - ]] || return 1
    v="$(with_timeout 2 ioreg -n Root -d1 -k IOConsoleLocked | awk -F' = ' '/"IOConsoleLocked" = / { print $2; exit }')"
    [[ "$v" == No ]] || return 1
    v="$(with_timeout 2 ioreg -c IOHIDSystem -r -k HIDIdleTime | awk '/"HIDIdleTime" = / { print $NF; exit }')"
    [[ "$v" =~ ^[0-9]+$ ]] && (( v / 1000000000 < idle )) || return 1
    v="$(with_timeout 2 lsappinfo front)"
    [[ "$v" == ASN:* ]] || return 1
    front="$(with_timeout 2 lsappinfo info -only bundleid "$v" | sed -n 's/.*[bB]undle[iI][dD][a-zA-Z]*"*="\([^"]*\)".*/\1/p' | head -1)"
    [[ -n "$front" && "$front" == "$BUNDLE" ]] || return 1
    in_focused_pane
}

# terminal-notifier's path: Homebrew's before PATH's (an older Ruby gem of
# the same name can come first on PATH).
notifier() {
    local d
    if [[ -n "${TUIDEV_TERMINAL_NOTIFIER+set}" ]]; then
        [[ -x "$TUIDEV_TERMINAL_NOTIFIER" ]] && printf '%s\n' "$TUIDEV_TERMINAL_NOTIFIER"
        return 0
    fi
    for d in /opt/homebrew/bin /usr/local/bin; do
        [[ -x "$d/terminal-notifier" ]] && { printf '%s\n' "$d/terminal-notifier"; return 0; }
    done
    command -v terminal-notifier 2>/dev/null
    return 0
}

# The agents command (monitoring pack): on PATH, or where the pack puts it.
agents_cmd() {
    local a
    a="$(command -v agents 2>/dev/null)"
    [[ "$a" == /* ]] || a="$HOME/.local/bin/agents"
    [[ -x "$a" ]] && printf '%s\n' "$a"
}

# session — true when this runs under an agent session `agents root-of`
# knows (asked once): TOKEN is its PID@START, APP the terminal app that
# shows it, BUNDLE that app's id, CLICK the /bin/sh command a click runs to
# go there ("-" for any of the last three when unknown). agents builds and
# quotes CLICK (lib/agents/notify.sh): it is posted as is.
SESSION=""
session() {
    local agents out
    if [[ -z "$SESSION" ]]; then
        SESSION=none TOKEN="" APP="-" BUNDLE="-" CLICK="-"
        agents="$(agents_cmd)"
        if [[ -n "$agents" ]] && out="$(with_timeout 3 "$agents" root-of "$$" 2>/dev/null)"; then
            IFS=$'\t' read -r TOKEN APP BUNDLE CLICK <<<"$out"
            [[ -z "$TOKEN" ]] || SESSION=found
        fi
    fi
    [[ "$SESSION" == found ]]
}

# is_remote — true for a session reached over ssh, where the Mac's screen
# isn't the user's to look at. The environment says so first, but it can be
# stale: a tmux server started over ssh keeps SSH_CONNECTION in every pane
# after you attach to it at the Mac. So when agents finds the session in a
# terminal app here (itself, or its tmux or Herdr clients'), that live
# answer wins and the session is local.
is_remote() {
    [[ -n "${SSH_CONNECTION:-}${SSH_TTY:-}" ]] || return 1
    ! { session && [[ -n "$APP" && "$APP" != - ]]; }
}

# tn_text TEXT — TEXT as terminal-notifier shows it literally: it reads each
# option's value as a property list first, so one starting with [ ( { < or
# a quote gets a leading backslash (which it strips; its README, "Escaping"),
# and one starting with - a leading space (else it is read as an option).
# lib/agents/notify.sh's _agents_tn_text is the same.
tn_text() {
    case "$1" in
        \[*|\(*|\{*|\<*|\"*|\'*) printf '\\%s' "$1" ;;
        -*) printf ' %s' "$1" ;;
        *)  printf '%s' "$1" ;;
    esac
}

# notifier_state — the file a failed terminal-notifier is recorded in (see
# the top); false when tuidev's state directory is not there.
notifier_state() {
    local d="${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}"
    [[ -d "$d" ]] && printf '%s\n' "$d/run/notifier.fail"
}

# first_line VAR FILE — the first non-blank line among FILE's first 20, as
# one field in VAR ("-" for none).
first_line() {
    local l="" x n=0
    while (( n++ < 20 )) && { IFS= read -r x || [[ -n "$x" ]]; }; do
        [[ -z "${x//[[:space:]]/}" ]] || { l="$x"; break; }
    done 2>/dev/null < "$2"
    field "$1" "$l" 2000
}

# A banner a click can act on, when agents knows the session: the click
# runs agents' own CLICK command, never a title or a message (those reach
# terminal-notifier as argv). What terminal-notifier prints goes to two
# files next to the state file (never a pipe, which a process it left
# behind would hold open): a failure is recorded from them, a success
# clears the record, a timeout (124) does neither. Without a state
# directory nothing is kept.
notify_terminal_notifier() {
    local tn args state cap="" rc=0 err out now msg
    tn="$(notifier)"
    state="$(notifier_state)"
    if [[ -z "$tn" ]]; then
        [[ -z "$state" || ! -e "$state" ]] || rm -f "$state"
        return 1
    fi
    args=(-title "$(tn_text "$TITLE")" -message "$(tn_text "$MESSAGE")" -sound "$SOUND")
    [[ -z "$SHOWN" ]] || args+=(-subtitle "$(tn_text "$SHOWN")")
    if session && [[ -n "$CLICK" && "$CLICK" != - ]]; then
        args+=(-group "agents-$TOKEN" -execute "$CLICK")
        [[ -z "$BUNDLE" || "$BUNDLE" == - ]] || args+=(-activate "$BUNDLE")
    fi
    umask 077
    if [[ -n "$state" ]] && { [[ -d "${state%/*}" ]] || mkdir -p "${state%/*}"; } \
        && : > "$state.$$.out" && : > "$state.$$.err"; then
        cap="$state.$$"
    fi 2>/dev/null
    if [[ -z "$cap" ]]; then
        [[ -z "$state" ]] || rm -f "$state.$$.out" "$state.$$.err"
        with_timeout 5 "$tn" "${args[@]}"
        return
    fi
    with_timeout 5 "$tn" "${args[@]}" > "$cap.out" 2> "$cap.err" || rc=$?
    if [[ $rc -eq 0 ]]; then
        [[ ! -e "$state" ]] || rm -f "$state"
    elif [[ $rc -ne 124 ]]; then
        first_line err "$cap.err"
        first_line out "$cap.out"
        # Never the message: a line that repeats its start is dropped whole.
        field msg "$MESSAGE" 24
        [[ "$msg" == - || "$err" != *"$msg"* ]] || err=-
        [[ "$msg" == - || "$out" != *"$msg"* ]] || out=-
        now="$(date +%s)"
        [[ ! "$now" =~ ^[0-9]+$ ]] || printf '%s\t%s\t%s\t%s\n' "$now" "$rc" "${err:0:160}" "${out:0:160}" > "$state"
    fi
    rm -f "$cap.out" "$cap.err"
    return "$rc"
}

notify_osascript() {
    have osascript || return 1
    with_timeout 5 osascript -e 'on run argv' \
        -e 'display notification (item 2 of argv) with title (item 1 of argv) subtitle (item 3 of argv) sound name (item 4 of argv)' \
        -e 'end run' "$TITLE" "$MESSAGE" "$SHOWN" "$SOUND"
}

# terminal-notifier's banner, else osascript's: only when terminal-notifier
# is missing or failed. Not when the timeout cut it off (124): it has most
# likely posted, or sat on macOS's first "allow notifications?" prompt, and
# osascript would show the same banner a second time. And not when a Herdr
# toast already showed it: osascript's banner is Script Editor's (see the
# top), no use as a second alert.
notify_macos() {
    local rc=0
    notify_terminal_notifier || rc=$?
    if [[ $rc -eq 0 || $rc -eq 124 ]]; then used banner; return 0; fi
    [[ ",$CHANNELS," != *,herdr,* ]] || return 1
    notify_osascript && used osascript
}

# no_desktop — true when this account has no desktop session, so a banner
# has no screen to show on: on macOS launchd has no gui domain for it (an
# SSH-only login; the same test as lib/agents/util.sh's
# _agents_no_desktop_login), elsewhere neither DISPLAY nor WAYLAND_DISPLAY
# is set (a headless box, a session over ssh). terminal-notifier would wait
# out its timeout there and pass for a banner, and ntfy would never push.
# Asked once a run (NO_DESKTOP).
NO_DESKTOP=""
no_desktop() {
    local out
    if [[ -z "$NO_DESKTOP" ]]; then
        NO_DESKTOP=false
        if is_macos; then
            if have launchctl; then
                out="$(with_timeout 2 launchctl print "gui/${UID:-$(id -u)}" 2>&1 >/dev/null)" || true
                case "$out" in
                    *"Could not find domain"*|*"Domain does not support specified action"*) NO_DESKTOP=true ;;
                esac
            fi
        elif [[ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
            NO_DESKTOP=true
        fi
    fi
    [[ "$NO_DESKTOP" == true ]]
}

notify_linux_desktop() {
    have notify-send || return 1
    if no_desktop; then SKIPPED=nodesktop; return 1; fi
    with_timeout 5 notify-send --app-name="$TITLE" "$TITLE" "$BODY"
}

notify_ntfy() {
    [[ -n "${NTFY_URL:-}" ]] && have curl || return 1
    curl -fsS --max-time 5 -H "Title: $TITLE" --data-raw "$BODY" "$NTFY_URL"
}

# What main did, for the log: the channels that showed it (comma list) and
# why the banner was skipped (present, remote, nodesktop, or -). HELD: an idle
# notification held back for a session that waits for its own command;
# nothing is shown or logged now (held_later). LATE: this is that
# notification, shown after all.
# MUTED: the settings silence it (muted): nothing is shown on any channel and
# nothing is logged.
CHANNELS="" SKIPPED="-" HELD="" LATE="" MUTED=""
used() { CHANNELS="${CHANNELS:+$CHANNELS,}$1"; }

main() {
    local in_term=false in_herdr=false
    if [[ -z "$LATE" && "$HOOK_TYPE" == idle_prompt ]] && bg_waiting "$HOOK_SID"; then HELD=1; return 0; fi
    if muted; then MUTED=1; return 0; fi
    [[ -z "$HOOK_MESSAGE" ]] || MESSAGE="$HOOK_MESSAGE"
    name_project
    BODY="$MESSAGE"
    [[ -z "$SHOWN" ]] || BODY="$SHOWN: $MESSAGE"
    if notify_herdr; then in_term=true in_herdr=true; used herdr
    elif notify_tmux; then in_term=true; used tmux; fi
    if is_macos; then
        # Shown in the terminal: the banner is for when you can't see it.
        if [[ "$in_term" == true ]] && is_remote; then SKIPPED=remote; return 0; fi
        if [[ "$in_herdr" == true ]] && at_terminal; then SKIPPED=present; return 0; fi
        # No desktop session: no banner (and no wait for one); ntfy is next.
        if no_desktop; then SKIPPED=nodesktop
        else notify_macos && return 0; fi
    fi
    [[ "$in_term" != true ]] || return 0
    if notify_linux_desktop; then used notify-send; elif notify_ntfy; then used ntfy; fi
}

# field VAR TEXT [MAX] — TEXT as one tab-separated field in VAR (notify.tsv,
# the notifier's state file): control characters (tabs, newlines) as spaces,
# at most MAX characters (80), "-" when blank.
field() {
    local v="${2//[[:cntrl:]]/ }"
    v="${v:0:${3:-80}}"
    [[ -n "${v// /}" ]] || v=-
    printf -v "$1" '%s' "$v"
}

# project_of DIR — the name agents gives a session in DIR (lib/agents/awk/
# lib_proc.awk's projname): REPO/NAME for a worktree under
# REPO/.claude/worktrees/NAME, "~" for $HOME, else the directory's name;
# "-" for none.
project_of() {
    local d="$1" r w p
    case "$d" in
        "$HOME") p='~' ;;
        */.claude/worktrees/*)
            r="${d%%/.claude/worktrees/*}"; w="${d#*/.claude/worktrees/}"
            p="${r##*/}/${w%%/*}" ;;
        *)  d="${d%/}"; p="${d##*/}" ;;
    esac
    printf '%s' "${p:--}"
}

# conf_get VAR KEY SHAPE — set VAR to the agents setting KEY: the
# environment's, else the first KEY=value line of agents.conf whose value
# (quotes and a trailing comment taken off, as lib/agents/config.sh reads
# it; a quoted value may have a comment after it too) matches the extended
# regex SHAPE, else "".
conf_get() {
    local key="$2" line val conf="${AGENTS_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/agents.conf}"
    printf -v "$1" '%s' "${!key-}"
    [[ -z "${!key+set}" && -r "$conf" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ "$line" == "$key="* ]] || continue
        val="${line#*=}"
        case "$val" in
            \"*\") val="${val#\"}"; val="${val%\"}" ;;
            \'*\') val="${val#\'}"; val="${val%\'}" ;;
            *)     val="${val%%[[:space:]]#*}"; val="${val%"${val##*[![:space:]]}"}"
                   case "$val" in
                       \"*\") val="${val#\"}"; val="${val%\"}" ;;
                       \'*\') val="${val#\'}"; val="${val%\'}" ;;
                   esac ;;
        esac
        [[ "$val" =~ $3 ]] || continue
        printf -v "$1" '%s' "$val"
        return 0
    done < "$conf"
}

# history_on — false when AGENTS_HISTORY=0, from the environment, else
# agents.conf (where lib/agents/config.sh reads it).
history_on() {
    local v
    conf_get v AGENTS_HISTORY '^[01]?$'
    [[ "$v" != 0 ]]
}

# kind_of — the notification's kind, as AGENTS_NOTIFY_OFF names it: from the
# hook's own type when it gave one, else the subtitle the shipped hooks pass.
# A dialog a session asks you to answer counts as a permission prompt.
kind_of() {
    case "$HOOK_TYPE" in
        permission_prompt|elicitation_dialog) echo permission; return ;;
        idle_prompt) echo idle; return ;;
    esac
    case "$SUBTITLE" in
        Permission)    echo permission ;;
        Idle)          echo idle ;;
        "Agent Teams") echo teammate ;;
        Done)          echo "done" ;;
        Update)        echo update ;;
        *)             echo other ;;
    esac
}

# quiet_now WINDOW HHMM — true when the clock HHMM (four digits) is inside
# WINDOW, HH:MM-HH:MM: from its start up to, not at, its end, past midnight
# when the end is the earlier one (22:00-07:00). False for a window of no
# length and for anything that is not one. lib/agents/notify.sh's
# _agents_quiet_now is the same; this script stands alone.
quiet_now() {
    local a b n
    [[ "${2:-}" =~ ^([01][0-9]|2[0-3])[0-5][0-9]$ ]] || return 1
    n=$((10#$2))
    [[ "${1:-}" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])-([01][0-9]|2[0-3]):([0-5][0-9])$ ]] || return 1
    a=$((10#${BASH_REMATCH[1]}${BASH_REMATCH[2]})) b=$((10#${BASH_REMATCH[3]}${BASH_REMATCH[4]}))
    if [[ $a -lt $b ]]; then [[ $n -ge $a && $n -lt $b ]]
    elif [[ $a -gt $b ]]; then [[ $n -ge $a || $n -lt $b ]]
    else return 1; fi
}

# muted — true when the settings silence this notification: its kind is a
# word of AGENTS_NOTIFY_OFF, or the clock is inside AGENTS_NOTIFY_QUIET (the
# environment, else agents.conf). Nothing this script shows is one of the
# critical ones no setting silences: those are the memory guard's
# (lib/agents/notify.sh).
muted() {
    local off quiet
    conf_get off AGENTS_NOTIFY_OFF '^[a-z ]*$'
    case " $off " in *" $(kind_of) "*) return 0 ;; esac
    conf_get quiet AGENTS_NOTIFY_QUIET '^([0-9:-]+)?$'
    [[ -n "$quiet" ]] && quiet_now "$quiet" "$(date +%H%M)"
}

# name_project — SHOWN, the subtitle a channel shows: SUBTITLE and the
# project the session works in ("Permission in billing"), so two sessions'
# notifications can be told apart. The project is the name agents gives the
# session's directory (project_of; CLAUDE_PROJECT_DIR, else the working
# directory), or TUIDEV_NOTIFY_PROJECT when set: a name, or empty for none
# (a notification about the machine, not a project: tuidev's "update").
name_project() {
    local p
    if [[ -n "${TUIDEV_NOTIFY_PROJECT+set}" ]]; then p="$TUIDEV_NOTIFY_PROJECT"
    else p="$(project_of "${CLAUDE_PROJECT_DIR:-$PWD}")"; fi
    field p "$p" 60
    SHOWN="$SUBTITLE"
    [[ "$p" == - ]] || SHOWN="${SUBTITLE:+$SUBTITLE in }$p"
}

# log_notify — one line in the monitoring pack's notify.tsv (see the top),
# only when its data directory already exists and history is on.
log_notify() {
    local dir="${AGENTS_DATA_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tuidev/agents}"
    local now tok=- proj kind
    [[ -d "$dir" && -w "$dir" ]] && history_on || return 0
    now="$(date +%s)"
    [[ "$now" =~ ^[0-9]+$ ]] || return 0
    if session && [[ "$TOKEN" =~ ^[0-9]+@[A-Za-z0-9_:]+$ ]]; then tok="$TOKEN"; fi
    field proj "$(project_of "${CLAUDE_PROJECT_DIR:-$PWD}")"
    field kind "$SUBTITLE"
    umask 077
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$now" "$tok" "$proj" "$kind" "${CHANNELS:-none}" "$SKIPPED" >> "$dir/notify.tsv"
}

if [[ "$TITLE" == --turn-end ]]; then
    turn_end >/dev/null 2>&1
    exit 0
fi
hook_read 2>/dev/null
# held_later — the idle notification main held back, shown after all when
# its hold runs out and nothing happened since: the note is as it was (no
# turn end rewrote or removed it, so no command's end woke the session) and
# the session wrote nothing to its transcript (it is not in a turn that
# command's end started). A dev server never ends: its session has been
# waiting for you. The session is looked up now, while the hook still runs
# under it; the wait is a process group of its own that outlives the hook,
# one sleep long. With the monitoring pack, `agents hook wait-start` then
# opens the wait it did not open before (the same JSON, the session named).
held_later() {
    local f first="" now upto mark agents pre=5
    bgwait_file f "$HOOK_SID" && IFS= read -r first < "$f" 2>/dev/null || return 0
    upto="${first%%$'\t'*}"; now="$(date +%s)"
    [[ "$upto" =~ ^[0-9]{1,12}$ && "$now" =~ ^[0-9]+$ && $((upto - now)) -le 3600 ]] || return 0
    # The hold may have run out since main looked: then it is due at once.
    [[ $upto -ge $now ]] || upto="$now"
    session || true
    mark="$f.held.$$"
    [[ $((upto - now)) -gt 10 ]] || pre=0
    (
        set -m
        (
            trap '' HUP
            # What the hook's own end writes to the transcript is over by then.
            sleep "$pre" || exit 0
            umask 077; : > "$mark" || exit 0
            sleep "$((upto - now + 1 - pre))" || { rm -f "$mark"; exit 0; }
            now=""; IFS= read -r now < "$f" 2>/dev/null || true
            if [[ "$now" != "$first" || ( -n "$HOOK_LOG" && -e "$mark" && "$HOOK_LOG" -nt "$mark" ) ]]; then rm -f "$mark"; exit 0; fi
            rm -f "$mark"
            LATE=1
            main
            [[ -n "$MUTED" ]] || log_notify
            agents="$(agents_cmd)"
            if [[ -n "$agents" && "$TOKEN" =~ ^[0-9]+@[A-Za-z0-9_:]+$ ]]; then
                printf '%s' "$HOOK_INPUT" | "$agents" hook wait-start "--session=$TOKEN"
            fi
        ) </dev/null >/dev/null 2>&1 &
    ) >/dev/null 2>&1
}

main >/dev/null 2>&1 </dev/null
if [[ -n "$HELD" ]]; then held_later >/dev/null 2>&1 </dev/null
elif [[ -z "$MUTED" ]]; then log_notify >/dev/null 2>&1 </dev/null; fi
exit 0
