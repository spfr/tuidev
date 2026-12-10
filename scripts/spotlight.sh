#!/bin/bash
# ============================================================================
# tuidev spotlight — inspect and manage macOS Spotlight Search Privacy
# ============================================================================
# Lists, adds, and removes folders in macOS Spotlight's Search Privacy list
# from the command line using CoreServices (_MDCopyExclusionList and
# _MDSetExclusion, the same API System Settings uses), with readback
# verification and zero extra dependencies.
#
# Usage:
#   tuidev spotlight [status]         show indexing state, exclusions, and candidates
#   tuidev spotlight list             print excluded paths (one per line)
#   tuidev spotlight --fix [--yes] [--dry-run]
#                                     exclude all present recommended folders
#                                     (caches, package stores, worktrees, agents)
#   tuidev spotlight add [--dry-run] PATH...
#                                     exclude folder(s) from Spotlight
#   tuidev spotlight remove [--dry-run] PATH...
#                                     remove folder(s) from Search Privacy
#   tuidev spotlight pick             interactively pick indexed folders to exclude
#
# Each add/remove resolves symlinks in parent directories, refuses leaf
# symlinks, verifies the list on readback, and logs to ~/.config/tuidev/disk.log
# with its undo command. Falls back to System Settings instructions (exit 3)
# if a macOS version or sandbox blocks the private CoreServices API.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/spotlight.sh disable=SC1091
. "$SCRIPT_DIR/lib/spotlight.sh"
# shellcheck source=lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/lib/manifest.sh"
# shellcheck source=lib/gitconfig.sh disable=SC1091
. "$SCRIPT_DIR/lib/gitconfig.sh"
# shellcheck source=lib/perf.sh disable=SC1091
. "$SCRIPT_DIR/lib/perf.sh"

_spotlight_usage() {
    sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

_spotlight_kind_label() {
    case "$1" in
        cacheroot) echo "cache root" ;;
        agent)     echo "agent data" ;;
        agentapp)  echo "agent desktop app" ;;
        store)     echo "package store" ;;
        cache)     echo "dev cache" ;;
        worktrees) echo "worktrees" ;;
        code)      echo "code folder" ;;
        home)      echo "hotspot in ~" ;;
        appdata)   echo "app data" ;;
        system)    echo "tools outside ~" ;;
        *)         echo "folder" ;;
    esac
}

_spotlight_kind_note() {
    case "$1" in
        cacheroot|store|cache|worktrees)
            echo "Recommended: builds, caches, and installs churn files here that no one searches with Spotlight." ;;
        agent|agentapp)
            echo "Recommended: coding agent transcripts, checkpoints, and worktrees change constantly (kept in Time Machine backups)." ;;
        code)
            echo "Optional: exclude only if you use rg/fd/editor search rather than Spotlight or Finder for code." ;;
        appdata)
            echo "Optional: browser/Electron caches change constantly; exclude only if apps here do not rely on Spotlight." ;;
        *)
            echo "Optional: exclude only if you never search inside this folder with Spotlight or Finder." ;;
    esac
}

_spotlight_is_recommended() {
    case "$1" in
        cacheroot|store|cache|worktrees|agent|agentapp) return 0 ;;
        *) return 1 ;;
    esac
}

_spotlight_count_text() {
    if [[ "$1" =~ ^[1-9][0-9]*$ ]]; then
        printf '%s files' "$1"
    else
        printf 'not excluded'
    fi
}

_spotlight_print_settings_fallback() {
    print_info "Fallback: System Settings > Spotlight > Search Privacy > +   then Cmd-Shift-G and paste the path"
    echo "    Check: 'tuidev perf' counts an excluded folder as 0. Undo: select it in that list, then -"
}

_spotlight_non_macos() {
    print_info "tuidev spotlight manages macOS Spotlight Search Privacy."
    echo "    On Linux, run 'tuidev perf' to check inotify, swap, and updatedb, or see docs/performance.md#6-indexers."
}

# _spotlight_collect_candidates — populate PERF_SPOTLIGHT_ROWS via perf.sh.
_spotlight_collect_candidates() {
    _perf_reset_findings
    _perf_check_spotlight
}

_spotlight_daemon_summary() {
    _PERF_PS="$(ps -Ao pcpu,time,comm 2>/dev/null)" || _PERF_PS=""
    local up times secs label now pct
    up="$(_perf_uptime)" || true
    [[ "$up" =~ ^[1-9][0-9]*$ ]] || return 0
    times="$(_perf_daemon_times)" || true
    [[ -n "$times" ]] || return 0
    while IFS=$'\t' read -r _ secs label now; do
        if [[ "$label" == Spotlight ]]; then
            pct="$(awk -v s="$secs" -v u="$up" 'BEGIN { printf "%.1f", s * 100 / u }')"
            echo "$pct% of one core since boot ($(_perf_duration "$up") ago), ${now:-0}% CPU right now"
            return 0
        fi
    done <<< "$times"
    return 0
}

cmd_status() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --help|-h) _spotlight_usage; return 0 ;;
            *) print_error "Unknown option: $1"; return 2 ;;
        esac
    done
    is_macos || { _spotlight_non_macos; return 0; }
    print_header "tuidev Spotlight"

    local idx_state="unknown" api_state="unavailable (System Settings fallback)"
    if command_exists mdutil; then
        case "$(mdutil -s / 2>/dev/null || true)" in
            *"Indexing enabled."*)  idx_state="enabled on /" ;;
            *"Indexing disabled."*) idx_state="disabled on /" ;;
        esac
    fi
    if spotlight_available; then
        api_state="available (CoreServices _MDCopyExclusionList / _MDSetExclusion)"
    fi
    echo "  Indexing:   $idx_state"
    echo "  Privacy API: $api_state"

    local changed daemon
    changed="$(_perf_changed /)" || true
    [[ -z "${changed:-}" ]] || echo "  Activity:   $changed indexed files changed in the last 24 h"
    daemon="$(_spotlight_daemon_summary)" || true
    [[ -z "$daemon" ]] || echo "  Daemon CPU: $daemon"

    if spotlight_available; then
        echo ""
        print_step "Search Privacy exclusions"
        local list="" d n extra_note count=0
        list="$(spotlight_list 2>/dev/null)" || list=""
        if [[ -z "$list" ]]; then
            print_info "No folders currently in Search Privacy."
        else
            while IFS= read -r d; do
                [[ -n "$d" ]] || continue
                count=$((count + 1))
                extra_note=""
                if [[ ! -e "$d" ]]; then
                    extra_note=" [missing on disk]"
                elif [[ -d "$d" ]]; then
                    n="$(_perf_indexed "$d")" || true
                    if [[ "${n:-0}" -gt 0 ]]; then
                        extra_note=" (clearing: $n indexed)"
                    fi
                fi
                echo "  - $(_perf_tilde "$d")$extra_note"
            done <<< "$list"
            print_info "$count excluded path(s) (exact match + subdirectories)."
        fi
    else
        echo ""
        print_warning "CoreServices Search Privacy API is unavailable here (sandboxed or unsupported macOS)."
        _spotlight_print_settings_fallback
    fi

    echo ""
    print_step "Indexed folders worth excluding"
    _spotlight_collect_candidates

    local rec=0 opt=0 row kind path n churn label cnt_txt
    for row in ${PERF_SPOTLIGHT_ROWS[@]+"${PERF_SPOTLIGHT_ROWS[@]}"}; do
        IFS=$'\t' read -r kind path n churn <<< "$row"
        label="$(_spotlight_kind_label "$kind")"
        cnt_txt="$(_spotlight_count_text "$n")"
        if _spotlight_is_recommended "$kind"; then
            rec=$((rec + 1))
            print_warning "$(_perf_tilde "$path") — $cnt_txt ($label${churn})"
        else
            opt=$((opt + 1))
            print_info "$(_perf_tilde "$path") — $cnt_txt ($label${churn})"
        fi
    done
    if (( rec + opt == 0 )); then
        print_success "No unexcluded hotspots, caches, or agent folders found."
    fi

    echo ""
    print_step "Next"
    if spotlight_available; then
        (( rec == 0 )) || echo "  tuidev spotlight --fix          exclude all $rec recommended folder(s) now"
        (( rec + opt == 0 )) || echo "  tuidev spotlight pick           browse and exclude indexed folders interactively"
        echo "  tuidev spotlight add PATH       exclude a folder (readback verified)"
        echo "  tuidev spotlight remove PATH    remove a folder from Search Privacy"
        echo "  tuidev perf --fix               audit and apply all macOS/dev performance fixes"
    else
        echo "  tuidev perf --fix               walk through copying paths into System Settings"
    fi
}

cmd_list() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --help|-h) _spotlight_usage; return 0 ;;
            *) print_error "tuidev spotlight list takes no arguments"; return 2 ;;
        esac
    done
    is_macos || { _spotlight_non_macos >&2; return 3; }
    local out rc=0
    out="$(spotlight_list)" || rc=$?
    if (( rc == 3 )); then
        print_error "CoreServices Search Privacy API is unavailable here."
        _spotlight_print_settings_fallback >&2
        return 3
    fi
    (( rc == 0 )) || return "$rc"
    [[ -z "$out" ]] || printf '%s\n' "$out"
}

cmd_mutate() {
    local action="$1"; shift
    local paths=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run|-d) export DRY_RUN=true; shift ;;
            --help|-h)    _spotlight_usage; return 0 ;;
            --)           shift; while [[ $# -gt 0 ]]; do paths+=("$1"); shift; done ;;
            -*)           print_error "Unknown option: $1"; return 2 ;;
            *)            paths+=("$1"); shift ;;
        esac
    done
    (( ${#paths[@]} > 0 )) || { print_error "usage: tuidev spotlight $action [--dry-run] PATH..."; return 2; }
    is_macos || { print_error "tuidev spotlight $action is macOS only"; return 1; }

    local p out rc=0 had_err=0 qp undo_cmd cmd_text canon
    for p in "${paths[@]}"; do
        if [[ "${DRY_RUN:-false}" == true ]]; then
            "spotlight_$action" "$p"
            continue
        fi
        out="" rc=0
        out="$("spotlight_$action" "$p" 2>&1)" || rc=$?
        if (( rc == 3 )); then
            print_warning "$out"
            _spotlight_print_settings_fallback
            return 3
        elif (( rc != 0 )); then
            print_error "$out"
            had_err=1
            continue
        fi
        case "$out" in
            added:\ *)
                canon="${out#added: }"
                printf -v qp '%q' "$canon"
                cmd_text="tuidev spotlight add $qp"
                undo_cmd="tuidev spotlight remove $qp"
                perf_log spotlight add "$cmd_text" 0 - - "$undo_cmd"
                print_success "Excluded $(_perf_tilde "$canon") (verified in Search Privacy)"
                echo "    undo: $undo_cmd   (or System Settings > Spotlight > Search Privacy)" ;;
            already\ excluded:\ *)
                canon="${out#already excluded: }"
                print_info "Already excluded: $(_perf_tilde "$canon")" ;;
            removed:\ *)
                canon="${out#removed: }"
                printf -v qp '%q' "$canon"
                cmd_text="tuidev spotlight remove $qp"
                undo_cmd="tuidev spotlight add $qp"
                perf_log spotlight remove "$cmd_text" 0 - - "$undo_cmd"
                print_success "Removed $(_perf_tilde "$canon") from Search Privacy (verified)"
                echo "    undo: $undo_cmd" ;;
            not\ in\ the\ exclusion\ list:\ *)
                canon="${out#not in the exclusion list: }"
                print_info "Not in Search Privacy: $(_perf_tilde "$canon")" ;;
            *)
                print_info "$out" ;;
        esac
    done
    return "$had_err"
}

cmd_pick() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run|-d) export DRY_RUN=true; shift ;;
            --help|-h)    _spotlight_usage; return 0 ;;
            *)            print_error "Unknown option: $1"; return 2 ;;
        esac
    done
    is_macos || { _spotlight_non_macos; return 0; }

    if ! spotlight_available; then
        print_warning "CoreServices Search Privacy API is unavailable here (sandboxed or unsupported macOS)."
        _spotlight_print_settings_fallback
        return 3
    fi

    if [[ ! -t 0 ]]; then
        print_info "tuidev spotlight pick needs a terminal. Run 'tuidev spotlight add PATH' to exclude a folder directly."
        return 0
    fi

    print_step "Scanning Spotlight index"
    _spotlight_collect_candidates

    local rows_list=() row kind path n churn
    for row in ${PERF_SPOTLIGHT_ROWS[@]+"${PERF_SPOTLIGHT_ROWS[@]}"}; do
        rows_list+=("$row")
    done
    if (( ${#rows_list[@]} == 0 )); then
        print_success "No unexcluded Spotlight hotspots or package stores found."
        return 0
    fi

    local selected_paths=() idx=0 tag label disp i activity clean_path cnt_txt
    if command_exists fzf; then
        local pdir fzf_rows="" sel=""
        _SPOTLIGHT_PICK_TMP=""
        trap 'rm -rf "${_SPOTLIGHT_PICK_TMP:-}"' EXIT
        pdir="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-spotlight-pick.XXXXXX")"
        _SPOTLIGHT_PICK_TMP="$pdir"
        for row in "${rows_list[@]}"; do
            idx=$((idx + 1))
            IFS=$'\t' read -r kind path n churn <<< "$row"
            label="$(_spotlight_kind_label "$kind")"
            if _spotlight_is_recommended "$kind"; then tag="RECOMMENDED"; else tag="OPTIONAL"; fi
            disp="$(_perf_tilde "$path")"
            clean_path="$(agent_handoff_clean "$path")"
            cnt_txt="$(_spotlight_count_text "$n")"
            activity="${churn#, }"
            [[ -n "$activity" ]] || activity="no changes in the last day"
            {
                echo "Category: $label ($tag)"
                echo "Path:     $disp ($clean_path)"
                echo "Indexed:  $cnt_txt"
                echo "Activity: $activity"
                echo ""
                _spotlight_kind_note "$kind"
                echo "Effect:   Spotlight, Finder search, and mdfind stop searching inside it."
                echo "Undo:     tuidev spotlight remove $(printf '%q' "$path")"
            } > "$pdir/$idx.txt"
            fzf_rows+="$idx"$'\t'"$tag"$'\t'"$cnt_txt"$'\t'"$disp"$'\t'"$label${churn}"$'\n'
        done
        # shellcheck disable=SC2016  # $TUIDEV_SPOTLIGHT_PICK_DIR expands in fzf's preview subshell
        sel="$(printf '%s' "$fzf_rows" | TUIDEV_SPOTLIGHT_PICK_DIR="$pdir" fzf --multi --delimiter=$'\t' --with-nth=2,3,4,5 \
            --prompt='spotlight exclude > ' --reverse \
            --header='TAB toggles · ENTER confirms selection · ESC quits' \
            --preview='cat "$TUIDEV_SPOTLIGHT_PICK_DIR"/{1}.txt' --preview-window=down,9,wrap)" || sel=""
        rm -rf "$pdir"
        _SPOTLIGHT_PICK_TMP=""
        while IFS=$'\t' read -r i _; do
            [[ -n "$i" ]] || continue
            IFS=$'\t' read -r _ path _ _ <<< "${rows_list[$((i - 1))]}"
            selected_paths+=("$path")
        done <<< "$sel"
    else
        echo ""
        print_step "Select folders to exclude from Spotlight:"
        for row in "${rows_list[@]}"; do
            idx=$((idx + 1))
            IFS=$'\t' read -r kind path n churn <<< "$row"
            label="$(_spotlight_kind_label "$kind")"
            if _spotlight_is_recommended "$kind"; then tag="RECOMMENDED"; else tag="OPTIONAL"; fi
            cnt_txt="$(_spotlight_count_text "$n")"
            printf '  %2d) [%-11s] %-14s %-36s (%s%s)\n' \
                "$idx" "$tag" "$cnt_txt" "$(_perf_tilde "$path")" "$label" "$churn"
        done
        echo ""
        local reply="" tok num seen=" "
        tuidev_drain_input
        read -r -p "  Numbers to exclude (space/comma-separated, 'r' for recommended, or Enter to cancel): " reply || true
        case "$reply" in
            "") return 0 ;;
            r|R)
                for row in "${rows_list[@]}"; do
                    IFS=$'\t' read -r kind path _ _ <<< "$row"
                    _spotlight_is_recommended "$kind" && selected_paths+=("$path")
                done ;;
            *)
                reply="${reply//,/ }"
                for tok in $reply; do
                    [[ "$tok" =~ ^[0-9]+$ ]] || { print_warning "ignoring '$tok'"; continue; }
                    if (( ${#tok} > 9 )); then
                        print_warning "ignoring out-of-range number $tok"
                        continue
                    fi
                    num=$((10#$tok))
                    if (( num < 1 || num > ${#rows_list[@]} )); then
                        print_warning "ignoring out-of-range number $num"
                        continue
                    fi
                    case "$seen" in *" $num "*) continue ;; esac
                    seen="$seen$num "
                    IFS=$'\t' read -r _ path _ _ <<< "${rows_list[$((num - 1))]}"
                    selected_paths+=("$path")
                done ;;
        esac
    fi

    if (( ${#selected_paths[@]} == 0 )); then
        print_info "Nothing selected."
        return 0
    fi

    echo ""
    if [[ "${DRY_RUN:-false}" == true ]]; then
        print_step "Plan (dry run): exclude ${#selected_paths[@]} folder(s) from Spotlight Search Privacy"
    else
        print_step "Plan: exclude ${#selected_paths[@]} folder(s) from Spotlight Search Privacy"
    fi
    for path in "${selected_paths[@]}"; do
        echo "  - $(_perf_tilde "$path")   (undo: tuidev spotlight remove $(printf '%q' "$path"))"
    done
    local confirm=""
    tuidev_drain_input
    read -r -p "  Apply these exclusions? [y/N] " confirm || true
    case "$confirm" in
        y|Y|yes|Yes|YES) cmd_mutate add "${selected_paths[@]}" ;;
        *) print_info "Cancelled; nothing changed."; return 0 ;;
    esac
}

cmd_fix() {
    local assume_yes=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --yes|-y)     assume_yes=true; shift ;;
            --dry-run|-d) export DRY_RUN=true; shift ;;
            --help|-h)    _spotlight_usage; return 0 ;;
            *)            print_error "Unknown option: $1"; return 2 ;;
        esac
    done
    is_macos || { _spotlight_non_macos; return 0; }

    if ! spotlight_available; then
        print_warning "CoreServices Search Privacy API is unavailable here (sandboxed or unsupported macOS)."
        _spotlight_print_settings_fallback
        return 3
    fi

    print_step "Scanning Spotlight exclusions"
    _spotlight_collect_candidates

    local rec_paths=() rec_rows=() row kind path n churn label cnt_txt
    for row in ${PERF_SPOTLIGHT_ROWS[@]+"${PERF_SPOTLIGHT_ROWS[@]}"}; do
        IFS=$'\t' read -r kind path n churn <<< "$row"
        if _spotlight_is_recommended "$kind"; then
            rec_paths+=("$path")
            rec_rows+=("$row")
        fi
    done

    if (( ${#rec_paths[@]} == 0 )); then
        print_success "All detected caches, package stores, worktrees, and agent folders are already excluded from Spotlight."
        return 0
    fi

    echo ""
    if [[ "${DRY_RUN:-false}" == true ]]; then
        print_step "Plan (dry run): exclude ${#rec_paths[@]} recommended folder(s) from Spotlight Search Privacy"
    else
        print_step "Plan: exclude ${#rec_paths[@]} recommended folder(s) from Spotlight Search Privacy"
    fi
    local idx=0
    for row in "${rec_rows[@]}"; do
        idx=$((idx + 1))
        IFS=$'\t' read -r kind path n churn <<< "$row"
        label="$(_spotlight_kind_label "$kind")"
        cnt_txt="$(_spotlight_count_text "$n")"
        echo "  $idx. $(_perf_tilde "$path") — $cnt_txt ($label${churn})"
        echo "     undo: tuidev spotlight remove $(printf '%q' "$path")"
    done

    if [[ "${DRY_RUN:-false}" == true ]]; then
        cmd_mutate add "${rec_paths[@]}"
        return $?
    fi

    if [[ "$assume_yes" == true ]]; then
        echo ""
        cmd_mutate add "${rec_paths[@]}"
        return $?
    fi

    if [[ ! -t 0 ]]; then
        echo ""
        print_info "Not a terminal and no --yes: nothing changed. Run 'tuidev spotlight --fix' in a terminal, or 'tuidev spotlight --fix --yes' to apply."
        return 0
    fi

    echo ""
    local reply=""
    tuidev_drain_input
    read -r -p "  Exclude all ${#rec_paths[@]} recommended folder(s) from Spotlight? [y=all, s=step one by one, N=cancel] " reply || true
    case "$reply" in
        y|Y|yes|Yes|YES)
            cmd_mutate add "${rec_paths[@]}" ;;
        s|S|step|Step|STEP)
            local step_rc=0 p ans
            for p in "${rec_paths[@]}"; do
                tuidev_drain_input
                read -r -p "    Exclude $(_perf_tilde "$p")? [y/N/q] " ans || true
                case "$ans" in
                    y|Y|yes|Yes|YES) cmd_mutate add "$p" || step_rc=1 ;;
                    q|Q|quit|Quit|QUIT) break ;;
                esac
            done
            return "$step_rc" ;;
        *)
            print_info "Cancelled; nothing changed."
            return 0 ;;
    esac
}

main() {
    local sub="${1:-status}"
    case "$sub" in
        --help|-h|help) _spotlight_usage; return 0 ;;
        status)         [[ $# -eq 0 ]] || shift; cmd_status "$@" ;;
        list)           shift; cmd_list "$@" ;;
        fix|--fix|-f)   shift; cmd_fix "$@" ;;
        add)            shift; cmd_mutate add "$@" ;;
        remove)         shift; cmd_mutate remove "$@" ;;
        pick)           shift; cmd_pick "$@" ;;
        *)              print_error "Unknown spotlight subcommand: $sub"; _spotlight_usage >&2; return 2 ;;
    esac
}

main "$@"
