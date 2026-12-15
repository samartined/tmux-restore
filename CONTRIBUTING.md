# Contributing

Bug reports, fixes and new agent adapters are welcome. Open an issue or a pull request.

## Run the tests

```sh
tests/hook-unit.sh          # flag filtering, quoting, pre-typed commands (needs tmux, zsh, jq, sqlite3)
tests/agents-unit.sh        # every adapter against a fake /proc
tests/proc-live.sh          # the process helpers against real processes (/proc, or ps and lsof)
tests/shutdown-unit.sh      # the save at shutdown, with fake gdbus and tmux
tests/save-now-unit.sh      # the save every 5 minutes while nobody is attached, with fake tmux
tests/pre-restore-unit.sh   # an empty `last` is pointed back at the newest save with panes
tests/trust-home-unit.sh    # Claude Code's home-folder trust prompt is answered, nothing else
tests/empty-save-restore.sh # end to end: a save after the server went away doesn't lose the restore
tests/install-linger.sh     # lingering: on at install, off at uninstall if we turned it on
tests/install-packages.sh   # on Arch: no partial upgrade, and a clear message if pacman fails
tests/restore-race.sh       # two restores at once must restore a 29-window save exactly
tests/login-replay.sh       # a tmuxinator-style login must restore once
tests/second-server.sh      # a second tmux server neither restores nor saves
tests/restore-safety-net.sh # if continuum skips its restore by mistake, tmux-restore restores
tests/restore-lock-release.sh # a finished restore releases its lock
tests/venv-restore.sh       # a pane's Python venv comes back, with zsh and bash (needs uv or python3)
tests/install-containers.sh # the installer on fresh Ubuntu, Debian, Fedora and Arch (docker or podman)
```

They run on throwaway tmux servers (`tmux -L <name>`) and never touch your own sessions or saves.
CI runs them on Linux and macOS.
The restore tests use the plugins in `~/.tmux/plugins`; point them elsewhere with `PLUGINS_DIR=`.
`tests/install-test.sh` rewrites `~/.tmux.conf`, so it only runs where
`TMUX_RESTORE_SANDBOX=1` is set, inside the containers.

Scripts are bash 4 (except `install.sh`, which also runs on macOS's bash 3.2) and pass
`shellcheck -x -S warning`.

## Add an agent

An adapter is one file, `agents/<name>.sh`, defining three functions named after it. They get
the pid of a process running in a pane:

```bash
# shellcheck shell=bash
# Acme Agent (https://example.com/acme)

# <name>_match PID: succeed if PID is this agent.
acme_match() { [[ $(proc_name "$1") == acme ]]; }

# <name>_session PID: print the id of the conversation PID has open, or fail.
acme_session() {
	local file
	file=$(proc_open_files "$1" | grep -m1 "$HOME/.acme/sessions/.*\.json$") || return 1
	basename "$file" .json
}

# <name>_resume PID ID: print the command that reopens conversation ID.
acme_resume() {
	is_uuid "$2" && proc_args "$1" || return 1
	printf 'acme --resume %q%s' "$2" "$(keep_flags acme "${ARGV[@]}")"
}

# Optional. <name>_continue PID: print a command that reopens the latest conversation in PID's
# directory. Used when the id can't be found, and skipped when two panes would share it.
acme_continue() { printf 'acme --continue'; }

# Optional. <name>_restart PID: print a command that starts PID again as it was, when PID isn't
# a conversation but should come back running (like Claude Code's Remote Control). Tried first.
acme_restart() { proc_args "$1" && [[ ${ARGV[0]:-} == serve ]] && printf 'acme serve'; }

# Set this if <name>_session is exact, never a guess. Then two panes on one conversation both
# come back on it; for a guess they'd come back typed on the prompt instead.
acme_exact=1

# For keep_flags: flags that take a value, so a value isn't mistaken for the initial prompt,
# and flags that pick a conversation, which the resume command replaces. With acme_bool_flags
# (the flags that take nothing), a flag in no list followed by a word, with no -- after it, makes
# the command come back typed instead of run, since that word may be the prompt.
acme_value_flags="--model --profile"
acme_bool_flags="--verbose"
acme_drop_flags="--continue --resume"
```

Helpers from [`scripts/lib.sh`](scripts/lib.sh), which work on Linux and macOS:

| Helper | Gives |
|---|---|
| `proc_name PID` | the program's name; for `node /usr/bin/acme` that's `acme` |
| `proc_comm PID` | the executable's name, as in `ps -o comm` |
| `proc_args PID` | sets the array `ARGV` to the program's arguments |
| `proc_cwd PID` | the working directory |
| `proc_open_files PID` | the files it has open |
| `proc_start PID` | when it started |
| `proc_children PID`, `proc_descendants PID` | child pids |
| `keep_flags NAME ARG...` | the flags worth keeping, shell-quoted |
| `unique_line` | passes stdin through only if it's exactly one line |
| `is_uuid ID` | succeeds if ID is a UUID |

Rules of thumb:
- **The id is untrusted.** It comes from the agent's files and goes into a command that runs at
  restore: take only the form your agent's ids have (`is_uuid`, or a pattern of your own) and
  quote it with `%q`.
- **Never guess.** If the conversation can only be found by a heuristic (start times,
  directories), require a unique match (`unique_line`) or fail. A wrong conversation is worse
  than a fallback.
- **Fail quietly.** Return non-zero and print nothing when unsure. The hook then uses the
  fallback.
- **Test it.** Add a case to [`tests/agents-unit.sh`](tests/agents-unit.sh): `mkproc` builds
  fake processes and `openfile` fakes open files. Then check the whole loop once for real: start
  the agent in a pane, send one message, save (prefix + Ctrl-s), `tmux kill-server`, start tmux,
  and make sure the same conversation comes back.

## Keep an adapter to yourself

An adapter only you need doesn't have to come here. Put it in
`~/.config/tmux-restore/agents/<name>.sh`: files there are loaded after the built-in ones, and one
with the same name replaces the built-in.

If your agent only needs to be started again the way it was, with no conversation to look up, it
doesn't need an adapter. Add its name to tmux-resurrect's list of programs to run again:
`set -g @resurrect-processes 'my-agent'`.
