#!/usr/bin/env bash
# tmux-continuum leaves a server alone when another one is running, but it looks for processes
# whose command line starts with "tmux": a server started by its full path (/usr/bin/tmux, as
# systemd does) goes unseen. A second server (tmux -L scratch) would then restore everything
# again, with two copies of each agent on one conversation, and save over the first one's saves.
# The server on the default socket is the one that gets saved and restored, so a plain server on
# another socket must not keep it from restoring. Throwaway servers in their own socket directory
# and HOME.
# PLUGINS_DIR (default ~/.tmux/plugins) must contain tpm, tmux-resurrect and tmux-continuum.
set -u
here=$(cd "$(dirname "$0")" && pwd)
PLUGINS_DIR=${PLUGINS_DIR:-$HOME/.tmux/plugins}
TMUX_BIN=$(command -v tmux) # by its full path: what continuum doesn't see
D=$(mktemp -d)
t() { (unset TMUX TMUX_PANE; HOME=$D/home XDG_CONFIG_HOME=$D/home/.config TMUX_TMPDIR=$D/sock "$TMUX_BIN" "$@"); }
stop() { local s; for s in default scratch work; do t -L $s kill-server 2> /dev/null; done; }
trap 'stop; rm -rf "$D"' EXIT
for p in tpm tmux-resurrect tmux-continuum; do
	[[ -d $PLUGINS_DIR/$p ]] || { echo "FAIL: $PLUGINS_DIR/$p not found (set PLUGINS_DIR)"; exit 1; }
done
mkdir -p "$D/plugins" "$D/sock" "$D/home"
cp -rL "$PLUGINS_DIR"/{tpm,tmux-resurrect,tmux-continuum} "$D/plugins/" 2> /dev/null
cp -r "$here/.." "$D/plugins/tmux-restore"
cat > "$D/test.conf" <<EOC
set -g @tpm_plugins 'tmux-plugins/tpm tmux-plugins/tmux-resurrect andrewboldi/tmux-restore tmux-plugins/tmux-continuum'
set -g @continuum-restore 'on'
set -g @resurrect-dir '$D/resurrect'
set -g @resurrect-processes 'false'
set -g @resurrect-hook-pre-restore-all 'echo restore-start >> $D/restores.log'
set-environment -g TMUX_PLUGIN_MANAGER_PATH '$D/plugins/'
run '$D/plugins/tpm/tpm'
EOC
pass=0 fail=0
check() { if [[ $2 == "$3" ]]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); printf 'FAIL %s\n  want: [%s]\n  got:  [%s]\n' "$1" "$2" "$3"; fi; }
fresh() {
	stop; sleep 1
	rm -rf "$D/resurrect" "$D/restores.log"; mkdir -p "$D/resurrect"
	printf 'pane\tsaved\t0\t1\t:*\t0\tx\t:%s\t1\tsh\t:\nwindow\tsaved\t0\t:sh\t1\t:*\t\t:\nstate\tsaved\t\n' "$D/home" > "$D/resurrect/save.txt"
	ln -s save.txt "$D/resurrect/last"
}
restores() { { wc -l < "$D/restores.log"; } 2> /dev/null | tr -d ' ' | grep . || echo 0; }
start() { t -L "$1" -f "$D/test.conf" new-session -d -s "main-$1"; sleep 8; } # continuum: 1 s, the safety net: 3 s

fresh; start default
check "the first server restores" 1 "$(restores)"
start scratch
check "a second server doesn't restore" 1 "$(restores)"
check "a second server has only its own session" main-scratch "$(t -L scratch list-sessions -F '#S' | tr '\n' ' ' | sed 's/ $//')"
check "a second server doesn't save" 0 "$(t -L scratch show-option -gqv @continuum-save-interval)"
check "the first server still saves" 1 "$(t -L default show-option -gqv @continuum-save-interval)"

fresh; t -L scratch -f /dev/null new-session -d; start default
check "default socket, a plain server already there: restores" 1 "$(restores)"
check "default socket, a plain server already there: saves" 1 "$(t -L default show-option -gqv @continuum-save-interval)"

fresh; start work
check "another socket, on its own: restores" 1 "$(restores)"
start default
check "default socket, everything already restored elsewhere: doesn't" 1 "$(restores)"
echo "passed=$pass failed=$fail"; ((fail == 0))
