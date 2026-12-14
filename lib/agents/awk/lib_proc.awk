# lib/agents/awk/lib_proc.awk — process-table primitives, shared by every
# program that reads an agents_snapshot record (pid ppid uid user %cpu rss
# time etime lstart(5 words) args):
#   secs, base, pname, critical, agent_kind, interactive_shell, supervisor,
#   hosts, argv, lstart, ancestors, test_run, in_test_run, non_preview_self,
#   non_preview_name, non_preview_tree, in_non_preview; and, from a cwd,
#   projname and printable; for display text, clip.
# Reads ENVIRON: AGENTS_NAMES, AGENTS_SUPERVISOR_NAMES, AGENTS_SHELL_NAMES,
# AGENTS_DAEMON_PATTERN, AGENTS_JRE_BROWSER, AGENTS_CRITICAL_NAMES,
# AGENTS_CRITICAL_PATH, HOME.

# secs: ps `time`/`etime` ([DD-][HH:]MM:SS[.cc]) to seconds.
# pname: a readable name for argv (the executable inside an .app bundle).
function secs(s,   d, i, n, a, t) {
    if ((i = index(s, ".")) > 0) s = substr(s, 1, i - 1)    # the fraction (cheaper than a sub)
    d = 0; i = index(s, "-")
    if (i > 0) { d = substr(s, 1, i - 1) + 0; s = substr(s, i + 1) }
    n = split(s, a, ":"); t = 0
    for (i = 1; i <= n; i++) t = t * 60 + a[i]
    return d * 86400 + t
}
# base, and the checks below, run for every process: they use index() where
# a regex would scan the whole command line.
function base(a,   b, i) { i = index(a, " "); b = i ? substr(a, 1, i - 1) : a; sub(/.*\//, "", b); return b }
function pname(a,   i, s) {
    i = index(a, ".app/Contents/MacOS/")
    if (i == 0) return base(a)
    s = substr(a, i + 20); sub(/ --?[A-Za-z].*$/, "", s)
    return s
}
function critical(a,   n, t, i, nm, w) {
    if (ENVIRON["AGENTS_CRITICAL_PATH"] != "" && a ~ ENVIRON["AGENTS_CRITICAL_PATH"]) return 1
    nm = pname(a); w = nm; sub(/ .*/, "", w)       # "Terminal" from "Terminal -psn_0_1"
    n = split(ENVIRON["AGENTS_CRITICAL_NAMES"], t, " ")
    for (i = 1; i <= n; i++) if (nm == t[i] || w == t[i]) return 1
    return 0
}
# Name lists for the host checks below, read once from the environment.
function hostinit(   n, t, i) {
    if (host_ok++) return
    n = split(ENVIRON["AGENTS_NAMES"], t, " "); for (i = 1; i <= n; i++) names[t[i]] = 1
    n = split(ENVIRON["AGENTS_SUPERVISOR_NAMES"], t, " "); for (i = 1; i <= n; i++) sups[t[i]] = 1
    n = split(ENVIRON["AGENTS_SHELL_NAMES"], t, " "); for (i = 1; i <= n; i++) shells[t[i]] = 1
}
function agent_kind(a,   b, k) {
    hostinit()
    b = base(a)
    if (b in names) k = b
    else if (index(a, "claude-code/cli.") && a ~ /claude-code\/cli\.m?js/) k = "claude"
    else if (index(a, "@openai/codex/bin/codex")) k = "codex"
    # Cursor's launcher runs node under the name it was called by, which
    # may be the generic "agent": Cursor's only when its own files follow.
    else if (b == "agent" && index(a, "/cursor-agent/")) k = "cursor-agent"
    else return ""
    if (k == "agy" && index(a, " --bg-updater")) return ""     # Antigravity's updater, not a session
    return index(a, "--chrome-native-host") ? "" : k     # a browser bridge, not a session
}
# An interactive or login shell: "-zsh", "zsh", "/bin/bash -l", but not
# "bash -c CMD" or "sh script.sh".
function interactive_shell(a,   b, login, rest, i) {
    hostinit()
    i = index(a, " "); b = i ? substr(a, 1, i - 1) : a
    login = (substr(b, 1, 1) == "-"); sub(/^-/, "", b); sub(/.*\//, "", b)
    if (!(b in shells)) return 0
    if (login || index(a, " ") == 0) return 1
    rest = a; sub(/^[^ ]+ +/, "", rest)
    return rest ~ /^(-[A-Za-z]+|--login|--interactive)( +(-[A-Za-z]+|--login|--interactive))*$/
}
function supervisor(a) { hostinit(); return (base(a) in sups) || a ~ /^PM2 / || a ~ /^tmux: / }
# Hosts a session: an agent (or the Codex daemon), an interactive shell, or a
# session supervisor. Such a process shelters every ancestor.
function hosts(a) {
    return agent_kind(a) != "" || a ~ ENVIRON["AGENTS_DAEMON_PATTERN"] || interactive_shell(a) || supervisor(a)
}
# argv(): the command line, column 14 on, of the current record (line is $0).
# It starts after the start time's clock and year (" 07:31:08 2026 "), found
# with one index(); a record without them is walked field by field.
function argv(ln,   s, i, p, k, t, c) {
    t = " " $12 " " $13 " "
    if ((k = index(ln, t)) > 0) p = k + length(t)
    else {
        p = 1
        for (i = 1; i <= 13; i++) { k = index(substr(ln, p), $i); p += k - 1 + length($i) }
    }
    # Trimmed a character at a time: ps pads with a few spaces, and a regex
    # would scan the whole command ln.
    while ((c = substr(ln, p, 1)) == " " || c == "\t") p++
    k = length(ln)
    while (k >= p && ((c = substr(ln, k, 1)) == " " || c == "\t")) k--
    return substr(ln, p, k - p + 1)
}
# lstart(): the current record's start time (its 5 lstart words) as one token,
# Wed_Oct_14_08:00:00_2026: what PID@START names a process by.
function lstart() { return $9 "_" $10 "_" $11 "_" $12 "_" $13 }
# ancestors(p): anc[q] = 1 for p and every process above it, by the
# program's parent table pp[] (at most 64 levels).
function ancestors(p,   d) {
    p += 0; d = 0
    while (p > 0 && (p in pp) && d++ < 64) { anc[p] = 1; p = pp[p] }
}
# test_run(a): a is a process a test run started to run its tests, by its own
# command line:
#   Go      PKG.test with a -test.* flag, as `go test` runs what it builds
#           (the name alone is not enough, and neither is a go-build temp
#           directory: `go run` builds its server into one too);
#   cargo   …/debug|release/deps/NAME-HASH (16 hex digits), where `cargo test`
#           and `cargo bench` put theirs (`cargo run` runs …/debug/NAME);
#   node    `node --test`, its own test runner (--test among its leading
#           options, not an argument of a script).
# Never by a word that merely ends in .test (a dev server's --host app.test).
function test_run(a,   i, x, b, h) {
    i = index(a, " "); x = i ? substr(a, 1, i - 1) : a
    b = x; sub(/.*\//, "", b)
    if (b ~ /[.]test$/) return index(a, " -test.") > 0
    if (b == "node" || b == "nodejs") return a ~ /^[^ ]+( -[^ ]+)* --test( |$)/
    if (x ~ /\/(debug|release)\/deps\/[^\/]+$/) {
        h = b; sub(/.*-/, "", h)
        return h != b && length(h) == 16 && h ~ /^[0-9a-f]+$/
    }
    return 0
}
# in_test_run(p): p belongs to a test run: it is a test_run process, or one
# above it is (a server a test starts for itself), by the program's tables
# pp[] and av[]. A process that hosts a session ends the walk: what an agent
# or a shell runs is its own, whatever started that agent.
function in_test_run(p,   d) {
    p += 0; d = 0
    while (p > 1 && (p in pp) && d++ < 64) {
        if (test_run(av[p])) return 1
        p = pp[p] + 0
        if ((p in av) && hosts(av[p])) return 0
    }
    return 0
}
# non_preview_self(a): a is an agent CLI (top-level or nested) or its daemon,
# whose own listening ports are internal IPC/tool ports rather than previews,
# while a dev server it spawns as a child still counts as a preview.
function non_preview_self(a) {
    hostinit()
    if (agent_kind(a) != "" || (base(a) in names)) return 1
    if (ENVIRON["AGENTS_DAEMON_PATTERN"] != "" && a ~ ENVIRON["AGENTS_DAEMON_PATTERN"]) return 1
    return 0
}
# non_preview_name(nm): nm (a command or script basename, without its
# .js/.mjs/.cjs/.ts/.py suffix) is a test runner, linter/formatter, language
# server, build daemon or MCP server — never a preview or dev server.
function non_preview_name(nm) {
    if (nm ~ /^(pytest|py[.]test|vitest|jest|mocha|ava|karma|jasmine|gotestsum|rspec|phpunit|ctest|bats|tox|nox|unittest)$/) return 1
    if (nm ~ /^(eslint|eslint_d|prettierd|prettier_d_slim|biome|ruff|oxlint|stylelint|dprint|golangci-lint|shellcheck|mypy|dmypy|pyright|basedpyright|pyre|rubocop|tsc|tsgo|ktlint|phpactor|sorbet)$/) return 1
    if (nm ~ /^(gopls|tsserver|rust-analyzer|clangd|ccls|vtsls|volar|jdtls|omnisharp|intelephense|solargraph|pylsp|marksman|nil|nixd|zls|hls|metals|ocamllsp|elixir-ls|astro-ls|terraform-ls|helm_ls|sqls|taplo|tinymist|texlab)$/) return 1
    if (nm ~ /^language[-_]server|[-_]language[-_]server|[-_]langserver$|[-_]lsp$/) return 1
    if (nm ~ /^(watchman|sccache|buck2|mcp-lazy)$/) return 1
    if (nm ~ /^mcp-server|[-_]mcp$/) return 1
    return 0
}
# non_preview_tree(a): a is a test runner/binary, lint/format daemon, language
# server, build daemon, MCP server or headless browser: neither its own ports
# nor helper ports it starts are previews. Matches parsed executable/script
# names and subcommands rather than arbitrary arguments or project directories.
function non_preview_tree(a,   n, w, b, i, sc, sb, a1, a2) {
    if (test_run(a)) return 1
    if (ENVIRON["AGENTS_JRE_BROWSER"] != "" && a ~ ENVIRON["AGENTS_JRE_BROWSER"]) return 1
    n = split(a, w, " ")
    if (n < 1) return 0
    b = w[1]; sub(/.*\//, "", b)
    if (non_preview_name(b)) return 1
    if (b ~ /^bazel\(/) return 1
    if (b == "java" && a ~ /GradleDaemon|KotlinCompileDaemon|org[.]eclipse[.]jdt[.]ls/) return 1
    sb = b; sc = ""; a1 = (n >= 2 ? w[2] : ""); a2 = (n >= 3 ? w[3] : "")
    if (b ~ /^(node|nodejs|bun|deno|tsx|ts-node|python[0-9.]*|ruby|php|perl)$/) {
        if ((b == "bun" || b == "deno") && a1 == "test") return 1
        i = 2
        while (i <= n && substr(w[i], 1, 1) == "-") {
            if (b ~ /^python/ && w[i] == "-m" && i < n) {
                sb = w[i + 1]; a1 = (i + 2 <= n ? w[i + 2] : ""); a2 = (i + 3 <= n ? w[i + 3] : "")
                if (non_preview_name(sb)) return 1
                break
            }
            if (w[i] ~ /^(-r|--require|--import|--loader|-e|--eval|-p|--print|-C|--conditions|-I|-c|-d|-W|-X)$/) i += 2
            else i++
        }
        if (i <= n && substr(w[i], 1, 1) != "-") {
            sc = w[i]; sb = sc; sub(/.*\//, "", sb); sub(/\.(c|m)?js$|\.ts$|\.py$/, "", sb)
            a1 = (i + 1 <= n ? w[i + 1] : ""); a2 = (i + 2 <= n ? w[i + 2] : "")
            if (non_preview_name(sb)) return 1
            if (sc ~ /\/(node_modules|site-packages)\/((@[^\/]+\/)?[^\/]*[-_]mcp|@[^\/]+\/mcp|@playwright\/test|vitest|jest|jest-worker|eslint_d|prettierd|prettier_d_slim|@biomejs\/biome|typescript-language-server|@vtsls\/|pyright|basedpyright)\//) return 1
        }
    }
    if (sb == "go" && a1 == "test") return 1
    if (sb == "cargo" && (a1 == "test" || a1 == "nextest")) return 1
    if (sb ~ /^(swift|deno|bun|dotnet|mix|zig)$/ && a1 == "test") return 1
    if (sb ~ /^(npm|pnpm|yarn)$/ && (a1 ~ /^test(:|$)/ || (a1 == "run" && a2 ~ /^test(:|$)/))) return 1
    if (sb == "playwright" && a1 == "test") return 1
    if (sb == "cypress" && a1 == "run") return 1
    if ((sb == "turbo" || sb == "nx") && a1 == "daemon") return 1
    return 0
}
# in_non_preview(p): p is a non-preview listener: itself an agent/daemon
# (non_preview_self), or itself/an ancestor (up to a session host boundary)
# is in mcp_root[] or matches non_preview_tree().
function in_non_preview(p,   d) {
    p += 0; d = 0
    if ((p in av) && non_preview_self(av[p])) return 1
    while (p > 1 && (p in pp) && d++ < 64) {
        if ((p in mcp_root) || non_preview_tree(av[p])) return 1
        p = pp[p] + 0
        if ((p in av) && hosts(av[p])) return 0
    }
    return 0
}
# printable(s): s without control characters (a terminal escape, a tab in a
# directory's name), so a name never moves the cursor or breaks a TSV row.
function printable(s) { gsub(/[[:cntrl:]]/, "", s); return s }
# clip(s, nb): s in at most nb bytes, the last three "..." when it was
# longer. LC_ALL=C counts bytes, so the cut can fall inside a multi-byte
# character: its lead byte and what is left of it go too (as assess.awk's
# tidy does), or the text would no longer be UTF-8.
function clip(s, nb) {
    if (length(s) <= nb) return s
    s = substr(s, 1, nb - 3); sub(/[\300-\377][\200-\277]*$/, "", s)
    return s "..."
}
# projname(c): the short name a session goes by, from its cwd c: the
# directory's name, REPO/NAME for a worktree under REPO/.claude/worktrees/NAME,
# "~" for $HOME, "-" for none; printable. The one rule: agents_project
# (classify.sh) runs it too.
function projname(c,   i, r, w, n, a) {
    if (c == "" || c == "-") return "-"
    if (c == ENVIRON["HOME"]) return "~"
    i = index(c, "/.claude/worktrees/")
    if (i > 0) { r = substr(c, 1, i - 1); sub(/.*\//, "", r); w = substr(c, i + 19); sub(/\/.*/, "", w); c = r "/" w }
    else { sub(/\/$/, "", c); n = split(c, a, "/"); c = a[n] }
    c = printable(c)
    return c == "" ? "-" : c
}
