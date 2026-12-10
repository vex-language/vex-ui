#!/bin/sh
# Checks that a vex run stopped during its build leaves no build behind:
# SIGINT ends xcodebuild, and Gradle, with everything they started; after a
# SIGKILL of vex the next run builds, ending a build its dead run left, or
# says another build is running, never failing on the locked build folder.
# The app is made with vex new --app and runs on the simulator named
# "vex-temp" (or VEXUI_SIMULATOR), and on a fake Android phone, an adb
# script in a copy of the Android SDK, when the SDK has an NDK.
#
# Usage: tools/build-stop-check.sh
#   VEXUI_SIMULATOR  the simulator to run on, by UDID, instead of vex-temp
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock build-stop-check "$@"
out=$(mktemp -d)
sdk="$out/sdk"
cp -R "$("$root/tools/vex.sh" --root)" "$sdk"
rm -rf "$sdk/extensions/ui"
"$root/tools/install-extension.sh" "$sdk" >/dev/null
cli="$sdk/bin/vex"
appid="com.example.vexui.stop$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')"
app="$out/stop_check"
pidfile="$app/build/.vex-build.pid"
running="another build is running in this app; stop it or wait"
device=${VEXUI_SIMULATOR:-$(xcrun simctl list devices available | sed -n 's/^ *vex-temp (\([0-9A-F-]*\)).*/\1/p' | head -n 1)}
[ -n "$device" ] || { echo "build-stop-check: no simulator named vex-temp" >&2; exit 1; }

. "$root/tools/simulator-lock.sh"
cleanup() {
	set +e
	for j in $(jobs -p); do kill -KILL -"$j" 2>/dev/null; done
	if [ -f "$pidfile" ]; then
		kill -KILL -"$(cut -d ' ' -f 1 "$pidfile")" 2>/dev/null
	fi
	pkill -KILL -f "$app/" 2>/dev/null
	xcrun simctl uninstall "$device" "$appid" 2>/dev/null
	unlock_simulator
	rm -rf "$out"
}
trap cleanup EXIT
lock_simulator "$device"
(cd "$out" && "$cli" new --app stop_check --id "$appid" >/dev/null)

failed=
pass() { printf 'ok    %s\n' "$1"; }
fail() {
	printf 'FAIL  %s\n' "$1"
	failed="$failed
  $1"
}

# Waits up to 600 s until the run [1] is building in its process group,
# then 5 s more so the build is well under way, and sets group to it.
await_build() {
	group=
	waited=0
	while [ "$waited" -lt 600 ] && kill -0 "$1" 2>/dev/null; do
		group=$(cut -d ' ' -f 1 "$pidfile" 2>/dev/null || true)
		[ -n "$group" ] && kill -0 -"$group" 2>/dev/null && break
		group=
		sleep 1
		waited=$((waited + 1))
	done
	[ -n "$group" ] && sleep 5
}

# Waits up to [2] seconds for the job [1] to end and sets status.
finish() {
	waited=0
	while kill -0 "$1" 2>/dev/null && [ "$waited" -lt "$2" ]; do
		sleep 1
		waited=$((waited + 1))
	done
	kill -0 "$1" 2>/dev/null && kill -KILL -"$1" 2>/dev/null
	status=0
	wait "$1" || status=$?
}

# Checks that the build group [1] and every [2] process of the app have
# ended within 10 s, for the check named [3].
check_gone() {
	waited=0
	while { kill -0 -"$1" 2>/dev/null || pgrep -f "$2.*$app/" >/dev/null; } && [ "$waited" -lt 10 ]; do
		sleep 1
		waited=$((waited + 1))
	done
	if kill -0 -"$1" 2>/dev/null || pgrep -f "$2.*$app/" >/dev/null; then
		fail "$3"
		ps -o pid,pgid,command -g "$1" 2>/dev/null || true
	else
		pass "$3"
	fi
}

# Starts the run [2] with the extra environment in [1] into $out/[3].jsonl,
# after a change to the app's code so that it builds again.
start() {
	printf '\n// %s\n' "$3" >>"$app/lib/main.vx"
	env $1 "$cli" run --device "$2" --json "$app" >"$out/$3.jsonl" 2>"$out/$3.err" &
	pid=$!
}

# Waits up to [2] seconds for the run [1] to launch or end, then stops it
# with SIGINT and checks that it launched, or failed only with the message
# for a running build, for the check named [3].
rerun_ok() {
	waited=0
	until grep -q '"event":"launched"' "$out/$1.jsonl" 2>/dev/null; do
		kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$2" ] || break
		sleep 1
		waited=$((waited + 1))
	done
	kill -INT "$pid" 2>/dev/null || true
	finish "$pid" 60
	if grep -q '"event":"launched"' "$out/$1.jsonl"; then
		pass "$3: it launched"
	elif grep -q "\"event\":\"error\",\"message\":\"$running\"" "$out/$1.jsonl"; then
		pass "$3: it said another build is running"
	else
		fail "$3"
		grep -v '"event":"log"' "$out/$1.jsonl" || true
		tail -n 20 "$out/$1.err"
	fi
}

set -m

# Runs the checks on the device [2] whose build tool is [3], with the
# extra environment [1], naming them after [4].
checks() {
	printf '\n== %s: SIGINT during the build\n' "$4"
	start "$1" "$2" "$4-int"
	await_build "$pid"
	if [ -z "$group" ]; then
		fail "$4: the build started"
		tail -n 20 "$out/$4-int.err"
		finish "$pid" 1
		return
	fi
	kill -INT "$pid" 2>/dev/null || true
	finish "$pid" 60
	check_gone "$group" "$3" "$4: SIGINT leaves no $3 process"
	grep -q '"event":"exited",.*"stopped":true' "$out/$4-int.jsonl" && pass "$4: SIGINT ends the run with exited" || fail "$4: SIGINT ends the run with exited"
	[ "$status" -eq 0 ] && pass "$4: the stopped run exits 0" || fail "$4: the stopped run exits 0 (got $status)"

	printf '\n== %s: SIGKILL of vex during the build, then a new run\n' "$4"
	start "$1" "$2" "$4-kill"
	await_build "$pid"
	first=$pid
	[ -n "$group" ] || fail "$4: the second build started"
	kill -KILL "$pid" 2>/dev/null || true
	start "$1" "$2" "$4-rerun"
	rerun_ok "$4-rerun" 900 "$4: a run after vex was killed"
	kill -TERM -"$first" 2>/dev/null || true
	finish "$first" 60

	printf '\n== %s: SIGKILL of the whole run during the build, then a new run\n' "$4"
	start "$1" "$2" "$4-killall"
	await_build "$pid"
	orphan=$group
	[ -n "$group" ] || fail "$4: the third build started"
	kill -KILL -"$pid" 2>/dev/null || true
	finish "$pid" 10
	if [ -n "$orphan" ] && kill -0 -"$orphan" 2>/dev/null; then
		pass "$4: the killed run left its build running"
	fi
	start "$1" "$2" "$4-reap"
	rerun_ok "$4-reap" 900 "$4: a run after the whole run was killed"
	grep -q '"event":"launched"' "$out/$4-reap.jsonl" && pass "$4: the left build was ended and the app built" || fail "$4: the left build was ended and the app built"
	[ -n "$orphan" ] && check_gone "$orphan" "$3" "$4: no build of the killed run is left"
}

checks "" "$device" xcodebuild ios

asdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
if [ -z "$(ls "$asdk/ndk" 2>/dev/null)" ]; then
	printf '\nskipped Android: no NDK in %s\n' "$asdk"
else
	fake="$out/android-sdk"
	mkdir -p "$fake/platform-tools"
	for f in "$asdk"/*; do
		[ "$(basename "$f")" = platform-tools ] || ln -s "$f" "$fake/"
	done
	cat >"$fake/platform-tools/adb" <<'ADB'
#!/bin/sh
dir=$(cd "$(dirname "$0")/.." && pwd)
[ "$1" = -s ] && shift 2
case "$*" in
"devices"*) printf 'List of devices attached\nFAKE0001\tdevice product:fake model:Fake_Phone device:fake\n' ;;
"shell getprop ro.product.cpu.abi") echo arm64-v8a ;;
"shell getprop ro.build.version.release") echo 16 ;;
"install "*) echo Success ;;
"shell cmd package resolve-activity"*) printf 'priority=0 preferredOrder=0\n%s/.MainActivity\n' "$6" ;;
"shell am start "*) touch "$dir/running"; echo "Status: ok" ;;
"shell pidof "*) [ -f "$dir/running" ] && echo 4242 ;;
"shell am force-stop "*) rm -f "$dir/running" ;;
"shell while "*) while [ -f "$dir/running" ]; do sleep 0.2; done ;;
"logcat "*) while [ -f "$dir/running" ]; do sleep 0.2; done ;;
"get-state") echo device ;;
*) exit 1 ;;
esac
ADB
	chmod +x "$fake/platform-tools/adb"
	java=$(/usr/libexec/java_home -v 17+ 2>/dev/null || true)
	checks "ANDROID_HOME=$fake JAVA_HOME=$java GRADLE_OPTS=-Dorg.gradle.daemon=false" FAKE0001 gradle android
fi

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nA stopped build leaves nothing behind.\n'
