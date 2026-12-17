# Caveats

**Platforms.** Linux and macOS. CI runs the installer, the restores and the process lookups on
both. Two things are verified on Linux only: the round trips with the real agents, and the
moment of shutdown itself. On macOS, CI triggers the shutdown watcher's save by hand, because
it can't log out. The watcher needs the Xcode Command Line Tools, which Homebrew installs.
Without them, the installer says so and the minute-by-minute save still runs.

**Power loss and crashes** lose up to a minute: whatever happened since the last save.

**Pane contents are saved to disk.** To show each pane as it was, tmux-resurrect saves what it
showed every minute, in its save folder (usually `~/.local/share/tmux/resurrect`), in one file
it overwrites (`pane_contents.tar.gz`). tmux-restore keeps only the visible screen, not the
scrollback (`@resurrect-pane-contents-area 'visible'`; `'full'` for all of it), and makes the
folder and its files readable only by you, from the first save on. Whatever was on screen goes in, a password or token included. Each
save also records every pane's command line; saves are deleted once 2 days old
(`@resurrect-delete-backup-after 1`), keeping the newest 5. To stop saving pane contents, add
`set -g @resurrect-capture-pane-contents 'off'` to your tmux config, then delete
`pane_contents.tar.gz` from that folder.

**Some characters in session and window names become `_`.** `'` `"` `` ` `` `$` `\` `;` `&` `|`
`<` `>` `(` `)`: resurrect puts the session name into a command it runs through the shell to show
a pane's saved contents, so a name with them could run code at restore. A session named with them
comes back with `_` in their place and without what its panes showed; two names that differ only
there come back as one session.

**Programs restart; they aren't checkpointed.** An agent gets its conversation back, not a tool
call or command it was running at the time.

**Flags tmux-restore doesn't know.** An agent's command is saved without its initial prompt, and
telling the prompt from a flag's value needs to know the flag. Start agents with the prompt
after `--` (`claude --model opus -- "fix the bug"`) and every flag comes back with its value.
Without `--`, a Claude Code started with a flag tmux-restore doesn't know, followed by a word,
comes back typed rather than run (see [how it works](how-it-works.md)); other agents come back
without that word.

**Agent session files are internal.** Adapters read files the agents don't document. If an agent
changes them, its panes fall back to "continue the latest conversation in this directory", or to
a pre-typed command.

**A question at shell startup holds its pane's command.** If your shell's startup asks
something (keychain or `ssh-add` asking for a key's passphrase, a GPG pinentry), a restore at boot
leaves each pane at that question, and its command, an agent resuming its conversation included,
waits until you answer it or press Ctrl-C there, up to a week; it's typed a couple of seconds
later. Nothing is typed into the question. For the agents to come back with nobody there, don't
ask inside tmux ([with keychain](#keychain-asks-in-every-pane)). With `sh`, `dash` or `ksh` as
the pane's shell, a question it asks with its own `read` can't be told from its prompt, and gets
the command as its answer, as before. A shell that keeps another program in its terminal's foreground
(its output through `exec > >(tee log)`, say) never looks ready, so its command waits a week and
is dropped, unless the shell sources `scripts/shell-hook.sh`, which says when it's at its
prompt.

<a id="keychain-asks-in-every-pane"></a>**keychain asks in every pane.** keychain keeps one
ssh-agent for the whole machine and asks for your key's passphrase in the first shell that starts
after boot. tmux starts at boot, before you've typed it anywhere, so every pane asks, and
answering in one doesn't answer the others. Ask outside tmux only, in your shell's startup file:

```sh
if [ -n "$TMUX" ]; then
  eval "$(keychain --eval --quiet --noask ~/.ssh/id_ed25519)"
else
  eval "$(keychain --eval --quiet ~/.ssh/id_ed25519)"
fi
```

The panes then come back without asking, and you type the passphrase once, in the first terminal
you open outside tmux. Every pane, and every agent in it, can use the key from then on without
restarting: a pane gets the agent's address (`SSH_AUTH_SOCK`), not the key, and all of them get
the same agent, even when they start at once, as long as `~/.keychain` exists (keychain's first
run makes it; without it, panes starting at once can start agents of their own). Until then, `git` and `ssh` fail in the agents,
since there's no one to ask; `ssh-add` in any pane adds the key for all of them. Anything else
your startup asks for (a GPG pinentry, a vault login) can skip the question the same way, when
`$TMUX` is set.

**Pre-typed commands need zsh.** With another shell, a command that isn't safe to re-run comes
back as an empty prompt.

**Python venvs come back only with zsh or bash,** and only once you add
[one line](how-it-works.md#python-virtual-environments) to `~/.zshrc` or `~/.bashrc`. A pane
running a program that tmux-resurrect restarts itself (vim, htop, ...) comes back without its
venv; so does a pane with bash whose command isn't safe to re-run. conda environments aren't
restored.

**Same agent, same directory.** Gemini CLI, opencode and pi don't record which process has which
conversation open, so tmux-restore tells their panes apart by directory and start time. Two panes
running the same one of them in the same directory come back as commands typed on the prompt,
rather than both opening the same conversation. Claude Code and Codex are always exact.

**Gemini CLI before 0.47** has a bug: a session resumed twice with nothing typed in between comes
back empty (the conversation is still on disk). Update Gemini CLI.

**Agents' own prompts still show.** Codex asks about updates on start, for example; a restored
pane waits at that prompt like a fresh start would.

**The tmux-resurrect fork.** Until
[tmux-resurrect#600](https://github.com/tmux-plugins/tmux-resurrect/pull/600) is merged, the
installer points tmux-resurrect at a fork with the concurrent-restore fix. If your
tmux-resurrect checkout has local changes, the installer leaves it alone and you don't get the fix.

**Nobody attached, nobody logged in.** The minute-by-minute save runs from tmux's status line,
which tmux draws only for an attached client. A detached tmux is saved every 5 minutes instead,
by a timer ([`tmux-restore-save.timer`](../systemd/tmux-restore-save.timer) on Linux, a
LaunchAgent on macOS), and at shutdown. Without a systemd user session (Linux) or a graphical
login (macOS, where LaunchAgents run), a detached tmux is saved only at shutdown, or not at all.
On Linux, the timer and the shutdown save run in your systemd user manager, which stops with your
last login session unless your user lingers. The installer enables lingering (`loginctl enable-linger`), and tells you the `sudo`
command if it can't. `--uninstall` turns it off again if the installer turned it on.

**Starting at boot (Linux).** The installer sets `@continuum-boot 'on'`: tmux-continuum writes and
enables a systemd user unit, `tmux.service`, that starts tmux at boot, and with lingering that
needs no login, so everything comes back on its own after a power cut. That server gets the
systemd user manager's environment, not your SSH login's (an SSH agent socket, for one); each
pane still runs your shell with its startup files. The unit saves as it stops; at shutdown that
save is dropped (see [how it works](how-it-works.md#a-save-while-the-system-shuts-down)), and the
one taken before shutdown is kept. `--uninstall` disables the unit again,
without stopping a running tmux. Not on macOS, where continuum would open Terminal.app for it.

**Claude Code's trust prompts.** A resumed Claude Code session asks again whether to trust its
folder when that trust wasn't saved, and waits there, out of reach of the Claude app:
- **The home folder.** Claude Code never saves trust for it ("This is your home folder, so Yes
  lasts for this session only"), so a session working in `$HOME` asks after every restore. With
  `set -g @tmux-restore-trust-home 'on'` (the installer writes it with
  `TMUX_RESTORE_TRUST_HOME=1`), tmux-restore answers "Yes, I trust this folder" for 2 minutes after
  a restore, only in panes working in `$HOME` that show exactly that prompt for `$HOME` and run a
  `claude` that reopens a given conversation (`--resume <id>`), and logs each one in `~/.local/state/tmux-restore/trust.log`. That trust only covers what Claude Code
  already loads from your home folder anyway (your own `~/.claude`), and anyone who can write
  there can already change your shell's startup files. Off by default. A `claude` with no
  conversation to reopen (plain, or `--continue`, saved when its own wasn't known) is left at the
  prompt: in `$HOME` it would open whichever conversation was last there, maybe one already open
  in another pane.
- **A folder added with `--add-dir`** that isn't in a trusted repository: Claude Code asks for
  it on every start. Trust its repository once for good: answer the prompt, or set
  `projects["<repository root>"].hasTrustDialogAccepted` to `true` in `~/.claude.json`.

A `--add-dir` folder that no longer exists (one in `/tmp`, after a reboot) doesn't stop the
session.

**Claude Code with another account.** A restored Claude Code runs with whichever Claude account is
signed in when tmux starts. If that isn't the account its Remote Control session belongs to, it
opens a new Remote Control session, which the Claude app shows without the earlier messages, and
switching back later opens yet another. The conversation itself is intact: the pane has all of it.
Sign in to the right account before you start tmux.

**Remote Control turned on with an older Claude Code.** Recent versions (seen in 2.1.347) only turn
Remote Control back on in a resumed conversation that is in their own list,
`remoteControlChosenLinks` in `~/.claude.json`. A conversation where you last turned it on before
that list existed isn't there, so it comes back without Remote Control, and without a message. Run
`/remote-control` in it once: that adds it to the list, and it comes back by itself from then on.

**Starting tmux over SSH on macOS.** Claude Code keeps its sign-in in the macOS Keychain, which an
SSH login finds locked. Started that way, the conversations come back, but they may come back
without Remote Control. Run `security unlock-keychain` first, then `tmux`; it asks for your Mac
password. Unlock it before a `/login` over SSH too: with the Keychain locked, the new sign-in was
seen going to a file, `.credentials.json` in Claude Code's folder, instead. Not tested: whether one
unlock lasts for hours, or through a later screen lock.

To have `tmux` do it, install with `TMUX_RESTORE_SSH_KEYCHAIN=1`. It adds a block to `~/.zshrc`
(the original is kept as `.zshrc.before-tmux-restore`) that loads
[`scripts/ssh-keychain.sh`](../scripts/ssh-keychain.sh); with bash, source that file from
`~/.bashrc` yourself. Then `tmux`, `tmux new` or `tmux attach`, typed over SSH with no server running
and the Keychain locked, asks for your Mac password first, and starts nothing if it's wrong or you
cancel (`command tmux` starts it anyway). macOS's `security` reads the password, every time:
tmux-restore never sees or keeps it. Anything else is left as it is: at the Mac itself, inside tmux,
in scripts, with `-L`, `-S` or `-f`, and with a server running. `ssh host -t tmux` doesn't read
`~/.zshrc`, so it isn't covered. `--uninstall` removes the block.

**One tmux server, on the default socket.** The 5-minute save and the save at shutdown run
`tmux` outside tmux, so they reach the server on the default socket. A server started with
`-L`/`-S`, or with `TMUX_TMPDIR` set in your shell only, isn't saved by them. When another server
is already running, a second one (`tmux -L scratch`) neither restores nor saves, so your agents
don't open twice. The server on the default socket restores anyway, unless the other one has
restored already.

**Saving at shutdown has a time limit.** logind waits for the save up to `InhibitDelayMaxSec`:
5 s by default, 30 s on Ubuntu with unattended-upgrades. A save with 40 panes and long scrollback
takes about 4 s. To check yours, run
`time ~/.tmux/plugins/tmux-resurrect/scripts/save.sh quiet`. To raise the limit (it takes effect
after a reboot):

```sh
sudo mkdir -p /etc/systemd/logind.conf.d
printf '[Login]\nInhibitDelayMaxSec=30\n' | sudo tee /etc/systemd/logind.conf.d/tmux-restore.conf
```

**Your tmux config gets a block** between `# >>> tmux-restore >>>` and `# <<< tmux-restore <<<`.
The installer keeps your original as `tmux.conf.before-tmux-restore`. To undo everything:

```sh
curl -fsSL https://raw.githubusercontent.com/andrewboldi/tmux-restore/main/install.sh | bash -s -- --uninstall
```

**Manual install**, without the installer: add these above TPM's `run` line, press prefix + I,
then enable the service with
`systemctl --user enable --now ~/.tmux/plugins/tmux-restore/systemd/tmux-restore.service`.

```tmux
set -g @plugin 'tmux-plugins/tpm'
set -g @plugin 'andrewboldi/tmux-resurrect#fix-concurrent-restore'
set -g @plugin 'andrewboldi/tmux-restore'
set -g @plugin 'tmux-plugins/tmux-continuum'   # last: it skips restoring while other plugins load
set -g @continuum-restore 'on'
```
