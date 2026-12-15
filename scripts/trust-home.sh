#!/usr/bin/env bash
# Started in the background by scripts/post-restore.sh after a restore, when the option
# @tmux-restore-trust-home is on. Claude Code asks whether to trust the folder it works in, and for
# the home folder it never keeps the answer ("This is your home folder, so Yes lasts for this
# session only"), so every restored session working in $HOME would wait at that prompt, out of
# reach of the Claude app. For 2 minutes, this answers "Yes, I trust this folder" in panes that
# work in $HOME and show exactly that prompt for $HOME, and logs each one. Nothing else is touched:
# other folders, other prompts, other panes. A command can be typed later than that, once a
# question at shell startup is answered (scripts/type-commands.sh): this keeps watching while
# commands wait to be typed, and answers in a pane for 2 minutes after a command is typed there.
# Runs with macOS's bash 3.2 too.
secs=${TMUX_RESTORE_TRUST_SECS:-120}
log=${XDG_STATE_HOME:-$HOME/.local/state}/tmux-restore/trust.log
menu_secs=${TMUX_RESTORE_TRUST_MENU_SECS:-30}
handled=" "
waiting="" # "PANE TIME" lines: panes sent Down, whose menu hasn't shown Yes selected yet
end=$((SECONDS + secs))

# flat SCREEN: the screen as one line, every run of spaces and line breaks made one space. Claude
# Code wraps its own text to the pane's width (80 columns with no client attached), so a phrase
# can be split across lines.
flat() {
	local IFS=$' \t\n' words
	read -rd '' -a words <<< "$1"
	printf '%s' "${words[*]}"
}

# home_prompt SCREEN no|yes: SCREEN is the trust prompt for $HOME, with "No, exit" or "Yes, I trust
# this folder" selected
home_prompt() {
	local screen folder selected=no
	screen=$(flat "$1")
	[[ $screen == *"Accessing workspace: "* && $screen == *"This is your home folder"* ]] || return 1
	[[ $screen == *"No, exit"* && $screen == *"Yes, I trust this folder"* ]] || return 1
	[[ $screen == *"❯ Yes, I trust this folder"* ]] && selected=yes
	[[ $selected == yes || $screen == *"❯ No, exit"* ]] || return 1
	[[ $selected == "$2" ]] || return 1
	folder=${screen#*Accessing workspace: } folder=${folder%% *}
	[[ $folder == "$HOME" ]]
}

# exact PANE_PID: the Claude Code in the pane reopens a given conversation (--resume <id> or
# --session-id <id>). A plain `claude` or `claude --continue` in $HOME would open whichever
# conversation was last there, maybe one already open in another pane: left at the prompt.
exact() {
	local child
	for child in $(pgrep -P "$1" 2> /dev/null) "$1"; do
		case " $(ps -o args= -p "$child" 2> /dev/null) " in
		*" --resume "[!-]* | *" --resume="?* | *" -r "[!-]* | *" --session-id "[!-]* | *" --session-id="?*) return 0 ;;
		esac
	done
	return 1
}

note() {
	mkdir -p "$(dirname "$log")" && chmod 700 "$(dirname "$log")"
	echo "$(date '+%F %T') $(tmux display-message -p -t "$1" '#{session_name}') $1 $2" >> "$log"
}

# lately TIME: TIME (seconds since 1970), when scripts/type-commands.sh typed a pane's command,
# was less than 2 minutes ago
lately() { [[ $1 =~ ^[0-9]+$ ]] && (($(date +%s) - $1 < secs)); }

# more: keep watching, after the first 2 minutes while a command was typed lately or one still
# waits to be typed
more() {
	((SECONDS < end)) || [[ -n $waiting ]] && return 0
	local typer typed untyped=""
	while IFS='|' read -r typer typed; do
		lately "$typed" && return 0
		[[ $typer =~ ^[0-9]+$ ]] && kill -0 "$typer" 2> /dev/null && untyped=1
	done < <(tmux list-panes -a -F '#{@tmux-restore-typer}|#{@tmux-restore-typed}' 2> /dev/null)
	[[ -n $untyped ]] || return 1
	sleep 4 # nothing typed lately: look less often
}

# confirm: press Enter in the panes whose menu has moved to Yes. With many sessions starting at
# once, that can take a while. Down is sent only once: a second one could move the menu back.
confirm() {
	local pane since screen left=""
	while read -r pane since; do
		[[ -n $pane ]] || continue
		screen=$(tmux capture-pane -p -t "$pane" 2> /dev/null)
		if home_prompt "$screen" yes; then
			tmux send-keys -t "$pane" Enter
			note "$pane" "trusted $HOME (Claude Code's home folder prompt, after a restore)"
		elif ((SECONDS - since < menu_secs)); then
			left+="$pane $since"$'\n'
		elif home_prompt "$screen" no; then
			note "$pane" "left alone: the prompt's menu didn't move to Yes"
		fi # else the prompt is gone: you answered it
	done <<< "$waiting"
	waiting=$left
}

while more; do
	while IFS=$'\t' read -r pane path pid typed; do
		[[ $path == "$HOME" && $handled != *" $pane "* ]] || continue
		((SECONDS < end)) || lately "$typed" || continue # after that, only panes typed into lately
		home_prompt "$(tmux capture-pane -p -t "$pane")" no || continue
		handled+="$pane "
		if ! exact "$pid"; then
			note "$pane" "left alone: its claude doesn't reopen a given conversation (--resume)"
			continue
		fi
		tmux send-keys -t "$pane" Down
		waiting+="$pane $SECONDS"$'\n'
	done < <(tmux list-panes -a -F $'#{pane_id}\t#{pane_current_path}\t#{pane_pid}\t#{@tmux-restore-typed}')
	[[ -n $waiting ]] && sleep 0.5 && confirm
	sleep 1
done
