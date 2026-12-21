#!/usr/bin/env bash
# scripts/trust-home.sh on a real tmux, for what tests/trust-home-unit.sh can't show with its fake
# one, whose screens have no size: in a small window (a phone's, 32x20) Claude Code's trust prompt
# doesn't fit, and the line that names the folder scrolls out of sight. Also an old copy of the
# prompt on the screen (a restore shows each pane's saved contents), and which of two watchers
# goes on. A stand-in for Claude Code draws the prompt as 2.1.352 does at that width. Throwaway
# servers in their own socket directory and HOME.
set -u
here=$(cd "$(dirname "$0")" && pwd)
TMUX_BIN=$(command -v tmux)
D=$(mktemp -d /tmp/th.XXXXXX) || exit 1
D=$(cd "$D" && pwd -P) || exit 1 # short: the folder has to fit in 32 columns
H=$D/h LOG=$D/state/tmux-restore/trust.log
mkdir -p "$D/bin" "$D/sock" "$H" "$D/other"
unset TMUX TMUX_PANE
export TMUX_TMPDIR=$D/sock
trap '"$TMUX_BIN" kill-server 2> /dev/null; kill $(jobs -p) 2> /dev/null; rm -rf "$D"' EXIT
pass=0 fail=0
check() { if [[ $2 == "$3" ]]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); printf 'FAIL %s\n  want: [%s]\n  got:  [%s]\n' "$1" "$2" "$3"; fi; }

# text FOLDER no|yes [TRAILER]: the prompt, 32 columns wide, with that option selected
cat > "$D/bin/text" <<'EOS'
#!/usr/bin/env bash
no="❯" yes=" "
[[ $2 == yes ]] && no=" " yes="❯"
if [[ ${NEW:-} == 1 ]]; then # as Claude Code 2.1.353 words it
	[[ $1 == - ]] || printf '%s\n' "────────────────────────────────" " Trust this folder?" "" " $1" ""
	printf '%s\n' " This is your home folder, so" " Yes lasts for this session" " only." " Files here can run code" " without asking." " Learn more" "" \
		" $no No, exit" " $yes Yes, I trust this folder" "" " enter to confirm · esc to" " cancel"
	exit 0
fi
[[ $1 == - ]] || printf '%s\n' "────────────────────────────────" " Accessing workspace:" " $1"
printf '%s\n' " Quick safety check: Is this a" " project you created or one you" " trust? (Like your own code, a" \
	" well-known open source" " project, or work from your" " team). If not, take a moment" " to review what's in this" " folder first." \
	" Claude Code'll be able to" " read, edit, and execute files" " here. This is your home" " folder, so Yes lasts for this" " session only." \
	" Files here can run code and" " change settings without" " asking." " Security guide" "" \
	" $no No, exit" " $yes Yes, I trust this folder" "" " enter to confirm · esc to" " cancel"
[[ -z ${3-} ]] || printf '%s\n' " Folder: $3"
EOS
# claude --resume ID FOLDER [TRAILER]: shows it, moves with the arrows, and says what was answered
cat > "$D/bin/claude" <<EOS
#!/usr/bin/env bash
at=no
stty -echo -icanon
while :; do
	printf '\033[2J\033[H'; "$D/bin/text" "\$3" \$at "\${4-}"
	IFS= read -rsn1 key
	case \$key in
	\$'\033') read -rsn2 key; if [[ \$at == no ]]; then at=yes; else at=no; fi ;;
	'') printf '\033[2J\033[H'; echo "answered \$at"; echo "\$2 \$at" >> "$D/answers"; exec sleep 100 ;;
	esac
done
EOS
chmod +x "$D/bin/text" "$D/bin/claude"
start() { # start WIDTH HEIGHT: a new server, its first pane an idle shell outside the home folder
	"$TMUX_BIN" kill-server 2> /dev/null; sleep 0.3
	: > "$D/answers"; rm -f "$LOG"
	"$TMUX_BIN" -f /dev/null new-session -d -s idle -x "$1" -y "$2" -c "$D/other" "exec sleep 1000"
	W=$1 HGT=$2
}
pane() { "$TMUX_BIN" new-session -d -s "$1" -x "$W" -y "$HGT" -c "$H" "PS1='$ ' exec bash --norc --noprofile"; sleep 0.5; "$TMUX_BIN" send-keys -t "$1" "$2" Enter; }
watch() { HOME=$H XDG_STATE_HOME=$D/state TMUX_RESTORE_TRUST_SECS=${1:-60} TMUX_RESTORE_TRUST_MENU_SECS=5 bash "$here/../scripts/trust-home.sh" & watcher=$!; }
until_answer() { for _ in $(seq "${2:-100}"); do grep -q "^$1 " "$D/answers" && break; sleep 0.1; done; grep "^$1 " "$D/answers"; }
alive() { kill -0 "$1" 2> /dev/null && echo running; }
gone() { for _ in $(seq 80); do [[ -n $(alive "$1") ]] || break; sleep 0.1; done; alive "$1"; }

start 32 20
pane small "'$D/bin/claude' --resume small '$H' '$H'"
pane old "'$D/bin/claude' --resume old '$H'" # no "Folder:" line, as before 2.1.352
sleep 0.5
check "the folder's name is out of sight" 0 "$("$TMUX_BIN" capture-pane -p -t small | grep -c Accessing)"
watch
check "a window too small for the prompt: answered Yes" "small yes" "$(until_answer small)"
check "the same, with no Folder line: answered Yes" "old yes" "$(until_answer old)"
kill $watcher 2> /dev/null

# An old prompt for the home folder, still on the screen or above it, doesn't speak for a new one
start 32 20
pane stale "'$D/bin/text' '$H' no; '$D/bin/claude' --resume stale '$D/other'"
pane trailer "'$D/bin/claude' --resume trailer '$H' '$D/other'"
pane nofolder "'$D/bin/claude' --resume nofolder -"
W=40 HGT=40 # all of it fits
pane late "'$D/bin/text' '$H' no; sleep 4; '$D/bin/claude' --resume late '$H'"
watch 12
check "an old prompt shown before claude starts: the new one is answered" "late yes" "$(until_answer late)"
check "another folder's prompt below an old one: left alone" "" "$(until_answer stale 10)"
check "the Folder line names another folder: left alone" "" "$(until_answer trailer 1)"
check "no folder to read: left alone" "" "$(until_answer nofolder 1)"
for _ in $(seq 150); do [[ -n $(alive $watcher) ]] || break; sleep 0.1; done
check "it stops after its time" "" "$(alive $watcher)"
check "logged: the prompts it didn't answer" "nofolder stale trailer" "$(grep 'left alone' "$LOG" | cut -d' ' -f3 | sort | tr '\n' ' ' | sed 's/ $//')"

# On the alternate screen the history is from before the prompt: only the screen counts there, and
# the Folder line names the folder. (Claude Code 2.1.352 doesn't draw the prompt there.)
start 32 20
pane alt "printf '\\033[?1049h'; '$D/bin/claude' --resume alt '$H' '$H'"
pane altold "'$D/bin/text' '$H' no; printf '\\033[?1049h'; '$D/bin/claude' --resume altold -"
sleep 0.5
check "both on the alternate screen" "1 1" "$("$TMUX_BIN" display -p -t alt '#{alternate_on}') $("$TMUX_BIN" display -p -t altold '#{alternate_on}')"
watch
check "alternate screen, folder in the Folder line: answered Yes" "alt yes" "$(until_answer alt)"
check "alternate screen, only an old prompt names the folder: left alone" "" "$(until_answer altold 20)"
kill $watcher 2> /dev/null

# Claude Code 2.1.353's wording ("Trust this folder?", no Folder line), in a small window and in a
# window where it fits
start 32 20
pane new353 "NEW=1 '$D/bin/claude' --resume new353 '$H'"
pane other353 "NEW=1 '$D/bin/claude' --resume other353 '$D/other'"
W=48 HGT=24
pane wide353 "NEW=1 '$D/bin/claude' --resume wide353 '$H'"
watch 12
check "2.1.353's wording, 32x20: answered Yes" "new353 yes" "$(until_answer new353)"
check "2.1.353's wording, 48x24: answered Yes" "wide353 yes" "$(until_answer wide353)"
check "2.1.353's wording, another folder: left alone" "" "$(until_answer other353 10)"
kill $watcher 2> /dev/null

# One watcher at a time: a new restore's takes over, and a server's doesn't outlive it (pane ids
# start again in the next server, so it would answer there too)
start 80 24
watch; first=$watcher
sleep 1.5; watch
check "a newer watcher takes over" "" "$(gone $first)"
check "and the newer one goes on" running "$(alive $watcher)"
start 80 24
check "the server is gone: its watcher stops, with another server up" "" "$(gone $watcher)"
pane taken "'$D/bin/claude' --resume taken '$H'"
sleep 0.5; "$TMUX_BIN" send-keys -t taken Down # as the watcher before it left it
watch
check "a menu already on Yes: confirmed, not moved back" "taken yes" "$(until_answer taken)"
kill $watcher 2> /dev/null
echo "passed=$pass failed=$fail"; ((fail == 0))
