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
# With --android it builds the app with its Gradle project instead, since
# the older commit's vex run has no Android path, and installs and launches
# it on an Android device through adb.
#
# The runs use a copy of the toolchain VEX_COMMIT names and a build cache
# of their own, so they never change what other worktrees share.
#
# Usage: tools/upgrade-check.sh [--android] [old commit]
#   --android      run on an Android device instead of a simulator
#   old commit     default 8978054, before the paging and navigation props
#   E2E_SIMULATOR  the simulator's UDID; default the booted one
#   E2E_ANDROID    the Android device's serial; default the only one adb
#                  lists
# Needs Xcode and idb (on PATH or in ~/.local/bin); Android needs the
# Android SDK with an NDK and JDK 17 or later.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock upgrade-check "$@"
# shellcheck source=tools/simulator-lock.sh
. "$root/tools/simulator-lock.sh"
android=
if [ "${1:-}" = --android ]; then
	android=1
	shift
fi
old=${1:-8978054}

asdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
adb="$asdk/platform-tools/adb"
udid=
serial=
if [ -n "$android" ]; then
	serial=${E2E_ANDROID:-}
	if [ -z "$serial" ]; then
		devices=$("$adb" devices | awk 'NR > 1 && $2 == "device" { print $1 }')
		[ "$(echo "$devices" | grep -c .)" = 1 ] || {
			echo "upgrade-check: set E2E_ANDROID to one of the Android devices adb lists: $devices" >&2
			exit 1
		}
		serial=$devices
	fi
	jdk=$("${JAVA_HOME:-/usr}/bin/java" -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' | head -n 1)
	if [ -z "${JAVA_HOME:-}" ] || [ "${jdk:-0}" -lt 17 ]; then
		JAVA_HOME=$(/usr/libexec/java_home -v 17+) || {
			echo "upgrade-check: Android needs JDK 17 or later" >&2
			exit 1
		}
	fi
	export JAVA_HOME
	GRADLE_OPTS=${GRADLE_OPTS:--Dorg.gradle.daemon=false}
	export GRADLE_OPTS
else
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
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/vex-upgrade.XXXXXX")
out="$root/build/upgrade"
rm -rf "$out"
mkdir -p "$out"
id=org.vexlang.e2e.upgrade
runner=
cleanup() {
	[ -z "$runner" ] || kill "$runner" 2>/dev/null || true
	if [ -n "$android" ]; then
		"$adb" -s "$serial" shell am force-stop "$id" >/dev/null 2>&1 || true
		"$adb" -s "$serial" uninstall "$id" >/dev/null 2>&1 || true
		"$adb" -s "$serial" shell rm -f /sdcard/vex-upgrade.xml >/dev/null 2>&1 || true
	else
		xcrun simctl terminate "$udid" "$id" >/dev/null 2>&1 || true
		xcrun simctl uninstall "$udid" "$id" >/dev/null 2>&1 || true
		unlock_simulator
	fi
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
[ -z "$android" ] || (cd "$app" && "$vex" build --config-only >/dev/null)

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

# Builds the app with Gradle for the device's ABI, installs and launches it,
# waits for it to show [$expect] and stops it; [1] names the files it
# leaves in $out.
# Prints the phone's focused window.
front() {
	"$adb" -s "$serial" shell dumpsys window 2>/dev/null | grep -m 1 'mCurrentFocus' | tr -d '\r' | sed 's/^ *//'
}

# Returns whether the test's app holds the phone's focused window.
in_front() {
	case $(front) in
	*" $id/"* | *" $id}"*) return 0 ;;
	esac
	return 1
}

run_android() {
	abi=$("$adb" -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')
	if ! (cd "$app/android" && ./gradlew assembleDebug "-Pandroid.injected.build.abi=$abi") >"$out/$1-build.log" 2>&1; then
		grep -E '^e: |error:|What went wrong' -A 5 "$out/$1-build.log" >&2 || tail -n 30 "$out/$1-build.log" >&2
		echo "  fail: build log in $out/$1-build.log" >&2
		return 1
	fi
	apk=$(find "$app/build/android/app" -name '*debug*.apk' | head -n 1)
	"$adb" -s "$serial" shell cmd statusbar collapse >/dev/null 2>&1 || true
	[ -n "$apk" ] && "$adb" -s "$serial" install -r -t "$apk" >/dev/null || {
		echo "  fail: installing ${apk:-the APK} failed" >&2
		return 1
	}
	# Reads only this run's lines; the phone's own log is never cleared.
	# adb joins its arguments into one shell line, so the format is quoted;
	# without a start the whole log, earlier runs' included, would be read.
	since=$("$adb" -s "$serial" shell "date '+%m-%d %H:%M:%S.000'" | tr -d '\r')
	case $since in
	[0-9][0-9]-[0-9][0-9]\ [0-9][0-9]:[0-9][0-9]:[0-9][0-9].000) ;;
	*)
		echo "  fail: can't read the phone's clock: $since" >&2
		return 1
		;;
	esac
	"$adb" -s "$serial" shell am start -W -n "$id/.MainActivity" >/dev/null
	pid=$("$adb" -s "$serial" shell pidof "$id" | tr -d '\r' || true)
	status=1
	tries=0
	while [ $tries -lt 60 ]; do
		if ! "$adb" -s "$serial" shell pidof "$id" >/dev/null; then
			echo "the app quit before it showed $expect" >&2
			break
		fi
		# Nothing is captured while another window, such as the shade, is
		# in front: it may show the owner's own things.
		if ! in_front; then
			"$adb" -s "$serial" shell cmd statusbar collapse >/dev/null 2>&1 || true
			tries=$((tries + 1))
			sleep 2
			continue
		fi
		if "$adb" -s "$serial" shell uiautomator dump /sdcard/vex-upgrade.xml >/dev/null 2>&1 &&
			"$adb" -s "$serial" exec-out cat /sdcard/vex-upgrade.xml >"$out/$1-tree.xml" 2>/dev/null &&
			grep -qE "(text|content-desc)=\"$expect\"" "$out/$1-tree.xml"; then
			sleep 2
			if ! in_front; then
				rm -f "$out/$1-tree.xml"
				echo "the app lost the foreground to $(front); nothing captured, run again" >&2
			elif "$adb" -s "$serial" shell pidof "$id" >/dev/null; then
				"$adb" -s "$serial" exec-out screencap -p >"$out/$1.png" 2>/dev/null
				in_front || {
					rm -f "$out/$1.png"
					echo "the app lost the foreground to $(front); nothing captured, run again" >&2
				}
				[ -f "$out/$1.png" ] && status=0
			else
				echo "the app quit after showing $expect" >&2
			fi
			break
		fi
		tries=$((tries + 1))
		sleep 2
	done
	# Keeps the app's own lines and its crash report only; the rest of the
	# phone's log belongs to its owner.
	: >"$out/$1-logcat.txt"
	[ -z "$pid" ] || "$adb" -s "$serial" logcat -d -b main,system,crash -T "$since" --pid="$pid" >"$out/$1-logcat.txt" 2>/dev/null || true
	"$adb" -s "$serial" shell am force-stop "$id"
	if [ $status != 0 ]; then
		grep -E 'FATAL|unknown property|error' "$out/$1-logcat.txt" | tail -n 5 >&2 || true
		echo "  fail: logs in $out/$1-*" >&2
		return 1
	fi
	echo "  pass: $out/$1.png"
}

if [ -n "$android" ]; then
	run() { run_android "$@"; }
else
	lock_simulator "$udid"
fi
expect=TAPS
run old
echo "== ui updated to $(git -C "$root" rev-parse --short HEAD), without vex clean"
git -C "$ui" checkout -q --detach "$new"
"$ui/tools/install-extension.sh" "$sdk" 2>/dev/null
cp "$ui/tools/e2e/navigation/home.vx" "$app/lib/screens/home.vx"
expect="Depth 0"
run new
