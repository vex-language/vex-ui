#!/bin/sh
# Checks that an app keeps running across an update of Vex UI. It installs
# a clone of this repository at an older commit as the ui extension, makes a
# fresh app with vex new --app, runs it with vex run on an iOS simulator,
# then checks the clone out at this checkout's HEAD in place, as an update
# does, gives the app the navigation test's screen, whose properties the
# older commit lacks, and runs it again without vex clean. Each run must
# launch the app and show its screen. Screenshots, accessibility trees and
# run logs stay in build/upgrade/.
#
# The runs use a copy of the toolchain VEX_COMMIT names and a build cache
# of their own, so they never change what other worktrees share.
#
# Usage: tools/upgrade-check.sh [old commit]
#   old commit     default 8978054, before the paging and navigation props
#   E2E_SIMULATOR  the simulator's UDID; default the booted one
# Needs Xcode and idb (on PATH or in ~/.local/bin).
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tools/simulator-lock.sh
. "$root/tools/simulator-lock.sh"
old=${1:-8978054}

PATH="$PATH:$HOME/.local/bin"
command -v idb >/dev/null || {
	echo "upgrade-check: needs idb on PATH or in ~/.local/bin" >&2
	exit 1
}
udid=${E2E_SIMULATOR:-$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -n 1)}
[ -n "$udid" ] || {
	echo "upgrade-check: no simulator is booted; boot one or set E2E_SIMULATOR" >&2
	exit 1
}
xcrun simctl bootstatus "$udid" -b >/dev/null

work=$(mktemp -d "${TMPDIR:-/tmp}/vex-upgrade.XXXXXX")
out="$root/build/upgrade"
rm -rf "$out"
mkdir -p "$out"
id=org.vexlang.e2e.upgrade
runner=
cleanup() {
	[ -z "$runner" ] || kill "$runner" 2>/dev/null || true
	xcrun simctl terminate "$udid" "$id" >/dev/null 2>&1 || true
	xcrun simctl uninstall "$udid" "$id" >/dev/null 2>&1 || true
	unlock_simulator
	chmod -R u+w "$work" 2>/dev/null
	rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
# Stopping a run that already ended writes to a closed pipe.
trap '' PIPE

sdk="$work/sdk"
cp -R "$("$root/tools/vex.sh" --root)" "$sdk"
rm -rf "$sdk/extensions/ui"
vex="$sdk/bin/vex"
export VEX_BUILD_CACHE="$work/cache"

new=$(git -C "$root" rev-parse HEAD)
ui="$work/ui"
echo "== ui at $old"
git clone -q --shared --no-checkout "$root" "$ui"
git -C "$ui" checkout -q --detach "$old"
"$ui/tools/install-extension.sh" "$sdk" 2>/dev/null
(cd "$work" && "$vex" new --app upgrade_app --id "$id" >/dev/null)
app="$work/upgrade_app"

# Runs the app with vex run, waits for it to show [$expect] and stops the
# run; [1] names the files it leaves in $out.
run() {
	log="$out/$1-run.jsonl"
	rm -f "$work/in"
	mkfifo "$work/in"
	(cd "$app" && "$vex" run --device "$udid" --machine <"$work/in" >"$log" 2>"$out/$1-run.err") &
	runner=$!
	exec 3>"$work/in"
	status=1
	tries=0
	while [ $tries -lt 300 ]; do
		if ! kill -0 "$runner" 2>/dev/null || grep -q '"event": *"exited"' "$log"; then
			echo "vex run ended before the app showed $expect" >&2
			break
		fi
		if grep -q '"event": *"launched"' "$log" &&
			idb ui describe-all --udid "$udid" >"$out/$1-tree.json" 2>/dev/null &&
			grep -q "\"$expect\"" "$out/$1-tree.json"; then
			sleep 2
			if xcrun simctl spawn "$udid" launchctl list | grep "UIKitApplication:$id" >/dev/null; then
				xcrun simctl io "$udid" screenshot --type=png "$out/$1.png" >/dev/null 2>&1
				status=0
			else
				echo "the app quit after showing $expect" >&2
			fi
			break
		fi
		tries=$((tries + 1))
		sleep 2
	done
	echo '{"command":"stop"}' >&3 2>/dev/null || true
	exec 3>&-
	wait "$runner" 2>/dev/null || true
	runner=
	if [ $status != 0 ]; then
		grep -h 'error\|unknown property' "$log" "$out/$1-run.err" | tail -n 5 >&2 || true
		echo "  fail: logs in $out/$1-run.*" >&2
		return 1
	fi
	echo "  pass: $out/$1.png"
}

lock_simulator "$udid"
expect=TAPS
run old
echo "== ui updated to $(git -C "$root" rev-parse --short HEAD), without vex clean"
git -C "$ui" checkout -q --detach "$new"
"$ui/tools/install-extension.sh" "$sdk" 2>/dev/null
cp "$ui/tools/e2e/navigation/home.vx" "$app/lib/screens/home.vx"
expect="Depth 0"
run new
