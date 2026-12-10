#!/bin/sh
# Checks the app commands end to end on an iOS simulator, through vex with
# this checkout installed as its ui extension: lists the devices, runs a
# small app with --json, stops it with SIGINT, and checks the events, a
# compile error and a headless run; then creates an app with vex new --app,
# points it at an older toolchain, and restarts and reloads it
# from the command channel after edits, checking the process stays the
# same, and checks that shutting the simulator down ends a run. Needs a
# Mac with Xcode and an iOS simulator runtime. Last it builds that app's
# APK with Gradle and runs it on a fake Android phone, an adb script in a
# copy of the Android SDK, skipped without the SDK and its NDK.
#
# It runs only on the simulator named "vex-temp", creating it (an iPhone 16
# on the newest iOS runtime) when it doesn't exist, and leaves it booted
# for the next run. The app gets a bundle id of its own, uninstalled at the
# end; no other app or device is touched.
#
# Usage: tools/cli-check.sh
#   VEXUI_SIMULATOR  the simulator to run on, by UDID, instead of vex-temp
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock cli-check "$@"
out=$(mktemp -d)
# A copy of the shared toolchain, with this checkout as its ui extension,
# so a worktree removed later leaves no extension link behind in it.
sdk="$out/sdk"
cp -R "$("$root/tools/vex.sh" --root)" "$sdk"
rm -rf "$sdk/extensions/ui"
"$root/tools/install-extension.sh" "$sdk" >/dev/null
cli="$sdk/bin/vex"
app="$out/app"
appid="com.example.vexui.cli.$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
restartid="com.example.vexui.hotreload$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')"
device=${VEXUI_SIMULATOR:-}

. "$root/tools/simulator-lock.sh"
cleanup() {
	status=$?
	# With --json the reasons a build or run failed are on stderr.
	if [ "$status" -ne 0 ]; then
		for f in "$out"/*.err; do
			[ -s "$f" ] || continue
			printf '\n== %s (last 40 lines)\n' "$(basename "$f")" >&2
			tail -n 40 "$f" >&2
		done
		for f in "$out"/*.jsonl; do
			grep -q '"event":"error"' "$f" 2>/dev/null || continue
			printf '\n== error events in %s\n' "$(basename "$f")" >&2
			grep '"event":"error"' "$f" | cut -c 1-2000 >&2
		done
	fi
	if [ -n "$device" ]; then
		xcrun simctl uninstall "$device" "$appid" 2>/dev/null || true
		xcrun simctl uninstall "$device" "$restartid" 2>/dev/null || true
	fi
	unlock_simulator
	rm -rf "$out"
}
trap cleanup EXIT

failed=
check() {
	if grep -q -- "$2" "$3"; then
		printf 'ok    %s\n' "$1"
	else
		printf 'FAIL  %s\n' "$1"
		failed="$failed
  $1"
	fi
}

# Waits up to [2] seconds for the background job [1] to end and sets
# status to its exit status; a job still running then is killed, with its
# process group, and recorded as a failure named [3], so no step hangs.
finish() {
	waited=0
	while kill -0 "$1" 2>/dev/null && [ "$waited" -lt "$2" ]; do
		sleep 1
		waited=$((waited + 1))
	done
	if kill -0 "$1" 2>/dev/null; then
		printf 'FAIL  %s took more than %s s; stopped\n' "$3" "$2"
		failed="$failed
  $3 timed out"
		kill -TERM -"$1" 2>/dev/null || kill -TERM "$1" 2>/dev/null || true
		sleep 2
		kill -KILL -"$1" 2>/dev/null || kill -KILL "$1" 2>/dev/null || true
	fi
	status=0
	wait "$1" || status=$?
}

# Runs vex with job control on, so each background job is a process
# group of its own that keeps SIGINT and the script can stop it as a
# terminal or an editor would.
set -m

printf '== devices\n'
"$cli" devices --json >"$out/devices.jsonl" 2>"$out/devices.err" &
finish $! 120 "devices --json"
check "devices starts with the protocol line" '^{"protocol":1,' "$out/devices.jsonl"
check "devices lists headless" '"id":"headless"' "$out/devices.jsonl"
"$cli" devices &
finish $! 120 devices

if [ -z "$device" ]; then
	device=$(grep '"name":"vex-temp"' "$out/devices.jsonl" | grep -v '"state":"unavailable"' | sed -n 's/^{"id":"\([0-9A-F-]*\)".*/\1/p' | head -n 1)
fi
if [ -z "$device" ]; then
	runtime=$(xcrun simctl list runtimes available | sed -n 's/^iOS.* - \(com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]*\).*$/\1/p' | tail -n 1)
	device=$(xcrun simctl create vex-temp com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
	printf 'created vex-temp %s on %s\n' "$device" "$runtime"
fi
lock_simulator "$device"

cp -R "$root/packages/ui/tools/cli/test/fixtures/app" "$app"
sed -i '' "s/com\.example\.vexui\.cli\.fixture/$appid/g" "$app/ios/Runner.xcodeproj/project.pbxproj"

printf '\n== run on %s\n' "$device"
"$cli" run --device "$device" --json "$app" >"$out/run.jsonl" 2>"$out/run.err" &
pid=$!
waited=0
until grep -q '"event":"log"' "$out/run.jsonl" 2>/dev/null; do
	if ! kill -0 "$pid" 2>/dev/null || [ "$waited" -ge 600 ]; then
		break
	fi
	sleep 1
	waited=$((waited + 1))
done
kill -INT "$pid" 2>/dev/null || true
finish "$pid" 60 "run stopped with SIGINT"
cat "$out/run.jsonl"
for e in building installing launching launched log; do
	check "run reports $e" "\"event\":\"$e\"" "$out/run.jsonl"
done
check "run reports the Vex program's output" '"text":"hello from vex"' "$out/run.jsonl"
check "SIGINT ends the run with exited" '"event":"exited",.*"stopped":true' "$out/run.jsonl"
[ "$status" -eq 0 ] || { printf 'FAIL  run exits 0 when stopped (got %s)\n' "$status"; failed="$failed
  run status"; }
if xcrun simctl spawn "$device" launchctl list | grep -q "UIKitApplication:$appid\["; then
	printf 'FAIL  the app is no longer running\n'
	failed="$failed
  app still running"
else
	printf 'ok    the app is no longer running\n'
fi

printf '\n== compile error\n'
printf 'fn main() {\n    let x: int = "a"\n}\n' >"$app/lib/main.vx"
"$cli" run --device "$device" --json "$app" >"$out/error.jsonl" 2>"$out/error.err" &
finish $! 600 "run with a compile error"
grep -E '"event":"(error|diagnostic)"' "$out/error.jsonl" || true
check "a compile error names its file, line and column" "\"event\":\"diagnostic\",\"severity\":\"error\",\"message\":\"expected int, found string\",\"file\":\"$app/lib/main.vx\",\"line\":2,\"column\":18" "$out/error.jsonl"
check "a failed build ends with an error event" '"event":"error","message":"[^"]\{1,\}.*"code":1,"source":"ui"' "$out/error.jsonl"
[ "$status" -eq 1 ] || { printf 'FAIL  a failed build exits 1 (got %s)\n' "$status"; failed="$failed
  error status"; }

printf '\n== headless\n'
mkdir "$out/hello"
printf '[package]\nname = "hello"\nversion = "0.1.0"\n\n[app]\n' >"$out/hello/package.toml"
# In an app project the headless device runs the view tests.
printf 'test "hello" {\n    println("headless hello")\n}\n' >"$out/hello/hello_test.vx"
"$cli" run --device headless --json "$out/hello" >"$out/headless.jsonl" &
finish $! 120 "headless run"
cat "$out/headless.jsonl"
check "a headless run streams the program's output" '"stream":"stdout","text":"headless hello"' "$out/headless.jsonl"
check "a headless run ends with its exit code" '"event":"exited","code":0,"stopped":false' "$out/headless.jsonl"

printf '\n== restart on %s\n' "$device"
(cd "$out" && "$cli" new --app restart_check --id "$restartid" >/dev/null && mv restart_check restart)
(cd "$out/restart" && "$cli" build --config-only >/dev/null)
home="$out/restart/lib/screens/home.vx"
# The app starts out pointing at an older toolchain, and $VEX names it too:
# the run must build, restart and reload with the vex that runs it.
old="$out/old-toolchain"
mkdir -p "$old/bin"
printf '#!/bin/sh\necho "error: the old toolchain ran" >&2\nexit 1\n' >"$old/bin/vex"
chmod +x "$old/bin/vex"
xcconfig="$out/restart/ios/Vex/Generated.xcconfig"
sed -i '' "s|^VEX_ROOT = .*|VEX_ROOT = $old|" "$xcconfig"
mkfifo "$out/commands"
VEX="$old/bin/vex" "$cli" run --device "$device" --json "$out/restart" <"$out/commands" >"$out/restart.jsonl" 2>"$out/restart.err" &
pid=$!
exec 3>"$out/commands"
# Waits up to [2] seconds for a line matching the extended expression [1]
# in the restart run's output, failing loudly when none comes.
await() {
	waited=0
	until grep -Eq -- "$1" "$out/restart.jsonl" 2>/dev/null; do
		if ! kill -0 "$pid" 2>/dev/null || [ "$waited" -ge "$2" ]; then
			printf 'FAIL  no line matching %s within %s s\n' "$1" "$2"
			cat "$out/restart.err" >&2
			failed="$failed
  waiting for $1"
			return
		fi
		sleep 1
		waited=$((waited + 1))
	done
}
await '"event":"launched"' 600
sed -i '' 's/"TAPS"/"COUNT"/' "$home"
(trap "" PIPE; echo '{"command":"restart","id":1}' >&3) 2>/dev/null || true
await '"event":"(reloaded|reloadFailed)","id":1' 120
sed -i '' 's/"COUNT"/"COUNT {nope}"/' "$home"
(trap "" PIPE; echo '{"command":"reload","id":2}' >&3) 2>/dev/null || true
await '"event":"(reloaded|reloadFailed)","id":2' 120
sed -i '' 's/"COUNT {nope}"/"HOT COUNT"/' "$home"
(trap "" PIPE; echo '{"command":"reload","id":3}' >&3) 2>/dev/null || true
await '"event":"(reloaded|reloadFailed)","id":3' 120
(trap "" PIPE; echo '{"command":"stop"}' >&3) 2>/dev/null || true
await '"event":"exited"' 30
exec 3>&-
finish "$pid" 60 "restart run stopped with stop"
grep -v '"event":"log"' "$out/restart.jsonl"
# vex writes the toolchain's path with symbolic links resolved.
check "the build moves VEX_ROOT to the running toolchain" "^VEX_ROOT = $(cd "$sdk" && pwd -P)\$" "$xcconfig"
check "launched says reload keeps state" '"event":"launched",.*"reload":"state"' "$out/restart.jsonl"
launched=$(sed -n 's/.*"event":"launched",.*"pid":\([0-9]*\).*/\1/p' "$out/restart.jsonl")
check "restart reports reloading" '"event":"reloading","id":1,"kind":"restart"' "$out/restart.jsonl"
check "restart swaps the code in the same process" "\"event\":\"reloaded\",\"id\":1,\"kind\":\"restart\",\"pid\":$launched,.*\"swap\":" "$out/restart.jsonl"
check "reload swaps the code in the same process" "\"event\":\"reloaded\",\"id\":3,\"kind\":\"reload\",\"kept\":[0-9]*,.*\"pid\":$launched,.*\"swap\":" "$out/restart.jsonl"
check "reload keeps the count's state" '"event":"reloaded","id":3,"kind":"reload","kept":[1-9]' "$out/restart.jsonl"
check "a compile error is a diagnostic" "\"event\":\"diagnostic\",\"id\":2,\"severity\":\"error\",.*\"file\":\"$home\"" "$out/restart.jsonl"
check "a compile error keeps the app running" '"event":"reloadFailed","id":2,"reason":"compile"' "$out/restart.jsonl"
check "stop ends the run" '"event":"exited",.*"stopped":true' "$out/restart.jsonl"
sed -n 's/.*"event":"reloaded","id":1.*"total":\([0-9]*\).*/restart took \1 ms from the request to the first frame/p' "$out/restart.jsonl"
sed -n 's/.*"event":"reloaded","id":3.*"total":\([0-9]*\).*/reload took \1 ms from the request to the first frame/p' "$out/restart.jsonl"
[ "$status" -eq 0 ] || { printf 'FAIL  a stopped restart run exits 0 (got %s)\n' "$status"; failed="$failed
  restart status"; }

printf '\n== simulator shuts down\n'
"$cli" run --device "$device" --json "$out/restart" >"$out/shutdown.jsonl" 2>"$out/shutdown.err" &
pid=$!
waited=0
until grep -q '"event":"launched"' "$out/shutdown.jsonl" 2>/dev/null; do
	if ! kill -0 "$pid" 2>/dev/null || [ "$waited" -ge 600 ]; then
		break
	fi
	sleep 1
	waited=$((waited + 1))
done
xcrun simctl shutdown "$device"
waited=0
while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 30 ]; do
	sleep 1
	waited=$((waited + 1))
done
kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
status=0
wait "$pid" || status=$?
grep -v '"event":"log"' "$out/shutdown.jsonl"
check "a simulator that shuts down ends the run" '"event":"exited",.*"stopped":false,"reason":"device shut down"' "$out/shutdown.jsonl"
[ "$status" -eq 0 ] || { printf 'FAIL  a run whose simulator shut down exits 0 (got %s)\n' "$status"; failed="$failed
  shutdown status"; }
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" >/dev/null

printf '\n== run on a fake Android phone\n'
asdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
if ! "$cli" help build 2>&1 | grep -q android-arm64; then
	echo "skipped: this vex doesn't build for Android"
elif [ -z "$(ls "$asdk/ndk" 2>/dev/null)" ]; then
	echo "skipped: no NDK in $asdk"
else
	# The SDK's folders, with an adb that plays a phone: the app "runs"
	# while $fake/running exists, and force-stop removes it.
	fake="$out/android-sdk"
	mkdir -p "$fake/platform-tools"
	for f in "$asdk"/*; do
		[ "$(basename "$f")" = platform-tools ] || ln -s "$f" "$fake/"
	done
	cat >"$fake/platform-tools/adb" <<'ADB'
#!/bin/sh
dir=$(cd "$(dirname "$0")/.." && pwd)
echo "$*" >>"$dir/adb.log"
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
"logcat "*)
	echo "I/restart_check: hello from vex"
	echo "I/Choreographer: not the app's tag"
	while [ -f "$dir/running" ]; do sleep 0.2; done
	;;
"get-state") echo device ;;
*) exit 1 ;;
esac
ADB
	chmod +x "$fake/platform-tools/adb"
	ANDROID_HOME="$fake" "$cli" devices --json >"$out/android-devices.jsonl" 2>/dev/null &
	finish $! 120 "devices --json with a fake phone"
	check "a connected Android phone is ready" '"id":"FAKE0001",.*"state":"connected"' "$out/android-devices.jsonl"
	if grep '"id":"FAKE0001"' "$out/android-devices.jsonl" | grep -q '"reason"'; then
		printf 'FAIL  a connected Android phone has no reason\n'
		failed="$failed
  android reason"
	else
		printf 'ok    a connected Android phone has no reason\n'
	fi

	rm -f "$out/commands"
	mkfifo "$out/commands"
	ANDROID_HOME="$fake" "$cli" run --device FAKE0001 --json "$out/restart" <"$out/commands" >"$out/android.jsonl" 2>"$out/android.err" &
	pid=$!
	exec 3>"$out/commands"
	aout="$out/android.jsonl"
	waited=0
	until grep -q '"event":"launched"' "$aout" 2>/dev/null; do
		if ! kill -0 "$pid" 2>/dev/null || [ "$waited" -ge 900 ]; then
			break
		fi
		sleep 1
		waited=$((waited + 1))
	done
	(trap "" PIPE; echo '{"command":"reload","id":1}' >&3) 2>/dev/null || true
	waited=0
	until grep -q '"event":"reloadFailed"' "$aout" 2>/dev/null || [ "$waited" -ge 30 ]; do
		sleep 1
		waited=$((waited + 1))
	done
	(trap "" PIPE; echo q >&3) 2>/dev/null || true
	finish "$pid" 60 "Android run stopped with q"
	exec 3>&-
	cat "$aout"
	[ -s "$out/android.err" ] && tail -n 20 "$out/android.err"
	for e in building installing launching launched; do
		check "an Android run reports $e" "\"event\":\"$e\"" "$aout"
	done
	check "an Android run builds the debug APK" '"event":"installing","path":".*/intermediates/apk/debug/app-debug.apk"' "$aout"
	check "an Android run streams the app's log" '"stream":"stdout","text":"hello from vex"' "$aout"
	check "other tags show as the app's stderr" '"stream":"stderr","text":"Choreographer: not the app' "$aout"
	check "a reload on Android is turned down" '"event":"reloadFailed","id":1,"reason":"unsupported"' "$aout"
	check "q ends the Android run" '"event":"exited",.*"stopped":true' "$aout"
	check "the app is started by its launch activity" "shell am start -W -S -n .*/.MainActivity" "$fake/adb.log"
	[ "$status" -eq 0 ] || { printf 'FAIL  a stopped Android run exits 0 (got %s)\n' "$status"; failed="$failed
  android status"; }

	ANDROID_HOME="$fake" "$cli" run --device FAKE0001 --json "$out/restart" >"$out/android-int.jsonl" 2>"$out/android-int.err" &
	pid=$!
	waited=0
	until grep -q '"event":"launched"' "$out/android-int.jsonl" 2>/dev/null; do
		if ! kill -0 "$pid" 2>/dev/null || [ "$waited" -ge 600 ]; then
			break
		fi
		sleep 1
		waited=$((waited + 1))
	done
	kill -INT "$pid" 2>/dev/null || true
	finish "$pid" 60 "Android run stopped with SIGINT"
	check "SIGINT ends the Android run" '"event":"exited",.*"stopped":true' "$out/android-int.jsonl"
	[ ! -f "$fake/running" ] && printf 'ok    SIGINT stops the app\n' || { printf 'FAIL  SIGINT stops the app\n'; failed="$failed
  android SIGINT"; }
	[ "$status" -eq 0 ] || { printf 'FAIL  an Android run stopped with SIGINT exits 0 (got %s)\n' "$status"; failed="$failed
  android SIGINT status"; }
fi

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nAll command line checks passed.\n'
