# Agents

Each pane running a coding agent comes back on the conversation it was in, with the flags it was
started with. The initial prompt is never sent again.

| Agent | How tmux-restore finds the conversation | Restored as | Verified with |
|---|---|---|---|
| [Claude Code](https://claude.com/claude-code) | Claude Code's registry of running sessions (`~/.claude/sessions/<pid>.json`), when its start time is the process's (not an earlier one's with the same pid). Exact, and it follows `/clear`. With `CLAUDE_CONFIG_DIR`, the registry there (see below). | `claude --resume <id> <flags>` | 2.1.316 |
| [Codex CLI](https://github.com/openai/codex) | The rollout file Codex keeps open (`~/.codex/sessions/…/rollout-…-<id>.jsonl`). Exact. | `codex resume <id> -C <dir> <flags>` | 0.134.0 |
| [Gemini CLI](https://github.com/google-gemini/gemini-cli) | The newest session of the pane's project that started after the agent did and that you typed in. | `gemini --resume <id> <flags>` | 0.66.0 |
| [opencode](https://opencode.ai) | The newest session in the agent's directory updated after it started. | `opencode -s <id> <flags>`, or `opencode mini -s <id> <flags>` | 1.18.32, 2.2.6 |
| [pi](https://github.com/badlogic/pi-mono) | The newest session file in the agent's directory written after it started. | `pi --session <file>` | 0.55.0 |
| [ai-memory](https://github.com/akitaonrails/ai-memory) | The harness child it launches (`ai-memory run opencode`, `... claude`, ...); delegates to that harness's adapter. | `ai-memory run <harness> <same resume command>` | 3.4.3, with opencode and Claude Code |

**Claude Code's files elsewhere.** With `CLAUDE_CONFIG_DIR` set in `tmux.conf`
(`set-environment -g`), every save looks there, the background ones too (the timer, launchd, the
shutdown), which run outside tmux. Set for one `claude` only, it's found on Linux, but the
restored command doesn't set it again.

**Wrappers.** A pane running `ai-memory run <harness>` is recognized: the adapter finds the harness
child and wraps its resume command in `ai-memory run <harness> ...`, so ai-memory's hooks and MCP
stay in the loop.

"Verified" means a real round trip on a throwaway tmux server on Linux: the agent ran in a pane
with a conversation, tmux saved, the server was killed and restored, and the same conversation
reopened. On macOS, the same lookups run through `ps` and `lsof`, and CI checks them against real
processes.

**Nothing typed yet.** A session you haven't typed in yet comes back fresh: Claude Code with the
same session id, Codex and Gemini CLI as a new session. opencode and pi come back with `-c`, their
latest conversation in that directory.

**Two of the same agent in one directory.** Gemini CLI, opencode and pi don't record which
process has which conversation open, so tmux-restore tells them apart by directory and start
time. When two panes run the same one of these in the same directory, it can't, so both come
back as commands typed on the prompt (see [caveats](caveats.md)). Claude Code and Codex are
always exact.

**Flags.** Flags that pick a conversation (`--continue`, `--resume`, `-s`, ...) are replaced.
Claude Code also keeps its session name (`--name <the name it had>`), which is how other
sessions address it; without it, a resumed session gets a new one. Remote Control turned on
from inside a session comes back by itself: `claude --resume` turns it on again (except one
turned on with an older Claude Code, see [caveats](caveats.md)). A Claude Code
still at a prompt it shows on start (not registered yet) keeps the conversation it was started
for, or comes back typed (see [how it works](how-it-works.md#finding-each-agents-conversation)).
pi hides its command line, so its flags can't be kept.

**Remote Control and other subcommands.** A pane running Claude Code's Remote Control
(`claude rc`) comes back running it again, with the same arguments. Other subcommands
(`claude mcp serve`, `claude attach`, ...) aren't conversations, so they're saved like any other
command: typed on the prompt, with zsh.

## Another agent

An adapter is one short file in [`agents/`](../agents); see [CONTRIBUTING.md](../CONTRIBUTING.md).
One you'd rather keep to yourself goes in `~/.config/tmux-restore/agents/`; see
[keep an adapter to yourself](../CONTRIBUTING.md#keep-an-adapter-to-yourself).
