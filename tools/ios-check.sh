#!/bin/sh
# Builds the iOS layer and its tests into a simulator app, runs it on a
# simulator and reports the results. Needs a Mac with Xcode and an iOS
# simulator runtime.
#
# Usage: tools/ios-check.sh
#   VEXUI_SIMULATOR  the simulator to run on, by UDID; else a booted iPhone,
#                    else a simulator named "Vex UI Check", created once
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
pkg="$root/packages/ui"
ios="$pkg/platform/ios"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

arch=$(uname -m)
min=18.0
cc="xcrun --sdk iphonesimulator clang"
common="-arch $arch -mios-simulator-version-min=$min -g -O1 -Wall -Wextra -Werror"
objc="-fobjc-arc -Werror=deprecated-declarations -Werror=unguarded-availability-new"

printf '== build\n'
for f in "$pkg"/runtime/*.c; do
	# shellcheck disable=SC2086
	$cc $common -std=c11 -c "$f" -o "$out/$(basename "$f" .c).o"
done
for f in "$ios"/*.m "$ios"/tests/*.m; do
	# shellcheck disable=SC2086
	$cc $common $objc -c "$f" -o "$out/$(basename "$f" .m).m.o"
done
app="$out/BackendTests.app"
mkdir -p "$app"
cp "$ios/tests/Info.plist" "$app/Info.plist"
# shellcheck disable=SC2086
$cc $common -fobjc-arc -framework UIKit -framework QuartzCore -framework CoreGraphics -o "$app/BackendTests" "$out"/*.o
codesign --force --sign - "$app" >/dev/null 2>&1

device=${VEXUI_SIMULATOR:-}
if [ -z "$device" ]; then
	device=$(xcrun simctl list devices booted | sed -n 's/^ *iPhone.*(\([0-9A-F-]\{36\}\)) (Booted).*$/\1/p' | head -n 1)
fi
if [ -z "$device" ]; then
	device=$(xcrun simctl list devices available | sed -n 's/^ *Vex UI Check (\([0-9A-F-]\{36\}\)).*$/\1/p' | head -n 1)
	if [ -z "$device" ]; then
		runtime=$(xcrun simctl list runtimes available | sed -n 's/^iOS.* - \(com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]*\).*$/\1/p' | tail -n 1)
		type=$(xcrun simctl list devicetypes | sed -n 's/^iPhone.*(\(com\.apple\.CoreSimulator\.SimDeviceType\.[^)]*\))$/\1/p' | tail -n 1)
		device=$(xcrun simctl create "Vex UI Check" "$type" "$runtime")
	fi
	xcrun simctl boot "$device" 2>/dev/null || true
	xcrun simctl bootstatus "$device" >/dev/null
fi

printf '== run on %s\n' "$device"
bundle=org.vexlang.ui.ios-tests
xcrun simctl install "$device" "$app"
xcrun simctl launch --console-pty --terminate-running-process "$device" "$bundle" | tee "$out/log" | tr -d '\r' | grep -v "^$bundle: [0-9]*$" || true
xcrun simctl uninstall "$device" "$bundle" || true

# simctl doesn't return the app's exit status, so the summary line decides.
summary=$(tr -d '\r' <"$out/log" | grep -E '^[0-9]+ checks, [0-9]+ failed$' | tail -n 1)
case "$summary" in
"") echo "ios-check: the tests didn't finish" >&2; exit 1 ;;
*" 0 failed") printf '\nAll iOS checks passed.\n' ;;
*) exit 1 ;;
esac
