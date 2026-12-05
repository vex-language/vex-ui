#!/bin/sh
# Runs a command with a time limit. A command still running at the limit is
# named with its process tree, sent SIGTERM and, 10 seconds later, SIGKILL,
# so a hung step fails with a message instead of waiting forever.
#
# Usage: tools/watchdog.sh <seconds> <command> [arguments]
# Exits with the command's status, or 124 when the limit stopped it.
set -u

limit=$1
shift

# Prints [pid] and its descendants, one per line.
tree() {
	echo "$1"
	for kid in $(pgrep -P "$1"); do tree "$kid"; done
}

expired=$(mktemp)
"$@" &
child=$!
(
	# The sleep holds no output open, so a pipe reading the command's output
	# ends when the command does.
	sleep "$limit" >/dev/null 2>&1 &
	nap=$!
	trap 'kill "$nap" 2>/dev/null; exit 0' TERM
	wait "$nap"
	kill -0 "$child" 2>/dev/null || exit 0
	pids=$(tree "$child")
	echo "watchdog: still running after $limit s, stopping it: $*" >&2
	# shellcheck disable=SC2086
	ps -o pid,stat,etime,command -p "$(echo $pids | tr ' ' ',')" >&2
	# shellcheck disable=SC2086
	kill -TERM $pids 2>/dev/null
	echo 1 >"$expired"
	left=10
	while [ "$left" -gt 0 ] && kill -0 "$child" 2>/dev/null; do
		sleep 1 >/dev/null 2>&1
		left=$((left - 1))
	done
	# shellcheck disable=SC2086
	kill -KILL $pids 2>/dev/null
) &
dog=$!
# A command started with & ignores SIGINT, so an interrupt is passed on.
trap 'kill -TERM "$child" "$dog" 2>/dev/null; rm -f "$expired"; exit 130' INT
trap 'kill -TERM "$child" "$dog" 2>/dev/null; rm -f "$expired"; exit 143' TERM HUP
wait "$child"
status=$?
kill "$dog" 2>/dev/null
wait "$dog" 2>/dev/null
[ -s "$expired" ] && status=124
rm -f "$expired"
exit "$status"
