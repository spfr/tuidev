# Remote and Mobile

Run your agents on always-on Linux or macOS boxes over plain SSH, Tailscale, mosh, and tmux, and view or forward their ports and files from your desk. Nothing listens on a public address, and there is no service in between. Seeing what those agents do is the other half: [agent-workflows.md](agent-workflows.md).

The host runs the terminal, the agents, and their sessions; you connect from any client and re-attach. Work survives a dropped connection because `tmux` keeps it alive.

## Setup

On the machine you'll connect to:

```bash
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/server.sh | bash
tailscale up && tailscale status  # join the tailnet
```

`server.sh` installs `--bundle server` (`remote`, `sandbox`, `tmux`, and `monitoring`) without touching your `~/.zshrc`, Starship prompt, git defaults, `tuidev-sh`, `compaudit`, or login shell. Add `--pack ai-clis` if you want tuidev's Claude Code and Codex sandbox configs on the box too:

```bash
tuidev add ai-clis
```

`--pack remote` installs Tailscale (a cask on macOS; on Linux it links to the official installer), `mosh`, the SSH client config as a managed block (`tuidev-remote`), and sshd hardening snippets: key-only auth, no root login, and modern ciphers. The snippets are copied into `/etc/ssh/sshd_config.d/` only when that directory is writable; otherwise the installer prints the `sudo cp` commands. On macOS, turn on Remote Login in System Settings → General → Sharing, or run `sudo systemsetup -setremotelogin on`.

`tuidev remote-status` (also a palette row) shows SSH, Tailscale, and tmux at a glance, and never asks for sudo: on macOS it reads whether launchd lists `com.openssh.sshd` as enabled or disabled and whether port 22 answers on this machine; on Linux it asks `systemctl is-active ssh` and `sshd`. Where only root could tell, it prints `needs sudo: sudo systemsetup -getremotelogin` for you to run.

## Connect and re-attach

```bash
ssh devbox                  # or: tailscale ssh devbox
t myproject                 # attach-or-create a named tmux session
# ...network drops, laptop sleeps...
ssh devbox && t myproject
```

Detach with `Ctrl+a d`; `tls` lists sessions. `tmux-continuum` saves every 15 minutes and `tmux-resurrect` restores sessions when tmux starts, so sessions survive a reboot too.

**Why Tailscale SSH:** access rules live in the tailnet rather than in `authorized_keys` on every host, check mode can force re-authentication, access follows your identity provider, and a revoked device loses access at once. Plain SSH still works. Public tunnels are a last resort; to reach a dev server on another machine, use [`agents forward`](#remote-hosts-ports-and-forwards).

## mosh for flaky networks

Use `mosh` on cellular, roaming Wi-Fi, or a laptop that sleeps a lot. It comes with `--pack remote`.

```bash
mosh devbox -- tmux attach -t myproject
```

`mosh` needs UDP 60000–61000 open on the server. Its scrollback is only partly synced, so use tmux copy mode (`Ctrl+a [`) for history. A server reboot kills mosh but not tmux: always run mosh around tmux.

**When Eternal Terminal (`et`) fits better:** if a firewall blocks UDP 60000–61000, or you want roaming and sleep survival with native terminal scrollback, `et` runs over single-port TCP (default 2022). Pick `mosh` for local echo on high-latency cellular links, `et` for TCP-only networks or native scrollback, and Tailscale SSH for everything else. `et` is a separate install on both machines (`brew install MisterTea/et/et` on macOS).

## Always-on machines

A cheap box that stays awake (a Raspberry Pi, a NUC, a VM) is where work goes that must outlive your laptop lid. `--bundle server` installs on Debian, Ubuntu, Fedora, and Arch without Homebrew ([profiles.md](profiles.md)).

On such a machine, `~/.local/bin` must be on `PATH` for non-interactive SSH too, so add it to `~/.profile`, not only `.zshrc`.

## Remote hosts, ports, and forwards

With `--pack monitoring` on both machines (included in `--bundle server` and `--bundle care`) and your remote SSH hosts listed in `AGENTS_REMOTE_HOSTS` (`~/.config/agents.conf`), you can inspect what runs where and bring previews home over on-demand SSH tunnels:

```bash
agents map                               # what runs where, on every machine
agents ports                             # what listens where: this machine and your others
agents ports --pick                      # the same in fzf; enter opens the port in your browser
agents forward open workbox 5173         # bring that port here and open it
agents forward                           # active, nothing answers, or dead
agents forward close --all               # or --dead: only dead and unanswered ones
agents push -m workbox shot.png          # into workbox's ~/.cache/tuidev/drop; prints (and copies) the path
agents open workbox /srv/app/report.html # fetch one file and open it here
```

Your machines come from `AGENTS_REMOTE_HOSTS` (`~/.config/agents.conf`) and any [hosts Rex knows](#rex-hosts); any SSH host works by name too. A machine known more than one way is listed once.

| Feature | Needs |
|---|---|
| `agents map`, `agents ports`, `agents forward` | `--pack monitoring` on both machines, and SSH between them |
| `agents push`, `agents open` | `--pack monitoring` on this machine and SSH (`push` needs nothing of tuidev on the other end) |

### The map: what runs where, and one key to stop it

`agents map` is one list for this machine and your others, grouped by what you would do with each item:

- **Previews and dev servers** first: every port something was started to be looked at on, with its machine, command, project, CPU, memory, and age, whether a session still owns it or it was left behind, and where it opens. A remote one already forwarded shows its local URL.
- **Files sessions just wrote**: reports, pages, and images written in the last day, on any machine. Enter opens one here, fetched first when it lives elsewhere.
- **Left behind**: stale processes and hogs nobody is using.
- **Sessions**: one line per agent session, with its status and a count of what it runs.
- **Machines**: each machine's CPU, free memory, and counts.

`agents map workbox` or `agents map local` narrows it to one machine; piped, it prints the list.

**What counts as a preview or dev server:** a TCP port one of your processes listens on, when that process is not an agent CLI or daemon itself, not an app or system service, was started in a project directory (not `/` or `$HOME`), and does not belong to a test runner, linter/formatter daemon, language server, build daemon, MCP server, or headless browser. Those internal listeners stay in `agents ports` and session details (`ctrl-e`), while real dev servers (`vite`, `go run`, `python -m http.server`, `playwright show-report`) appear in Previews.

| Key | On a preview or dev server | On something left behind | On a session | On a machine |
|---|---|---|---|---|
| `enter` | open it in your browser, forwarding first when remote | | go to its pane (here), peek (elsewhere), or show its pane in Rex (on a [Rex host](#rex-hosts)) | |
| `ctrl-k` (also `ctrl-x`, `delete`) | stop the process that holds it | stop its tree | stop its tree | |
| `ctrl-s` | sweep its machine | sweep its machine | | sweep it: `agents reap` (asks first) |
| `ctrl-p` | | | peek at its pane | |
| `ctrl-e` | | | list what each session runs | |
| `ctrl-r` | reload the list | | | |

On a forward, `enter` opens it and `ctrl-k` closes it. A stop is `agents kill` on the machine that runs the process, with its refusals and its y/N confirmation. `esc` quits.

### Rex hosts

A host you added to Rex (`rex hosts`) is one of your machines when it has an `ssh://` address. tuidev asks it over SSH like any other machine (`--pack monitoring` there too); Rex is asked only for what Rex alone knows. `AGENTS_REX_HOSTS=0` in `~/.config/agents.conf` leaves Rex's hosts out everywhere.

- **One machine, one line.** A Rex host matching an existing machine (`ssh -G` resolves to the same user, host, and port) merges onto that line.
- **`enter` on a session there shows its pane in Rex on this Mac** (`rex -S HOST ls`, `block ls`, `block call process`, `focus`). Otherwise it peeks.
- **`ctrl-p` reads the pane through Rex** (`rex capture`) when that machine's own `agents peek` has none to read.
- **`agents map --rex MACHINE PID`** prints `{"machine":"devbox","rex_host":"...","rex_session":"session:...","rex_block":"block:..."}` as JSON.

### Forwards

A forward is one `ssh -N -L` from this machine's `127.0.0.1` to the other machine's `localhost`: nothing binds to a public address at either end. `ssh` runs with `BatchMode`, so a machine needing a password is reported rather than prompted for (load the key with `ssh-add` first). These connections carry no agent or X11 forwarding and none of your config's `LocalForward` lines.

A forward is **active** (the server answers), **nothing answers** (the SSH is up, no server holds the port), or **dead** (its SSH is gone); `agents forward` and `agents map` show which by a bare TCP connect.

- `agents forward open workbox 5173` stays until you close it.
- `agents forward close --dead` closes dead and unanswered forwards.
- `agents forward close --all` closes every forward.

### What leaves your machine

Nothing goes to a service of tuidev's: there is none, and no telemetry. Between your own machines, over your own SSH:

| Feature | What crosses the wire | Who sends it |
|---|---|---|
| `agents map`, `agents ports`, menu bar Machines row | The other machine's process list: command line, directory, ports | The other machine, when you ask |
| `enter` or `ctrl-p` on a [Rex host](#rex-hosts) session | That host's Rex sessions, panes, and for `ctrl-p` the pane's text | That host's Rex server, when you press the key |
| `agents push` | The files you name | You |
| `agents open` | The one file you fetch | The other machine, when you ask |

The map shows other machines' command lines, so pass secrets in one command's environment rather than as arguments ([secrets.md](secrets.md)).

What another machine sends is untrusted text. One set of checks (`lib/agents/awk/lib_maprows.awk`) decides whether a row is valid, and no control character reaches your terminal.

## Steer one agent from your phone

<a id="remote-control-from-a-phone"></a>To steer one agent without a terminal, use the CLI's own remote control. **Claude Code Remote Control** connects `claude.ai/code` and the Claude mobile apps to a session running on your machine; code stays local ([plan requirements](https://code.claude.com/docs/en/remote-control)). For a full terminal over SSH or mosh, use a [phone terminal app](#iphone-and-ipad).

## iPhone and iPad

| Client | Why pick it |
|--------|-------------|
| **Blink Shell** | Power users: native mosh, a full local shell, a customizable keyboard, iCloud sync |
| **Moshi** | Agent-first: native mosh, an agent inbox, Live Activities and Apple Watch actions, voice input for prompts |
| Termius | Cross-platform host and key sync, SFTP, snippets |
| a-Shell / Prompt | Lightweight options for occasional local-network SSH |

Setup is the same for every client:

1. Install Tailscale on the phone and sign in to the same tailnet.
2. Generate an **Ed25519** key in the app, and append its public key to `~/.ssh/authorized_keys` on the host (`chmod 600` the file, `chmod 700 ~/.ssh`). The shipped sshd snippet disables password login.
3. Add a host with the machine's Tailscale name or `100.x` address, your user, port 22, and **mosh** as the protocol if the app offers it.
4. Connect and run `t myproject`. Save it as the host's startup command to land there directly.

Tips:

- The prefix `Ctrl+a` comes from the app's extra key row. Map a snippet to `Ctrl+a d` to detach quickly.
- Bigger fonts help on a phone screen; a single pane reads better than a cramped split. A Bluetooth keyboard makes every binding usable.
- *Connection refused:* check that Remote Login is on (`sudo systemsetup -getremotelogin`) and that the Mac isn't asleep.
- *Laggy over cellular:* switch the host to mosh. *Keeps dropping:* the shipped keepalives help, and mosh plus tmux makes drops irrelevant.

## Personal hosts stay local

`devbox` and `workbox` are placeholders. Real hostnames, Tailscale addresses, and usernames go in `~/.ssh/config.local`. The shipped SSH block starts with `Match all` and then `Include ~/.ssh/config.local*`, so the include applies even when the block lands after your own `Host` stanzas, and a missing file is ignored. The shipped block keeps connections alive (`ServerAliveInterval 15`, `ServerAliveCountMax 3` — 45 s dead-link detection) and adds `IgnoreUnknown UseKeychain`, so the same file works with Linux OpenSSH.

## Anti-patterns

- Hand-rolled key rotation when Tailscale SSH already owns access control.
- `screen`: tmux-resurrect and continuum target tmux.
- Agents on the host filesystem with no sandbox. See [sandboxing.md](sandboxing.md).
- Committing real hostnames or IPs. See [CONTRIBUTING.md](../CONTRIBUTING.md#personal-vs-published).
