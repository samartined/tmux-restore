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

# home_prompt PANE no|yes: PANE waits at the trust prompt for $HOME, with "No, exit" or "Yes, I
# trust this folder" selected, in the wording of Claude Code before 2.1.353 or after. In a small
# window (a phone's) the prompt doesn't fit and its first lines, the ones that name the folder, are
# above the screen: those are read from the history. The
# menu has to be on the screen, with nothing after it that comes once the prompt is gone (the
# command typed at a restore, Claude Code's own "❯"), and the folder is the last one named, so that
# an older prompt, still there or put back by the restore, doesn't speak for this one.
home_prompt() {
	local screen all prompt menu after folder
	if [[ $2 == yes ]]; then menu="No, exit ❯ Yes, I trust this folder"; else menu="❯ No, exit Yes, I trust this folder"; fi
	screen=$(flat "$(tmux capture-pane -p -J -t "$1" 2> /dev/null)")
	[[ $screen == *"$menu"* ]] || return 1
	if [[ $(tmux display-message -p -t "$1" '#{alternate_on}' 2> /dev/null) == 1 ]]; then
		prompt=$screen # the history is from before this screen
	else
		prompt=$(flat "$(tmux capture-pane -p -J -S -200 -t "$1" 2> /dev/null)")
	fi
	all=$prompt
	# Its heading, the last one shown: "Accessing workspace:" before Claude Code 2.1.353, "Trust this
	# folder?" from then on. The folder comes right after it.
	local heading rest
	for heading in "Accessing workspace: " "Trust this folder? "; do
		rest=${all##*"$heading"}
		[[ $rest != "$all" && ${#rest} -lt ${#prompt} ]] && prompt=$rest
	done
	[[ $prompt == *"This is your home folder"*"$menu"* ]] || return 1
	after=${prompt##*"$menu"}
	[[ $after != *"❯"* && $after != *"TMUX_RESTORE=1"* ]] || return 1
	# The folder, named at the top and, in recent versions (seen in 2.1.352), below the menu too:
	# one is enough if the other can't be seen, and neither may name another folder
	folder=""
	[[ $prompt != "$all" ]] && folder=${prompt%% *}
	[[ -z $folder || $folder == "$HOME" ]] || return 1
	if [[ $after == *" Folder: "* ]]; then folder=${after##* Folder: } folder=${folder%% *}; fi
	[[ $folder == "$HOME" ]]
}

# exact PANE_PID: the Claude Code in the pane reopens a given conversation (--resume <id> or
# --session-id <id>). A plain `claude` or `claude --continue` in $HOME would open whichever
# conversation was last there, maybe one already open in another pane: left at the prompt. Returns 2
# when there's no Claude Code yet: what the screen shows is from before the restore.
exact() {
	local child args found=2
	for child in $(pgrep -P "$1" 2> /dev/null) "$1"; do
		args=$(ps -o args= -p "$child" 2> /dev/null)
		[[ $args == *claude* ]] || continue
		found=1
		case " $args " in
		*" --resume "[!-]* | *" --resume="?* | *" -r "[!-]* | *" --session-id "[!-]* | *" --session-id="?*) return 0 ;;
		esac
	done
	return $found
}

# mine: this is the last watcher started in this tmux server. A new restore starts another one,
# and a new server numbers its panes from the start again: two watchers would both press keys in
# the same pane.
mine() { [[ $(tmux show-option -gqv @tmux-restore-trust-watcher 2> /dev/null) == "$$" ]]; }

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
	local pane since left=""
	while read -r pane since; do
		[[ -n $pane ]] || continue
		if home_prompt "$pane" yes; then
			mine || exit 0
			tmux send-keys -t "$pane" Enter
			note "$pane" "trusted $HOME (Claude Code's home folder prompt, after a restore)"
		elif ((SECONDS - since < menu_secs)); then
			left+="$pane $since"$'\n'
		elif home_prompt "$pane" no; then
			note "$pane" "left alone: the prompt's menu didn't move to Yes"
		fi # else the prompt is gone: you answered it
	done <<< "$waiting"
	waiting=$left
}

tmux set-option -g @tmux-restore-trust-watcher $$ 2> /dev/null
while more; do
	mine || exit 0
	while IFS=$'\t' read -r pane path pid typed; do
		[[ $path == "$HOME" && $handled != *" $pane "* ]] || continue
		((SECONDS < end)) || lately "$typed" || continue # after that, only panes typed into lately
		if home_prompt "$pane" no; then
			at=no
		elif home_prompt "$pane" yes; then # you, or the watcher before this one, moved it: no Down
			at=yes
		else
			continue
		fi
		exact "$pid"
		found=$?
		((found == 2)) && continue
		handled+="$pane "
		if ((found == 1)); then
			note "$pane" "left alone: its claude doesn't reopen a given conversation (--resume)"
			continue
		fi
		mine || exit 0
		[[ $at == no ]] && tmux send-keys -t "$pane" Down
		waiting+="$pane $SECONDS"$'\n'
	done < <(tmux list-panes -a -F $'#{pane_id}\t#{pane_current_path}\t#{pane_pid}\t#{@tmux-restore-typed}')
	[[ -n $waiting ]] && sleep 0.5 && confirm
	sleep 1
done

# Say which panes still show a trust prompt: one that isn't answered waits out of reach of the
# Claude app, with nothing else to tell why
mine || exit 0
while IFS=$'\t' read -r pane path; do
	[[ $path == "$HOME" && $handled != *" $pane "* ]] || continue
	screen=$(flat "$(tmux capture-pane -p -J -t "$pane" 2> /dev/null)")
	[[ $screen == *"No, exit"*"Yes, I trust this folder"* && ${screen##*Yes, I trust this folder} != *"❯"* ]] || continue
	note "$pane" "left alone: it shows a trust prompt, not recognized as the one for $HOME"
done < <(tmux list-panes -a -F $'#{pane_id}\t#{pane_current_path}')
