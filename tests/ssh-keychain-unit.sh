#!/usr/bin/env bash
# scripts/ssh-keychain.sh: on macOS, `tmux` typed over SSH opens the Keychain before it starts a
# server, and nothing else about `tmux` changes. Also the installer's block in ~/.zshrc
# (TMUX_RESTORE_SSH_KEYCHAIN=1). Fake uname, tmux and security: this shows what is run and when,
# not that the real Keychain opens.
set -u
here=$(cd "$(dirname "$0")" && pwd)
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
pass=0 fail=0
check() { if [[ $2 == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  want: [%s]\n  got:  [%s]\n' "$1" "$2" "$3"; fi; }
mkdir -p "$D/bin" "$D/home"
export FAKE=$D
cat > "$D/bin/tmux" <<'EOS'
#!/bin/sh
[ "$1" = has-session ] && { [ -e "$FAKE/server" ]; exit; }
echo "tmux${1:+ }$*" >> "$FAKE/calls"
EOS
cat > "$D/bin/security" <<'EOS'
#!/bin/sh
case $1 in
show-keychain-info) [ -e "$FAKE/open" ] || { echo "User interaction is not allowed." >&2; exit 36; } ;;
unlock-keychain) echo "security $*" >> "$FAKE/calls"; [ -e "$FAKE/wrong" ] && exit 51; : > "$FAKE/open" ;;
esac
EOS
printf '#!/bin/sh\ncat "$FAKE/os"\n' > "$D/bin/uname"
chmod +x "$D/bin/"*
PATH=$D/bin:$PATH
hook=$here/../scripts/ssh-keychain.sh
unset TMUX TMUX_PANE SSH_CONNECTION
# t SHELL "STATE..." COMMAND: run COMMAND in an interactive SHELL that sources the script, and
# give what was run. STATE: server (one runs), open (the Keychain), wrong (password), local (not
# over SSH), inside (in tmux), linux, script (not an interactive shell), alias (tmux is one).
t() {
	local state=" $2 " i=-i pre=":"
	rm -f "$D/calls" "$D/server" "$D/open" "$D/wrong"; : > "$D/calls"; echo Darwin > "$D/os"
	for s in server open wrong; do [[ $state == *" $s "* ]] && : > "$D/$s"; done
	[[ $state == *" linux "* ]] && echo Linux > "$D/os"
	[[ $state == *" script "* ]] && i=+i
	[[ $state == *" alias "* ]] && pre="alias tmux='tmux -2'"
	local -a env=(SSH_CONNECTION="1 2 3 4") sh=(bash --norc --noprofile)
	[[ $state == *" local "* ]] && env=(SSH_CONNECTION=)
	[[ $state == *" inside "* ]] && env+=("TMUX=/x,1,0")
	[[ $1 == zsh ]] && sh=(zsh -f)
	printf '%s\n' "$pre" ". '$hook'" "$3" 'echo "rc=$?" >> "$FAKE/calls"' > "$D/in"
	if [[ $i == -i ]]; then env "${env[@]}" "${sh[@]}" -i < "$D/in" > "$D/out" 2>&1; else env "${env[@]}" "${sh[@]}" "$D/in" > "$D/out" 2>&1; fi
	tr '\n' '|' < "$D/calls"
}
U="security unlock-keychain|"
for sh in bash zsh; do
	command -v $sh > /dev/null || { echo "no $sh here: skipped"; continue; }
	check "$sh: over SSH, no server: opens the Keychain first" "${U}tmux|rc=0|" "$(t $sh "" "tmux")"
	for c in new "new -s x" new-session "a -t x" at attach "attach-session -d" "start-server" "-u new" "-2"; do
		check "$sh: tmux $c: the same" "${U}tmux $c|rc=0|" "$(t $sh "" "tmux $c")"
	done
	check "$sh: wrong password or cancelled: nothing starts" "${U}rc=1|" "$(t $sh "wrong" "tmux")"
	check "$sh: ...and it says so" yes "$(grep -q 'not started' "$D/out" && echo yes)"
	check "$sh: Keychain already open: no question" "tmux|rc=0|" "$(t $sh open "tmux")"
	check "$sh: a server is running: as always" "tmux a|rc=0|" "$(t $sh server "tmux a")"
	check "$sh: at the Mac itself: as always" "tmux|rc=0|" "$(t $sh local "tmux")"
	check "$sh: inside tmux: as always" "tmux new -d|rc=0|" "$(t $sh inside "tmux new -d")"
	check "$sh: Linux: as always" "tmux|rc=0|" "$(t $sh linux "tmux")"
	check "$sh: in a script: as always" "tmux|rc=0|" "$(t $sh script "tmux")"
	for c in ls kill-server -V "-L x new" "-S /x new" "-f /dev/null new" "-Lx" "source-file x" "show -g"; do
		check "$sh: tmux $c: as always" "tmux $c|rc=0|" "$(t $sh "" "tmux $c")"
	done
	check "$sh: arguments kept whole" "${U}tmux new -s a  b|rc=0|" "$(t $sh "" "tmux new -s 'a  b'")"
	check "$sh: your alias for tmux still works" "${U}tmux -2 new|rc=0|" "$(t $sh alias "tmux new")"
done

# The installer's part
run() { HOME=$D/home PLUGINS=$D/home/.tmux/plugins TMUX_RESTORE_SSH_KEYCHAIN=${2-} ZDOTDIR=${3-} TMUX_RESTORE_INSTALL_LIB=1 bash -c 'p=$PLUGINS; source "$1"; PLUGINS=$p; "$2"' _ "$here/../install.sh" "$1" > "$D/out" 2>&1; }
blocks() { grep -c '^# >>> tmux-restore >>>$' "$1" 2> /dev/null; }
rc=$D/home/.zshrc
echo Darwin > "$D/os"
printf 'export A=1\n# mine' > "$rc"; cp "$rc" "$D/orig"
run edit_zshrc ""
check "not asked for: ~/.zshrc untouched" "$(cat "$D/orig")" "$(cat "$rc")"
run edit_zshrc 1; run edit_zshrc 1
check "asked for, twice: one block" 1 "$(blocks "$rc")"
check "the original is kept" "$(cat "$D/orig")" "$(cat "$rc.before-tmux-restore")"
check "it's your file plus the block" "$(cat "$D/orig")" "$(head -2 "$rc")"
mkdir -p "$D/home/.tmux/plugins/tmux-restore/scripts"; cp "$hook" "$D/home/.tmux/plugins/tmux-restore/scripts/" 2> /dev/null
: > "$D/calls"; rm -f "$D/open" "$D/server"
command -v zsh > /dev/null && printf 'tmux\n' | env HOME="$D/home" ZDOTDIR="$D/home" SSH_CONNECTION=x zsh -d -i > /dev/null 2>&1 &&
	check "a new zsh has it" "security unlock-keychain|tmux|" "$(tr '\n' '|' < "$D/calls")"
run edit_zshrc ""
check "an update without the option keeps it" 1 "$(blocks "$rc")"
run remove_zshrc
check "uninstall: your file as it was" "$(cat "$D/orig")" "$(cat "$rc")"
cp "$rc" "$D/before"; run remove_zshrc
check "uninstall with no block: untouched" "$(cat "$D/before")" "$(cat "$rc")"
mkdir -p "$D/zd"; echo x > "$D/zd/.zshrc"; run edit_zshrc 1 "$D/zd"
check "ZDOTDIR's .zshrc is the one zsh reads" 1 "$(blocks "$D/zd/.zshrc")"
echo y > "$D/real"; rm "$rc"; ln -s "$D/real" "$rc"; run edit_zshrc 1
check "a symlinked ~/.zshrc stays one" "yes 1" "$([[ -L $rc ]] && echo yes) $(blocks "$D/real")"
rm "$rc"; echo x > "$rc"; echo Linux > "$D/os"; run edit_zshrc 1
check "Linux: no block, and it says why" "x yes" "$(cat "$rc") $(grep -q 'only on macOS' "$D/out" && echo yes)"
echo "passed=$pass failed=$fail"; ((fail == 0))
