#!/bin/bash
# The `agents` command line holds to one contract (lib/agents/cli.sh):
#   - every command takes --help and -h: its own part of `agents --help`, on
#     stdout, exit 0, nothing run; `agents help CMD` is the same;
#   - an option or argument a command does not take is exit 2 with one line
#     on stderr and nothing on stdout, and nothing is run;
#   - `agents --version`; `agents mem status` is `agents mem`;
#   - a view that cannot read the process table (inside a sandbox) fails with
#     one line on stderr, never an empty "all clear" with exit 0.
# The command list is read from cli.sh's own table, so a new command is held
# to this without an edit here. A throwaway HOME, no process table, and
# every command that could change the machine is a stub that fails the test.
# Run: bash scripts/lib/test_agents_cli.sh  -> exit 0 on pass.

# Tests change variables inside ( … ) on purpose; the sourced functions read them.
# shellcheck disable=SC2030,SC2031,SC2034,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT
for v in $(compgen -v AGENTS_) XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME TUIDEV_STATE_DIR HERDR_SOCKET_PATH HERDR_ENV TMUX VISUAL EDITOR; do unset "$v"; done
export HOME="$tmp/home" NO_COLOR=1 LC_ALL=C AGENTS_TESTING=1
export AGENTS_CONF="$tmp/none.conf" AGENTS_DATA_DIR="$tmp/data" AGENTS_RUN_DIR="$tmp/run"
mkdir -p "$HOME" "$AGENTS_DATA_DIR" "$AGENTS_RUN_DIR"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

# Nothing here may act on the machine: each of these says so and fails.
for c in launchctl systemctl open osascript pbcopy caffeinate ssh tmux herdr herdr-core fzf sudo terminal-notifier; do
    eval "$c() { echo \"$c \$*\" >> \"$tmp/acted\"; return 1; }"
done
acted() { [[ ! -s "$tmp/acted" ]] || fail "$1 ran: $(cat "$tmp/acted")"; }
# No process table (a sandbox), and no other probe of this machine.
agents_snapshot() { :; }
_agents_mem_ps_ok() { return 1; }
_agents_listeners() { :; }
_agents_keep_pids() { :; }
_agents_tmux_up() { return 1; }
_agents_cwds() { :; }
_agents_herdr() { :; }
_agents_mcp_load() { _AGENTS_MCP_ROWS=""; }
_agents_mem_top() { return 1; }
_agents_is_root() { return 1; }
tput() { :; }   # agents watch hides the cursor: no escape codes in what is compared

# run ARGS... — agents_main in a shell of its own: RC, OUT (stdout), ERR.
run() {
    RC=0
    ( agents_main "$@" ) > "$tmp/out" 2> "$tmp/err" </dev/null || RC=$?
    OUT="$(cat "$tmp/out")" ERR="$(cat "$tmp/err")"
}
lines() { if [[ -z "$1" ]]; then echo 0; else printf '%s\n' "$1" | grep -c ''; fi; }

# --- 1. The command list, from cli.sh's own table ---------------------------------------------
CMDS="$(sed -n '/^agents_main()/,/^}/p' "$REPO_DIR/lib/agents/cli.sh" \
    | sed -n 's/^        \([A-Za-z_|-]*\)) .*/\1/p; s/^        \([A-Za-z_|-]*\))$/\1/p' | tr '|' '\n' | grep -v '^[-_]' | sort -u | tr '\n' ' ')"
for c in triage ls stale hogs json tsv mem kill reap config doctor hook statusline open-term copy-path; do
    case " $CMDS " in *" $c "*) ;; *) fail "the command list read from cli.sh lacks $c: $CMDS" ;; esac
done
pass "the commands are read from cli.sh's table ($(wc -w <<<"$CMDS" | tr -d ' ') of them)"

# --- 2. --help and -h: the command's own part of agents --help, exit 0 --------------------------
for c in $CMDS; do
    case "$c" in help|version) continue ;; esac
    for h in --help -h; do
        run "$c" "$h"
        [[ $RC -eq 0 ]] || fail "agents $c $h: exit $RC: $ERR"
        [[ -z "$ERR" ]] || fail "agents $c $h wrote to stderr: $ERR"
        [[ "$OUT" == "usage:"$'\n'"  agents"* ]] || fail "agents $c $h is not its usage: $(head -2 <<<"$OUT")"
        want="$c"; [[ "$c" != list ]] || want="ls"
        if [[ "$c" == triage ]]; then
            [[ "$OUT" == "usage:"$'\n'"  agents  "* ]] || fail "agents triage $h is not the triage's entry: $(sed -n 2p <<<"$OUT")"
        else
            sed -n 2p <<<"$OUT" | grep -qE "^  agents ([a-z]+ \| )?$want( |\$)" || fail "agents $c $h starts with another command's entry: $(sed -n 2p <<<"$OUT")"
        fi
        [[ "$OUT" == *$'\n\n'"Everything: agents --help" ]] || fail "agents $c $h does not end with where the rest is"
    done
    run help "$c"
    [[ $RC -eq 0 && "$OUT" == "usage:"* ]] || fail "agents help $c: $RC $ERR"
done
acted "a --help"
# Deeper too, and before a "--" only; a command that runs another one, or
# takes any text, reads it only as its own first word.
run mem mute --help;            [[ $RC -eq 0 && "$OUT" == *"agents mem mute NAME|PID"* ]] || fail "agents mem mute --help: $RC $ERR"
run bar poke --help;            [[ $RC -eq 0 && "$OUT" == *"agents bar poke"* ]] || fail "agents bar poke --help: $RC $ERR"
run hc run --help;              [[ $RC -eq 0 && "$OUT" == *"agents hc run"* ]] || fail "agents hc run --help: $RC $ERR"
run hc auto --help;             [[ $RC -eq 0 && "$OUT" == *"agents hc auto"* ]] || fail "agents hc auto --help: $RC $ERR"
_agents_help_asked hc run claude --help && fail "hc run CMD --help was taken as agents' own"
_agents_help_asked hc auto claude --help && fail "hc auto CMD --help was taken as agents' own"
_agents_help_asked hc run --name x -- claude -h && fail "a -h after -- was taken as agents' own"
_agents_help_asked open-term --hold mem --help && fail "open-term CMD --help was taken as agents' own"
_agents_help_asked config set AGENTS_STATUSLINE_CMD -h && fail "config set KEY -h was taken as a request for help"
_agents_help_asked config set --help || fail "config set --help is a request for help"
_agents_help_asked _awake-loop --help && fail "an internal command took --help"
# The runs that load few modules (bin/agents' fast paths) take the full load for their help.
for words in "statusline" "bar poke" "hook wait-start" "hook wait-end" "sample --scheduled" "hc auto"; do
    # shellcheck disable=SC2086
    _agents_fast $words --help && fail "agents $words --help took the fast path, which has no usage"
    # shellcheck disable=SC2086
    _agents_fast $words -h && fail "agents $words -h took the fast path"
    # shellcheck disable=SC2086
    _agents_fast $words || fail "agents $words no longer takes its fast path"
done
_agents_fast hc auto claude --help || fail "hc auto CMD --help left the fast path: it is CMD's"
out="$(bash "$REPO_DIR/bin/agents" statusline --help 2>&1 </dev/null)" || fail "bin/agents statusline --help: $out"
[[ "$out" == "usage:"$'\n'"  agents statusline"* ]] || fail "bin/agents statusline --help: $out"
run --help; [[ $RC -eq 0 && "$OUT" == "agents — "* && "$OUT" == *"agents CMD --help"* ]] || fail "agents --help: $RC"
run help;   [[ $RC -eq 0 && "$OUT" == "agents — "* ]] || fail "agents help: $RC"
run nonesuch --help; [[ $RC -eq 2 && -z "$OUT" && "$ERR" == "agents: unknown command 'nonesuch' (agents --help)" ]] || fail "an unknown command's --help: $RC $ERR"
run help nonesuch;   [[ $RC -eq 2 && "$ERR" == "agents: unknown command 'nonesuch' (agents --help)" ]] || fail "agents help nonesuch: $RC $ERR"
pass "every command takes --help and -h (its part of agents --help, exit 0), and agents help CMD is the same"

# --- 3. An option a command does not take: exit 2, one line, nothing run -----------------------
for c in $CMDS; do
    case "$c" in
        hook) continue ;;      # Claude Code's hooks never fail: usage on stderr, exit 0
        help) continue ;;      # agents help --nonesuch: below
    esac
    run "$c" --nonesuch
    [[ $RC -eq 2 ]] || fail "agents $c --nonesuch: exit $RC, not 2: $ERR$OUT"
    [[ -z "$OUT" ]] || fail "agents $c --nonesuch printed to stdout: $OUT"
    [[ "$(lines "$ERR")" -eq 1 ]] || fail "agents $c --nonesuch: not one line on stderr: $ERR"
done
run hook --nonesuch; [[ $RC -eq 0 && -z "$OUT" && "$ERR" == "usage: agents hook "* ]] || fail "agents hook --nonesuch: $RC $ERR"
run help --nonesuch; [[ $RC -eq 2 && -z "$OUT" && "$(lines "$ERR")" -eq 1 ]] || fail "agents help --nonesuch: $RC $ERR"
run --nonesuch;      [[ $RC -eq 2 && "$ERR" == "agents: unknown command '--nonesuch' (agents --help)" ]] || fail "agents --nonesuch: $RC $ERR"
acted "an unknown option"
run stale --nonesuch; [[ "$ERR" == "agents stale: unknown option --nonesuch (agents stale --help)" ]] || fail "the hint: $ERR"
run reap --nonesuch;  [[ "$ERR" == "agents reap: unknown option --nonesuch (agents reap --help)" ]] || fail "reap's hint: $ERR"
run show --nonesuch;  [[ "$ERR" == "agents show: unknown option --nonesuch (agents show --help)" ]] || fail "show's hint: $ERR"
pass "an unknown option is exit 2 with one line on stderr, for every command (hooks aside: they never fail)"

# --- 4. A stray argument: the same -----------------------------------------------------------------
while IFS= read -r words; do
    [[ -n "$words" ]] || continue
    # shellcheck disable=SC2086
    run $words
    [[ $RC -eq 2 ]] || fail "agents $words: exit $RC, not 2: $ERR$OUT"
    [[ -z "$OUT" ]] || fail "agents $words printed to stdout: $OUT"
    [[ "$(lines "$ERR")" -eq 1 ]] || fail "agents $words: not one line on stderr: $ERR"
done <<'EOF'
triage stray
ls stray
list stray
stale stray
hogs stray
thermal stray
json stray
tsv stray
reap stray
statusline stray
ps 1 2
watch 2 3
--version stray
help mem stray
mem show stray
mem status stray
mem mutes stray
mem guard stray
mem restart stray
mem log 3 stray
awake status stray
awake off stray
awake agents stray
awake restore stray
awake on 1h stray
bar status stray
bar check stray
bar fix stray
herdr status stray
hc status stray
hc ls stray
link status stray
link watch stray
link restart stray
forward ls stray
config --edit stray
config --template stray
config get AGENTS_HOG_PCT stray
sample --scheduled stray
sample stray
show 1 2
why 1 2
jump 1 2
peek 1 2 3
root-of 1 2
cwd 1@Mon_Jan_01_00:00:00_2024 2
copy-path
reveal stray
mcp a b
open-term --hold
EOF
acted "a stray argument"
run stale stray;      [[ "$ERR" == "agents stale: unexpected argument 'stray' (agents stale --help)" ]] || fail "the hint: $ERR"
run mem mutes stray;  [[ "$ERR" == "agents mem mutes: unexpected argument 'stray' (agents mem --help)" ]] || fail "a subcommand's hint: $ERR"
run triage stray;     [[ "$ERR" == "agents: unexpected argument 'stray' (agents --help)" ]] || fail "the triage's hint: $ERR"
( agents_sample_scheduled stray ) >/dev/null 2>&1 && fail "the sampler's fast path took a stray argument"
( agents_statusline stray ) >/dev/null 2>&1 </dev/null && fail "the status line's fast path took a stray argument"
[[ ! -e "$AGENTS_CONF" ]] || fail "config --edit with a stray argument wrote the file"
pass "a stray argument is exit 2 with one line on stderr, and nothing is run"

# --- 5. --version, and mem status ----------------------------------------------------------------
want="$(cat "$REPO_DIR/VERSION")"
for v in --version -V version; do
    run "$v"; [[ $RC -eq 0 && "$OUT" == "agents $want (tuidev)" && -z "$ERR" ]] || fail "agents $v in a checkout: $RC '$OUT' $ERR"
done
# Installed (lib/tuidev/agents): what install or update recorded; unknown when nothing did.
( _AGENTS_LIB="$tmp/x/lib/tuidev/agents"; mkdir -p "$HOME/.config/tuidev"; echo 9.8.7 > "$HOME/.config/tuidev/version"
  [[ "$(agents_version)" == "agents 9.8.7 (tuidev)" ]] || fail "an installed agents' version: $(agents_version)"
  echo "not a version" > "$HOME/.config/tuidev/version"
  [[ "$(agents_version)" == "agents unknown (tuidev)" ]] || fail "an unreadable version: $(agents_version)"
  TUIDEV_STATE_DIR="$tmp/state"; mkdir -p "$tmp/state"; echo 1.2.3 > "$tmp/state/version"
  [[ "$(agents_version)" == "agents 1.2.3 (tuidev)" ]] || fail "TUIDEV_STATE_DIR's version: $(agents_version)" ) || exit 1
out="$(bash "$REPO_DIR/bin/agents" --version)" || fail "bin/agents --version failed"
[[ "$out" == "agents $want (tuidev)" ]] || fail "bin/agents --version: $out"
( _agents_mem_show() { echo "the memory view"; }; _agents_mem_ps_ok() { return 0; }
  [[ "$(agents_main mem status)" == "the memory view" && "$(agents_main mem)" == "the memory view" && "$(agents_main mem show)" == "the memory view" ]] \
      || fail "agents mem status is not agents mem" ) || exit 1
agents_usage | grep -q '^  agents mem \[status\]' || fail "agents --help does not list mem status"
pass "agents --version says the tuidev it came with; agents mem status is agents mem"

# --- 6. No process table: one line on stderr and a failure, never an empty view -----------------
for words in "stale" "hogs" "json" "ls" "ps" "triage" "why" "show 1" "watch" "pick --list"; do
    # shellcheck disable=SC2086
    run $words
    [[ $RC -ne 0 && $RC -ne 2 ]] || fail "agents $words with no process table: exit $RC"
    [[ -z "$OUT" ]] || fail "agents $words with no process table printed a view: $OUT"
    [[ "$ERR" == "agents: cannot read the process table (is ps blocked by a sandbox?)" ]] || fail "agents $words with no process table: $ERR"
done
# What these could still read is shown; the line and the failure follow.
( _agents_mem_show() { echo "MEMORY  the machine's"; }; run mem
  [[ $RC -eq 1 && "$OUT" == "MEMORY  the machine's" && "$ERR" == "agents: cannot read the process table (is ps blocked by a sandbox?): no process is listed" ]] \
      || fail "agents mem with no process table: $RC '$OUT' $ERR" ) || exit 1
run mcp
[[ $RC -eq 1 && "$OUT" == "no MCP servers configured"* && "$ERR" == "agents: cannot read the process table (is ps blocked by a sandbox?): the copies running are not counted" ]] \
    || fail "agents mcp with no process table: $RC '$OUT' $ERR"
( _agents_ports_all() { :; }; run ports local
  [[ $RC -eq 1 && -z "$OUT" && "$ERR" == "agents: cannot read the process table (is ps blocked by a sandbox?): what listens here is not listed" ]] \
      || fail "agents ports with no process table: $RC '$OUT' $ERR"
  _agents_mem_ps_ok() { return 0; }; run ports local
  [[ $RC -eq 0 && "$OUT" == "nothing of yours is listening" && -z "$ERR" ]] || fail "agents ports with nothing listening: $RC '$OUT' $ERR" ) || exit 1
# With one, the same views are exit 0.
( agents_snapshot() { printf '%s\n' "501     1     0   0.0   1024    0:00.01 Wed Jan  1 03:00:00 2020 /sbin/launchd"; }
  _agents_mem_ps_ok() { return 0; }
  for words in stale hogs json; do
      run "$words"; [[ $RC -eq 0 && -n "$OUT" ]] || fail "agents $words with a process table: $RC $ERR"
  done ) || exit 1
acted "a view"
pass "stale, hogs, json and the other views fail with one line when the process table cannot be read"

echo "All agents CLI tests passed."
