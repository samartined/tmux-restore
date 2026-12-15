# shellcheck shell=bash
# Sourced by tmux-restore.tmux and scripts/restore-safety-net.sh, inside a tmux server.

# other_server: another live tmux server of yours (a socket in the same directory that answers)
# means this one must not restore. The server on the default socket is the one that the 5-minute
# save and the save at shutdown reach, so it gives way only to a server that has restored already
# (scripts/pre-restore.sh marks it), not to a plain one, which may well start first at boot.
other_server() {
	local socket=${TMUX%%,*} other
	for other in "$(dirname "$socket")"/*; do
		[ -S "$other" ] && [ "$other" != "$socket" ] || continue
		tmux -S "$other" list-sessions > /dev/null 2>&1 || continue
		[ "$(basename "$socket")" = default ] &&
			[ "$(tmux -S "$other" show-option -gqv @tmux-restore-restored 2> /dev/null)" != 1 ] && continue
		return 0
	done
	return 1
}
