# shellcheck shell=bash
# lib/agents/where.sh — where a process lives, and going there.
#
# A session runs in a tmux pane, in a Herdr pane, over ssh or in a terminal
# app's window: the first of these up its ancestry (awk/lib_where.awk). tmux
# is asked once per run, with one list-panes, and only when its server's
# socket exists; everything else comes from the ps snapshot. agents_collect
# hands the pane map to agents_classify, which adds a "where" record per
# session (the menu's summaries show it).
#
# `agents jump` resolves the rest when you click, never on a refresh: which
# Herdr pane (the one its environment names, HERDR_PANE_ID; else by the
# Claude Code session id Herdr reports, else the pane
# whose processes include it, else, for a jump to a session whose id is
# known, the only agent of its kind in its directory), which tmux client,
# and which window or tab of the terminal app shows
# it (by tty, through the app's AppleScript: Ghostty 1.3 and later, iTerm2,
# Terminal; any other app is only brought forward). A terminal of Rex is
# found by the session and pane its environment names (REX_SESSION,
# REX_BLOCK): `rex focus` selects its tab and pane, and Rex's AppleScript
# shows that session. A session on another machine that is a host Rex knows
# (remote.sh's machine list) is found in Rex's own listing of that host's
# panes and shown the same way: Rex.app here shows it.
#
# Owns: the tmux pane map, a process's place, the session a notification
#   jumps to (`agents root-of`), `agents jump` and `agents peek`, the rex
#   command, and a Rex pane on another machine (found, shown, read).
# Uses: config.sh, util.sh (_agents_awk, _agents_timeout, _agents_token,
#   _AGENTS_TOKEN_RE), snapshot.sh (agents_snapshot, _agents_start,
#   agents_secs, _agents_pane_env, _agents_rex_env_raw,
#   _agents_rex_env_parse), activity.sh (_agents_session_of), terminal.sh
#   (agents_terminal: the app to bring forward when none is found), notify.sh
#   (_agents_notify, _agents_jump_command), remote.sh (_agents_ssh_mux: a
#   process's ancestors on another machine);
#   awk/lib_where.awk, awk/where.awk, awk/root.awk.
# Public: _agents_tmux_up, _agents_panes, agents_where, agents_root_of,
#   _agents_app_bundle, _agents_pid_token, _agents_rex_env, _agents_rex,
#   _agents_rex_remote_pane, _agents_rex_remote_show, _agents_rex_remote_peek,
#   agents_jump, agents_peek.

# _agents_tmux_up — true when a tmux server runs: the socket of the one this
# shell is in ($TMUX), or the default one, exists (no fork), and tmux is here.
# Never under the test harness (AGENTS_TESTING), whose fixture pids would
# meet this machine's panes: a test redefines it.
_agents_tmux_up() {
    [[ -z "${AGENTS_TESTING:-}" ]] || return 1
    local s="${TMUX:-}"
    s="${s%%,*}"
    [[ -n "$s" && -S "$s" ]] || s="${TMUX_TMPDIR:-/tmp}/tmux-$UID/default"
    [[ -S "$s" ]] && command -v tmux >/dev/null 2>&1
}

# _agents_panes — "pane_pid<TAB>session:window.pane<TAB>pane_id" for every
# tmux pane: the place people read, and the id (%N) tmux commands target (a
# place names another pane once windows are renumbered or a name repeats);
# nothing when no server runs (or it does not answer within a second).
_agents_panes() {
    _agents_tmux_up || return 0
    _agents_timeout 1 tmux list-panes -a -F '#{pane_pid}	#{session_name}:#{window_index}.#{pane_index}	#{pane_id}' 2>/dev/null
    return 0
}

# agents_where PID [SNAPSHOT [PANES]] — awk/where.awk's answer: first
# "HOW<TAB>PLACE<TAB>ROOT<TAB>KIND<TAB>TARGET" (HOW: tmux, herdr, ssh, app or
# -; ROOT the agent session PID is or runs under; TARGET the tmux pane's id),
# then the Herdr clients' "client
# PID APP" lines; nothing when PID is not running. The snapshot and the pane
# map are read when not given.
agents_where() {
    local snap="${2-}" panes="${3-}"
    [[ -n "$snap" ]] || snap="$(agents_snapshot)"
    [[ $# -ge 3 ]] || panes="$(_agents_panes)"
    printf '%s\n' "$snap" | AGENTS_PANES="$panes" AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc lib_where where" -v t="$1"
}

# _agents_pid_token VAR TOKEN USAGE — set VAR to the pid TOKEN names: PID, or
# PID@START refused when the pid now names another process. Prints USAGE (or
# the refusal) and fails otherwise.
_agents_pid_token() {
    local _now
    if [[ ! "${2:-}" =~ $_AGENTS_TOKEN_RE ]]; then echo "usage: $3" >&2; return 2; fi
    printf -v "$1" '%s' "${BASH_REMATCH[1]}"
    [[ -n "${BASH_REMATCH[3]}" ]] || return 0
    _now="$(_agents_start "${BASH_REMATCH[1]}")"
    [[ "$_now" == "${BASH_REMATCH[3]}" ]] && return 0
    echo "agents: pid ${BASH_REMATCH[1]} is gone or now names another process" >&2
    return 1
}

# _agents_app_name TERMINAL — the app agents_terminal's TERMINAL is.
_agents_app_name() {
    case "$1" in
        ghostty) echo Ghostty ;; iterm) echo iTerm ;; wezterm) echo WezTerm ;;
        kitty) echo kitty ;; *) echo Terminal ;;
    esac
}

# _agents_app_bundle APP — the bundle id of a terminal app agents jump can
# focus by tty (what a notification activates on a click); "-" for any other.
_agents_app_bundle() {
    case "$1" in
        Ghostty) echo com.mitchellh.ghostty ;; iTerm|iTerm2) echo com.googlecode.iterm2 ;;
        Terminal) echo com.apple.Terminal ;; Rex) echo com.superlogical.rex ;; *) echo - ;;
    esac
}

# agents_root_of PID [SNAPSHOT] — the agent session PID runs under, for a
# notification to jump to when clicked, as one line
#   PID@START<TAB>APP<TAB>BUNDLE<TAB>CLICK
# the outermost claude or codex process from PID up; the terminal app that
# shows it (awk/root.awk) and that app's bundle id; and CLICK, the /bin/sh
# command a click runs to jump there (_agents_jump_command, the one place it
# is built: notify.sh posts it as is). "-" for any of the last three when
# unknown. One ps, no tmux or Herdr call: a hook runs it every time it
# notifies. Nothing, and false, when PID runs under no agent.
agents_root_of() {
    local snap="${2-}" tok app click
    [[ "${1:-}" =~ ^[0-9]+$ ]] || { echo "usage: agents root-of PID" >&2; return 2; }
    [[ -n "$snap" ]] || snap="$(agents_snapshot)"
    IFS=$'\t' read -r tok app <<<"$(printf '%s\n' "$snap" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc lib_where root" -v t="$1")"
    _agents_token "$tok" || return 1
    click="$(_agents_jump_command "$tok")"
    printf '%s\t%s\t%s\t%s\n' "$tok" "${app:--}" "$(_agents_app_bundle "${app:--}")" "${click:--}"
}

# _agents_tty PID — the terminal PID runs on (/dev/ttys004), nothing when none.
_agents_tty() {
    local t
    t="$(LC_ALL=C ps -o tty= -p "$1" 2>/dev/null)"; t="${t//[[:space:]]/}"
    [[ -n "$t" && "$t" != \?* && "$t" != - ]] && printf '/dev/%s\n' "${t#/dev/}"
    return 0
}

# _agents_app_front APP — bring APP forward (macOS: open -a, which activates a
# running app and starts one that is not running). False where that can't be
# done.
_agents_app_front() {
    [[ -n "$1" && "$1" != - ]] || return 1
    [[ "${OSTYPE:-}" == darwin* ]] && command -v open >/dev/null 2>&1 || return 1
    open -a "$1" >/dev/null 2>&1
}

# _agents_term_focus APP [TTY] — bring forward the window and tab of APP that
# shows TTY (Ghostty 1.3+, iTerm2 and Terminal say which terminal has which
# tty), else just APP. False when not even that worked.
_agents_term_focus() {
    local app="$1" tty="${2:-}" script=""
    if [[ "$tty" == /dev/* ]] && command -v osascript >/dev/null 2>&1; then
        case "$app" in
            Ghostty) script='tell application "Ghostty"
                set ts to (every terminal whose tty is (item 1 of argv))
                if ts is {} then return "none"
                focus (item 1 of ts)
                activate
            end tell' ;;
            iTerm|iTerm2) script='tell application "iTerm"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is (item 1 of argv) then
                                select w
                                tell t to select
                                tell s to select
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end repeat
                return "none"
            end tell' ;;
            Terminal) script='tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is (item 1 of argv) then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
                return "none"
            end tell' ;;
        esac
        if [[ -n "$script" ]]; then
            [[ "$(_agents_timeout 3 osascript -e "on run argv
                $script
                return \"ok\"
            end run" "$tty" 2>/dev/null)" == ok ]] && return 0
        fi
    fi
    _agents_app_front "$app"
}

# _agents_rex_env PID — "SESSION<TAB>BLOCK<TAB>SERVER" for a process started
# in a Rex terminal: REX_SESSION, REX_BLOCK and REX_SERVER from its
# environment (snapshot.sh's _agents_rex_env_raw and _agents_rex_env_parse);
# nothing when it has no REX_SESSION. Never under the test harness
# (AGENTS_TESTING): a test redefines it.
_agents_rex_env() {
    [[ "${1:-}" =~ ^[0-9]+$ && -z "${AGENTS_TESTING:-}" ]] || return 0
    _agents_rex_env_raw "$1" | _agents_rex_env_parse | cut -f2-
    return 0
}

# _agents_rex — the rex command: on PATH (Rex puts it there in its own
# terminals), else where Rex.app keeps its server's (a menu or a clicked
# notification runs outside any of them). Nothing when there is none.
_agents_rex() {
    local r
    r="$(command -v rex 2>/dev/null)"
    [[ "$r" == /* ]] || r="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
    [[ -x "$r" ]] && printf '%s\n' "$r"
    return 0
}

# _agents_rex_show PID... — show the Rex session the first of PID... that
# runs in a Rex terminal (_agents_rex_env) lives in, and bring Rex forward
# (_agents_rex_show_at). False when none does.
_agents_rex_show() {
    local p sid="" blk srv
    for p in "$@"; do
        [[ "$p" =~ ^[0-9]+$ ]] || continue
        IFS=$'\t' read -r sid blk srv <<<"$(_agents_rex_env "$p")"
        [[ -z "$sid" ]] || break
    done
    [[ -n "$sid" ]] || return 1
    _agents_rex_show_at "$sid" "$blk" "$srv"
}

# _agents_rex_show_at SESSION BLOCK SERVER [remote] — show that Rex session
# and bring Rex forward. SERVER is what `rex -S` takes ("-": this machine's
# own server): a terminal's REX_SERVER, or, with remote, the label of a host
# Rex knows (a session that runs on another machine, which Rex.app shows
# here; each call is then given 5 s, not 2):
#   1. `rex focus`, which asks Rex's server for that pane and its tab (what
#      every app showing the session then shows); never starting a server;
#   2. Rex's AppleScript `show`, which brings Rex forward on that session
#      (the first time, macOS asks whether the caller may control Rex);
#   3. when that did not work, the app's "Go to Session" action through the
#      CLI, which Rex takes only with Remote Control on in its settings (for
#      a remote session: asked only of this Mac's own Rex among the apps
#      attached to that server, by the name its own server has for it).
# True when 2 showed it; else the caller brings Rex forward as any app.
_agents_rex_show_at() {
    local sid="$1" blk="${2:--}" srv="${3:--}" rem=false t=3 rex opts=(--autostart=false --timeout 2s) client label="" me=""
    [[ "$sid" =~ ^session:[A-Za-z0-9-]+$ ]] || return 1
    [[ "${4:-}" != remote ]] || { rem=true t=6; opts=(--autostart=false --timeout 5s); }
    rex="$(_agents_rex)"
    [[ -z "$srv" || "$srv" == - ]] || opts+=(-S "$srv")
    [[ -z "$rex" || -z "$blk" || "$blk" == - ]] || _agents_timeout "$t" "$rex" "${opts[@]}" focus -s "$sid" "$blk" >/dev/null 2>&1 || true
    # Rex's AppleScript: the session by its id as the server names it or
    # without its "session:", as a session object, else as the text its show
    # command looks up itself; then by its name, when one session on this Mac
    # (remote: one on another machine) has it.
    [[ -z "$rex" ]] || label="$(_agents_timeout "$t" "$rex" "${opts[@]}" session inspect "$sid" --json 2>/dev/null | jq -r '.label // empty' 2>/dev/null)"
    if command -v osascript >/dev/null 2>&1 && [[ "$(_agents_timeout 4 osascript -e 'on run argv
            tell application "Rex"
                set ss to (every session whose id contains (item 2 of argv))
                if (count of ss) is 1 then
                    show (item 1 of ss)
                    activate
                    return "ok id"
                end if
                if (item 3 of argv) is not "" then
                    set ss to (every session whose name is (item 3 of argv) and remote is '"$rem"')
                    if (count of ss) is 1 then
                        show (item 1 of ss)
                        activate
                        return "ok name"
                    end if
                end if
            end tell
            return "none"
        end run' "$sid" "${sid#session:}" "$label" 2>/dev/null)" == ok* ]]; then
        return 0
    fi
    [[ -n "$rex" ]] && command -v jq >/dev/null 2>&1 || return 1
    if [[ "$rem" == true ]]; then
        me="$(_agents_timeout 3 "$rex" --autostart=false --timeout 2s client ls --json 2>/dev/null \
            | jq -r '[.clients[]? | select(.info.kind == "app") | .info.label // empty][0] // empty' 2>/dev/null)"
        [[ -n "$me" ]] || return 1
    fi
    client="$(_agents_timeout "$t" "$rex" "${opts[@]}" client ls --json 2>/dev/null | jq -r --arg s "$sid" --arg me "$me" '
        [.clients[]? | select(.info.kind == "app") | select($me == "" or .info.label == $me)]
        | (map(select((.session_ids // []) | index($s) != null)) + .) | .[0].client_id // empty' 2>/dev/null)"
    [[ "$client" =~ ^client:[A-Za-z0-9-]+$ ]] || return 1
    _agents_timeout "$t" "$rex" "${opts[@]}" -C "$client" "do" session.select "session_id=$sid" >/dev/null 2>&1 || true
    return 1
}

# _agents_rex_remote_pane HOST TARGET PID — "SESSION<TAB>BLOCK": the pane, on
# the Rex host labelled HOST, that process PID over there runs in. From
# Rex's own listing, read-only and never starting a server: its sessions
# (`rex -S HOST ls`), each one's blocks (`block ls`), each block's shell and
# foreground process (`block call process`); at most 16 sessions and 64
# blocks, six calls at a time (each is a connection to that machine), 6 s a
# call, and no new batch once the sessions took 10 s or all of it 15 s (a
# slow server costs a wait, not a minute). The pane is the one whose foreground process or shell PID is; else,
# with a TARGET, the one an ancestor of PID is (that machine's `ps`, over
# ssh). Nothing when Rex there does not answer this rex (unreachable, or a
# server this rex is too old or too new for) or no pane of it holds PID.
# Asked when you go to a session or peek at it, never on a refresh.
_agents_rex_remote_pane() {
    local host="$1" target="${2:-}" pid="${3:-}" rex dir s b n=0 t0=$SECONDS opts blocks hit="" pids=() re=$'^session:[A-Za-z0-9-]+\tblock:[A-Za-z0-9-]+$'
    [[ -n "$host" && "$pid" =~ ^[1-9][0-9]{0,9}$ && $pid -gt 1 ]] && command -v jq >/dev/null 2>&1 || return 0
    rex="$(_agents_rex)"
    [[ -n "$rex" ]] || return 0
    opts=(--autostart=false --timeout 5s -S "$host")
    dir="$(mktemp -d "${TMPDIR:-/tmp}/agents-rex.XXXXXX")" || return 0
    while IFS= read -r s; do
        [[ "$s" =~ ^session:[A-Za-z0-9-]+$ ]] || continue
        n=$((n + 1)); [[ $n -le 16 ]] || break
        ( _agents_timeout 6 "$rex" "${opts[@]}" block ls -s "$s" --json 2>/dev/null \
            | jq -r --arg s "$s" '.blocks[]? | [$s, (.block_id // "-")] | @tsv' > "$dir/s.$n" 2>/dev/null ) </dev/null &
        pids+=($!)
        if [[ $((n % 6)) -eq 0 ]]; then wait "${pids[@]}"; pids=(); [[ $((SECONDS - t0)) -lt 10 ]] || break; fi
    done < <(_agents_timeout 6 "$rex" "${opts[@]}" ls --json 2>/dev/null | jq -r '.sessions[]?.session_id // empty' 2>/dev/null)
    [[ ${#pids[@]} -eq 0 ]] || wait "${pids[@]}"
    pids=() n=0
    while IFS=$'\t' read -r s b; do
        [[ "$b" =~ ^block:[A-Za-z0-9-]+$ ]] || continue
        n=$((n + 1)); [[ $n -le 64 ]] || break
        ( _agents_timeout 6 "$rex" "${opts[@]}" block call -s "$s" -b "$b" process 2>/dev/null \
            | jq -r --arg s "$s" --arg b "$b" '[$s, $b, (.foreground.pid // 0), (.child.pid // 0)] | @tsv' > "$dir/b.$n" 2>/dev/null ) </dev/null &
        pids+=($!)
        if [[ $((n % 6)) -eq 0 ]]; then wait "${pids[@]}"; pids=(); [[ $((SECONDS - t0)) -lt 15 ]] || break; fi
    done < <(cat "$dir"/s.* 2>/dev/null)
    [[ ${#pids[@]} -eq 0 ]] || wait "${pids[@]}"
    blocks="$(cat "$dir"/b.* 2>/dev/null)"
    rm -rf "$dir"
    [[ -n "$blocks" ]] || return 0
    hit="$(awk -F '\t' -v p="$pid" '$3 == p || $4 == p { print $1 "\t" $2; exit }' <<<"$blocks")"
    if [[ -z "$hit" && -n "$target" ]]; then
        # Its ancestors over there: only digits are read of what that machine says.
        hit="$({ printf '%s\n\n' "$blocks"; _agents_timeout 8 _agents_ssh_mux "$target" 'ps -A -o pid=,ppid=' 2>/dev/null; } | awk -v p="$pid" '
            !ps && NF == 0 { ps = 1; next }
            !ps { split($0, f, "\t"); if (f[4] + 0 > 1) at[f[4] + 0] = f[1] "\t" f[2]; if (f[3] + 0 > 1) at[f[3] + 0] = f[1] "\t" f[2]; next }
            $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { par[$1 + 0] = $2 + 0 }
            END { p += 0; for (i = 0; i < 64 && p > 1; i++) { if (p in at) { print at[p]; exit } if (!(p in par)) exit; p = par[p] } }')"
    fi
    [[ "$hit" =~ $re ]] && printf '%s\n' "$hit"
    return 0
}

# _agents_rex_remote_show HOST TARGET PID — go to that pane
# (_agents_rex_remote_pane) in Rex here: `rex -S HOST focus`, then the
# session shown by Rex.app, which is brought forward as any app when its
# AppleScript does not answer. Prints what it went to; false, with nothing
# done, when no pane was found.
_agents_rex_remote_show() {
    local pane
    pane="$(_agents_rex_remote_pane "$1" "$2" "$3")"
    [[ -n "$pane" ]] || return 1
    _agents_rex_show_at "${pane%%$'\t'*}" "${pane#*$'\t'}" "$1" remote || _agents_app_front Rex || true
    printf 'Rex %s on %s\n' "${pane%%$'\t'*}" "$1"
}

# _agents_rex_remote_peek HOST TARGET PID LINES — the last LINES lines of
# that pane (`rex -S HOST capture`), under a line saying whose they are;
# false when no pane was found or Rex did not hand it over.
_agents_rex_remote_peek() {
    local pane rex out
    pane="$(_agents_rex_remote_pane "$1" "$2" "$3")"
    rex="$(_agents_rex)"
    [[ -n "$pane" && -n "$rex" ]] || return 1
    out="$(_agents_timeout 8 "$rex" --autostart=false --timeout 5s -S "$1" capture -s "${pane%%$'\t'*}" -b "${pane#*$'\t'}" --trim 2>/dev/null | tail -n "$4")"
    [[ -n "$out" ]] || return 1
    printf '%s── Rex %s on %s · pid %s ──%s\n%s\n' "${C_DIM:-}" "${pane#*$'\t'}" "$1" "$3" "${C_0:-}" "$out"
}

# _agents_tmux_client — "PID<TAB>TTY" of the tmux client used last.
_agents_tmux_client() {
    _agents_timeout 1 tmux list-clients -F '#{client_activity} #{client_pid} #{client_tty}' 2>/dev/null \
        | sort -rn | awk 'NR == 1 && $2 ~ /^[0-9]+$/ { print $2 "\t" $3 }'
}

# _agents_herdr_pane ROOT KIND CWD SESSION [guess] — the id of the Herdr
# pane the agent ROOT runs in: the pane its environment names
# (HERDR_PANE_ID, _agents_pane_env), when Herdr lists it; else the agent
# Herdr reports with session id SESSION, else the pane whose processes
# include ROOT (herdr pane process-info, pane by pane); else, with guess and
# a SESSION (a jump: a wrong pane only costs a look), the only agent of KIND
# in CWD. Nothing when Herdr can't tell.
_agents_herdr_pane() {
    local root="$1" kind="$2" cwd="$3" sid="$4" guess="${5:-}" list pane="" p env=""
    command -v herdr >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 0
    list="$(_agents_timeout 2 herdr agent list 2>/dev/null | jq -r '.result.agents[]? |
        [(.pane_id // "-"), (.agent // "-"), (.cwd // "-"), (.agent_session.value // "-")] | map(tostring) | @tsv' 2>/dev/null)"
    [[ -n "$list" ]] || return 0
    [[ "$root" =~ ^[0-9]+$ ]] && env="$(_agents_pane_env "$root" | cut -f2)"
    [[ -z "$env" ]] || pane="$(awk -F '\t' -v e="$env" '$1 == e { print $1; exit }' <<< "$list")"
    [[ -n "$pane" || -z "$sid" || "$sid" == - ]] || pane="$(awk -F '\t' -v s="$sid" '$4 == s { print $1; exit }' <<< "$list")"
    if [[ -z "$pane" ]]; then
        while IFS=$'\t' read -r p _; do
            [[ "$p" =~ ^[A-Za-z0-9:_-]+$ ]] || continue
            if _agents_timeout 2 herdr pane process-info --pane "$p" 2>/dev/null \
                | jq -e --argjson r "$root" '.result.process_info | ([.shell_pid] + [.foreground_processes[]?.pid]) | index($r) != null' >/dev/null 2>&1; then
                pane="$p"; break
            fi
        done <<<"$list"
    fi
    if [[ -z "$pane" && "$guess" == guess && -n "$sid" && "$sid" != - ]]; then
        pane="$(printf '%s\n' "$list" | awk -F '\t' -v k="$kind" -v c="$cwd" '$2 == k && $3 == c { n++; m = $1 } END { if (n == 1) print m }')"
    fi
    [[ "$pane" =~ ^[A-Za-z0-9:_-]+$ ]] && printf '%s\n' "$pane"
    return 0
}

# _agents_herdr_target VAR PID ROOT KIND [guess] — set VAR to the Herdr pane
# of PID, whose agent session is ROOT (KIND): _agents_herdr_pane with its
# directory and, for Claude Code, the session id it recorded for ROOT.
_agents_herdr_target() {
    local _root="$3" _cwd _sid="" _age
    [[ "$_root" =~ ^[0-9]+$ ]] || _root="$2"
    _cwd="$(_agents_cwds "$_root" | cut -f2)"
    if [[ "$4" == claude ]]; then
        _age="$(agents_secs "$(LC_ALL=C ps -o etime= -p "$_root" 2>/dev/null | tr -d ' ')")"
        _sid="$(_agents_session_of "$_root" claude "$_age" | awk -F '\t' '$1 == "session" { print $2 }')"
    fi
    printf -v "$1" '%s' "$(_agents_herdr_pane "$_root" "$4" "${_cwd:--}" "$_sid" "${5:-}")"
}

# _agents_jump_to PID SNAPSHOT — go to PID's place (agents_jump); its outcome
# on stdout, false when there is nowhere to go.
_agents_jump_to() {
    local pid="$1" snap="$2" where how place root kind target client app="" tty="" pane
    where="$(agents_where "$pid" "$snap" "$(_agents_panes)")"
    IFS=$'\t' read -r how place root kind target <<<"${where%%$'\n'*}"
    case "$how" in
        tmux)
            [[ -n "$target" && "$target" != - ]] || target="$place"
            tmux select-window -t "$target" 2>/dev/null; tmux select-pane -t "$target" 2>/dev/null
            tmux switch-client -t "$target" 2>/dev/null
            IFS=$'\t' read -r client tty <<<"$(_agents_tmux_client)"
            [[ -z "$client" ]] || app="$(agents_where "$client" "$snap" "" | awk -F '\t' 'NR == 1 && $1 == "app" { print $2 }')"
            echo "tmux pane $place" ;;
        herdr)
            # The pane: by the session Herdr reports (the agent's), else its
            # processes, else (a guess) its directory.
            _agents_herdr_target pane "$pid" "$root" "$kind" guess
            [[ -z "$pane" ]] || _agents_timeout 2 herdr agent focus "$pane" >/dev/null 2>&1 || pane=""
            # The terminal a Herdr client runs in.
            IFS=$'\t' read -r _ client app <<<"$(awk -F '\t' '$1 == "client" { print; exit }' <<< "$where")"
            [[ -z "$client" ]] || tty="$(_agents_tty "$client")"
            if [[ -n "$pane" ]]; then echo "Herdr pane $pane"; else echo "Herdr (its pane not found)"; fi ;;
        app)
            app="$place"; tty="$(_agents_tty "$pid")"
            [[ -n "$tty" || ! "$root" =~ ^[0-9]+$ ]] || tty="$(_agents_tty "$root")"
            echo "$place" ;;
        ssh) echo "pid $pid runs in an ssh session: nothing to bring forward here"; return 1 ;;
        "")  echo "pid $pid is not running"; return 1 ;;
        *)   echo "pid $pid runs in no terminal agents can find"; return 1 ;;
    esac
    [[ -n "$app" && "$app" != - ]] || app="$(_agents_app_name "$(agents_terminal)")"
    # Rex: the session and pane of PID (or of the tmux or Herdr client that
    # shows it), which no tty names.
    [[ "$app" != Rex ]] || ! _agents_rex_show "${client:-$pid}" "$root" || return 0
    _agents_term_focus "$app" "$tty" || true
}

# agents_jump [--notify] (--app Codex|Antigravity|Claude | PID[@START]) — go
# to where PID runs, so you can answer it: its Herdr pane or tmux pane
# (focused), then the window or tab of the terminal app that shows it (in Rex:
# its session, tab and pane); else that app. With --app APP, bring that desktop app forward. With --notify (the menu,
# which has no terminal) a failure is a notification.
agents_jump() {
    local notify="" app="" want_app="" a token="" pid snap msg rc=0
    for a in "$@"; do
        if [[ -n "$want_app" ]]; then app="$a"; want_app=""; continue; fi
        case "$a" in
            --notify) notify=1 ;;
            --app)    want_app=1 ;;
            -*)       echo "agents jump: unknown option $a (agents jump --help)" >&2; return 2 ;;
            *)        [[ -z "$token" ]] || { _agents_no_args "agents jump" "$a"; return; }
                      token="$a" ;;
        esac
    done
    if [[ -n "$want_app" || ( -n "$app" && -n "$token" ) ]]; then
        echo "usage: agents jump [--notify] (--app Codex|Antigravity|Claude | PID[@START])" >&2; return 2
    fi
    if [[ -n "$app" ]]; then
        case "$app" in
            Codex|Antigravity|Claude) ;;
            *) echo "agents: unknown desktop app '$app' (expected Codex, Antigravity or Claude)" >&2; return 2 ;;
        esac
        if _agents_app_front "$app"; then
            echo "$app"
            return 0
        fi
        msg="could not open $app"
        echo "agents: $msg" >&2
        [[ -z "$notify" ]] || AGENTS_NOTIFY=true _agents_notify "$msg"
        return 1
    fi
    _agents_pid_token pid "$token" "agents jump [--notify] (--app Codex|Antigravity|Claude | PID[@START])" || return
    snap="$(agents_snapshot)"
    msg="$(_agents_jump_to "$pid" "$snap")" || rc=1
    if [[ $rc -eq 0 ]]; then echo "pid $pid: $msg"; else echo "agents: $msg" >&2; fi
    [[ -z "$notify" || $rc -eq 0 ]] || AGENTS_NOTIFY=true _agents_notify "$msg"
    return "$rc"
}

# agents_peek PID[@START] [LINES] — the last LINES (default 40, at most 2000)
# lines of the tmux pane PID runs in, or of its Herdr pane (herdr pane read),
# as plain text.
agents_peek() {
    local pid lines="${2:-40}" how place root kind target pane
    [[ $# -le 2 ]] || { _agents_no_args "agents peek" "${@:3}"; return; }
    _agents_pid_token pid "${1:-}" "agents peek PID[@START] [LINES]" || return
    [[ "$lines" =~ ^[1-9][0-9]{0,3}$ && $lines -le 2000 ]] || { echo "usage: agents peek PID[@START] [LINES] (1 to 2000)" >&2; return 2; }
    IFS=$'\t' read -r how place root kind target <<<"$(agents_where "$pid" | head -1)"
    case "$how" in
        tmux)  [[ -n "$target" && "$target" != - ]] || target="$place"
               printf '%s── tmux %s · pid %s ──%s\n' "$C_DIM" "$place" "$pid" "$C_0"
               tmux capture-pane -p -J -S "-$lines" -t "$target" ;;
        herdr) _agents_herdr_target pane "$pid" "$root" "$kind"   # never a guess: it prints what it reads
               [[ -n "$pane" ]] || { echo "agents: pid $pid runs in Herdr, but its pane was not found" >&2; return 1; }
               printf '%s── Herdr %s · pid %s ──%s\n' "$C_DIM" "$pane" "$pid" "$C_0"
               _agents_timeout 3 herdr pane read "$pane" --lines "$lines" --format text 2>/dev/null ;;
        "")    echo "agents: pid $pid is not running" >&2; return 1 ;;
        *)     echo "agents: pid $pid is not in a tmux or Herdr pane${place:+ (it runs in ${place/#-/a terminal})}: nothing to peek at" >&2; return 1 ;;
    esac
}
