#!/bin/sh
# Measures an app's size, launch time and memory on iOS: builds its Release
# configuration for devices and reports the size of the app, its
# executables and its compressed bundle, then builds it for a simulator,
# launches it several times and reports the times from the process's start
# to the host's main and to the first frame, and the memory used at the
# first frame and after a second of idling. Needs a Mac with Xcode.
#
# The simulator is VEXUI_SIMULATOR, by UDID, else the one named vex-temp.
# The app is installed under its own bundle id, terminated between
# launches and uninstalled at the end. The build folders it writes,
# build/ios-measure in the app, are deleted at the end.
#
# Usage: tools/ios-measure.sh <app dir> [--runs n]
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 1 ] || { echo "usage: tools/ios-measure.sh <app dir> [--runs n]" >&2; exit 2; }
app=$(cd "$1" && pwd)
shift
runs=10
while [ $# -gt 0 ]; do
	case "$1" in
	--runs) [ $# -ge 2 ] || { echo "--runs needs a number" >&2; exit 2; }; runs=$2; shift 2 ;;
	*) echo "unknown argument $1" >&2; exit 2 ;;
	esac
done
device=${VEXUI_SIMULATOR:-$(xcrun simctl list devices available | sed -n 's/^ *vex-temp (\([0-9A-F-]*\)).*/\1/p' | head -n 1)}
[ -n "$device" ] || { echo "ios-measure: no simulator named vex-temp; set VEXUI_SIMULATOR" >&2; exit 1; }
id=$(sed -n 's/.*PRODUCT_BUNDLE_IDENTIFIER = \(.*\);/\1/p' "$app/ios/Runner.xcodeproj/project.pbxproj" | head -n 1)
out="$app/build/ios-measure"
log=$(mktemp -d)
. "$root/tools/simulator-lock.sh"
cleanup() {
	xcrun simctl uninstall "$device" "$id" 2>/dev/null || true
	unlock_simulator
	rm -rf "$out" "$log"
}
trap cleanup EXIT
lock_simulator "$device"

# Writes ios/Vex for this toolchain, so Xcode's phase finds it.
export VEX_ROOT
VEX_ROOT=$("$root/tools/vex.sh" --root)
link=$(sed -n 's/^VEX_LINK *= *//p' "$app/ios/Vex/Release.xcconfig")
(cd "$app/ios" && VEX_LINK=$link "$VEX_ROOT/bin/vex" build --xcode "$app" \
	--platform iphonesimulator --archs "$(uname -m)" --configuration Release >/dev/null)

# Builds the Release configuration for [1], a destination, into [2],
# building once more when Xcode asks for it after new link flags.
build() {
	for _ in 1 2; do
		if xcodebuild -project "$app/ios/Runner.xcodeproj" -scheme Runner -configuration Release \
			-destination "$1" -derivedDataPath "$2" CODE_SIGNING_ALLOWED=NO build >"$log/build.log" 2>&1; then
			return 0
		fi
		grep -q 'build again' "$log/build.log" || break
	done
	grep -E ': error:|^error:' "$log/build.log" | sort -u >&2 || tail -n 30 "$log/build.log" >&2
	echo "ios-measure: the build for $1 failed" >&2
	exit 1
}

kb() { du -sk "$1" | cut -f 1; }

printf 'app      %s (%s)\n' "$(basename "$app")" "$id"
printf 'vex      %s\n' "$(cat "$root/VEX_COMMIT")"
printf 'xcode    %s\n' "$(xcodebuild -version | head -n 1)"

build 'generic/platform=iOS' "$out/device"
bundle="$out/device/Build/Products/Release-iphoneos/Runner.app"
printf '\nsize (Release, arm64 device, unsigned)\n'
printf '  app bundle          %6s KB\n' "$(kb "$bundle")"
printf '  Runner              %6s KB\n' "$(kb "$bundle/Runner")"
if [ -f "$bundle/Frameworks/App.framework/App" ]; then
	printf '  App.framework/App   %6s KB\n' "$(kb "$bundle/Frameworks/App.framework/App")"
fi
if [ -f "$bundle/Assets.car" ]; then
	printf '  Assets.car          %6s KB\n' "$(kb "$bundle/Assets.car")"
fi
(cd "$(dirname "$bundle")" && ditto -c -k --keepParent Runner.app "$log/app.zip")
printf '  compressed (zip)    %6s KB\n' "$(kb "$log/app.zip")"

build "id=$device" "$out/sim"
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl install "$device" "$out/sim/Build/Products/Release-iphonesimulator/Runner.app"

printf '\nlaunch (Release, simulator %s, %s runs)\n' "$(xcrun simctl list devices | sed -n "s/^ *\(.*\) ($device).*/\1/p")" "$runs"
printf '  run  main ms  frame ms  first frame MB  idle MB\n'
i=1
: >"$log/results"
while [ "$i" -le "$runs" ]; do
	xcrun simctl terminate "$device" "$id" 2>/dev/null || true
	SIMCTL_CHILD_VEXUI_LAUNCH_REPORT=1 xcrun simctl launch --console-pty "$device" "$id" >"$log/run$i.txt" 2>&1 &
	waited=0
	until grep -q 'vxui {"launch"' "$log/run$i.txt" 2>/dev/null || [ "$waited" -ge 30 ]; do
		sleep 1
		waited=$((waited + 1))
	done
	sleep 1
	pid=$(xcrun simctl spawn "$device" launchctl list | sed -n "s/^\([0-9][0-9]*\).*UIKitApplication:$id\[.*/\1/p" | head -n 1)
	idle=
	if [ -n "$pid" ]; then
		idle=$(vmmap --summary "$pid" 2>/dev/null | sed -n 's/^Physical footprint: *\([0-9.]*\)M$/\1/p')
	fi
	xcrun simctl terminate "$device" "$id" 2>/dev/null || true
	wait 2>/dev/null || true
	line=$(sed -n 's/.*vxui {"launch":{"mainMs":\([0-9.]*\),"frameMs":\([0-9.]*\),"footprintMB":\([0-9.]*\)}}.*/\1 \2 \3/p' "$log/run$i.txt" | head -n 1)
	[ -n "$line" ] || { echo "ios-measure: run $i printed no launch line" >&2; cat "$log/run$i.txt" >&2; exit 1; }
	set -- $line
	printf '  %3s  %7s  %8s  %14s  %7s\n' "$i" "$1" "$2" "$3" "${idle:--}"
	# The first launch after installing is colder than the rest; the
	# medians leave it out.
	[ "$i" -gt 1 ] && echo "$1 $2 $3 ${idle:-0}" >>"$log/results"
	i=$((i + 1))
done

median() { cut -d ' ' -f "$1" "$log/results" | sort -n | awk '{ v[NR] = $1 } END { if (NR % 2) print v[(NR + 1) / 2]; else print (v[NR / 2] + v[NR / 2 + 1]) / 2 }'; }
printf '  median of runs 2-%s: main %s ms, first frame %s ms, %s MB at the first frame, %s MB idle\n' \
	"$runs" "$(median 1)" "$(median 2)" "$(median 3)" "$(median 4)"
