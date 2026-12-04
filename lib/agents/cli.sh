# shellcheck shell=bash
# lib/agents/cli.sh — the `agents` command line.
#
# Owns: agents_main (options and the subcommand table), `agents cwd`, and
#   the terminal width.
# Uses: every other module.
# Public: agents_main, agents_token_cwd.

# agents_token_cwd PID@START — the working directory of exactly that process
# (refused when the pid is gone or now names another process). The menu
# passes only such tokens, never a path: paths are resolved here, at click time.
agents_token_cwd() {
    local pid start now c
    if [[ "${1:-}" =~ ^(codex|agy):[A-Za-z0-9_-]{1,64}$ ]]; then
        _agents_desktop_cwd "$1"
        return
    fi
    if [[ $# -ne 1 ]] || ! _agents_token "$1"; then echo "usage: agents cwd PID@START" >&2; return 2; fi
    pid="${BASH_REMATCH[1]}" start="${BASH_REMATCH[3]}"
    now="$(_agents_start "$pid")"
    [[ -n "$now" && "$now" == "$start" ]] || { echo "agents: pid $pid is gone or now names another process" >&2; return 1; }
    c="$(_agents_cwds "$pid" | cut -f2)"
    [[ "$c" == /* ]] || { echo "agents: no working directory for pid $pid" >&2; return 1; }
    printf '%s\n' "$c"
}

# _agents_term_cols — the terminal's width, 120 when there is none. Inside
# $( ) with stderr silenced, `tput cols` sees no terminal and answers 80.
_agents_term_cols() {
    local size
    size="$(stty size 2>/dev/null </dev/tty)"
    if [[ "$size" =~ ^[0-9]+\ ([0-9]+)$ && "${BASH_REMATCH[1]}" -gt 0 ]]; then echo "${BASH_REMATCH[1]}"; else echo 120; fi
}

# _agents_help_asked CMD [ARG...] — true when CMD's arguments ask for its
# help: -h or --help before any "--". For a command that runs another one
# (hc run, hc auto, open-term) or takes any text (config set), only as the
# word right after it: what follows is that command's or the value's own.
_agents_help_asked() {
    local cmd="$1" a
    shift
    case "$cmd" in
        _*)        return 1 ;;
        open-term) set -- "${1:-}" ;;
        hc)        case "${1:-}" in run|auto|_mirror) set -- "${2:-}" ;; esac ;;
        config)    [[ "${1:-}" != set ]] || set -- "${2:-}" ;;
    esac
    for a in "$@"; do
        case "$a" in
            -h|--help) return 0 ;;
            --)        return 1 ;;
        esac
    done
    return 1
}

# agents_main [COMMAND [ARGS...]] — the `agents` command. The run's options
# (AGENTS_DRY_RUN, AGENTS_YES…) and AGENTS_WIDTH are globals the other
# modules read. Every command takes --help (its part of agents --help), and
# an option or argument it does not take is exit 2 with one line.
# shellcheck disable=SC2034
agents_main() {
    local cmd="${1:-triage}"
    [[ $# -gt 0 ]] && shift
    if _agents_help_asked "$cmd" "$@"; then
        agents_usage_cmd "$cmd"
        return
    fi
    # In front of every agent typed in a Herdr pane: no colors or width to set.
    if [[ "$cmd" == hc && "${1:-}" == auto ]]; then
        shift
        agents_hc_auto "$@"
        return
    fi
    AGENTS_DRY_RUN=false AGENTS_YES=false AGENTS_CONFIRM_GUI=false AGENTS_NOTIFY=false AGENTS_STUCK=false
    AGENTS_AUTO=false AGENTS_THROTTLE=false AGENTS_ALL=false AGENTS_IF_SAFE=false
    _agents_colors
    if [[ -t 1 ]]; then AGENTS_WIDTH="${COLUMNS:-$(_agents_term_cols)}"; else AGENTS_WIDTH=160; fi
    case "$cmd" in
        kill|reap|term)
            # As root every process is "yours": refuse rather than guess.
            if _agents_is_root; then
                echo "agents: refusing to $cmd as root; run it as yourself" >&2
                return 2
            fi
            local args=() a
            for a in "$@"; do
                case "$a" in
                    -n|--dry-run)  AGENTS_DRY_RUN=true ;;
                    -y|--yes)      AGENTS_YES=true ;;
                    --confirm-gui) AGENTS_CONFIRM_GUI=true ;;
                    --notify)      AGENTS_NOTIFY=true ;;
                    --if-safe)     [[ "$cmd" == kill ]] || { echo "agents: --if-safe is a kill option" >&2; return 2; }
                                   AGENTS_IF_SAFE=true ;;
                    --stuck)       [[ "$cmd" == reap ]] || { echo "agents: --stuck is a reap option" >&2; return 2; }
                                   AGENTS_STUCK=true ;;
                    --auto|--throttle|--all)
                                   [[ "$cmd" == reap ]] || { echo "agents: $a is a reap option" >&2; return 2; }
                                   case "$a" in
                                       --auto) AGENTS_AUTO=true ;;
                                       --all)  AGENTS_ALL=true ;;
                                       *)      AGENTS_THROTTLE=true ;;
                                   esac ;;
                    -*)            echo "agents $cmd: unknown option $a (agents $cmd --help)" >&2; return 2 ;;
                    *)             args+=("$a") ;;
                esac
            done
            set -- ${args[@]+"${args[@]}"}
            # Auto-reap keeps its own rules: --all never widens it.
            if [[ "$AGENTS_AUTO" == true && "$AGENTS_ALL" == true ]]; then
                echo "agents: --all and --auto do not go together (auto-reap stops only what is safe for it)" >&2
                return 2
            fi
            ;;
    esac
    # A view that cannot read the process table says so (agents_collect) and
    # fails: an empty list would read as "nothing to see".
    local r
    case "$cmd" in
        triage)   _agents_no_args agents "$@" || return
                  agents_triage ;;
        ls|list)  _agents_no_args "agents $cmd" "$@" || return
                  _agents_awake_prime; r="$(agents_collect)" || return 1
                  printf '%s\n' "$r" | agents_render "agents stale hogs quiet"; echo; _agents_footer "$r" ;;
        ps)       [[ $# -le 1 ]] && [[ -z "${1:-}" || "$1" =~ ^[0-9]+$ ]] || { echo "usage: agents ps [PID]" >&2; return 2; }
                  r="$(agents_collect)" || return 1
                  printf '%s\n' "$r" | AGENTS_FOCUS="${1:-}" agents_render "agents detail" ;;
        stale|hogs)
                  _agents_no_args "agents $cmd" "$@" || return
                  r="$(agents_collect)" || return 1
                  printf '%s\n' "$r" | agents_render "$cmd" ;;
        watch)    agents_watch "$@" ;;
        kill)     [[ $# -gt 0 ]] || { echo "usage: agents kill [-n] [-y] PID..." >&2; return 2; }
                  if [[ "$AGENTS_IF_SAFE" == true ]]; then agents_reap_listed "$@"; return; fi
                  _AGENTS_EV_KIND="kill" agents_kill_tokens true "$@" ;;
        term)     [[ $# -gt 0 ]] || { echo "usage: agents term [-n] [-y] PID..." >&2; return 2; }
                  _AGENTS_EV_KIND="kill" agents_kill_tokens false "$@" ;;
        reap)     _agents_no_args "agents reap" "$@" || return
                  agents_reap ;;
        awake)    local aw=() a
                  for a in "$@"; do if [[ "$a" == --notify ]]; then AGENTS_NOTIFY=true; else aw+=("$a"); fi; done
                  agents_awake ${aw[@]+"${aw[@]}"} ;;
        cool)     agents_cool "$@" ;;
        mem)      agents_mem "$@" ;;
        map)      agents_map "$@" ;;
        board)    agents_board "$@" ;;
        ports)    agents_ports "$@" ;;
        forward)  agents_forward "$@" ;;
        link)     agents_link "$@" ;;
        push)     agents_push "$@" ;;
        open)     agents_remote_open "$@" ;;
        herdr)    agents_herdr "$@" ;;
        hc)       agents_hc "$@" ;;
        bar)      agents_bar "$@" ;;
        thermal)  _agents_no_args "agents thermal" "$@" || return
                  local lvl; lvl="$(agents_thermal_level)"
                  echo "thermal pressure: $(agents_thermal_name "${lvl:--}")${lvl:+ ($lvl)}"
                  echo "energy mode: $(agents_powermode)" ;;
        json)     _agents_no_args "agents json" "$@" || return
                  _agents_awake_prime; r="$(agents_collect)" || return 1
                  _agents_with_needs "$r" | agents_json ;;
        why)      agents_why "$@" ;;
        mcp)      agents_mcp "$@" ;;
        show)     agents_show "$@" ;;
        jump)     agents_jump "$@" ;;
        root-of)  [[ $# -le 1 ]] || { _agents_no_args "agents root-of" "${@:2}"; return; }
                  agents_root_of "$@" ;;
        peek)     agents_peek "$@" ;;
        pick)     agents_pick "$@" ;;
        tsv)      _agents_no_args "agents tsv" "$@" || return
                  agents_tsv ;;
        report)   agents_report "$@" ;;
        runs)     agents_runs "$@" ;;
        limits)   agents_limits "$@" ;;
        statusline) agents_statusline "$@" ;;   # Claude Code's statusLine: JSON on stdin
        sample)   case "$#:${1:-}" in
                      0:)            agents_sample ;;
                      1:--scheduled) agents_sample_scheduled ;;
                      *)             echo "usage: agents sample [--scheduled]" >&2; return 2 ;;
                  esac ;;
        config)   agents_config "$@" ;;
        doctor)   agents_doctor "$@" ;;
        cwd)      agents_token_cwd "$@" ;;
        copy-path) local c; c="$(agents_token_cwd "$@")" || return
                  printf '%s' "$c" | pbcopy ;;
        reveal)   local c; c="$(agents_token_cwd "$@")" || return
                  open -R "$c" ;;
        open-term) agents_open_term "$@" ;;
        _awake-loop) _agents_awake_loop ;;
        hook)     agents_hook "$@"; return 0 ;;   # Claude Code hooks: never fail
        -V|--version|version)
                  _agents_no_args agents "$@" || return
                  agents_version ;;
        -h|--help|help) [[ $# -le 1 ]] || { shift; _agents_no_args "agents help" "$@"; return; }
                  agents_usage_cmd "${1:-}" ;;
        *)        echo "agents: unknown command '$cmd' (agents --help)" >&2; return 2 ;;
    esac
}
