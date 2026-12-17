# shellcheck shell=bash
# macOS: makes `tmux`, typed over SSH, open the login Keychain before it starts a server. Source it
# from ~/.zshrc or ~/.bashrc (the installer does with TMUX_RESTORE_SSH_KEYCHAIN=1). Claude Code
# keeps its sign-in in the Keychain, which an SSH login finds locked, and what a tmux server can
# read depends on where it was started: one started over SSH with the Keychain locked restores every
# conversation, but without Remote Control. macOS's own `security` asks for the password, every
# time; it isn't kept, or seen here.
# Only a `tmux` that would start the server on the default socket changes, typed in an interactive
# shell, outside tmux, over SSH, with no server running and the Keychain locked.
case $-:$(uname -s) in
*i*:Darwin)
	# _tmux_restore_starts ARGS...: `tmux ARGS` starts a server if there's none. Not with -L, -S or
	# -f (a server of your own making), or any other option not known here.
	_tmux_restore_starts() {
		while :; do
			case ${1:-} in
			-2 | -u | -l | -N | -C | -CC) shift ;;
			*) break ;;
			esac
		done
		case ${1:-} in
		"" | new | new-s* | a | at | att* | start | start-*) return 0 ;;
		esac
		return 1
	}
	# "function", so that an alias of yours for tmux isn't expanded here
	function tmux {
		if [ -z "${TMUX:-}" ] && [ -n "${SSH_CONNECTION:-}" ] && _tmux_restore_starts "$@" &&
			! command tmux has-session 2> /dev/null && ! security show-keychain-info > /dev/null 2>&1; then
			echo "tmux isn't running and the Keychain is locked: Claude Code would start without its sign-in." >&2
			if ! security unlock-keychain; then
				echo "tmux was not started: the Keychain is still locked. To start it anyway: command tmux" >&2
				return 1
			fi
		fi
		command tmux "$@"
	}
	;;
esac
