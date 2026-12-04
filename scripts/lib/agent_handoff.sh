#!/bin/bash
# scripts/lib/agent_handoff.sh — hand a piece of work to an agent CLI, when
# the person asks for it: write the prompt to a file, print the command that
# starts the agent with it, and start it only after a yes typed at a terminal.
#
# Nothing here decides what the work is. A caller writes the prompt (its
# findings, its rules) on stdin and gets a file back; the person reads the
# command and runs it, or says yes and it runs here, in the foreground.
#
# What it guarantees, whatever the caller does:
#   - The agent starts in its ordinary interactive mode. No flag is ever
#     added to the command: no permission mode, no bypass, no "skip", no
#     non-interactive -p or exec. (_agent_handoff_argv is the whole command
#     line; test_agent_handoff.sh holds it to that.) What it then does
#     without asking is up to its own permission settings, which tuidev
#     cannot promise: with tuidev's shipped settings Claude Code runs
#     sandboxed commands without asking, and Codex's workspace-write runs
#     commands that write inside its folder. So it starts in the handoff
#     folder, never in the caller's directory (often $HOME), and the prompt
#     is what tells it to ask before each change.
#   - It starts only when stdin and stdout are a terminal and the person
#     answered y or yes to a question naming the CLI. Never on --yes, never
#     from a script, never on its own.
#   - Only CLIs whose invocation is certain are offered: claude and codex,
#     both `CLI "PROMPT"`. AGENT_HANDOFF_CLI names another one the person
#     chose, a command given the prompt as its one argument.
#   - The prompt file is the caller's text and nothing else, mode 0600 in a
#     0700 folder under $TUIDEV_STATE_DIR/handoff. Under DRY_RUN nothing is
#     written and nothing starts.
#
# Interface (source after ui.sh; bash 3.2):
#   agent_handoff_clis            the agent CLIs on PATH, one per line
#   agent_handoff_write NAME TITLE < BODY
#                                 write "# TITLE", a blank line and BODY to a
#                                 new file; its path is printed and left in
#                                 REPLY ("" under DRY_RUN, or when it failed)
#   agent_handoff_command CLI FILE [DIR]
#                                 the line to copy: CLI "$(cat FILE)", or with
#                                 DIR (cd DIR && CLI "$(cat FILE)")
#   agent_handoff_print FILE [DIR]
#                                 that line for every CLI found, or the path
#                                 alone with a sentence saying none was found
#   agent_handoff_start CLI FILE  run CLI with the prompt, in the foreground,
#                                 from FILE's folder (the handoff folder);
#                                 returns its exit code, 1 when there is no
#                                 terminal or CLI is not one this lib offers
#   agent_handoff_offer FILE      agent_handoff_print with FILE's folder, then,
#                                 at a terminal, one question per CLI found
#                                 (default No) and agent_handoff_start on the
#                                 first yes
#   agent_handoff_scrub           a filter (stdin to stdout): a line that
#                                 names a credential, shell-history or .env
#                                 path is replaced by one saying a line was
#                                 withheld, and control characters other
#                                 than tab and newline are dropped. For
#                                 callers whose text carries paths they did
#                                 not choose.
#   agent_handoff_clean STRING    STRING with every control character
#                                 (newline, escape, carriage return...)
#                                 written as ?: for a path or name found on
#                                 disk, before it goes into a prompt, so a
#                                 file name cannot start a line of its own
#                                 or hide text from the person reading it.
#
# Callers: scripts/lib/fix.sh (the cleanup hand-off of tuidev perf, mem, disk
# and tune: agent_handoff_write and agent_handoff_offer) and
# scripts/lib/shell_clash.sh (install.sh --agent-merge: agent_handoff_write
# and agent_handoff_print only, since the installer never starts an agent).

_AGENT_HANDOFF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The CLIs offered, in the order they are asked about.
_AGENT_HANDOFF_KNOWN="claude codex"

# agent_handoff_clis — the known CLIs that are on PATH; with AGENT_HANDOFF_CLI
# set, that one alone (when it is on PATH).
agent_handoff_clis() {
    local c
    if [[ -n "${AGENT_HANDOFF_CLI:-}" ]]; then
        if command -v "$AGENT_HANDOFF_CLI" >/dev/null 2>&1; then printf '%s\n' "$AGENT_HANDOFF_CLI"; fi
        return 0
    fi
    for c in $_AGENT_HANDOFF_KNOWN; do
        if command -v "$c" >/dev/null 2>&1; then printf '%s\n' "$c"; fi
    done
    return 0
}

# _agent_handoff_offered CLI — whether CLI is one this lib may start.
_agent_handoff_offered() {
    [[ -n "$1" ]] || return 1
    [[ "$1" == "${AGENT_HANDOFF_CLI:-}" ]] && return 0
    case " $_AGENT_HANDOFF_KNOWN " in *" $1 "*) return 0 ;; esac
    return 1
}

# agent_handoff_write NAME TITLE < BODY — NAME is a short word for the file
# name (letters, digits, - and _; anything else becomes -).
agent_handoff_write() {
    local name="${1:-handoff}" title="${2:-}" dir="${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}/handoff" f body
    REPLY=""
    name="$(printf '%s' "$name" | tr -c 'A-Za-z0-9_-' '-')"
    body="$(cat)"
    f="$dir/$name-$(date +%Y%m%d-%H%M%S).md"
    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "[DRY RUN] would write the prompt to $f"
        return 0
    fi
    if ! (umask 077 && mkdir -p "$dir" && printf '# %s\n\n%s\n' "$title" "$body" > "$f") 2>/dev/null; then
        echo "agent_handoff: could not write $f" >&2
        return 1
    fi
    chmod 700 "$dir" 2>/dev/null || true
    REPLY="$f"
    printf '%s\n' "$f"
}

# agent_handoff_command CLI FILE — the command a person copies. The prompt is
# read from the file by their shell, so the line stays short and the file is
# what the agent gets, byte for byte. With DIR the agent starts there (in a
# subshell, so the pasting shell stays where it is), as agent_handoff_start
# starts it.
agent_handoff_command() {
    # shellcheck disable=SC2016  # the $(cat ...) is for the shell of whoever pastes the line
    if [[ -n "${3:-}" ]]; then
        printf '(cd %q && %s "$(cat %q)")\n' "$3" "$1" "$2"
    else
        printf '%s "$(cat %q)"\n' "$1" "$2"
    fi
}

# _agent_handoff_argv CLI FILE — the command line agent_handoff_start runs, in
# _AGENT_HANDOFF_ARGV: the CLI and the prompt. Nothing else, ever.
_AGENT_HANDOFF_ARGV=()
_agent_handoff_argv() {
    _AGENT_HANDOFF_ARGV=("$1" "$(cat "$2")")
}

# agent_handoff_print FILE [DIR] — the commands; with DIR, each starts the
# agent there.
agent_handoff_print() {
    local f="$1" dir="${2:-}" c n=0
    while IFS= read -r c; do
        [[ -n "$c" ]] || continue
        if (( n == 0 )); then
            if [[ -n "$dir" ]]; then
                echo "  Start an agent with it, from the handoff folder, not your current one. It follows its own"
                echo "  permission settings; the prompt tells it to ask you before each change:"
            else
                echo "  Start an agent with it. It follows its own permission settings; the prompt tells it to ask"
                echo "  you before each change:"
            fi
        fi
        n=$((n + 1))
        echo "    $(agent_handoff_command "$c" "$f" "$dir")"
    done < <(agent_handoff_clis)
    if (( n == 0 )); then
        echo "  No agent CLI (claude, codex) is on PATH. The prompt is in:"
        echo "    $f"
        echo "  Paste it into the agent you use."
    fi
    return 0
}

# agent_handoff_start CLI FILE — in the foreground, with this terminal, from
# FILE's folder: an agent started in the caller's directory (often $HOME)
# could act there under its own settings without asking.
agent_handoff_start() {
    local cli="$1" f="$2" dir
    if ! _agent_handoff_offered "$cli" || ! command -v "$cli" >/dev/null 2>&1; then
        echo "agent_handoff: '$cli' is not an agent CLI this starts" >&2
        return 1
    fi
    if [[ ! -r "$f" ]]; then echo "agent_handoff: no prompt at $f" >&2; return 1; fi
    dir="$(dirname "$f")"
    if [[ ! -t 0 || ! -t 1 ]]; then
        echo "agent_handoff: not a terminal, so nothing is started. Run: $(agent_handoff_command "$cli" "$f" "$dir")" >&2
        return 1
    fi
    if [[ "${DRY_RUN:-false}" == true ]]; then
        echo "[DRY RUN] $(agent_handoff_command "$cli" "$f" "$dir")"
        return 0
    fi
    _agent_handoff_argv "$cli" "$f"
    ( cd "$dir" || exit 1; "${_AGENT_HANDOFF_ARGV[@]}" )
}

# agent_handoff_offer FILE — print the commands; at a terminal ask, per CLI
# found, whether to start it now. Only y or yes (then Enter) is yes.
agent_handoff_offer() {
    local f="$1" c reply clis
    agent_handoff_print "$f" "$(dirname "$f")"
    [[ -t 0 && -t 1 && "${DRY_RUN:-false}" != true ]] || return 0
    clis="$(agent_handoff_clis)"
    # Keys typed while the work before ran are not an answer.
    tuidev_drain_input
    for c in $clis; do
        reply=""
        printf '  Start %s with this prompt now, from the handoff folder? It follows its own permission settings; the prompt tells it to ask before each change. [y/N] ' "$c" >&2
        read -r reply || true
        case "$reply" in
            y|Y|yes|Yes|YES) agent_handoff_start "$c" "$f"; return $? ;;
        esac
    done
    return 0
}

# _agent_handoff_cred_names — the credential paths of
# configs/sandbox/credential-paths.txt, home-relative, one per line (the
# canonical list every sandbox layer denies); a short built-in list when the
# file is not there (a lib copied out of the repo).
_agent_handoff_cred_names() {
    local list="$_AGENT_HANDOFF_DIR/../../configs/sandbox/credential-paths.txt"
    if [[ -r "$list" ]]; then
        sed -n 's#^~/\(.*[^/]\)/*$#\1#p' "$list"
    else
        printf '%s\n' .ssh .aws .gnupg .netrc .npmrc .pypirc .git-credentials .config/gh .config/gcloud \
            .docker .kube Library/Keychains .zsh_history .bash_history .local/share/atuin
    fi
}

# agent_handoff_scrub — withhold every line that names a credential or
# history path under the home folder (as ~/X, $HOME/X or the literal home), a
# .env file (.env, .env.local, …; not .env.example), or a shell history file.
agent_handoff_clean() {
    local s="${1-}"
    printf '%s\n' "${s//[[:cntrl:]]/?}"
}

agent_handoff_scrub() {
    local names
    names="$(_agent_handoff_cred_names)"
    H="$HOME" NAMES="$names" awk '
        BEGIN {
            home = ENVIRON["H"]; n = split(ENVIRON["NAMES"], name, "\n")
        }
        # has(line, path) — path in line, ending where a path component ends
        # (~/.config/gh is not ~/.config/ghostty).
        function has(line, path,   k, rest, c) {
            rest = line
            while ((k = index(rest, path)) > 0) {
                c = substr(rest, k + length(path), 1)
                if (c == "" || c !~ /[A-Za-z0-9._-]/) return 1
                rest = substr(rest, k + length(path))
            }
            return 0
        }
        function named(line,   i, p, l) {
            for (i = 1; i <= n; i++) {
                if (name[i] == "") continue
                p = "/" name[i]
                if (has(line, "~" p) || has(line, "$HOME" p) || (home != "" && has(line, home p))) return 1
            }
            l = line; gsub(/\.env\.example/, "", l)
            if (l ~ /(^|[\/[:space:]"\047=:])\.env(rc|(\.[A-Za-z0-9_-]+)*)($|[\/[:space:]"\047:,)])/) return 1
            if (l ~ /(^|[\/[:space:]"\047=:])\.[a-z_]*history($|[^A-Za-z])/) return 1
            return 0
        }
        named($0) { withheld++; print "[a line was withheld: it named a credential, history or .env path]"; next }
        { print }
    ' | LC_ALL=C tr -d '\000-\010\013-\037\177'
}
