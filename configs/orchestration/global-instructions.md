# Agent Orchestration

- Leave finished work uncommitted for the user to review. Staging, committing, pushing, PRs, releases, and changes to remote state or infrastructure wait until the user asks for them.
- Commit messages: a punchy conventional-commit subject, plus a line or two of body only when the why isn't obvious from the diff. No attribution (`Co-Authored-By`, "Generated with", session links) in commits or PRs; if the user wants a commit traced to its session, use `git notes`.
- Don't read `.env*` files other than `.env.example`.
- Adding or replacing a dependency, changing a public interface or module boundary, and changing business rules are the user's call: bring the trade-offs and a recommendation. Design choices inside the task's scope are yours.
- When you name a file for the user, write it as a Markdown link whose text is the path and whose target is its absolute `file://` URL.
- Run tests and builds in the foreground, or as a background task the harness reports on when it finishes; never poll an output file or process in a `sleep` loop. A server or watcher the user should keep goes in a tmux pane; stop every other server, watcher or background command you started before you report done.
