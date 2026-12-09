#!/bin/bash
# Unit tests for the memory guard (lib/agents/memory.sh, awk/memory.awk) and
# memory hogs: top parsing, candidates from a fixture `ps`, and the guard's
# decisions with every probe and the kill stubbed. Nothing is signalled and
# no real process is read.
# Run: bash scripts/lib/test_agents_memory.sh  -> exit 0 on pass.
# Stubs set REPLY inside the tests' ( ) subshells on purpose (SC2030, SC2031).
# shellcheck disable=SC2030,SC2031
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" NO_COLOR=1 AGENTS_TESTING=1
unset XDG_CONFIG_HOME   # the guard's unit file is looked for under it: keep that inside $HOME
export TUIDEV_TERMINAL_NOTIFIER=""
export AGENTS_CONF="$tmp/none.conf" AGENTS_RUN_DIR="$tmp/run" AGENTS_DATA_DIR="$tmp/data"
export AGENTS_UID=501 AGENTS_SELF=99999 AGENTS_MEM_QUIET=1
mkdir -p "$HOME"

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

G=1048576   # KiB in a GB

# 1. top's MEM column, in every unit it prints.
out="$(printf '%s\n' 'Processes: 3 total' 'PID    MEM   ' '607    840M  ' '74922  2.5G+ ' '12     512K- ' '13     0B    ' | _agents_mem_parse_top)"
[[ "$out" == $'607\t860160\n74922\t2621440\n12\t512\n13\t0' ]] || fail "top MEM parse: $out"
pass "top's MEM column parses (M, G, K, B, with a trailing + or -)"

# 1b. footprint's phys_footprint, and the sample: footprint for the pids it
#     reads (yours), top only for the rest, both stubbed on PATH.
out="$(printf '%s\n' 'footprint: Unable to find pid for process matching '"'"'604'"'"'' \
    '======' 'com.apple.Virtualization.VirtualMachine [38526]: 64-bit    Footprint: 4502624760 B (16384 bytes per page)' '======' '' \
    'Auxiliary data:' '    phys_footprint: 4503624184 B' '    phys_footprint_peak: 4503689720 B' '' \
    'Odd [name] [4585]: 64-bit    Footprint: 256329600 B (16384 bytes per page)' '    phys_footprint: 256329600 B' \
    '======' 'Summary Footprint: 4758872440 B' | _agents_mem_parse_footprint)"
[[ "$out" == $'38526\t4398070\n4585\t250321' ]] || fail "footprint parse: $out"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/footprint" <<'EOF'
#!/bin/sh
echo "footprint $*" >> "$CALLS"
for a in "$@"; do
    case "$a" in
        700) printf '%s\n' 'Google Chrome [700]: 64-bit    Footprint: 6442450944 B' '    phys_footprint: 6442450944 B' ;;
        900) echo "footprint: Unable to find pid for process matching '900'" >&2 ;;
    esac
done
EOF
cat > "$tmp/bin/top" <<'EOF'
#!/bin/sh
echo "top $*" >> "$CALLS"
printf '%s\n' 'Processes: 2 total' 'PID    MEM' '900    6144M'
EOF
chmod +x "$tmp/bin/footprint" "$tmp/bin/top"
export CALLS="$tmp/calls"
out="$(PATH="$tmp/bin:$PATH" OSTYPE=darwin25 _agents_mem_fp 700 900)"
[[ "$out" == $'700\t6291456\n900\t6291456' ]] || fail "footprint, then top for the rest: $out"
[[ "$(cat "$CALLS")" == $'footprint --noCategories -f bytes 700 900\ntop -l 1 -stats pid,mem -pid 900' ]] || fail "calls: $(cat "$CALLS")"
rm -f "$CALLS"
out="$(PATH="$tmp/bin:$PATH" OSTYPE=darwin25 _agents_mem_fp 700)"
[[ "$out" == $'700\t6291456' && "$(cat "$CALLS")" == "footprint --noCategories -f bytes 700" ]] || fail "no top when footprint read them all: $(cat "$CALLS")"
rm -f "$CALLS"
out="$(PATH="$tmp/bin:$PATH" OSTYPE=linux-gnu _agents_mem_fp 700)"
[[ -z "$out" && ! -e "$CALLS" ]] || fail "off macOS nothing runs: $out"
pass "footprint's phys_footprint parses; a sample runs top only for the pids footprint can't read"

# 1c. A probe that hangs is cut off after _AGENTS_MEM_PROBE_WAIT: what it
#     printed is dropped, the pids it did not answer for have no reading, and
#     the sample fails with 124 (the stubs are this test's own processes).
mkdir -p "$tmp/hang"
printf '#!/bin/sh\necho "Google Chrome [700]: 64-bit    Footprint: 1024 B"\necho "    phys_footprint: 1024 B"\nexec sleep 30\n' > "$tmp/hang/footprint"
printf '#!/bin/sh\necho "PID MEM"\necho "900 1"\nexec sleep 30\n' > "$tmp/hang/top"
chmod +x "$tmp/hang/footprint" "$tmp/hang/top"
SECONDS=0
rc=0; out="$(PATH="$tmp/hang:$tmp/bin:$PATH" OSTYPE=darwin25 _AGENTS_MEM_PROBE_WAIT=1 _agents_mem_fp 700 900)" || rc=$?
[[ $rc == 124 && -z "$out" && $SECONDS -lt 10 ]] || fail "both probes hang: rc $rc, '$out', ${SECONDS}s"
rc=0; out="$(PATH="$tmp/bin:$PATH" OSTYPE=darwin25 _AGENTS_MEM_PROBE_WAIT=1 _agents_mem_top -stats pid,mem -pid 900)" || rc=$?
[[ $rc == 0 && "$out" == *"900    6144M"* ]] || fail "a top that answers is read as before: rc $rc"
cp "$tmp/bin/top" "$tmp/hang/top"
rc=0; out="$(PATH="$tmp/hang:$PATH" OSTYPE=darwin25 _AGENTS_MEM_PROBE_WAIT=1 _agents_mem_fp 700 900)" || rc=$?
[[ $rc == 124 && "$out" == $'900\t6291456' ]] || fail "footprint hangs, top answers for 900: rc $rc, '$out'"
rm -f "$CALLS"
pass "a hung footprint or top is cut off: its output dropped, 124, never a zero reading"

# 2. Candidates: biggest first, the script an interpreter runs, the agent
#    tree's root and kind; an app's bundle path is no label; small ones out.
psfix="$(cat <<EOF
  510   500   501 me    0.0     3000   0:00.10 01:42:53 Wed Oct 14 07:31:08 2026     -zsh
  600   510   501 me    0.3   700000   4:30.13 01:42:53 Wed Oct 14 07:31:08 2026     claude --continue
  610   600   501 me    0.0     2000   0:00.01 00:01:00 Wed Oct 14 09:00:00 2026     /bin/zsh -c node --test test/invoiceTotalSum.test.js
  620   610   501 me   99.0 $((20 * G))   0:50.00 00:00:55 Wed Oct 14 09:00:05 2026     /usr/local/bin/node --heap-prof-interval=524288 --test test/invoiceTotalSum.test.js
  700     1   501 me    5.0 $((5 * G))   1:00.00 03:00:00 Wed Oct 14 06:00:00 2026     /Applications/Google Chrome.app/Contents/MacOS/Google Chrome --type=renderer
  800     1   501 me    0.0   200000   0:00.10 03:00:00 Wed Oct 14 06:00:00 2026     /usr/bin/python3 small.py
EOF
)"
cands="$(printf '%s\n' "$psfix" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=99999 -v screen=$((4 * G)) -v floor=0 -v max=8)"
[[ "$(printf '%s\n' "$cands" | cut -f1 | tr '\n' ' ')" == "620 700 " ]] || fail "candidates by size: $cands"
IFS=$'\t' read -r p st rss uid name label root kind tool tst tname <<<"$(printf '%s\n' "$cands" | head -1)"
[[ "$p $uid $name $label $root $kind" == "620 501 node invoiceTotalSum.test.js 600 claude" ]] || fail "node candidate: $p $uid $name $label $root $kind"
[[ "$st" == Wed_Oct_14_09:00:05_2026 && "$rss" == $((20 * G)) ]] || fail "node start/rss: $st $rss"
[[ "$tool|$tst|$tname" == "610|Wed_Oct_14_09:00:00_2026|zsh" ]] || fail "node's tool command, the agent's child: $tool|$tst|$tname"
IFS=$'\t' read -r p _ _ _ name label root kind tool tst tname <<<"$(printf '%s\n' "$cands" | sed -n 2p)"
[[ "$name|$label|$root|$kind|$tool|$tst|$tname" == "Google Chrome|-|-|-|-|-|-" ]] || fail "app candidate: $name|$label|$root|$kind|$tool|$tst|$tname"
# The tool command is the child of the nearest agent: a nested agent's own
# command, never an agent; an agent itself has none.
nested="$(printf '%s\n' "$psfix" | awk '$1 == 610 { $2 = 605 } { print }'; \
    echo "  605   600   501 me    0.0   300000   0:00.10 00:01:00 Wed Oct 14 08:59:00 2026     codex exec run-tests")"
out="$(printf '%s\n' "$nested" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=99999 -v screen=0 -v max=400 -v pids=" 620 605 600 ")"
[[ "$(printf '%s\n' "$out" | awk -F '\t' '{ print $1 ":" $7 ":" $9 }' | tr '\n' ' ')" == "620:600:610 600:600:- 605:600:- " ]] \
    || fail "tool commands under a nested agent: $out"
# A shell someone types in is never the tool command: the guard stops the
# process's own tree again instead.
bare="$(printf '%s\n' "$psfix" | sed 's|/bin/zsh -c node --test test/invoiceTotalSum.test.js|-zsh|')"
out="$(printf '%s\n' "$bare" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=99999 -v screen=0 -v max=400 -v pids=" 620 ")"
[[ "$(printf '%s\n' "$out" | awk -F '\t' '$1 == 620 { print $9 }')" == "-" ]] || fail "a bare shell as the tool command: $out"
pass "candidates carry the tool command: the nearest agent's child, never an agent"
cands="$(printf '%s\n' "$psfix" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=99999 -v screen=$((4 * G)) -v floor=100000 -v max=8)"
[[ "$(printf '%s\n' "$cands" | cut -f1 | tr '\n' ' ')" == "620 700 600 800 " ]] || fail "the floor lets the largest few in under pressure: $cands"
cands="$(printf '%s\n' "$psfix" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=620 -v screen=$((4 * G)) -v floor=0 -v max=8)"
[[ "$(printf '%s\n' "$cands" | cut -f1 | tr '\n' ' ')" == "700 " ]] || fail "never this process or its ancestors: $cands"
cands="$(printf '%s\n' "$psfix" | AGENTS_NAMES="$AGENTS_NAMES" _agents_awk "lib_proc memory" -v self=99999 -v screen=0 -v max=400 -v pids=" 800 600 ")"
[[ "$(printf '%s\n' "$cands" | cut -f1 | tr '\n' ' ')" == "600 800 " ]] || fail "pids picks exactly those: $cands"
pass "candidates: biggest first, label, agent root and kind, the pressure floor, never ourselves, a pid list"

# 3. Warning steps: one per doubling.
[[ "$(_agents_mem_step $((7 * G)) $((8 * G)))" == 0 ]] || fail "step under the warning"
[[ "$(_agents_mem_step $((8 * G)) $((8 * G)))" == 1 ]] || fail "step at the warning"
[[ "$(_agents_mem_step $((17 * G)) $((8 * G)))" == 2 ]] || fail "step past twice the warning"
[[ "$(_agents_mem_step $((40 * G)) $((8 * G)))" == 3 ]] || fail "step past four times the warning"
pass "warning steps: one per doubling of AGENTS_MEM_WARN"

# 4. The guard's decisions, every probe stubbed: a ps fixture, the machine,
#    top's footprints, the kill (which records the token), cwds, root-of.
MACH=$'50331648\t40\tnormal\t1048576\t2097152'   # 48 GB, 40% free
FPS=""
agents_snapshot() { printf '%s\n' "$psfix"; }
agents_mem_machine() { printf '%s\n' "$MACH"; }
# A footprint sample (macOS's path on every platform, MEASURED=0 for Linux's):
# each pid sampled is logged.
_agents_mem_measured() { [[ "${MEASURED:-1}" == 1 ]]; }
real_fp="$(declare -f _agents_mem_fp)"
# FP_RC=124: the sample was cut off (FPS is then what it did read).
_agents_mem_fp() { [[ $# -eq 0 ]] || echo "$*" >> "$tmp/sampled"; [[ -z "$FPS" ]] || printf '%s\n' "$FPS"; return "${FP_RC:-0}"; }
# Whether ps reads the process table (PS_OK=0: inside a sandbox).
_agents_mem_ps_ok() { [[ "${PS_OK:-1}" == 1 ]]; }
_agents_cwds() { local p; for p in "$@"; do printf '%s\t/Users/NAME/work/store\n' "$p"; done; }
agents_root_of() { return 1; }
_agents_kill_unattended() { echo "$*" >> "$tmp/killed"; agents_event "$_AGENTS_EV_KIND" memory "${1%%@*}" node store -; }
reset() { rm -rf "$AGENTS_RUN_DIR" "$AGENTS_DATA_DIR" "$tmp/killed" "$tmp/sampled"; unset _AGENTS_MEM_STATE _AGENTS_MEM_LEVEL _AGENTS_MEM_FREE _AGENTS_MEM_STOPS; }
# One look, in a subshell: each reads the state the last one saved.
tick() { ( AGENTS_NOW="$1" agents_mem_tick ); }

reset
out="$(tick 1000)"
[[ "$(cat "$tmp/killed" 2>/dev/null)" == "" ]] || fail "20 GB is under the 24 GB stop size: nothing stopped"
[[ "$out" == *"node (invoiceTotalSum.test.js) in store holds 20.0G; stopped at 24.0G"* ]] || fail "warning text: $out"
[[ "$out" == *"Google Chrome in store holds 5.0G"* ]] && fail "5 GB is under the 8 GB warning"
grep -q $'\twarn\t620\tnode\tinvoiceTotalSum.test.js\tstore\tclaude:600\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "warn incident: $(cat "$AGENTS_DATA_DIR/memory.tsv")"
pass "past the warning: notified with process, script, project and stop size, recorded in memory.tsv"

out="$(tick 1005)"
[[ -z "$out" ]] || fail "the same step warns once: $out"
FPS=$'620\t'$((30 * G))
out="$(tick 1010)"
[[ "$(cat "$tmp/killed")" == "620@Wed_Oct_14_09:00:05_2026" ]] || fail "a footprint past 24 GB stops it by PID@START: $(cat "$tmp/killed" 2>/dev/null)"
[[ "$out" == *"Stopped node (invoiceTotalSum.test.js) in store: it held 30.0G past the 24.0G limit (claude:600)"* ]] || fail "stop text: $out"
grep -q $'\tstop\t620\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "stop incident"
grep -q $'\tguard\tmemory\t620\t' "$AGENTS_DATA_DIR/events.tsv" || fail "stop event in events.tsv"
pass "the footprint (top) past half the RAM stops it, tree and all, once warned; recorded in memory.tsv and events.tsv"

# Growth: 9 GB to 12 GB in 5 s is 614 MB/s (under a 16 GB warning).
reset
psfix_small="$psfix"
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 9 } { print }')"
FPS=$'620\t'$((9 * G))
out="$(AGENTS_MEM_WARN=16 tick 2000)"
FPS=$'620\t'$((12 * G))
out="$(AGENTS_MEM_WARN=16 tick 2005)"
[[ "$out" == *"is growing 614 MB/s (12.0G now)"* ]] || fail "growth warning: $out"
out="$(AGENTS_MEM_WARN=16 tick 2010)"
[[ "$out" != *growing* ]] || fail "one growth warning per process: $out"
psfix="$psfix_small"
pass "growing faster than AGENTS_MEM_RATE: one warning"

# An agent itself, an app, and warn mode: never stopped. The agent is warned
# about and recorded; the app, outside every agent tree, is only said here.
reset
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 600 { $6 = g * 30 } $1 == 620 { $6 = 1000 } $1 == 700 { $6 = g * 30 } { print }')"
FPS=""
out="$(tick 3000)"
[[ ! -s "$tmp/killed" ]] || fail "an agent or an app past the stop size was stopped: $(cat "$tmp/killed")"
[[ "$out" == *"claude in store holds 30.0G (not stopped by the guard)"* ]] || fail "agent warning: $out"
[[ "$out" == *"Google Chrome in store holds 30.0G (not stopped by the guard)"* ]] || fail "the app's line: $out"
grep -q $'\twarn\t600\tclaude\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "the agent's warn incident: $(cat "$AGENTS_DATA_DIR/memory.tsv")"
! grep -q $'\t700\tGoogle Chrome\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "an app outside every agent tree was recorded: $(cat "$AGENTS_DATA_DIR/memory.tsv")"
reset
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 30 } { print }')"
out="$(AGENTS_MEM_GUARD=warn tick 3100)"
[[ ! -s "$tmp/killed" ]] || fail "AGENTS_MEM_GUARD=warn stopped something"
[[ "$out" == *"(not stopped by the guard)"* ]] || fail "warn mode says it does not stop: $out"
out="$(AGENTS_MEM_GUARD=off tick 3200)"
[[ "$out" == *"off"* && ! -s "$tmp/killed" ]] || fail "off does nothing: $out"
pass "an agent itself is only warned about, an app only said; warn mode never stops; off does nothing"

# Critical pressure: the largest agent-tree process past the warning goes,
# even under the stop size; the turn to critical is recorded once.
reset
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 10 } { print }')"
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
out="$(tick 4000)"
[[ "$(cat "$tmp/killed")" == "620@Wed_Oct_14_09:00:05_2026" ]] || fail "critical pressure stops the largest past the warning"
[[ "$out" == *"while memory pressure is critical"* ]] || fail "critical stop text: $out"
grep -q $'\tpressure\t620\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "pressure incident"
rm -f "$tmp/killed"
psfix="$psfix_small"
out="$(tick 4005)"
[[ "$(grep -c $'\tpressure\t' "$AGENTS_DATA_DIR/memory.tsv")" == 1 ]] || fail "the turn to critical is recorded once"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
pass "critical pressure: the largest agent-tree process past the warning is stopped; the turn recorded once"

# Dry run: says what it would do, records and stops nothing.
reset
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 30 } { print }')"
out="$(AGENTS_DRY_RUN=true tick 5000)"
[[ "$out" == *"would stop node (invoiceTotalSum.test.js) in store (claude:600): 30.0G past the 24.0G limit"* ]] || fail "dry run text: $out"
[[ ! -s "$tmp/killed" && ! -e "$AGENTS_DATA_DIR/memory.tsv" && ! -e "$AGENTS_RUN_DIR/memguard.state" ]] || fail "dry run wrote or stopped something"
psfix="$psfix_small"
pass "dry run: says what it would stop; records, saves and stops nothing"

# AGENTS_MEM_KILL in GB wins over half the RAM.
[[ "$(AGENTS_MEM_KILL=12 _agents_mem_kill_kib 50331648)" == $((12 * G)) ]] || fail "AGENTS_MEM_KILL=12"
[[ "$(_agents_mem_kill_kib 50331648)" == $((24 * G)) ]] || fail "default: half the RAM"
pass "the stop size: AGENTS_MEM_KILL GB, else half the RAM"

# 4b. How often the guard samples a footprint (top costs about half a second
#     of CPU): fix SIZE_620 SIZE_700 — the fixture with node (in claude's
#     tree) and Chrome (yours, in no tree) at those RSS KiB, plus a VM of
#     root's at 6 GB; samples PID — how many looks sampled PID.
vmline="  900     1     0 root    0.0 $((6 * G))   0:10.00 03:00:00 Wed Oct 14 06:00:00 2026     /System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"
fix() { printf '%s\n' "$psfix_small" | awk -v a="$1" -v b="$2" '$1 == 620 { $6 = a } $1 == 700 { $6 = b } { print }'; printf '%s\n' "$vmline"; }
samples() { tr ' ' '\n' < "$tmp/sampled" 2>/dev/null | grep -c "^$1\$" || true; }

# (a) Large processes the guard can never stop: sampled once, not every look;
#     again when RSS moves by an eighth (512 MB at least) or after 5 minutes.
reset
psfix="$(fix 1000 $((6 * G)))"; FPS=""
for t in 6000 6005 6010 6015 6020 6025 6030 6035 6040 6045 6050 6055; do tick "$t" >/dev/null; done
[[ "$(samples 700) $(samples 900)" == "1 1" ]] || fail "12 looks at an app and root's VM: $(samples 700) and $(samples 900) samples, want 1 and 1"
psfix="$(fix 1000 $((6 * G + 300000)))"
tick 6060 >/dev/null
[[ "$(samples 700)" == 1 ]] || fail "300 MB of RSS jitter is no reason to sample: $(samples 700)"
psfix="$(fix 1000 $((7 * G)))"
tick 6065 >/dev/null
[[ "$(samples 700) $(samples 900)" == "2 1" ]] || fail "1 GB more RSS samples it again: $(samples 700) $(samples 900)"
tick 6370 >/dev/null
[[ "$(samples 700) $(samples 900)" == "3 2" ]] || fail "after 5 minutes both are sampled again: $(samples 700) $(samples 900)"
pass "a large process the guard can't stop is sampled once, then on an RSS move or after 5 minutes, not every look"

# (b) In an agent tree: sampled every look while it grows, even with its RSS
#     flat (the compressor), and stopped past AGENTS_MEM_KILL as before.
reset
psfix="$(fix $((5 * G)) $((6 * G)))"
n=0
for gb in 6 10 14 18; do
    FPS=$'620\t'$((gb * G)); n=$((n + 1))
    AGENTS_MEM_KILL=20 tick $((7000 + n * 5)) >/dev/null
    [[ "$(samples 620)" == "$n" ]] || fail "node in claude's tree at ${gb} GB: $(samples 620) samples in $n looks"
done
[[ ! -s "$tmp/killed" ]] || fail "18 GB is under a 20 GB stop size"
FPS=$'620\t'$((22 * G))
out="$(AGENTS_MEM_KILL=20 tick 7025)"
[[ "$(samples 620)" == 5 ]] || fail "sampled on the fifth look too: $(samples 620)"
[[ "$(cat "$tmp/killed")" == "620@Wed_Oct_14_09:00:05_2026" ]] || fail "22 GB past AGENTS_MEM_KILL=20 stops it: $(cat "$tmp/killed" 2>/dev/null)"
[[ "$out" == *"Stopped node (invoiceTotalSum.test.js) in store: it held 22.0G past the 20.0G limit (claude:600)"* ]] || fail "stop text: $out"
[[ "$(samples 700)" == 1 ]] || fail "Chrome, beside it, sampled once: $(samples 700)"
pass "a process the guard could stop is sampled every look while large, and stopped past AGENTS_MEM_KILL"

# (c) One outside every agent tree that grows past the warning is said on
#     stdout (`agents mem check`), once: at once when RSS shows it, at the
#     5-minute look when only the footprint does. Never recorded.
reset
psfix="$(fix 1000 $((6 * G)))"; FPS=""
out="$(tick 8000)"
[[ "$out" != *"Google Chrome"* ]] || fail "6 GB is under the warning: $out"
psfix="$(fix 1000 $((9 * G)))"
out="$(tick 8005)"
[[ "$out" == *"Google Chrome in store holds 9.0G (not stopped by the guard)"* ]] || fail "past the warning by RSS: $out"
out="$(tick 8010)$(tick 8015)$(tick 8020)"
[[ "$out" != *"Google Chrome"* ]] || fail "warned once: $out"
[[ ! -e "$AGENTS_DATA_DIR/memory.tsv" ]] || fail "an app past the warning left an incident: $(cat "$AGENTS_DATA_DIR/memory.tsv")"
reset
psfix="$(fix 1000 $((6 * G)))"; FPS=""
tick 8100 >/dev/null
FPS=$'700\t'$((12 * G))
out="$(tick 8105)$(tick 8110)"
[[ "$out" != *"Google Chrome"* ]] || fail "not sampled again with RSS flat: $out"
out="$(tick 8400)"
[[ "$out" == *"Google Chrome in store holds 12.0G (not stopped by the guard)"* ]] || fail "the 5-minute look warns: $out"
out="$(tick 8405)"
[[ "$out" != *"Google Chrome"* ]] || fail "and only once: $out"
FPS=""
pass "an app past the warning is said once (by RSS at once, by footprint within 5 minutes), never recorded"

# (c2) Who is notified. AGENTS_MEM_QUIET off and the notification stubbed: a
#      process in an agent tree past the warning, or growing fast, is
#      notified and recorded as ever; an app, a browser or another user's
#      process outside every agent tree never is, however large or fast, and
#      leaves no incident for the menu to call recent.
# shellcheck disable=SC2329  # called by _agents_mem_say
_agents_notify() { printf '%s\n' "$1" >> "$tmp/notified"; }
loud() { ( AGENTS_MEM_QUIET=0 AGENTS_NOW="$1" agents_mem_tick ); }
notified() { cat "$tmp/notified" 2>/dev/null; }
reset; rm -f "$tmp/notified"
psfix="$(fix $((9 * G)) $((30 * G)))"; FPS=""    # node 9 GB in claude's tree, Chrome 30 GB, root's VM 6 GB
out="$(loud 8500)"
[[ "$(notified)" == "node (invoiceTotalSum.test.js) in store holds 9.0G; stopped at 24.0G. To mute it: agents mem mute 'node (invoiceTotalSum.test.js)'" ]] || fail "only the agent tree's process is notified: $(notified)"
[[ "$out" == *"Google Chrome in store holds 30.0G (not stopped by the guard)"* ]] || fail "the app is still said to whoever runs the check: $out"
[[ "$(cut -f2,3 "$AGENTS_DATA_DIR/memory.tsv")" == $'warn\t620' ]] || fail "only the agent tree's process is recorded: $(cat "$AGENTS_DATA_DIR/memory.tsv")"
row="$(_agents_mem_tsv_row)"
[[ "$row" == *$'\twarn\tnode (invoiceTotalSum.test.js)\tstore\t'* ]] || fail "the menu's last incident is the agent tree's: $row"
# The app doubles and grows 1 GB/s: still nothing.
rm -f "$tmp/notified"
psfix="$(fix $((9 * G)) $((35 * G)))"; FPS=$'700\t'$((35 * G))
out="$(loud 8505)"
[[ "$out" == *"Google Chrome in store is growing 1024 MB/s (35.0G now)"* ]] || fail "the app's growth is said: $out"
[[ -z "$(notified)" && "$(grep -c . "$AGENTS_DATA_DIR/memory.tsv")" == 1 ]] || fail "an app growing fast was notified or recorded: $(notified) $(cat "$AGENTS_DATA_DIR/memory.tsv")"
out="$(loud 8510)"
[[ "$out" != *"Google Chrome"* ]] || fail "the app's growth is said once: $out"
# Another user's process (root's VM) past the warning: the same.
reset; rm -f "$tmp/notified"
psfix="$(fix 1000 1000 | awk -v g="$G" '$1 == 900 { $6 = g * 20 } { print }')"; FPS=""
out="$(loud 8600)"
[[ "$out" == *"holds 20.0G (not stopped by the guard)"* && -z "$(notified)" && ! -e "$AGENTS_DATA_DIR/memory.tsv" ]] || fail "another user's process: '$out' '$(notified)'"
# In an agent tree, growth is notified and recorded as before.
reset; rm -f "$tmp/notified"
psfix="$(fix $((9 * G)) 1000)"; FPS=$'620\t'$((9 * G))
AGENTS_MEM_WARN=16 loud 8700 >/dev/null
FPS=$'620\t'$((12 * G))
AGENTS_MEM_WARN=16 loud 8705 >/dev/null
[[ "$(notified)" == "node (invoiceTotalSum.test.js) in store is growing 614 MB/s (12.0G now)" ]] || fail "growth in an agent tree is notified: $(notified)"
grep -q $'\tgrow\t620\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "growth in an agent tree is recorded"
# A dry run says the app's line as it is: nothing would be warned.
reset; rm -f "$tmp/notified"
psfix="$(fix 1000 $((30 * G)))"; FPS=""
out="$(AGENTS_DRY_RUN=true loud 8800)"
[[ "$out" == "Google Chrome in store holds 30.0G (not stopped by the guard)" && -z "$(notified)" ]] || fail "dry run, an app: $out"
FPS=""; psfix="$psfix_small"
pass "notifications and incidents: a process in an agent tree as ever; outside every agent tree none, whatever its size or growth"

# (c3) Volume (AGENTS_NOTIFY_QUIET, AGENTS_NOTIFY_OFF): a size or growth
#      warning is silenced (said and recorded as ever, not notified); a stop,
#      a stop that failed and critical pressure never are. The window covers
#      the test's clock in any timezone (its minute is never :59).
ALLDAY=00:00-23:59
reset; rm -f "$tmp/notified"
psfix="$(fix $((9 * G)) 1000)"; FPS=""
out="$(AGENTS_NOTIFY_QUIET="$ALLDAY" loud 8500)"
[[ -z "$(notified)" && "$out" == *"node (invoiceTotalSum.test.js) in store holds 9.0G"* ]] || fail "a size warning in quiet hours: '$(notified)' $out"
[[ "$(cut -f2,3 "$AGENTS_DATA_DIR/memory.tsv")" == $'warn\t620' ]] || fail "a silenced warning is still recorded"
reset; rm -f "$tmp/notified"
out="$(AGENTS_NOTIFY_OFF="idle memory" loud 8500)"
[[ -z "$(notified)" && "$out" == *"holds 9.0G"* ]] || fail "a size warning with the memory kind off: '$(notified)'"
reset; rm -f "$tmp/notified"
out="$(AGENTS_NOTIFY_OFF="idle cleanup" loud 8500)"
[[ "$(notified)" == *"holds 9.0G"* ]] || fail "other kinds off silenced a memory warning"
reset; rm -f "$tmp/notified"
FPS=$'620\t'$((9 * G))
AGENTS_MEM_WARN=16 AGENTS_NOTIFY_QUIET="$ALLDAY" loud 8700 >/dev/null
FPS=$'620\t'$((12 * G))
AGENTS_MEM_WARN=16 AGENTS_NOTIFY_QUIET="$ALLDAY" loud 8705 >/dev/null
[[ -z "$(notified)" ]] || fail "a growth warning in quiet hours: $(notified)"
grep -q $'\tgrow\t620\t' "$AGENTS_DATA_DIR/memory.tsv" || fail "silenced growth is still recorded"
# A stop is notified whatever the settings say.
reset; rm -f "$tmp/notified"
psfix="$(fix $((30 * G)) 1000)"; FPS=$'620\t'$((30 * G))
out="$(AGENTS_NOTIFY_QUIET="$ALLDAY" AGENTS_NOTIFY_OFF="memory cleanup" loud 8900)"
[[ "$(notified)" == "Stopped node (invoiceTotalSum.test.js) in store: it held 30.0G"* && -s "$tmp/killed" ]] || fail "a stop in quiet hours is not notified: '$(notified)' $out"
# Critical pressure too, and with it the size warning (warn mode stops nothing).
reset; rm -f "$tmp/notified"
psfix="$(fix $((10 * G)) 1000)"; FPS=""
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
out="$(AGENTS_MEM_GUARD=warn AGENTS_NOTIFY_QUIET="$ALLDAY" AGENTS_NOTIFY_OFF=memory loud 9000)"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
[[ "$(notified)" == *"Memory pressure is critical: node (invoiceTotalSum.test.js) in store holds the most"* ]] || fail "critical pressure in quiet hours is not notified: '$(notified)' $out"
[[ "$(notified)" == *"in store holds 10.0G"* ]] || fail "under critical pressure the size warning is not silenced either: $(notified)"
FPS=""; psfix="$psfix_small"
# The kinds: the two nothing silences, the default (the answer to a click).
# shellcheck disable=SC2034  # the settings _agents_notify_muted reads
(
    AGENTS_NOTIFY_QUIET="$ALLDAY" AGENTS_NOTIFY_OFF="permission idle teammate done update cleanup memory" AGENTS_NOW=8500
    for k in critical action ""; do ! _agents_notify_muted "$k" || fail "kind '$k' can be silenced"; done
    for k in cleanup memory; do _agents_notify_muted "$k" || fail "kind '$k' is not silenced"; done
    AGENTS_NOTIFY_OFF=""
    _agents_notify_muted cleanup || fail "quiet hours do not silence a cleanup"
    AGENTS_NOTIFY_QUIET=""
    ! _agents_notify_muted cleanup || fail "silenced with no setting"
    AGENTS_NOTIFY_OFF=memory
    _agents_notify_muted memory && ! _agents_notify_muted cleanup || fail "AGENTS_NOTIFY_OFF=memory"
) || exit 1
pass "quiet hours and AGENTS_NOTIFY_OFF silence a size or growth warning (still said and recorded); never a stop, critical pressure, or the answer to a click"

# (d) Under critical pressure every candidate is sampled, and the largest
#     agent-tree process past the warning is stopped; free memory falling
#     faster than AGENTS_MEM_RATE samples them all too.
reset
psfix="$(fix $((6 * G)) $((6 * G)))"
FPS=$'620\t'$((7 * G))
tick 9000 >/dev/null; tick 9005 >/dev/null
[[ "$(samples 700) $(samples 620)" == "1 2" ]] || fail "before the pressure: $(samples 700) $(samples 620)"
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
FPS=$'620\t'$((10 * G))
out="$(tick 9010)"
[[ "$(samples 700) $(samples 900) $(samples 620)" == "2 2 3" ]] || fail "critical samples them all: $(samples 700) $(samples 900) $(samples 620)"
[[ "$(cat "$tmp/killed")" == "620@Wed_Oct_14_09:00:05_2026" ]] || fail "critical pressure stops node at a 10 GB footprint (6 GB RSS)"
[[ "$out" == *"while memory pressure is critical"* ]] || fail "critical stop text: $out"
reset
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
psfix="$(fix 1000 $((6 * G)))"; FPS=""
tick 9100 >/dev/null; tick 9105 >/dev/null
[[ "$(samples 700)" == 1 ]] || fail "steady: $(samples 700)"
MACH=$'50331648\t30\tnormal\t1048576\t2097152'   # 4.8 GB gone in 5 s
tick 9110 >/dev/null
[[ "$(samples 700) $(samples 900)" == "2 2" ]] || fail "free memory falling fast samples them all: $(samples 700) $(samples 900)"
tick 9115 >/dev/null
[[ "$(samples 700)" == 2 ]] || fail "and steady again: $(samples 700)"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
pass "critical pressure or fast-falling free memory samples every candidate; the largest agent-tree one past the warning is stopped"

# Where RSS is the footprint (Linux), nothing is ever sampled; RSS decides.
reset
psfix="$(fix $((30 * G)) $((6 * G)))"
out="$(MEASURED=0 tick 9200)"
[[ ! -e "$tmp/sampled" ]] || fail "sampled off macOS: $(cat "$tmp/sampled")"
[[ "$(cat "$tmp/killed")" == "620@Wed_Oct_14_09:00:05_2026" ]] || fail "30 GB of RSS stops it off macOS"
psfix="$psfix_small"
pass "off macOS no footprint is sampled and RSS decides, every look"

# 4c. When the guard looks next (_AGENTS_MEM_NEXT): POLL while anything needs
#     watching, IDLE otherwise, a minute with no agent session; clamped.
next() { ( AGENTS_NOW="$1" agents_mem_tick >/dev/null; echo "$_AGENTS_MEM_NEXT" ); }
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
quiet="$(printf '%s\n' "$psfix_small" | awk '$1 == 620 || $1 == 700 { $6 = 1000 } { print }')"
reset; psfix="$psfix_small"; FPS=""
[[ "$(next 7000)" == 5 ]] || fail "a candidate past half the warning keeps the poll at 5 s"
reset; psfix="$quiet"
[[ "$(next 7100)" == 20 ]] || fail "nothing large, an agent running: the idle interval, 20 s"
[[ "$(AGENTS_MEM_IDLE=10 next 7100)" == 10 ]] || fail "AGENTS_MEM_IDLE is honoured"
[[ "$(AGENTS_MEM_IDLE=2 next 7100)" == 5 ]] || fail "idle is never below the poll"
reset; psfix="$(printf '%s\n' "$quiet" | awk '$1 != 600 && $1 != 620 { print }')"
MACH=$'134217728\t40\tnormal\t1048576\t2097152'
[[ "$(next 7200)" == 60 ]] || fail "no agent session at all (128 GB, a bound past the minute): 60 s"
[[ "$(AGENTS_MEM_IDLE=90 next 7205)" == 76 ]] || fail "no agent session (128 GB), AGENTS_MEM_IDLE=90: the safety bound, (64 - 4) GB at 800 MB/s, 76 s"
# ... never past the safety bound: 48 GB, (24 - 4) GB at 800 MB/s is 25 s; 16 GB
# (a 4.8 GB warning, 60 % of the 8 GB stop), (8 - 2.4) GB at 800 MB/s, 7 s.
MACH=$'16777216\t40\tnormal\t1048576\t2097152'
[[ "$(next 7210)" == 7 ]] || fail "no agent session on 16 GB: the minute exceeds the 7 s safety bound"
[[ "$(AGENTS_MEM_IDLE=90 next 7220)" == 7 ]] || fail "no agent session on 16 GB, AGENTS_MEM_IDLE=90: past the 7 s safety bound"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
[[ "$(next 7230)" == 25 ]] || fail "no agent session on 48 GB: the minute exceeds the 25 s safety bound"
# Pressure, or free memory falling at half the rate, keep the poll.
reset; psfix="$quiet"; MACH=$'50331648\t40\twarn\t1048576\t2097152'
[[ "$(next 7300)" == 5 ]] || fail "memory pressure warn keeps the poll"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
reset; psfix="$quiet"
tick 7400 >/dev/null                                      # saves free 40% at 7400
MACH=$'50331648\t39\tnormal\t1048576\t2097152'            # 1% of 48 GB in 4 s: ~125 MB/s, past half of 200
[[ "$(next 7404)" == 5 ]] || fail "free memory falling at half the rate keeps the poll"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
# The clamp: a 16 GB machine stops at 8 GB and half its 4.8 GB warning is
# 2.4 GB; a runaway at 4 x 200 MB/s covers 5.6 GB in 7 s, so the interval
# cannot exceed 7.
reset; psfix="$quiet"; MACH=$'16777216\t40\tnormal\t1048576\t2097152'
[[ "$(AGENTS_MEM_IDLE=60 next 7500)" == 7 ]] || fail "idle clamped to the runaway's time to the stop size"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
[[ "$(AGENTS_MEM_IDLE=60 next 7600)" == 25 ]] || fail "48 GB: (24 - 4) GB at 800 MB/s is 25 s"
# A runaway still stops within one interval: an idle look, then it jumps past
# the stop size, and the very next look stops it.
reset; psfix="$quiet"
[[ "$(next 7700)" == 20 ]] || fail "idle before the runaway"
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 30 } { print }')"
FPS=""
tick 7720 >/dev/null
[[ "$(cat "$tmp/killed" 2>/dev/null)" == "620@Wed_Oct_14_09:00:05_2026" ]] || fail "the look after an idle interval stops a runaway past the stop size"
psfix="$psfix_small"; reset
pass "adaptive poll: poll while watching, idle otherwise, a minute without an agent; clamped; a runaway still stops at the next look"

# 4d. Thresholds by RAM: the warning is AGENTS_MEM_WARN (8 GB) or 60 % of the
#     stop size (half the RAM), the smaller; it always comes before the stop.
for gb in 8 16 32 64; do
    s="$(_agents_mem_kill_kib $((gb * G)))"; w="$(_agents_mem_warn_kib "$s")"
    case $gb in
        8)  want="$((4 * G)) 2516582" ;;    # stop 4 GB, warn 2.4 GB
        16) want="$((8 * G)) 5033164" ;;    # stop 8 GB, warn 4.8 GB
        32) want="$((16 * G)) $((8 * G))" ;;
        64) want="$((32 * G)) $((8 * G))" ;;
    esac
    [[ "$s $w" == "$want" ]] || fail "$gb GB: stop $s, warn $w; want $want"
    [[ $w -lt $s ]] || fail "$gb GB: the warning ($w) is not under the stop ($s)"
done
[[ "$(AGENTS_MEM_WARN=2 _agents_mem_warn_kib $((8 * G)))" == $((2 * G)) ]] || fail "a lower AGENTS_MEM_WARN wins"
[[ "$(AGENTS_MEM_KILL=6 _agents_mem_warn_kib "$(AGENTS_MEM_KILL=6 _agents_mem_kill_kib $((64 * G)))")" == 3774873 ]] || fail "AGENTS_MEM_KILL=6: warn at 3.6 GB"
# On 16 GB and 8 GB a runaway is warned about, then stopped, and screened
# (sampled) from half the warning.
for m in 16 8; do
    reset; MACH="$((m * G))"$'\t40\tnormal\t1048576\t2097152'
    small=$((m * G * 3 / 20))   # 15 % of the RAM: past half the warning, under it
    psfix="$(printf '%s\n' "$psfix_small" | awk -v k="$small" '$1 == 620 { $6 = k } $1 == 700 { $6 = 1000 } { print }')"
    FPS=""
    out="$(tick 11000)"
    [[ "$(samples 620)" == 1 && -z "$out" ]] || fail "$m GB: $small KiB is screened, not warned about: $(samples 620) '$out'"
    FPS=$'620\t'$((m * G * 2 / 5))   # 40 % of the RAM: past the warning, under the stop
    out="$(tick 11005)"
    [[ "$out" == *"holds"*"; stopped at $((m / 2)).0G"* && ! -s "$tmp/killed" ]] || fail "$m GB: warned first: $out"
    FPS=$'620\t'$((m * G * 11 / 20))
    out="$(tick 11010)"
    [[ "$out" == *"Stopped node"* && -s "$tmp/killed" ]] || fail "$m GB: then stopped: $out"
done
MACH=$'50331648\t40\tnormal\t1048576\t2097152'; FPS=""; psfix="$psfix_small"
pass "thresholds on 8, 16, 32 and 64 GB: a warning before the stop on each; screening from half the warning"

# 4e. A runner that starts the runaway again: the same script under the same
#     tool command stopped again within _AGENTS_MEM_RESPAWN stops that command
#     (pid 610, the agent's child), never the agent; outside the window, or
#     another script, stops only the process again.
# worker PID CLOCK SCRIPT — the fixture with node 620 replaced by PID (started
# at CLOCK) running SCRIPT at 30 GB.
worker() {
    printf '%s\n' "$psfix_small" | awk -v g="$G" -v p="$1" -v c="$2" -v js="$3" \
        '$1 == 620 { $1 = p; $6 = g * 30; $12 = c; gsub(/invoiceTotalSum\.test\.js/, js) } { print }'
}
killed() { tr '\n' ' ' < "$tmp/killed" 2>/dev/null; }
reset
psfix="$(worker 620 09:00:05 invoiceTotalSum.test.js)"
tick 12000 >/dev/null
psfix="$(worker 621 09:00:50 invoiceTotalSum.test.js)"
out="$(tick 12040)"
[[ "$(killed)" == "620@Wed_Oct_14_09:00:05_2026 610@Wed_Oct_14_09:00:00_2026 " ]] || fail "the respawn stops the tool command: $(killed)"
[[ "$out" == *"Stopped zsh in store, the command that keeps starting node (invoiceTotalSum.test.js): it held 30.0G past the 24.0G limit again 40s after the last stop (claude:600)"* ]] || fail "escalation text: $out"
line="$(grep $'\tescalate\t' "$AGENTS_DATA_DIR/memory.tsv")"
[[ "$line" == *$'\tescalate\t610\tzsh\tinvoiceTotalSum.test.js\tstore\tclaude:600\t'* \
    && "$line" == *$'\tnode (invoiceTotalSum.test.js) stopped again 40s after the guard stopped pid 620 under the same command' ]] || fail "escalate incident: $line"
grep -q $'\tguard\tmemory\t610\t' "$AGENTS_DATA_DIR/events.tsv" || fail "the escalation in events.tsv"
# Outside the window: only the process again.
reset
psfix="$(worker 620 09:00:05 invoiceTotalSum.test.js)"; tick 13000 >/dev/null
psfix="$(worker 621 09:02:10 invoiceTotalSum.test.js)"; tick 13121 >/dev/null
[[ "$(killed)" == "620@Wed_Oct_14_09:00:05_2026 621@Wed_Oct_14_09:02:10_2026 " ]] || fail "121 s later is a new runaway: $(killed)"
# Another script under the same command: only the process.
reset
psfix="$(worker 620 09:00:05 invoiceTotalSum.test.js)"; tick 14000 >/dev/null
psfix="$(worker 621 09:00:50 other.test.js)"; tick 14030 >/dev/null
[[ "$(killed)" == "620@Wed_Oct_14_09:00:05_2026 621@Wed_Oct_14_09:00:50_2026 " ]] || fail "another script is not a respawn: $(killed)"
# Node straight under the agent: its tool command is itself, so the agent is
# never the one stopped.
reset
psfix="$(worker 620 09:00:05 invoiceTotalSum.test.js | awk '$1 == 620 { $2 = 600 } { print }')"; tick 15000 >/dev/null
psfix="$(worker 621 09:00:50 invoiceTotalSum.test.js | awk '$1 == 621 { $2 = 600 } { print }')"; tick 15010 >/dev/null
[[ "$(killed)" == "620@Wed_Oct_14_09:00:05_2026 621@Wed_Oct_14_09:00:50_2026 " ]] || fail "under the agent itself: $(killed)"
# Under a nested agent (claude > codex > zsh > node): the nested agent's
# child, zsh, never codex or claude.
reset
nest() { worker "$@" | awk '$1 == 610 { $2 = 605 } { print }'; echo "  605   600   501 me    0.0   300000   0:00.10 00:01:00 Wed Oct 14 08:59:00 2026     codex exec run-tests"; }
psfix="$(nest 620 09:00:05 invoiceTotalSum.test.js)"; tick 16000 >/dev/null
psfix="$(nest 621 09:00:50 invoiceTotalSum.test.js)"; tick 16010 >/dev/null
[[ "$(killed)" == "620@Wed_Oct_14_09:00:05_2026 610@Wed_Oct_14_09:00:00_2026 " ]] || fail "nested agent: $(killed)"
# A dry run says what it would stop.
reset
psfix="$(worker 620 09:00:05 invoiceTotalSum.test.js)"; tick 17000 >/dev/null
psfix="$(worker 621 09:00:50 invoiceTotalSum.test.js)"; out="$(AGENTS_DRY_RUN=true tick 17020)"
[[ "$out" == "would stop zsh (pid 610), the command running node (invoiceTotalSum.test.js) in store (claude:600): node (invoiceTotalSum.test.js) stopped again 20s after the guard stopped pid 620 under the same command" ]] || fail "dry run escalation: $out"
[[ "$(killed)" == "620@Wed_Oct_14_09:00:05_2026 " ]] || fail "the dry run stopped something: $(killed)"
psfix="$psfix_small"
# Stops older than the window leave the state file and the loop's memory.
out="$( _AGENTS_MEM_STATE="" _AGENTS_MEM_LEVEL=normal _AGENTS_MEM_STOPS=$'1000\t610@x\tnode\t620\n1100\t610@x\tnode\t621\n'
    AGENTS_NOW=1150 _agents_mem_state_save; printf '%s|' "$_AGENTS_MEM_STOPS"; grep -c '^stop' "$AGENTS_RUN_DIR/memguard.state")"
[[ "$out" == $'1100\t610@x\tnode\t621\n|1' ]] || fail "stops pruned to the window: $out"
pass "a runaway started again under the same tool command within 120 s stops that command; never the agent; not outside the window or for another script"

# 4f. A probe cut off is no reading: no stop, no new warning, the last
#     footprint stands; the next good sample goes on from there.
reset
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 5 } { print }')"
FPS=$'620\t'$((20 * G))
out="$(tick 18000)"
[[ "$out" == *"holds 20.0G; stopped at 24.0G"* ]] || fail "warned at 20 GB: $out"
before="$(grep '^620@' "$AGENTS_RUN_DIR/memguard.state")"
FPS=""; out="$(FP_RC=124 tick 18005)"
[[ -z "$out" && ! -s "$tmp/killed" ]] || fail "a cut-off probe warned or stopped: $out"
[[ "$(grep '^620@' "$AGENTS_RUN_DIR/memguard.state")" == "$before" ]] || fail "the last footprint stands: $(grep '^620@' "$AGENTS_RUN_DIR/memguard.state") (was $before)"
FPS=$'620\t'$((20 * G)); out="$(tick 18010)"
[[ -z "$out" ]] || fail "no second warning for the same step after a cut-off look: $out"
# End to end, with the real sample and both probes hanging: the look ends
# within the cut-offs, stops nothing, and the heartbeat after it advances.
reset
SECONDS=0
(
    eval "$real_fp"
    # shellcheck disable=SC2329  # called by the real _agents_mem_fp
    _agents_mem_footprint() { _agents_timeout 1 sh -c 'exec sleep 30'; }
    # shellcheck disable=SC2329  # called by the real _agents_mem_fp
    _agents_mem_top() { _agents_timeout 1 sh -c 'exec sleep 30'; }
    OSTYPE=darwin25 AGENTS_NOW=18100 agents_mem_tick >/dev/null
    AGENTS_NOW=18100 _agents_mem_beat
)
[[ $SECONDS -lt 10 && ! -s "$tmp/killed" ]] || fail "hung probes: ${SECONDS}s, killed $(killed)"
[[ "$(cat "$AGENTS_RUN_DIR/memguard.beat")" == "18100 5" ]] || fail "heartbeat: $(cat "$AGENTS_RUN_DIR/memguard.beat" 2>/dev/null)"
grep -q '^620@' "$AGENTS_RUN_DIR/memguard.state" || fail "the look saved its state"
FPS=""; psfix="$psfix_small"
pass "a probe cut off: no stop, no warning, the last footprint stands; the look ends and the heartbeat advances"
# A ps snapshot that hangs is cut off too: the look ends there, keeps its
# state as it was and stops nothing, and the heartbeat after it advances.
reset
OSTYPE=darwin25 AGENTS_NOW=18100 agents_mem_tick >/dev/null
cp "$AGENTS_RUN_DIR/memguard.state" "$tmp/state.before"
SECONDS=0
(
    # shellcheck disable=SC2329  # called by agents_mem_tick
    agents_snapshot() { sh -c 'exec sleep 30'; }
    _AGENTS_MEM_PROBE_WAIT=1 OSTYPE=darwin25 AGENTS_NOW=18105 agents_mem_tick >/dev/null
    AGENTS_NOW=18105 _agents_mem_beat
)
[[ $SECONDS -lt 10 && ! -s "$tmp/killed" ]] || fail "hung snapshot: ${SECONDS}s, killed $(killed)"
cmp -s "$tmp/state.before" "$AGENTS_RUN_DIR/memguard.state" || fail "a cut-off snapshot changed the state"
[[ "$(cat "$AGENTS_RUN_DIR/memguard.beat")" == "18105 5" ]] || fail "heartbeat after a hung snapshot: $(cat "$AGENTS_RUN_DIR/memguard.beat" 2>/dev/null)"
pass "a ps snapshot cut off: the look ends, nothing stopped, its state kept; the heartbeat advances"

# 4f2. A warning is said once per process, not once per sighting. One whose
#      RSS falls out of the candidates (a VM, a JVM: the footprint is mostly
#      compressed) and comes back is not warned about again while it lives;
#      a new process under the same pid is. One that sits at the warning
#      size is not warned about at each crossing, only after it fell an
#      eighth under it.
reset
big="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 5 } { print }')"
low="$(printf '%s\n' "$psfix_small" | awk '$1 == 620 { $6 = 900000 } { print }')"
psfix="$big"; FPS=$'620\t'$((9 * G))
out="$(tick 11000)"
[[ "$out" == *"node (invoiceTotalSum.test.js) in store holds 9.0G"* ]] || fail "past the warning by footprint: $out"
psfix="$low"; FPS=""
out="$(tick 11005)$(tick 11010)"
[[ -z "$out" ]] || fail "out of the candidates: nothing to say: $out"
grep -q '^620@' "$AGENTS_RUN_DIR/memguard.state" || fail "its state was dropped while it runs: $(cat "$AGENTS_RUN_DIR/memguard.state")"
psfix="$big"; FPS=$'620\t'$((9 * G))
out="$(tick 11015)$(tick 11020)"
[[ -z "$out" ]] || fail "back among the candidates at the same step: warned again: $out"
[[ "$(grep -c $'\twarn\t620\t' "$AGENTS_DATA_DIR/memory.tsv")" == 1 ]] || fail "one warn incident: $(cat "$AGENTS_DATA_DIR/memory.tsv")"
# At the line: 7.9 GB, then 8.1 GB again, is the same step; 6 GB is not.
FPS=$'620\t'$((79 * G / 10)); out="$(tick 11025)"
FPS=$'620\t'$((81 * G / 10)); out+="$(tick 11030)"
[[ -z "$out" ]] || fail "crossing the warning size again from just under it: $out"
FPS=$'620\t'$((6 * G)); out="$(tick 11035)"
FPS=$'620\t'$((9 * G)); out+="$(tick 11040)"
[[ "$out" == *"holds 9.0G"* ]] || fail "back past the warning after falling well under it: $out"
# Out of the candidates again, then critical pressure brings it back (the
# floor) with the probe cut off: it is judged by its RSS, never by the 9 GB
# it held before it left, so it is not stopped.
psfix="$low"; FPS=""
tick 11045 >/dev/null
[[ "$(grep '^620@' "$AGENTS_RUN_DIR/memguard.state")" == "620@Wed_Oct_14_09:00:05_2026 1 0 0 1 0" ]] || fail "kept: its step and grew (6 to 9 GB in 5 s) only: $(cat "$AGENTS_RUN_DIR/memguard.state")"
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
rm -f "$tmp/killed" "$tmp/sampled"
out="$(FP_RC=124 tick 11050)"
[[ ! -s "$tmp/killed" ]] || fail "stopped for a footprint it held before it left: $out"
[[ "$out" != *"Stopped"* && "$out" != *"holds 9.0G"* ]] || fail "judged by an old footprint: $out"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
# Back in view: sampled at once, not after _AGENTS_MEM_RECHECK.
psfix="$big"; FPS=$'620\t'$((9 * G)); rm -f "$tmp/sampled"
out="$(tick 11055)"
[[ "$(samples 620)" == 1 && -z "$out" ]] || fail "back in view: sampled at once, and nothing new to say: $(samples 620) $out"
# Its pid given to another process while its line is kept: that one is new.
psfix="$low"; FPS=""
tick 11060 >/dev/null
grep -q '^620@Wed_Oct_14_09:00:05_2026 ' "$AGENTS_RUN_DIR/memguard.state" || fail "kept before the pid is reused: $(cat "$AGENTS_RUN_DIR/memguard.state")"
psfix="$(printf '%s\n' "$big" | sed 's/09:00:05 2026 /09:30:00 2026 /')"; FPS=$'620\t'$((9 * G))
[[ "$psfix" == *"09:30:00 2026 /usr/local/bin/node"* ]] || fail "fixture: a new start for pid 620"
out="$(tick 11065)"
[[ "$out" == *"holds 9.0G"* ]] || fail "a new process under the same pid is warned about: $out"
! grep -q '^620@Wed_Oct_14_09:00:05_2026 ' "$AGENTS_RUN_DIR/memguard.state" || fail "the old process's line outlived it: $(cat "$AGENTS_RUN_DIR/memguard.state")"
# Gone: nothing kept.
psfix="$(printf '%s\n' "$psfix_small" | awk '$1 != 620')"; FPS=""
tick 11070 >/dev/null
! grep -q '^620@' "$AGENTS_RUN_DIR/memguard.state" || fail "a process that ended kept its state: $(cat "$AGENTS_RUN_DIR/memguard.state")"
psfix="$psfix_small"; FPS=""
pass "one warning per process and step: not again when it returns to the candidates or hovers at the line; again after a real fall, or for a new process; never judged by a footprint from before it left"

# 4g. The guard's state from its lock and heartbeat: on, stalled past three
#     polls, unknown when ps can't read the process table (a sandbox).
reset
mkdir -p "$AGENTS_RUN_DIR/memguard.lock"
echo "4242 Wed_Oct_14_06:00:00_2026" > "$AGENTS_RUN_DIR/memguard.lock/holder"
# shellcheck disable=SC2329  # the stubs are called by _agents_mem_guard_state
gstate() { ( _agents_holder_check() { return "${HOLDER_RC:-0}"; }; _agents_mem_woke() { REPLY="${WOKE:-}"; }; AGENTS_NOW="$1" _agents_mem_guard_state ); }
[[ "$(gstate 1000)" == "on 4242" ]] || fail "no heartbeat yet (a guard from before it had one): on"
echo "1000 5" > "$AGENTS_RUN_DIR/memguard.beat"
# Three polls, three cut-offs (the snapshot and two probes, 5 s each) and
# the kill grace (3 s): 33 s.
[[ "$(gstate 1033)" == "on 4242" ]] || fail "a heartbeat three slow looks old is on"
[[ "$(gstate 1034)" == "stalled 4242 34" ]] || fail "past three slow looks: $(gstate 1034)"
# The Mac slept past the heartbeat: counted from the wake, not the beat.
[[ "$(WOKE=5000 gstate 5020)" == "on 4242" ]] || fail "just woke: on, not stalled for the night"
[[ "$(WOKE=5000 gstate 5034)" == "stalled 4242 34" ]] || fail "no look 34 s after waking: $(WOKE=5000 gstate 5034)"
[[ "$(WOKE=900 gstate 1040)" == "stalled 4242 40" ]] || fail "a wake before the heartbeat changes nothing: $(WOKE=900 gstate 1040)"
[[ "$(WOKE=9999 gstate 1040)" == "stalled 4242 40" ]] || fail "a wake time after now is ignored: $(WOKE=9999 gstate 1040)"
[[ "$(WOKE=junk gstate 1040)" == "stalled 4242 40" ]] || fail "no wake time: as before"
echo "1000 60" > "$AGENTS_RUN_DIR/memguard.beat"
[[ "$(gstate 1198)" == "on 4242" ]] || fail "idle at a minute: three of those and a slow look"
[[ "$(gstate 1199)" == "stalled 4242 199" ]] || fail "idle, stalled: $(gstate 1199)"
# The wake time, from sysctl's kern.waketime, on macOS only.
# shellcheck disable=SC2329  # called by _agents_mem_woke
( sysctl() { echo '{ sec = 1796773635, usec = 630693 } Tue Dec  8 18:47:15 2026'; }
  OSTYPE=darwin25 _agents_mem_woke; [[ "$REPLY" == 1796773635 ]] || fail "kern.waketime: $REPLY"
  OSTYPE=linux-gnu _agents_mem_woke; [[ -z "$REPLY" ]] || fail "not macOS: no wake time ($REPLY)"
  sysctl() { return 1; }
  OSTYPE=darwin25 _agents_mem_woke; [[ -z "$REPLY" ]] || fail "sysctl refused: no wake time ($REPLY)" )
# A stop in this same look is a sibling, not a respawn.
( _AGENTS_MEM_STOPS=$'500\tz@s\tnode (x.test.js)\t620'
  _agents_mem_respawned "z@s" "node (x.test.js)" 500 && exit 1
  _agents_mem_respawned "z@s" "node (x.test.js)" 540 ) || fail "respawned: the same look must not count, a later one must"
[[ "$(HOLDER_RC=2 gstate 1000)" == unknown ]] || fail "ps can't tell whose the holder is: unknown"
rm -rf "$AGENTS_RUN_DIR/memguard.lock"
[[ "$(PS_OK=0 gstate 1000)" == unknown ]] || fail "no holder, and ps reads nothing: unknown"
[[ "$(gstate 1000)" == none ]] || fail "no holder, ps fine, no LaunchAgent: none"
pass "guard state: on, stalled once the heartbeat is three polls old (counted from the last wake), unknown when the process table can't be read"

# 4h. `agents mem`: the stalled guard, the escalation (counted with the stops,
#     pointing at the log, its why under it), and in a sandbox, no "not running".
reset
# shellcheck disable=SC2329  # the stubs are called by _agents_mem_show
show() { ( _agents_mem_top() { return "${TOP_RC:-0}"; }; OSTYPE=darwin25; _agents_mem_guard_state() { echo "$GS"; }; AGENTS_NOW=12100 AGENTS_WIDTH=120 _agents_mem_show ); }
mkdir -p "$AGENTS_DATA_DIR"
printf '%s\n' $'12000\tstop\t620\tnode\tinvoiceTotalSum.test.js\tstore\tclaude:600\t31457280\t10485760\t3\t2097152' \
    $'12040\tescalate\t610\tzsh\tinvoiceTotalSum.test.js\tstore\tclaude:600\t31457280\t10485760\t3\t2097152\tnode (invoiceTotalSum.test.js) stopped again 40s after the guard stopped pid 620 under the same command' \
    > "$AGENTS_DATA_DIR/memory.tsv"
out="$(GS="stalled 42 125" show)"
[[ "$out" == *"GUARD   stalled (pid 42, no look for 2m; agents mem restart) · kill · 2 stops in 7 days, 1 escalated to the tool command (agents mem log)"* ]] || fail "stalled and escalation summary: $out"
[[ "$out" == *"escalate zsh (invoiceTotalSum.test.js)"*$'\n'*"node (invoiceTotalSum.test.js) stopped again 40s after the guard stopped pid 620 under the same command"* ]] || fail "the escalation and why in the incidents: $out"
[[ "$(HOME="$tmp" show)" == *"INCIDENTS (~/data/memory.tsv; agents mem log)"* ]] || fail "the incidents' path under HOME starts with a bare ~ (bash 3.2 keeps a quoted \\~): $out"
out="$(GS=unknown MACH=$'50331648\t-\t-\t-\t-' show)"
[[ "$out" == *"GUARD   unknown: the process table can't be read from inside a sandbox"* ]] || fail "sandbox guard wording: $out"
[[ "$out" == *"MEMORY  unknown: can't be read from inside a sandbox"* ]] || fail "sandbox memory wording: $out"
[[ "$out" != *"not running"* && "$out" != *"pressure -"* ]] || fail "a sandbox reads as a guard that is down: $out"
out="$(GS=unknown MACH=$'50331648\t40\t-\t-\t-' show)"
[[ "$out" == *"60% used of 48.0G · pressure can't be read from inside a sandbox"* ]] || fail "free memory read, pressure not: $out"
out="$(GS="on 42" TOP_RC=124 show)"
[[ "$out" == *"top did not answer in 5 s: no footprints this time"* ]] || fail "a top cut off is said: $out"
pass "agents mem: stalled, escalations with why and the log, and a sandbox said as such"

# 4i. Mutes: `agents mem mute` holds a program's size warnings back, by its
#     identity (not its pid) and up to a ceiling over the size it was muted
#     at; AGENTS_MEM_IGNORE does it from the settings. Never a stop, never the
#     growth warning, never while memory pressure is critical.
# ideafix PID CLOCK KIB — claude's tree with an IDE started from its shell
# (PID, started at CLOCK, holding KIB), node and Chrome small.
ideafix() {
    printf '%s\n' "$psfix_small" | awk '$1 == 620 || $1 == 700 { $6 = 1000 } { print }'
    echo "  $1   610   501 me    2.0 $3   1:00.00 00:10:00 Wed Oct 14 $2 2026     /Applications/IntelliJ IDEA.app/Contents/MacOS/idea"
}
mem() { local t="$1"; shift; ( AGENTS_NOW="$t" TZ=UTC agents_mem "$@" ); }
MUTES="$AGENTS_RUN_DIR/memguard.mutes"
warns() { grep -c $'\twarn\t' "$AGENTS_DATA_DIR/memory.tsv" 2>/dev/null || true; }
DAY=86400
MACH=$'50331648\t40\tnormal\t1048576\t2097152'; FPS=""

# (a) A warning names the command; a mute by pid is the program's, at the
#     size it holds; the process it was warned about and a new one of the
#     same program are then quiet under the ceiling (9 GB: 13.5 GB).
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)))"
out="$(loud 20000)"
[[ "$out" == "idea in store holds 9.0G; stopped at 24.0G" ]] || fail "the IDE's warning: $out"
[[ "$(notified)" == "idea in store holds 9.0G; stopped at 24.0G. To mute it: agents mem mute idea" ]] || fail "the notification names the mute: $(notified)"
out="$(mem 20005 mute 640)" || fail "mute by pid failed: $out"
[[ "$out" == "muted idea at 9.0G: no size warning about it under 13.5G (ends: Jan 31, 30 days after it last applied)"$'\n'"still on: its stop size, the growth warning, and every warning while memory pressure is critical (agents mem unmute idea)" ]] \
    || fail "mute by pid says what it muted: $out"
[[ "$(cat "$MUTES")" == $'idea\t'$((9 * G))$'\t20005\t20005\t2592000\t0' ]] || fail "the mute's line: $(cat "$MUTES")"
[[ "$(_agents_mem_mute_ceil $((9 * G)); echo "$REPLY")" == $((27 * G / 2)) ]] || fail "ceiling of 9 GB: half as much again"
[[ "$(_agents_mem_mute_ceil $((3 * G)); echo "$REPLY")" == $((5 * G)) ]] || fail "ceiling of 3 GB: 2 GB more"
rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((12 * G)))"; out="$(loud 20600)"
psfix="$(ideafix 641 09:20:00 $((9 * G)))"; out+="$(loud 21200)"
psfix="$(ideafix 641 09:20:00 $((13 * G)))"; out+="$(loud 21800)"
[[ -z "$out" && -z "$(notified)" && "$(warns)" == 1 ]] || fail "muted under the ceiling, the same process and a restart: '$out' '$(notified)' $(warns)"
# Past the ceiling: one warning, saying what it outgrew; not again when it
# hovers there, nor after the guard lost sight of it.
psfix="$(ideafix 641 09:20:00 $((14 * G)))"; out="$(loud 22400)"
[[ "$out" == "idea in store holds 14.0G: it grew past what you muted (9.0G, quiet up to 13.5G); stopped at 24.0G" ]] || fail "past the ceiling: $out"
[[ "$(notified)" == "$out. To mute it: agents mem mute idea" && "$(warns)" == 2 ]] || fail "past the ceiling is notified and recorded: $(notified)"
grep -q "^641@Wed_Oct_14_09:20:00_2026 1 $((14 * G)) 22400 0 $((14 * G)) $((27 * G / 2))\$" "$AGENTS_RUN_DIR/memguard.state" || fail "the ceiling said is in the state: $(cat "$AGENTS_RUN_DIR/memguard.state")"
out="$(loud 22405)"
psfix="$(ideafix 641 09:20:00 $((13 * G)))"; out+="$(loud 23000)"
psfix="$(ideafix 641 09:20:00 1000)"; out+="$(loud 23600)"
grep -q "^641@Wed_Oct_14_09:20:00_2026 1 0 0 0 0 $((27 * G / 2))\$" "$AGENTS_RUN_DIR/memguard.state" || fail "out of the candidates, what was said is kept: $(cat "$AGENTS_RUN_DIR/memguard.state")"
psfix="$(ideafix 641 09:20:00 $((14 * G)))"; out+="$(loud 24200)$(loud 24205)"
[[ -z "$out" && "$(warns)" == 2 ]] || fail "past the ceiling is said once per process: $out"
# The one warned about before the mute (its step is taken) says it too.
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)))"; loud 25000 >/dev/null
mem 25005 mute idea >/dev/null
psfix="$(ideafix 640 09:10:00 $((14 * G)))"; out="$(loud 25600)$(loud 25605)"
[[ "$out" == "idea in store holds 14.0G: it grew past what you muted (9.0G, quiet up to 13.5G); stopped at 24.0G" ]] || fail "a process warned before the mute, past the ceiling: $out"
# Muted again at the new size: quiet to its ceiling (21 GB), said past it.
mem 25610 mute idea >/dev/null
psfix="$(ideafix 640 09:10:00 $((20 * G)))"; out="$(loud 26200)"
[[ -z "$out" ]] || fail "muted again at 14 GB, 20 GB is quiet (a doubling of the warning too): $out"
psfix="$(ideafix 640 09:10:00 $((22 * G)))"; out="$(loud 26800)$(loud 26805)"
[[ "$out" == "idea in store holds 22.0G: it grew past what you muted (14.0G, quiet up to 21.0G); stopped at 24.0G" ]] || fail "past the second ceiling: $out"
# Muted again at a lower size (it shrank): past that lower ceiling it is said
# once, though a higher one was said before.
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)))"; loud 30000 >/dev/null
mem 30005 mute idea >/dev/null
psfix="$(ideafix 640 09:10:00 $((14 * G)))"; loud 30600 >/dev/null
psfix="$(ideafix 640 09:10:00 $((7 * G)))"; out="$(loud 31200)"
[[ -z "$out" ]] || fail "shrunk under the warning: $out"
mem 31205 mute idea >/dev/null
psfix="$(ideafix 640 09:10:00 $((11 * G)))"; out="$(loud 31800)$(loud 31805)"
[[ "$out" == "idea in store holds 11.0G: it grew past what you muted (7.0G, quiet up to 10.5G); stopped at 24.0G" ]] || fail "past a lower ceiling than the one said before: '$out'"
pass "mute: by pid it is the program's; quiet under 1.5x its size for that process and a restart; past it one warning that says so, a lower ceiling too"

# A mute names a program, not a process: when more than one runs by that
# name now, the mute says how many it covers (one line; nothing else changes).
reset
idea2="  641   610   501 me    2.0 $((2 * G))   1:00.00 00:10:00 Wed Oct 14 09:20:00 2026     /Applications/IntelliJ IDEA.app/Contents/MacOS/idea"
psfix="$(ideafix 640 09:10:00 $((9 * G)); printf '%s\n' "$idea2")"
for how in 640 idea; do
    out="$(mem 32000 mute "$how")" || fail "mute $how with two running: $out"
    [[ "$(sed -n 3p <<<"$out")" == "2 processes run as idea now: the mute covers each of them" && "$(wc -l <<<"$out" | tr -d ' ')" == 3 ]] \
        || fail "mute $how does not say it covers two processes: $out"
    [[ "$(cut -f1,2 "$MUTES")" == $'idea\t'$((9 * G)) ]] || fail "mute $how with two running: $(cat "$MUTES")"
done
pass "mute: says how many running processes it covers when more than one goes by that name"

# (b) What a mute never touches: the stop, the growth warning, critical
#     pressure; another program; a dry run writes nothing.
[[ ! -s "$tmp/killed" ]] || fail "nothing was stopped so far: $(killed)"
psfix="$(ideafix 640 09:10:00 $((25 * G)))"; out="$(loud 27400)"
[[ "$(killed)" == "640@Wed_Oct_14_09:10:00_2026 " && "$out" == "Stopped idea in store: it held 25.0G past the 24.0G limit (claude:600)" ]] || fail "a muted program past the stop size is stopped: $out $(killed)"
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)))"; mem 28000 mute idea >/dev/null
loud 28005 >/dev/null
psfix="$(ideafix 640 09:10:00 $((12 * G)))"; out="$(loud 28010)"
[[ "$out" == "idea in store is growing 614 MB/s (12.0G now)" && "$(notified)" == "$out" ]] || fail "a muted program growing fast is warned about: $out"
# Critical pressure: nothing is held back. Warn mode says it; kill mode stops.
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)))"; mem 29000 mute idea >/dev/null
out="$(AGENTS_MEM_GUARD=warn loud 29005)"
[[ -z "$out" ]] || fail "muted, pressure normal: $out"
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
out="$(AGENTS_MEM_GUARD=warn loud 29010)"
[[ "$out" == *"idea in store holds 9.0G (not stopped by the guard)"* ]] || fail "critical pressure speaks about a muted program: $out"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
out="$(AGENTS_MEM_GUARD=warn loud 29015)"
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
out+="$(AGENTS_MEM_GUARD=warn loud 29020)"
[[ "$out" != *"idea in store holds 9.0G"* ]] || fail "and once: the next turn to critical does not repeat it: $out"
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)))"; mem 29100 mute idea >/dev/null
out="$(tick 29105)"
[[ "$(killed)" == "640@Wed_Oct_14_09:10:00_2026 " && "$out" == *"Stopped idea in store: it held 9.0G while memory pressure is critical"* ]] || fail "critical pressure stops a muted program as any other: $out"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
# A mute is one program's: node, beside it, is warned about as ever.
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)) | awk -v g="$G" '$1 == 620 { $6 = g * 9 } { print }')"
mem 29200 mute idea >/dev/null
out="$(tick 29205)"
[[ "$out" == "node (invoiceTotalSum.test.js) in store holds 9.0G; stopped at 24.0G" ]] || fail "a mute of the IDE quiets only the IDE: $out"
# An app outside every agent tree: its line in the check is held back too.
reset
psfix="$(fix 1000 $((9 * G)))"
mem 29300 mute "Google Chrome" >/dev/null || fail "mute by a name with a space"
[[ "$(cut -f1,2 "$MUTES")" == $'Google Chrome\t'$((9 * G)) ]] || fail "the app's mute: $(cat "$MUTES")"
out="$(tick 29305)"
[[ "$out" != *"Google Chrome"* ]] || fail "a muted app's line: $out"
# A dry run says nothing about a muted program and rewrites nothing.
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)))"
mkdir -p "$AGENTS_RUN_DIR"; printf 'idea\t%s\t1\t1\t0\t0\nold\t1024\t1\t1\t60\t0\n' $((9 * G)) > "$MUTES"; before="$(cat "$MUTES")"
out="$(AGENTS_DRY_RUN=true tick 29400)"
[[ -z "$out" && "$(cat "$MUTES")" == "$before" ]] || fail "dry run with a mute: '$out' $(cat "$MUTES")"
pass "a mute never holds back a stop, the growth warning or anything under critical pressure, and covers one program"

# (c) Ending: 30 days after it last applied (refreshed once a day while it
#     does), at a deadline (--for), never (--forever); unmute; a warning held
#     back is then said, once.
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)))"
mem 30000 mute idea >/dev/null
# A look that changes nothing leaves the file as it is (the same inode: a
# rewrite renames a new file over it) and takes no lock.
ln "$MUTES" "$tmp/mutes.was"
out="$(tick 30005)$(tick 30010)$(tick $((30000 + DAY - 1)))"
[[ -z "$out" && "$MUTES" -ef "$tmp/mutes.was" && "$(cut -f4 "$MUTES")" == 30000 ]] || fail "a look does not rewrite the mutes: $(cat "$MUTES")"
out="$(tick $((30000 + 2 * DAY)))"
[[ -z "$out" && ! "$MUTES" -ef "$tmp/mutes.was" ]] || fail "after a day the mute's last use is written: $out"
rm -f "$tmp/mutes.was"
[[ "$(cat "$MUTES")" == $'idea\t'$((9 * G))$'\t30000\t'$((30000 + 2 * DAY))$'\t2592000\t0' ]] || fail "applied two days on: used again: $(cat "$MUTES")"
out="$(tick $((30000 + 31 * DAY)))"
[[ -z "$out" ]] || fail "31 days after the mute, 29 after it last applied: still muted: $out"
# Not run for 30 days: the mute is gone, and the file with it.
psfix="$(ideafix 640 09:10:00 1000)"
tick $((30000 + 40 * DAY)) >/dev/null
[[ -s "$MUTES" ]] || fail "a mute idle for 9 days was dropped"
psfix="$(ideafix 642 09:30:00 $((9 * G)))"
out="$(tick $((30000 + 62 * DAY)))"
[[ "$out" == "idea in store holds 9.0G; stopped at 24.0G" && ! -e "$MUTES" ]] || fail "idle for 31 days: the mute ended: '$out' $(cat "$MUTES" 2>/dev/null)"
# --for 7d: a deadline, whatever it applied to.
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)))"
out="$(mem 31000 mute idea --for 7d)"
[[ "$out" == "muted idea at 9.0G: no size warning about it under 13.5G (ends: Jan 08 08:36)"* ]] || fail "--for 7d: $out"
[[ "$(cut -f5,6 "$MUTES")" == $'0\t'$((31000 + 7 * DAY)) ]] || fail "--for 7d line: $(cat "$MUTES")"
out="$(tick $((31000 + 6 * DAY)))"
[[ -z "$out" ]] || fail "six days into --for 7d: $out"
out="$(tick $((31000 + 7 * DAY)))$(tick $((31000 + 7 * DAY + 5)))"
[[ "$out" == "idea in store holds 9.0G; stopped at 24.0G" && ! -e "$MUTES" ]] || fail "--for 7d ended: the warning held back is said, once: '$out'"
# --forever.
reset
mem 32000 mute 640 --forever >/dev/null
[[ "$(cut -f5,6 "$MUTES")" == $'0\t0' ]] || fail "--forever line: $(cat "$MUTES")"
out="$(tick $((32000 + 400 * DAY)))"
[[ -z "$out" && -s "$MUTES" ]] || fail "--forever, 400 days on: $out"
[[ "$(mem 32005 mutes)" == *"idea "*" 9.0G "*" 13.5G  never" ]] || fail "--forever in the list: $(mem 32005 mutes)"
# unmute: by name, --all; one that is not there fails.
out="$(mem 32010 unmute idea)"
[[ "$out" == "unmuted idea" && ! -e "$MUTES" ]] || fail "unmute: $out"
out="$(tick $((32000 + 400 * DAY + 5)))"
[[ "$out" == "idea in store holds 9.0G; stopped at 24.0G" ]] || fail "after unmute the warning is said: $out"
rc=0; out="$(mem 32020 unmute idea 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == "agents: no mute for 'idea' (agents mem mutes)" ]] || fail "unmute of nothing: $rc $out"
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)) | awk -v g="$G" '$1 == 620 { $6 = g * 10 } { print }')"
mem 33000 mute idea >/dev/null
out="$(mem 33000 mute node --for 7d)"
[[ "$out" == "muted node (invoiceTotalSum.test.js) at 10.0G: no size warning about it under 15.0G"*"(agents mem unmute 'node (invoiceTotalSum.test.js)')" ]] || fail "mute by a program's name takes its largest process: $out"
out="$(mem 33005 mutes)"
[[ "$out" == *"PROGRAM "*"MUTED AT "*"SPEAKS PAST  ENDS"$'\n'"idea "*" 9.0G "*" 13.5G  Jan 31, 30 days after it last applied"$'\n'"node (invoiceTotalSum.test.js) "*" 10.0G "*" 15.0G  Jan 08 09:10" ]] || fail "agents mem mutes: $out"
[[ -z "$(tick 33010)" ]] || fail "both muted"
out="$(mem 33015 unmute node)"
[[ "$out" == "unmuted node (invoiceTotalSum.test.js)" && "$(cut -f1 "$MUTES")" == idea ]] || fail "unmute by the program's name: $out"
mem 33020 mute 620 >/dev/null
out="$(mem 33025 unmute --all)"
[[ "$out" == $'unmuted idea\nunmuted node (invoiceTotalSum.test.js)' && ! -e "$MUTES" ]] || fail "unmute --all: $out"
[[ "$(mem 33030 unmute --all)" == "nothing is muted" && "$(mem 33030 mutes)" == "nothing is muted (agents mem mute NAME|PID)" ]] || fail "nothing muted"
pass "a mute ends 30 days after it last applied, at --for's deadline, or never; unmute by name or --all; the warning held back is then said once"

# (d) What `mute` takes: the footprint over RSS; a program that does not run,
#     from its last warning; nothing else.
reset
psfix="$(ideafix 640 09:10:00 $((5 * G)))"; FPS=$'640\t'$((9 * G))
out="$(mem 34000 mute idea)"
[[ "$out" == "muted idea at 9.0G:"* ]] || fail "muted at the footprint, not the RSS: $out"
FPS=""
reset
psfix="$(ideafix 640 09:10:00 $((11 * G)))"; tick 34100 >/dev/null
psfix="$psfix_small"
out="$(mem 34200 mute idea)"
[[ "$out" == "muted idea at 11.0G: no size warning about it under 16.5G"* ]] || fail "a program that ended, from its last warning: $out"
for bad in nosuch 4242; do
    rc=0; out="$(mem 34300 mute "$bad" 2>&1)" || rc=$?
    [[ $rc == 1 && "$out" == "agents: "* ]] || fail "mute $bad: $rc $out"
done
for bad in "" "--for 7d" "idea --for soon" "idea node" "idea --never"; do
    rc=0
    # shellcheck disable=SC2086  # the words of a command line
    out="$(mem 34300 mute $bad 2>&1)" || rc=$?
    [[ $rc == 2 && "$out" == "usage: agents mem mute NAME|PID [--for 7d|--forever]" ]] || fail "mute $bad: $rc $out"
done
rc=0; out="$(mem 34300 unmute 2>&1)" || rc=$?
[[ $rc == 2 && "$out" == "usage: agents mem unmute NAME|--all" ]] || fail "unmute with no name: $rc $out"
[[ "$(cut -f1 "$MUTES")" == idea ]] || fail "a refused mute wrote something: $(cat "$MUTES")"
pass "mute takes the footprint, or the last warning of a program that ended; a pid or name it can't find, and bad options, change nothing"

# (e) The file: one that is missing, damaged or held by another writer never
#     fails a look; lines that are not mutes mute nothing and are dropped.
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)))"
mkdir -p "$AGENTS_RUN_DIR"
{ printf 'garbage\n\n\001\002 binary \377\n'; printf 'idea\tNaN\t1\t1\t0\t0\n'; printf 'node\t-5\t1\t1\t0\t0\ttoo\tmany\n'
  printf 'idea\t%s\t35000\t35000\t2592000\t0\n' $((9 * G)); printf 'old\t1024\t1\t1\t60\t0\n'; printf 'java\t0\t1\t1\t0\t0'; } > "$MUTES"
rc=0; out="$(tick 35005)" || rc=$?
[[ $rc == 0 && -z "$out" ]] || fail "a damaged file with one good mute: rc $rc '$out'"
[[ "$(cat "$MUTES")" == $'idea\t'$((9 * G))$'\t35000\t35000\t2592000\t0' ]] || fail "the damaged lines were dropped, the good one kept: $(cat "$MUTES")"
printf '\000\377\376 junk \t\t\t' > "$MUTES"
rc=0; out="$(tick 35010)" || rc=$?
[[ $rc == 0 && "$out" == "idea in store holds 9.0G; stopped at 24.0G" && ! -e "$MUTES" ]] || fail "a file that is all junk mutes nothing and goes: rc $rc '$out'"
[[ "$(mem 35015 mutes)" == "nothing is muted (agents mem mute NAME|PID)" ]] || fail "no file: no mutes"
# Held by another writer: a look goes on without its upkeep; mute says so.
reset
mkdir -p "$MUTES.lock"; echo "$$ -" > "$MUTES.lock/holder"
printf 'old\t1024\t1\t1\t60\t0\n' > "$MUTES"; before="$(cat "$MUTES")"
SECONDS=0
rc=0; out="$(tick 35100)" || rc=$?
[[ $rc == 0 && "$out" == "idea in store holds 9.0G; stopped at 24.0G" && "$(cat "$MUTES")" == "$before" ]] || fail "a look with the mutes locked: rc $rc '$out'"
rc=0; out="$(mem 35105 mute idea 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == "agents: another agents is writing the mutes; try again" && $SECONDS -lt 10 ]] || fail "mute with the mutes locked: $rc $out (${SECONDS}s)"
rm -rf "$MUTES.lock"
pass "the mutes file: missing, damaged or locked never fails a look; what is not a mute is dropped"

# (f) AGENTS_MEM_IGNORE: the same from the settings, by identity or by the
#     program alone, with no ceiling; the stop, growth and critical pressure
#     as ever.
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)))"; out="$(AGENTS_MEM_IGNORE="java, idea" loud 36000)"
psfix="$(ideafix 640 09:10:00 $((14 * G)))"; out+="$(AGENTS_MEM_IGNORE="java, idea" loud 36600)"
psfix="$(ideafix 640 09:10:00 $((20 * G)))"; out+="$(AGENTS_MEM_IGNORE="java, idea" loud 37200)"
[[ -z "$out" && -z "$(notified)" && ! -e "$AGENTS_DATA_DIR/memory.tsv" && ! -e "$MUTES" ]] || fail "AGENTS_MEM_IGNORE: no size warning at any size: '$out' '$(notified)'"
psfix="$(ideafix 640 09:10:00 $((23 * G)))"; out="$(AGENTS_MEM_IGNORE="java, idea" loud 37205)"
[[ "$out" == "idea in store is growing 614 MB/s (23.0G now)" ]] || fail "AGENTS_MEM_IGNORE keeps the growth warning: $out"
psfix="$(ideafix 640 09:10:00 $((25 * G)))"; out="$(AGENTS_MEM_IGNORE="java, idea" loud 37800)"
[[ "$(killed)" == "640@Wed_Oct_14_09:10:00_2026 " && "$out" == "Stopped idea in store: it held 25.0G past the 24.0G limit (claude:600)" ]] || fail "AGENTS_MEM_IGNORE keeps the stop: $out"
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)))"
MACH=$'50331648\t3\tcritical\t2097152\t2097152'
out="$(AGENTS_MEM_GUARD=warn AGENTS_MEM_IGNORE=idea tick 38000)"
[[ "$out" == *"idea in store holds 9.0G (not stopped by the guard)"* ]] || fail "AGENTS_MEM_IGNORE under critical pressure: $out"
MACH=$'50331648\t40\tnormal\t1048576\t2097152'
reset
psfix="$(printf '%s\n' "$psfix_small" | awk -v g="$G" '$1 == 620 { $6 = g * 9 } { print }')"
[[ -z "$(AGENTS_MEM_IGNORE=node tick 38100)" ]] || fail "AGENTS_MEM_IGNORE by the program alone covers its scripts"
[[ -z "$(AGENTS_MEM_IGNORE="idea,node (invoiceTotalSum.test.js)" tick 38105)" ]] || fail "AGENTS_MEM_IGNORE by identity"
out="$(AGENTS_MEM_IGNORE="nod, invoiceTotalSum.test.js,,(" tick 38110)"
[[ "$out" == "node (invoiceTotalSum.test.js) in store holds 9.0G; stopped at 24.0G" ]] || fail "AGENTS_MEM_IGNORE matches whole names only: $out"
_agents_conf_valid AGENTS_MEM_IGNORE "idea, Google Chrome,node (server.js)" || fail "a list of names is valid"
_agents_conf_valid AGENTS_MEM_IGNORE "" || fail "an empty AGENTS_MEM_IGNORE is valid"
! _agents_conf_valid AGENTS_MEM_IGNORE $'idea\tnode' || fail "a tab in AGENTS_MEM_IGNORE is not"
printf '%s\n' '# kept in a file' 'AGENTS_MEM_IGNORE=idea, Google Chrome' > "$tmp/ignore.conf"
[[ "$(unset AGENTS_MEM_IGNORE; agents_conf_load "$tmp/ignore.conf"; echo "$AGENTS_MEM_IGNORE")" == "idea, Google Chrome" ]] || fail "agents.conf sets AGENTS_MEM_IGNORE"
[[ "$(AGENTS_MEM_IGNORE=java mem 38200 mutes)" == "never warned about for its size (AGENTS_MEM_IGNORE): java" ]] || fail "the list names AGENTS_MEM_IGNORE"
pass "AGENTS_MEM_IGNORE: no size warning for those names, read from agents.conf; the stop, growth and critical pressure as ever"

# (g) `agents mem` marks a muted program's row and counts the mutes.
reset
psfix="$(ideafix 640 09:10:00 $((9 * G)) | awk -v g="$G" '$1 == 620 { $6 = g * 9 } $1 == 700 { $6 = g * 6 } { print }')"
mem 39000 mute idea >/dev/null
# shellcheck disable=SC2329  # the stubs are called by _agents_mem_show
showtop() { ( m="$1"; _agents_mem_top() { printf '%s\n' 'PID MEM' "640 $m" '620 9216M' '700 6144M'; }; OSTYPE=darwin25; _agents_mem_guard_state() { echo "on 42"; }; AGENTS_NOW=39005 AGENTS_WIDTH=160 _agents_mem_show ); }
out="$(AGENTS_MEM_IGNORE="Google Chrome" showtop 9216M)"
[[ "$out" == *"GUARD   running (pid 42) · kill · 1 muted (agents mem mutes)"* ]] || fail "the guard's line counts the mutes: $out"
[[ "$out" == *"  idea · muted to 13.5G · store · claude:600 · rss "* ]] || fail "a muted row: $out"
[[ "$out" == *"  Google Chrome · ignored · store · rss "* ]] || fail "an ignored row: $out"
[[ "$out" == *"  node (invoiceTotalSum.test.js) · store · claude:600 · rss "* ]] || fail "a row that is not muted: $out"
out="$(showtop 14G)"
[[ "$out" == *"  idea · past its mute (13.5G) · store · claude:600 · rss "* ]] || fail "a row past its mute: $out"
psfix="$psfix_small"; FPS=""; reset
pass "agents mem: a muted row says so, with the size it is quiet up to, and the guard's line counts the mutes"

# (h) The menu's clicks (configs/swiftbar/agents.10s.sh). A program's name is
#     text its process chose, and SwiftBar makes a shell command line of an
#     action's parameters: the menu sends a PID@START (the process a row
#     listed) or the name as hex digits, and asks for the result as a
#     notification (--notify), having no terminal to print it in.
hexof() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
unhex() { _agents_mem_unhex "$1" && printf '%s' "$REPLY"; }
[[ "$(unhex "$(hexof 'node (invoiceTotalSum.test.js)')")" == "node (invoiceTotalSum.test.js)" ]] || fail "unhex of a name with spaces and parentheses"
# shellcheck disable=SC2016  # the name is meant to stay unexpanded
hostile='x"; rm -rf ~ | $(id) `id` \ '"'"'q'"'"' param9=boom'
[[ "$(unhex "$(hexof "$hostile")"; echo .)" == "$hostile." ]] || fail "unhex gives back every printable character, as text: $(unhex "$(hexof "$hostile")")"
[[ "$(unhex 4a617661)" == Java && "$(unhex 4A617661)" == Java && "$(unhex "$(hexof 'café')")" == 'café' ]] || fail "unhex: either case of digit, and bytes past ASCII"
for bad in "" 4 4a6 zz "4a 61" 4a0a61 00 4a0961 7f 4a1b5b "$(printf '41%.0s' $(seq 257))"; do
    ! _agents_mem_unhex "$bad" || fail "unhex took '$bad'"
    [[ -z "$REPLY" ]] || fail "unhex left text behind for '$bad'"
done
# mute --hex NAME: the identity, whatever is in it; never read as a PID.
reset; rm -f "$tmp/notified"
psfix="$(ideafix 640 09:10:00 $((9 * G)) | awk -v g="$G" '$1 == 620 { $6 = g * 10 } { print }')"
NODE="node (invoiceTotalSum.test.js)"
out="$(mem 40000 mute --hex "$(hexof "$NODE")")" || fail "mute --hex failed: $out"
[[ "$out" == "muted $NODE at 10.0G: no size warning about it under 15.0G (ends: "* && "$(cut -f1,2 "$MUTES")" == "$NODE"$'\t'$((10 * G)) ]] || fail "mute --hex: $out / $(cat "$MUTES")"
[[ -z "$(notified)" ]] || fail "a mute without --notify posted a notification: $(notified)"
before="$(cat "$MUTES")"
for bad in "--hex" "--hex zz" "--hex $(hexof 640)" "--hex $(hexof idea) idea" "idea --hex $(hexof idea)" "--hex $(hexof idea) --hex $(hexof idea)"; do
    rc=0
    # shellcheck disable=SC2086  # the words of a command line
    out="$(mem 40005 mute $bad 2>&1)" || rc=$?
    [[ $rc == 2 && "$out" == "usage: agents mem mute NAME|PID [--for 7d|--forever]" && "$(cat "$MUTES")" == "$before" ]] || fail "mute $bad: $rc $out"
done
rc=0; out="$(mem 40005 mute --hex "$(hexof 'nosuch; id')" 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == "agents: nothing named 'nosuch; id' is among"* && "$(cat "$MUTES")" == "$before" ]] || fail "mute --hex of a name nothing has: $rc $out"
# mute PID@START: the process a menu row listed, while it is still that one.
start_640() { [[ "$1" != 640 ]] || echo "Wed_Oct_14_09:10:00_2026"; }
# shellcheck disable=SC2329  # the stub is called by _agents_pid_token
out="$( _agents_start() { start_640 "$1"; }; AGENTS_NOW=40010 TZ=UTC agents_mem mute 640@Wed_Oct_14_09:10:00_2026 )" || fail "mute by PID@START failed: $out"
[[ "$out" == "muted idea at 9.0G: no size warning about it under 13.5G (ends: "* && "$(cut -f1 "$MUTES" | tr '\n' ',')" == "$NODE,idea," ]] || fail "mute by PID@START: $out / $(cat "$MUTES")"
before="$(cat "$MUTES")"
for gone in 640@Wed_Oct_14_09:11:11_2026 641@Wed_Oct_14_09:10:00_2026; do
    rc=0
    # shellcheck disable=SC2329  # the stub is called by _agents_pid_token
    out="$( _agents_start() { start_640 "$1"; }; AGENTS_NOW=40015 TZ=UTC agents_mem mute "$gone" 2>&1 )" || rc=$?
    [[ $rc == 1 && "$out" == "agents: pid ${gone%%@*} is gone or now names another process" && "$(cat "$MUTES")" == "$before" ]] || fail "mute of a token that names another process ($gone): $rc $out"
done
# --notify: what it said, as a notification too; without it, none.
reset; rm -f "$tmp/notified"
out="$(mem 40100 mute --notify --hex "$(hexof "$NODE")")" || fail "mute --notify failed: $out"
[[ "$out" == "muted $NODE at 10.0G: "*$'\n'"still on: "* ]] || fail "mute --notify still prints: $out"
[[ "$(notified)" == "Muted $NODE at 10.0G: no size warning about it under 15.0G (ends: "*")" && "$(notified | wc -l | tr -d ' ')" == 1 ]] || fail "mute --notify: $(notified)"
rm -f "$tmp/notified"
rc=0; out="$(mem 40105 unmute --notify --hex "$(hexof nosuch)" 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == "agents: no mute for 'nosuch' (agents mem mutes)" && "$(notified)" == "No mute for 'nosuch' (agents mem mutes)" ]] || fail "a failed unmute --notify: $rc '$out' '$(notified)'"
# unmute --hex is that one identity: never --all, never a program's scripts.
mem 40110 mute idea >/dev/null; before="$(cat "$MUTES")"
for other in --all node "node ("; do
    rc=0; out="$(mem 40115 unmute --hex "$(hexof "$other")" 2>&1)" || rc=$?
    [[ $rc == 1 && "$out" == "agents: no mute for '$other' (agents mem mutes)" && "$(cat "$MUTES")" == "$before" ]] || fail "unmute --hex '$other' took a mute that is not exactly it: $rc $out"
done
for bad in "--hex" "--hex zz" "--hex $(hexof idea) idea" "--all idea" "--notify"; do
    rc=0
    # shellcheck disable=SC2086  # the words of a command line
    out="$(mem 40115 unmute $bad 2>&1)" || rc=$?
    [[ $rc == 2 && "$out" == "usage: agents mem unmute NAME|--all" && "$(cat "$MUTES")" == "$before" ]] || fail "unmute $bad: $rc $out"
done
rm -f "$tmp/notified"
out="$(mem 40120 unmute --notify --hex "$(hexof "$NODE")")"
[[ "$out" == "unmuted $NODE" && "$(notified)" == "Unmuted $NODE" && "$(cut -f1 "$MUTES")" == idea ]] || fail "unmute --notify --hex: '$out' '$(notified)' $(cat "$MUTES")"
pass "the menu's mute clicks: a name as hex digits is that name and nothing else (never a PID, never --all), a PID@START only while it is that process; --notify reports the result"

# (i) The menu's rows (agents tsv): mutes COUNT, sent with none too, then a
#     mute row for each one that holds, with its ceiling. Read from the file
#     alone: no process is started.
reset
[[ "$(AGENTS_NOW=41000 _agents_mem_mute_rows)" == $'mutes\t0' ]] || fail "no mutes: $(AGENTS_NOW=41000 _agents_mem_mute_rows)"
mkdir -p "$AGENTS_RUN_DIR"
{ printf 'idea\t%s\t40000\t40500\t2592000\t0\n' $((9 * G)); printf '%s\t%s\t40900\t40900\t0\t0\n' "$NODE" $((3 * G))
  printf 'over\t1024\t1\t1\t0\t40999\n'; printf 'garbage\n'; } > "$MUTES"; before="$(cat "$MUTES")"
rows="$(PATH=/nonexistent AGENTS_NOW=41000 _agents_mem_mute_rows)"
[[ "$rows" == $'mutes\t2\nmute\tidea\t'$((9 * G))$'\t'$((27 * G / 2))$'\t40000\nmute\t'"$NODE"$'\t'$((3 * G))$'\t'$((5 * G))$'\t40900' ]] || fail "the mute rows: $rows"
[[ "$(cat "$MUTES")" == "$before" ]] || fail "the menu's rows rewrote the mutes"
psfix="$psfix_small"; FPS=""; reset
pass "mute rows for the menu: the count, then each mute that holds with the size it is quiet up to; nothing is started or written"

# 5. The menu's memg row: the guard's state and the last incident.
reset
mkdir -p "$AGENTS_DATA_DIR" "$AGENTS_RUN_DIR"
printf '1000\tstop\t620\tnode\tinvoiceTotalSum.test.js\tstore\tclaude:600\t31457280\t10485760\t3\t2097152\n' > "$AGENTS_DATA_DIR/memory.tsv"
echo 50331648 > "$AGENTS_RUN_DIR/memtotal"
row="$(_agents_mem_tsv_row)"
[[ "$row" == $'memg\tnone\t-\t8388608\t25165824\t1000\tstop\tnode (invoiceTotalSum.test.js)\tstore\t31457280' ]] || fail "memg row: $row"
# The LaunchAgent on macOS, the systemd user service on Linux.
unit="$(_agents_mem_unit)"; mkdir -p "${unit%/*}"; touch "$unit"
[[ "$(_agents_mem_guard_state)" == stopped ]] || fail "an installed guard service with no guard running is stopped"
[[ "$(OSTYPE=darwin25 _agents_mem_unit)" == "$HOME/Library/LaunchAgents/dev.tuidev.memguard.plist" ]] || fail "the guard's unit on macOS"
[[ "$(OSTYPE=linux-gnu XDG_CONFIG_HOME='' _agents_mem_unit)" == "$HOME/.config/systemd/user/tuidev-memguard.service" ]] || fail "the guard's unit on Linux"
[[ "$(AGENTS_MEM_GUARD=off _agents_mem_guard_state)" == off ]] || fail "off"
echo 16777216 > "$AGENTS_RUN_DIR/memtotal"
row="$(PS_OK=0 _agents_mem_tsv_row)"
[[ "$row" == $'memg\tunknown\t-\t5033164\t8388608\t'* ]] || fail "memg row in a sandbox on 16 GB: $row"
pass "memg row: guard state (none, stopped, off, unknown), warn and stop sizes, the last incident"

# 6. Settings: shapes are checked.
_agents_conf_valid AGENTS_MEM_GUARD kill  || fail "kill is valid"
! _agents_conf_valid AGENTS_MEM_GUARD nuke || fail "nuke is not"
_agents_conf_valid AGENTS_MEM_KILL 0      || fail "AGENTS_MEM_KILL=0 is valid (half the RAM)"
! _agents_conf_valid AGENTS_MEM_WARN 0    || fail "AGENTS_MEM_WARN=0 is not"
! _agents_conf_valid AGENTS_MEM_POLL 2s   || fail "AGENTS_MEM_POLL takes seconds as a number"
_agents_conf_valid AGENTS_MEM_IDLE 20     || fail "AGENTS_MEM_IDLE takes seconds"
! _agents_conf_valid AGENTS_MEM_IDLE 0    || fail "AGENTS_MEM_IDLE=0 is not valid"
pass "AGENTS_MEM_* values are validated"

# 7. Memory hogs: one in an agent tree leads the hogs, with the session it
#    runs under; memory held outside every agent tree comes last, marked mem,
#    and never crowds a hog out of AGENTS_HOG_TOP; a CPU hog out there is one
#    for its CPU, whatever it holds.
hogfix="$(printf '%s\n' "$psfix" | awk -v g="$G" '$1 == 620 { $6 = g * 9 } $1 == 700 { $6 = g * 30 } { print }'
    echo "  710     1   501 me    2.0 $((12 * G))   1:00.00 03:00:00 Wed Oct 14 06:00:00 2026     /Applications/IntelliJ IDEA.app/Contents/MacOS/idea"
    echo "  720     1   501 me  300.0 $((10 * G)) 600:00.00 03:00:00 Wed Oct 14 06:00:00 2026     /Applications/Slack.app/Contents/MacOS/Slack"
    echo "  730     1   501 me   95.0     20000   0:30.00       00:40 Wed Oct 14 09:13:30 2026     /usr/bin/yes")"
hogs="$(printf '%s\n' "$hogfix" | AGENTS_HOG_SUSTAIN=0 agents_classify "" "" | awk -F '\t' '$1 == "hog" { printf "%s:%s ", $2, $12 }')"
[[ "$hogs" == "620:600 720:cpu 730:cpu 700:mem 710:mem " ]] || fail "hogs, where each runs and why: $hogs"
hogs="$(printf '%s\n' "$hogfix" | AGENTS_HOG_SUSTAIN=0 AGENTS_HOG_TOP=3 agents_classify "" "" | awk -F '\t' '$1 == "hog" { printf "%s ", $2 }')"
[[ "$hogs" == "620 720 730 " ]] || fail "apps holding memory crowded a hog out of the top 3: $hogs"
# The agent itself past the warning is in its own tree.
hogs="$(printf '%s\n' "$psfix" | awk -v g="$G" '$1 == 600 { $6 = g * 9 } $1 == 620 { $6 = 1000 } { print }' | agents_classify "" "" | awk -F '\t' '$1 == "hog" { printf "%s:%s ", $2, $12 }')"
[[ "$hogs" == "600:600 "* ]] || fail "an agent past the warning: $hogs"
pass "memory hogs: an agent tree's lead with their session; outside every agent tree last and marked mem, a CPU hog there marked cpu"

echo
echo "All agents memory tests passed."
