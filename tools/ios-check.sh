#!/bin/sh
# Builds the iOS layer's tests into simulator apps, runs them on a simulator
# and reports the results. Needs a Mac with Xcode and an iOS simulator
# runtime.
#
# Four apps run: the backend's tests, which link the C runtime and the layer
# and feed them patch buffers, and three Vex programs built by vex build as
# simulator archives and run by the host: the counter example, the ticker
# test app, whose texts change from a timer and a worker isolate, and the
# environment test app, which shows what the platform reports. Then the
# view tests (ViewTests) of the examples and of package:ui/testing run on
# UIKit with vex test --device.
#
# Usage: tools/ios-check.sh [app...]
#   app              only build and run these apps, such as EnvironmentTests
#   VEXUI_SIMULATOR  the simulator to run on, by UDID; else the shared
#                    simulator vex-temp, created if missing
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock ios-check "$@"
pkg="$root/packages/ui"
ios="$pkg/platform/ios"
out=$(mktemp -d)
. "$root/tools/simulator-lock.sh"
trap 'unlock_simulator; rm -rf "$out"' EXIT

arch=$(uname -m)
min=18.0
cc="xcrun --sdk iphonesimulator clang"
common="-arch $arch -mios-simulator-version-min=$min -g -O1 -Wall -Wextra -Werror"
objc="-DVEX_DEBUG=1 -fobjc-arc -Werror=deprecated-declarations -Werror=unguarded-availability-new"
frameworks="-framework UIKit -framework QuartzCore -framework CoreGraphics -framework ImageIO"
apps="$*"

# Succeeds when the app <name> was asked for, or no app was.
wanted() {
	[ -z "$apps" ] && return 0
	case " $apps " in *" $1 "*) return 0 ;; esac
	return 1
}

# Writes the app bundle $out/<name>.app from the objects in $out/<name>/ and
# the archives given.
bundle() {
	name=$1
	shift
	app="$out/$name.app"
	mkdir -p "$app"
	sed -e "s/BackendTests/$name/g" -e "s/ios-tests/$(echo "$name" | tr 'A-Z' 'a-z')/" \
		"$ios/tests/Info.plist" >"$app/Info.plist"
	# shellcheck disable=SC2086
	$cc $common -fobjc-arc $frameworks -lm -o "$app/$name" "$out/$name"/*.o "$@"
	codesign --force --sign - "$app" >/dev/null 2>&1
}

if wanted BackendTests; then
	printf '== build BackendTests\n'
	mkdir -p "$out/BackendTests"
	for f in "$pkg"/runtime/*.c; do
		# shellcheck disable=SC2086
		$cc $common -std=c11 -c "$f" -o "$out/BackendTests/$(basename "$f" .c).o"
	done
	for f in "$ios"/*.m "$ios/tests/backend_test.m"; do
		# The host needs a Vex program, which only CounterTests links.
		[ "$(basename "$f")" = host.m ] && continue
		# shellcheck disable=SC2086
		$cc $common $objc -c "$f" -o "$out/BackendTests/$(basename "$f" .m).m.o"
	done
	bundle BackendTests
fi

target=ios-sim-arm64
[ "$arch" = x86_64 ] && target=ios-sim-x64
# Builds the app <name> from the Vex project <dir>, built by vex build as a
# simulator archive, and the test <source> that runs it.
vex_app() {
	name=$1
	wanted "$name" || return 0
	printf '== build %s\n' "$name"
	mkdir -p "$out/$name"
	(cd "$2" && "$root/tools/vex.sh" build --target "$target" --archive -o "$out/$name/lib.a" >/dev/null)
	# shellcheck disable=SC2086
	$cc $common $objc -c "$3" -o "$out/$name/test.m.o"
	mv "$out/$name/lib.a" "$out/lib$name.a"
	bundle "$name" "$out/lib$name.a"
}
vex_app CounterTests "$root/examples/counter" "$ios/tests/counter_test.m"
vex_app TickerTests "$ios/tests/ticker" "$ios/tests/ticker_test.m"
vex_app EnvironmentTests "$ios/tests/environment" "$ios/tests/environment_test.m"

# Runs on the one shared check simulator, vex-temp (an iPhone 16 on the
# newest iOS runtime), never on a device someone else is using. It is created
# only if missing and left in place for the next run; VEXUI_SIMULATOR names
# another device explicitly.
device=${VEXUI_SIMULATOR:-}
if [ -z "$device" ]; then
	device=$(xcrun simctl list devices | sed -n 's/^ *vex-temp (\([0-9A-F-]\{36\}\)).*$/\1/p' | head -n 1)
	if [ -z "$device" ]; then
		runtime=$(xcrun simctl list runtimes available | sed -n 's/^iOS.* - \(com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]*\).*$/\1/p' | tail -n 1)
		device=$(xcrun simctl create vex-temp com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")
	fi
fi
lock_simulator "$device"
xcrun simctl boot "$device" 2>/dev/null || true
xcrun simctl bootstatus "$device" >/dev/null

failed=
# Installs and runs the app <name> with the arguments that follow and checks
# its summary line, since simctl doesn't return the app's exit status. A run
# is stopped after 2 minutes: an app sent to the background by another one
# opened on the simulator is suspended and would wait forever.
run() {
	name=$1
	shift
	wanted "$name" || return 0
	id=org.vexlang.ui.$(echo "$name" | tr 'A-Z' 'a-z')
	printf '\n== run %s on %s\n' "$name" "$device"
	xcrun simctl install "$device" "$out/$name.app"
	"$root/tools/watchdog.sh" 120 xcrun simctl launch --console-pty --terminate-running-process "$device" "$id" "$@" | tr -d '\r' |
		tee "$out/$name.log" | grep -v "^$id: [0-9]*$" || true
	xcrun simctl uninstall "$device" "$id" || true
	summary=$(grep -E '^[0-9]+ checks, [0-9]+ failed$' "$out/$name.log" | tail -n 1)
	case "$summary" in
	*" 0 failed") ;;
	"")
		others=$(other_apps "$device")
		echo "ios-check: $name didn't finish. An app opened on $device by another run sends it to the background, where it is suspended${others:+; apps running there now: $others}" >&2
		failed="$failed $name"
		;;
	*) failed="$failed $name" ;;
	esac
}
run BackendTests
run CounterTests
run TickerTests
run EnvironmentTests -AppleLanguages '(fr)'

# The view tests, run on UIKit in a test host by vex test --device, which
# builds and uninstalls its own hosts. These projects have no [app] table,
# so the extension's executable is run as vex would run it.
if wanted ViewTests; then
	sdk=$("$root/tools/vex.sh" --root)
	for program in examples/counter examples/todo packages/ui/lib/testing; do
		printf '\n== vex test --device %s on %s\n' "$program" "$device"
		(cd "$root" && VEX="$sdk/bin/vex" VEX_SDK="$sdk" VEX_EXTENSION=ui "$root/tools/watchdog.sh" 900 "$pkg/extension/bin/vex-ui" test --device "$device" "$program") ||
			failed="$failed ViewTests:$program"
	done
fi

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nAll iOS checks passed.\n'
