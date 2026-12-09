#!/bin/sh
# Runs the end-to-end tests of real apps. For each test in tools/e2e/ it
# makes a fresh app with vex new --app, puts the test's screen, assets and
# package.toml lines into it, builds it, installs and launches it on an iOS
# simulator (through idb) and on an Android device (through adb), runs the
# test's steps there and uninstalls it. Screenshots stay in
# build/e2e/<test>-<platform>-<n>.png, and the last accessibility tree
# read in build/e2e/<test>-<platform>-tree.json (iOS) or .xml (Android).
#
# The apps are made with a copy of the toolchain VEX_COMMIT names, with
# this checkout installed as its ui extension, so the run never changes the
# toolchain other worktrees share.
#
# A test folder holds:
#   home.vx       replaces the app's lib/screens/home.vx; E2E_SERVER in it
#                 becomes the address of served/
#   steps         what to do and check, one step a line, the same on both
#                 platforms (default: check checks)
#   checks        rings and colours the screen must show, as
#                 tools/e2e_screen.vx reads them; other names may be used
#   assets/       copied into the app's assets/ (optional)
#   package.toml  lines added to the end of the app's package.toml (optional)
#   dependencies  lines added to the app's [dependencies], E2E_ROOT in them
#                 becoming this checkout's folder (optional)
#   needs         environment variables the test needs, one a line; the
#                 test is skipped, naming them, when one is unset (optional)
#   without       environment variables unset while the test's app builds,
#                 one a line (optional)
#   served/       files served over HTTP on 127.0.0.1 while the test runs;
#                 an Android device reaches them through adb reverse
#                 (optional)
#
# Steps, each retried for up to 40 seconds until it can be done:
#   expect <text>   an element's accessibility label, value or text is <text>
#   tap <text>      taps the middle of that element
#   tapat <x> <y> <text>
#                   taps that element at <x> and <y>, fractions of its
#                   width and height: 0.92 0.5 is the switch of a row
#                   with a title, 0.08 0.5 the box of a checkbox, 0.5 0.7
#                   the row below a wheel's middle
#   type <text>     types <text> into the focused field
#   size <w> <h> <text>
#                   that element is <w> by <h> points, give or take one;
#                   >n means more than n, and a dash skips that length
#   check <file>    a screenshot passes the pixel checks in <file>
#   appearance light|dark
#                   switches the system to light or dark mode
#   save <tag>      keeps the screenshot and accessibility tree as
#                   build/e2e/<test>-<platform>-<tag>.png and .json/.xml
#   grant <service> lets the app use a protected service, such as location,
#                   without the prompt
#   geo <lat> <lng> moves the device's simulated position there
#   varied <n> <text>
#                   that element shows more than <n> colours, as a drawn
#                   map does and a blank or grey one doesn't

# <text> may be "<label> = <value>": the element labelled <label> holds
# <value> (on Android, the group described as <label> has the selected
# node with text <value>).
# <text> may be "#<id>": the element marked .testId("<id>"), found by
# its AXUniqueId on iOS and its resource-id on Android.
#
# Before the first step the app's accessibility tree must fill in, more
# than the application's own node, within 60 seconds; a tree that stays
# empty fails the test.
#
# Usage: tools/e2e.sh [--ios] [--android] [test...]
#   --ios, --android  run on that platform only; both by default
#   E2E_SIMULATOR     the simulator's UDID; default the booted one
#   E2E_ANDROID       the Android device's serial; default the only one adb
#                     lists
# Needs Xcode and idb (idb and idb_companion on PATH or in ~/.local/bin);
# Android needs the Android SDK with an NDK and JDK 17 or later (JAVA_HOME
# when it is one, else the newest from java_home). Input reaches an Android device only
# while the test's app has focus.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tools/simulator-lock.sh
. "$root/tools/simulator-lock.sh"

ios=
android=
tests=
for a in "$@"; do
	case "$a" in
	--ios) ios=1 ;;
	--android) android=1 ;;
	-*)
		echo "e2e: unknown flag $a" >&2
		exit 2
		;;
	*) tests="$tests $a" ;;
	esac
done
if [ -z "$ios" ] && [ -z "$android" ]; then
	ios=1
	android=1
fi
if [ -z "$tests" ]; then
	for d in "$root"/tools/e2e/*/; do
		tests="$tests $(basename "$d")"
	done
fi

asdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
adb="$asdk/platform-tools/adb"
udid=
serial=
if [ -n "$ios" ]; then
	PATH="$PATH:$HOME/.local/bin"
	if ! command -v idb >/dev/null || ! command -v idb_companion >/dev/null; then
		echo "e2e: the iOS tests need idb and idb_companion, on PATH or in ~/.local/bin:" >&2
		echo "  brew install facebook/fb/idb-companion && pip3 install --user fb-idb" >&2
		echo "or run only the Android tests with --android." >&2
		exit 1
	fi
	udid=${E2E_SIMULATOR:-$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -n 1)}
	[ -n "$udid" ] || {
		echo "e2e: no simulator is booted; boot one or set E2E_SIMULATOR" >&2
		exit 1
	}
	xcrun simctl bootstatus "$udid" -b >/dev/null
fi
if [ -n "$android" ]; then
	serial=${E2E_ANDROID:-}
	if [ -z "$serial" ]; then
		devices=$("$adb" devices | awk 'NR > 1 && $2 == "device" { print $1 }')
		[ "$(echo "$devices" | grep -c .)" = 1 ] || {
			echo "e2e: set E2E_ANDROID to one of the Android devices adb lists: $devices" >&2
			exit 1
		}
		serial=$devices
	fi
	# Gradle needs JDK 17 or later; an older JAVA_HOME is passed over.
	jdk=$("${JAVA_HOME:-/usr}/bin/java" -version 2>&1 | sed -n 's/.*version "\([0-9]*\).*/\1/p' | head -n 1)
	if [ -z "${JAVA_HOME:-}" ] || [ "${jdk:-0}" -lt 17 ]; then
		JAVA_HOME=$(/usr/libexec/java_home -v 17+) || {
			echo "e2e: the Android tests need JDK 17 or later" >&2
			exit 1
		}
	fi
	export JAVA_HOME
	GRADLE_OPTS=${GRADLE_OPTS:--Dorg.gradle.daemon=false}
	export GRADLE_OPTS
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/vex-e2e.XXXXXX")
shots="$root/build/e2e"
mkdir -p "$shots" "$work/apps"
server=
cleanup() {
	[ -n "$server" ] && kill "$server" 2>/dev/null
	unlock_simulator
	chmod -R u+w "$work" 2>/dev/null
	rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

echo "== toolchain"
sdk=$("$root/tools/vex.sh" --root)
cp -R "$sdk" "$work/sdk"
rm -rf "$work/sdk/extensions/ui"
"$root/tools/install-extension.sh" "$work/sdk" >/dev/null
vex="$work/sdk/bin/vex"
"$root/tools/vex.sh" build -o "$work/screen" "$root/tools/e2e_screen.vx" >/dev/null

# The platform drivers: the same operations on the simulator through idb
# and on the Android device through adb. [$platform] picks one; [$id] is
# the app's id.

# Writes a screenshot to the file [1].
screenshot() {
	if [ "$platform" = ios ]; then
		# idb's companion sometimes stops capturing; simctl takes the same
		# picture.
		idb screenshot --udid "$udid" "$1" >/dev/null 2>&1 ||
			xcrun simctl io "$udid" screenshot --type=png "$1" >/dev/null 2>&1
	else
		"$adb" -s "$serial" exec-out screencap -p >"$1" 2>/dev/null
	fi
}

# Writes the accessibility tree to the file [1].
tree() {
	if [ "$platform" = ios ]; then
		idb ui describe-all --udid "$udid" >"$1" 2>/dev/null
	else
		"$adb" -s "$serial" shell uiautomator dump /sdcard/vex-e2e.xml >/dev/null 2>&1 &&
			"$adb" -s "$serial" exec-out cat /sdcard/vex-e2e.xml >"$1" 2>/dev/null
	fi
}

# Returns whether the test's app has the Android device's focus.
focused() {
	"$adb" -s "$serial" shell dumpsys window 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp' | grep -q "$id/"
}

# Taps the point [1], [2]: points on iOS, pixels on Android.
tap_at() {
	if [ "$platform" = ios ]; then
		# A switch takes no press that ends the instant it starts, as no
		# finger's does.
		idb ui tap --udid "$udid" --duration 0.1 "$1" "$2"
	else
		focused || {
			echo "e2e: the app lost focus; no input sent" >&2
			return 1
		}
		"$adb" -s "$serial" shell input tap "$1" "$2"
	fi
}

# Types the text [1] into the focused field.
type_text() {
	if [ "$platform" = ios ]; then
		idb ui text --udid "$udid" "$1"
	else
		focused || {
			echo "e2e: the app lost focus; no input sent" >&2
			return 1
		}
		"$adb" -s "$serial" shell input text "$(printf '%s' "$1" | sed 's/ /%s/g')"
	fi
}

# Switches the system to the appearance [1], light or dark.
set_appearance() {
	if [ "$platform" = ios ]; then
		xcrun simctl ui "$udid" appearance "$1"
	else
		[ "$1" = dark ] && night=yes || night=no
		"$adb" -s "$serial" shell cmd uimode night "$night" >/dev/null
	fi
}

# Waits up to 60 seconds for the app's accessibility tree to list more
# than the application itself; fails, keeping the last tree, when it
# never does.
wait_tree() {
	tries=0
	until tree "$work/tree" && filled "$work/tree"; do
		tries=$((tries + 1))
		if [ "$tries" -ge 30 ]; then
			cp "$work/tree" "$shots/$name-$platform-tree.$ext" 2>/dev/null || true
			echo "e2e: the accessibility tree stayed empty: $shots/$name-$platform-tree.$ext" >&2
			return 1
		fi
		sleep 2
	done
}

# Returns whether the tree in the file [1] lists the app's elements.
filled() {
	if [ "$platform" = ios ]; then
		python3 -c 'import json, sys; t = json.load(open(sys.argv[1])); sys.exit(0 if len([e for e in t if e.get("type") != "Application"]) > 0 else 1)' "$1" 2>/dev/null
	else
		[ "$(grep -o "package=\"$id\"" "$1" | wc -l)" -gt 1 ]
	fi
}

# Lets the app use the service [1] without the prompt.
grant() {
	if [ "$platform" = ios ]; then
		xcrun simctl privacy "$udid" grant "$1" "$id"
	elif [ "$1" = location ]; then
		"$adb" -s "$serial" shell pm grant "$id" android.permission.ACCESS_FINE_LOCATION &&
			"$adb" -s "$serial" shell pm grant "$id" android.permission.ACCESS_COARSE_LOCATION
	else
		return 1
	fi
}

# Moves the device's simulated position to latitude [1], longitude [2]; on
# an Android device through a mock location app is needed, so only the
# simulator moves.
geo() {
	if [ "$platform" = ios ]; then
		xcrun simctl location "$udid" set "$1,$2"
	else
		"$adb" -s "$serial" emu geo fix "$2" "$1" >/dev/null 2>&1
	fi
}

# Runs the step [1] with the argument [2], retrying it for up to 40
# seconds; prints why it failed.
step() {
	tries=0
	while :; do
		case "$1" in
		expect | tap | tapat)
			text=$2
			where="0.5 0.5"
			if [ "$1" = tapat ]; then
				where=$(echo "$2" | awk '{ print $1, $2 }')
				text=$(echo "$2" | sed -E 's/^[^ ]+ +[^ ]+ +//')
			fi
			# shellcheck disable=SC2086
			if tree "$work/tree" && at=$("$work/screen" find "$platform" "$work/tree" "$text" $where); then
				cp "$work/tree" "$shots/$name-$platform-tree.$ext"
				[ "$1" = expect ] || tap_at $at || return 1
				return 0
			fi
			why="no element shows \"$text\""
			;;
		size)
			want=$(echo "$2" | awk '{ print $1, $2 }')
			text=$(echo "$2" | sed -E 's/^[^ ]+ +[^ ]+ +//')
			if tree "$work/tree" && got=$("$work/screen" size "$platform" "$work/tree" "$text"); then
				cp "$work/tree" "$shots/$name-$platform-tree.$ext"
				per=1
				if [ "$platform" = android ]; then
					per=$("$adb" -s "$serial" shell wm density | awk '{ d = $NF } END { print d / 160 }')
				fi
				echo "$got $want $per" | awk '
					function fits(v, w) {
						if (w == "-") return 1
						if (substr(w, 1, 1) == ">") return v > substr(w, 2) + 0
						return v - w <= 1 && w - v <= 1
					}
					{ exit !(fits($1 / $5, $3) && fits($2 / $5, $4)) }' && return 0
				why="\"$text\" is $got (pixels per point $per), not $want"
			else
				why="no element shows \"$text\""
			fi
			;;
		type)
			type_text "$2" && return 0
			why="typing failed"
			;;
		appearance)
			set_appearance "$2" && return 0
			why="switching to $2 mode failed"
			;;
		varied)
			want=${2%% *}
			text=${2#* }
			shot="$shots/$name-$platform-varied.png"
			if tree "$work/tree" && screenshot "$shot" && got=$("$work/screen" colors "$platform" "$work/tree" "$text" "$shot"); then
				cp "$work/tree" "$shots/$name-$platform-tree.$ext"
				[ "$got" -gt "$want" ] && return 0
				why="\"$text\" shows $got colours, not more than $want; screenshot: $shot"
			else
				why="no element shows \"$text\""
			fi
			;;
		grant)
			if grant "$2"; then
				return 0
			fi
			why="granting $2 failed"
			;;
		geo)
			if geo $2; then
				return 0
			fi
			why="moving the position to $2 failed"
			;;
		save)
			if tree "$work/tree" && screenshot "$shots/$name-$platform-$2.png"; then
				cp "$work/tree" "$shots/$name-$platform-$2.$ext"
				return 0
			fi
			why="no tree or screenshot to save"
			;;
		check)
			shot="$shots/$name-$platform-$checks.png"
			if screenshot "$shot" && "$work/screen" pixels "$shot" "$dir/$2" >"$work/pixels.log" 2>&1; then
				echo "  pass: $shot"
				return 0
			fi
			why="$(grep FAIL "$work/pixels.log" 2>/dev/null || cat "$work/pixels.log" 2>/dev/null || echo "no screenshot")
  screenshot: $shot"
			;;
		*)
			echo "e2e: unknown step $1" >&2
			return 1
			;;
		esac
		tries=$((tries + 1))
		if [ "$tries" -ge 20 ]; then
			echo "$why" >&2
			return 1
		fi
		sleep 2
	done
}

# Runs the test's steps on [$platform].
run_steps() {
	checks=0
	wait_tree || return 1
	steps="$dir/steps"
	[ -f "$steps" ] || {
		steps="$work/steps"
		echo "check checks" >"$steps"
	}
	while IFS= read -r line || [ -n "$line" ]; do
		# A comment fills the line or follows " # "; #<id> names a test id.
		line=$(printf '%s\n' "$line" | sed -E 's/^[[:space:]]*#.*//; s/[[:space:]]+#([[:space:]].*)?$//')
		set -- $line
		[ $# -gt 0 ] || continue
		verb=$1
		arg=$(echo "$line" | sed -E 's/^[[:space:]]*[a-z]+[[:space:]]+//; s/[[:space:]]+$//')
		[ "$verb" != check ] || checks=$((checks + 1))
		echo "  $verb $arg"
		step "$verb" "$arg" </dev/null || return 1
	done <"$steps"
}

# Builds the app in [$app] for the simulator, runs the steps there and
# uninstalls it.
run_ios() {
	platform=ios
	ext=json
	if ! (cd "$app" && "$vex" build --target ios-sim --debug) >"$work/ios-build.log" 2>&1; then
		tail -n 30 "$work/ios-build.log" >&2
		return 1
	fi
	bundle="$app/build/ios-sim/Runner.app"
	id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Info.plist")
	lock_simulator "$udid"
	# The app's lifecycle goes through simctl, which never waits on idb's
	# companion; idb reads, drives and captures the screen.
	xcrun simctl install "$udid" "$bundle"
	xcrun simctl launch --terminate-running-process "$udid" "$id" >/dev/null
	status=0
	run_steps || status=1
	xcrun simctl terminate "$udid" "$id" 2>/dev/null || true
	xcrun simctl uninstall "$udid" "$id"
	unlock_simulator
	return $status
}

# Builds the app in [$app] for the device's ABI, runs the steps there and
# uninstalls it.
run_android() {
	platform=android
	ext=xml
	id="org.vexlang.e2e.$name"
	abi=$("$adb" -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')
	# The test's server speaks plain HTTP, which apps refuse by default.
	if [ -n "$port" ]; then
		perl -pi -e 's|<application$|<application android:usesCleartextTraffic="true"|' "$app/android/app/src/main/AndroidManifest.xml"
	fi
	if ! (cd "$app/android" && ./gradlew -q assembleDebug "-Pandroid.injected.build.abi=$abi") >"$work/android-build.log" 2>&1; then
		grep -E '^e: |error:|What went wrong' -A 5 "$work/android-build.log" >&2 || tail -n 30 "$work/android-build.log" >&2
		return 1
	fi
	apk=$(find "$app/build/android/app" -name '*debug*.apk' | head -n 1)
	[ -n "$apk" ] && "$adb" -s "$serial" install -r -t "$apk" >/dev/null || {
		echo "e2e: installing ${apk:-the APK} failed" >&2
		return 1
	}
	[ -z "$port" ] || "$adb" -s "$serial" reverse "tcp:$port" "tcp:$port" >/dev/null
	"$adb" -s "$serial" shell am start -W -n "$id/.MainActivity" >/dev/null
	status=0
	run_steps || status=1
	"$adb" -s "$serial" shell am force-stop "$id"
	"$adb" -s "$serial" uninstall "$id" >/dev/null
	"$adb" -s "$serial" shell rm -f /sdcard/vex-e2e.xml
	[ -z "$port" ] || "$adb" -s "$serial" reverse --remove "tcp:$port" >/dev/null
	return $status
}

failed=
for name in $tests; do
	dir="$root/tools/e2e/$name"
	echo "== $name"
	[ -f "$dir/home.vx" ] || {
		echo "e2e: $dir has no home.vx" >&2
		failed="$failed $name"
		continue
	}
	if [ -f "$dir/needs" ]; then
		missing=
		while IFS= read -r var || [ -n "$var" ]; do
			[ -z "$var" ] && continue
			eval "value=\${$var:-}"
			[ -n "$value" ] || missing="$missing $var"
		done <"$dir/needs"
		if [ -n "$missing" ]; then
			echo "  skipped: set$missing to run it"
			continue
		fi
	fi
	app="$work/apps/e2e_$name"
	(cd "$work/apps" && "$vex" new --app "e2e_$name" --id "org.vexlang.e2e.$name" >/dev/null)
	cp "$dir/home.vx" "$app/lib/screens/home.vx"
	[ ! -d "$dir/assets" ] || cp -R "$dir/assets/." "$app/assets/"
	[ ! -f "$dir/package.toml" ] || cat "$dir/package.toml" >>"$app/package.toml"
	if [ -f "$dir/dependencies" ]; then
		sed "s|E2E_ROOT|$root|g" "$dir/dependencies" >"$work/dependencies"
		# Packages of this checkout depend on its package:ui by path, so the
		# app does too.
		awk -v file="$work/dependencies" -v ui="$root/packages/ui" '
			/^ui = / { print "ui = { path = \"" ui "\" }"; next }
			{ print }
			/^\[dependencies\]$/ { while ((getline l < file) > 0) print l }' "$app/package.toml" >"$work/package.toml"
		mv "$work/package.toml" "$app/package.toml"
	fi
	port=
	url=
	if [ -d "$dir/served" ]; then
		port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
		python3 -m http.server "$port" --bind 127.0.0.1 --directory "$dir/served" >/dev/null 2>&1 &
		server=$!
		url="http://127.0.0.1:$port"
		until curl -sf -o /dev/null "$url/"; do sleep 0.2; done
	fi
	perl -pi -e "s|E2E_SERVER|$url|g" "$app/lib/screens/home.vx"
	(cd "$app" && "$vex" build --config-only >/dev/null)
	unset_vars=
	[ ! -f "$dir/without" ] || unset_vars=$(tr '\n' ' ' <"$dir/without")
	if [ -n "$ios" ]; then
		echo " ios"
		# shellcheck disable=SC2086
		(for v in $unset_vars; do unset "$v"; done; run_ios) || failed="$failed $name-ios"
	fi
	if [ -n "$android" ]; then
		echo " android"
		# shellcheck disable=SC2086
		(for v in $unset_vars; do unset "$v"; done; run_android) || failed="$failed $name-android"
	fi
	if [ -n "$server" ]; then
		kill "$server" 2>/dev/null || true
		server=
	fi
done

if [ -n "$failed" ]; then
	printf '\nFailed:%s\nScreenshots: %s\n' "$failed" "$shots" >&2
	exit 1
fi
printf '\nThe end-to-end tests passed. Screenshots: %s\n' "$shots"
