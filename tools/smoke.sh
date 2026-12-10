#!/bin/sh
# Runs the smoke app before a merge: every end-to-end test in tools/e2e/
# (text, buttons, layout, images, toggles and pickers, navigation, paged
# scroll views, the status bar, colour schemes) on the iOS simulator through
# tools/e2e.sh, then the developer loop of tools/hot-reload-e2e.sh. Prints
# one pass or fail line a part and a summary; exits 1 when any failed.
#
# Usage: tools/smoke.sh [--android] [--no-reload]
#   --android    also run the end-to-end tests on the Android device
#                (E2E_ANDROID names it); left to the phone's slots
#   --no-reload  skip the hot reload check
# Both need idb and a booted simulator; the reload check uses vex-temp.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock smoke "$@"
platforms=--ios
reload=1
for a in "$@"; do
	case "$a" in
	--android) platforms="--ios --android" ;;
	--no-reload) reload= ;;
	*)
		echo "smoke: unknown flag $a" >&2
		exit 2
		;;
	esac
done

results=
failed=0
run() {
	name=$1
	shift
	printf '\n#### %s\n' "$name"
	if "$@"; then
		results="$results
PASS  $name"
	else
		results="$results
FAIL  $name"
		failed=1
	fi
}

# shellcheck disable=SC2086
run "end-to-end tests ($platforms)" "$root/tools/e2e.sh" $platforms
[ -z "$reload" ] || run "hot reload and restart" "$root/tools/hot-reload-e2e.sh"

printf '\n== smoke summary%s\n' "$results"
[ "$failed" -eq 0 ] && echo "smoke passed" || echo "smoke FAILED"
exit "$failed"
