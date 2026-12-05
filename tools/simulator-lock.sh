# shellcheck shell=sh
# Sourced by the tools that run apps on a simulator. Only the foreground app
# of a simulator runs: an app another run opens on the same simulator sends
# the running one to the background, where it is suspended and never ends.
# So one run at a time holds a simulator, across every worktree of this
# repository; the others wait.

# Waits until no other live run holds the simulator <udid>, then holds it
# until [unlock_simulator] or until the shell holding it ends.
lock_simulator() {
	sim_lock="$(git -C "$(dirname "$0")" rev-parse --path-format=absolute --git-common-dir)/simulator-$1.lock"
	sim_waited=
	until mkdir "$sim_lock" 2>/dev/null; do
		holder=$(cat "$sim_lock/pid" 2>/dev/null || true)
		if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
			# The run holding it ended without releasing it.
			rm -rf "$sim_lock"
			continue
		fi
		if [ -z "$sim_waited" ]; then
			echo "waiting for process ${holder:-?}, which runs apps on simulator $1" >&2
			sim_waited=1
		fi
		sleep 2
	done
	echo $$ >"$sim_lock/pid"
}

# Releases the simulator held by [lock_simulator], if this shell holds it.
unlock_simulator() {
	[ -n "${sim_lock:-}" ] || return 0
	[ "$(cat "$sim_lock/pid" 2>/dev/null)" = $$ ] && rm -rf "$sim_lock"
	sim_lock=
}

# Prints the apps other than the system's running on the simulator <udid>,
# which may have sent a test app to the background.
other_apps() {
	xcrun simctl spawn "$1" launchctl list 2>/dev/null |
		sed -n 's/.*UIKitApplication:\([^[]*\)\[.*/\1/p' | grep -v '^com\.apple\.' | tr '\n' ' '
}
