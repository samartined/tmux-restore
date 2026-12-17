# shellcheck shell=bash
# Claude Code (https://claude.com/claude-code)
#
# Reopens the exact conversation. Claude Code registers each running session in
# ~/.claude/sessions/<pid>.json (see claude_dirs) together with the process start time, so a recycled pid can't
# match, and the entry follows /clear: the pane gets the conversation it was actually in.

# Claude Code's flags by what they take (claude --help, v2.1.332), so a value isn't mistaken for
# the prompt. --channels and --dangerously-load-development-channels aren't in --help.
# shellcheck disable=SC2034 # the flag lists are read by keep_flags (scripts/lib.sh)
claude_value_flags="--agent --agents --append-system-prompt --autocompact --debug-file --effort --environment --fallback-model --input-format --json-schema --max-budget-usd --model -n --name --output-format --permission-mode --permission-prompts --plugin-dir --plugin-url --remote-control-session-name-prefix --session-id --setting-sources --settings --system-prompt --system-prompt-snapshot"
claude_variadic_flags="--add-dir --allowedTools --allowed-tools --betas --channels --dangerously-load-development-channels --disallowedTools --disallowed-tools --file --mcp-config --tools"
claude_optional_flags="--cloud -d --debug --from-pr --prompt-suggestions --remote-control -r --resume --teleport -w --worktree"
claude_bool_flags="--allow-dangerously-skip-permissions --ax-screen-reader --bg --background --bare --brief --chrome --dangerously-skip-permissions --desktop --disable-slash-commands --exclude-dynamic-system-prompt-sections --forward-subagent-text -h --help --ide --include-hook-events --include-partial-messages --no-chrome --no-session-persistence -p --print --replay-user-messages --restricted --safe-mode --strict-mcp-config --tmux --verbose -v --version"
# Flags that pick or start a conversation; replaced by --resume <id>.
claude_drop_flags="-c --continue -r --resume --session-id --fork-session --from-pr --teleport"

# claude_dirs PID: where process PID may keep its files (CLAUDE_CONFIG_DIR, ~/.claude by default),
# likeliest first, one per line. The save's own environment isn't enough: the timer, launchd and
# the shutdown save run outside tmux, without a variable set in tmux.conf. So: the process's own
# (read on Linux only), tmux's, the save's, the default. A wrong one does no harm: an entry of the
# registry counts only with the process's start time.
claude_dirs() {
	local dir
	dir=$(proc_env "$1" CLAUDE_CONFIG_DIR)
	[[ -n $dir ]] && printf '%s\n' "$dir"
	dir=$(tmux show-environment -g CLAUDE_CONFIG_DIR 2> /dev/null)
	[[ $dir == CLAUDE_CONFIG_DIR=?* ]] && printf '%s\n' "${dir#*=}"
	[[ -n ${CLAUDE_CONFIG_DIR:-} ]] && printf '%s\n' "$CLAUDE_CONFIG_DIR"
	printf '%s\n' "$HOME/.claude"
}

claude_exact=1 # the registry says which conversation each process has open
claude_match() {
	[[ $(proc_comm "$1") == claude ]] && proc_args "$1" || return 1
	# A subcommand (claude --help, v2.1.325) isn't a conversation, so it's saved like any other
	# command. Remote Control (rc) isn't one either, but comes back as it was: claude_restart.
	case ${ARGV[0]:-} in
	agents | attach | auth | auto-mode | doctor | gateway | import | install | logs | mcp | plugin | plugins | purge | respawn | rm | setup-token | stop | kill | ultrareview | update | upgrade) return 1 ;;
	esac
}

# Remote Control (`claude rc`, `claude remote-control`) has no conversation of its own: start it
# again with the same arguments.
claude_restart() {
	proc_args "$1" || return 1
	[[ ${ARGV[0]:-} == rc || ${ARGV[0]:-} == remote-control ]] || return 1
	printf 'claude'
	printf ' %q' "${ARGV[@]}"
}

# claude_entry PID: the registry's file for process PID. It must be the process that wrote it, not
# an earlier one with the same pid (after a reboot, say): its start time is a clock-tick count on
# Linux, a date on macOS (compared with single spaces).
claude_entry() {
	local dir start now
	local -a words
	now=$(proc_start "$1") && [[ -n $now ]] || return 1
	while IFS= read -r dir; do
		start=$(jq -r 'select(.kind == "interactive") | .procStart' "$dir/sessions/$1.json" 2> /dev/null)
		read -ra words <<< "$start"
		[[ "${words[*]}" == "$now" ]] && { printf '%s\n' "$dir/sessions/$1.json"; return 0; }
	done < <(claude_dirs "$1")
	return 1
}

# claude_registered PID: the conversation the registry says process PID has open.
claude_registered() {
	local entry sid
	entry=$(claude_entry "$1") && sid=$(jq -r '.sessionId' "$entry" 2> /dev/null) && is_uuid "$sid" || return 1
	printf '%s\n' "$sid"
}

claude_session() {
	claude_registered "$1" && return
	# Not registered: Claude Code registers a session once it opens it, so this one is still at a
	# prompt it shows on start (a folder to trust, say), or exiting. If it was started for a given
	# conversation (--resume <id>, --session-id <id>), that's the one, unless another claude has it
	# open already.
	proc_args "$1" || return 1
	local i arg id="" dir f pid
	for ((i = 0; i < ${#ARGV[@]}; i++)); do
		arg=${ARGV[i]}
		case $arg in
		--) break ;;
		--fork-session) return 1 ;; # it would have become a new conversation
		-r | --resume | --session-id) is_uuid "${ARGV[i + 1]:-}" && id=${ARGV[i + 1]} ;;
		--resume=* | --session-id=*) is_uuid "${arg#*=}" && id=${arg#*=} ;;
		esac
	done
	[[ -n $id ]] || return 1
	while IFS= read -r dir; do
		for f in "$dir"/sessions/*.json; do
			[[ -e $f ]] || continue
			pid=${f##*/} pid=${pid%.json}
			[[ $pid != "$1" && $(claude_registered "$pid") == "$id" ]] && return 1
		done
	done < <(claude_dirs "$1")
	printf '%s\n' "$id"
}

claude_resume() {
	local pid=$1 id=$2 flag=--session-id dir
	is_uuid "$id" || return 1
	# Before anything is typed there's no transcript to resume: start a session with that id.
	while IFS= read -r dir; do
		compgen -G "$dir/projects/*/$id.jsonl" > /dev/null && flag=--resume
	done < <(claude_dirs "$pid")
	proc_args "$pid" || return 1
	local kept name
	kept=$(keep_flags claude "${ARGV[@]}")
	# The session's name is how other sessions address it; a resumed session gets a new one unless
	# it's given. Keep the one the registry has, unless a flag already names it.
	name=$(jq -r --arg id "$id" 'select(.sessionId == $id) | .name // empty' "$(claude_entry "$pid")" 2> /dev/null)
	if [[ -n $name && "$kept " != *" -n "* && "$kept " != *" --name "* && $kept != *" --name="* ]]; then
		kept+=" --name $(printf '%q' "$name")"
	fi
	printf 'claude %s %q%s' "$flag" "$id" "$kept"
}

# Only for a Claude Code too old to register its sessions. One that registers them and has no
# entry for this process hasn't opened a conversation (see claude_session): --continue would open
# whichever was last in the folder, maybe one another pane has. That one is typed instead.
claude_continue() {
	local dir
	IFS= read -r dir < <(claude_dirs "$1")
	[[ -d $dir/sessions ]] && return 1
	proc_args "$1" || return 1
	printf 'claude --continue%s' "$(keep_flags claude "${ARGV[@]}")"
}
