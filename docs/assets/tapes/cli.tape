# docs/assets/cli.gif: the shipped zsh and the core tools it wires in, in the
# demo repo: autosuggestions and syntax highlighting, zoxide's `z`, eza's tree,
# bat behind `cat`, fzf's Ctrl-T with a bat preview, `rg`, and `git diff`
# through delta.
# Render: make screenshots
Source docs/assets/tapes/theme.tape
Output docs/assets/cli.gif
Set Width 1100
Set Height 760
Set FontSize 15
Set Framerate 10
Set TypingSpeed 45ms

Hide
Type "R=$PWD && source docs/assets/tapes/demo-shell.sh && bash $R/docs/assets/tapes/demo-zsh-setup.sh ~ && cd ~/web && exec zsh -i"
Enter
Sleep 3s
Ctrl+L
Sleep 500ms
Show

# zoxide: jump by a fragment of the name (the grey text is an autosuggestion).
Type "z ap"
Sleep 600ms
Enter
Sleep 800ms

# eza: a tree with icons and git status
Type "lt"
Sleep 300ms
Enter
Sleep 1800ms

# bat behind cat: syntax highlighting and the git change gutter
Type "cat src/routes.py"
Sleep 300ms
Enter
Sleep 2200ms
Ctrl+L

# fzf (Ctrl-T): fuzzy-find a file, with a preview
Ctrl+T
Sleep 800ms
Type "cach"
Sleep 1800ms
Escape
Sleep 300ms

# ripgrep: fast search across the repo
Type "rg cache src"
Sleep 300ms
Enter
Sleep 1600ms

# delta: readable diffs in git
Type "git diff"
Sleep 300ms
Enter
Sleep 2500ms
Sleep 300ms
