#!/bin/sh
# Runs the end-to-end tests of real apps. For each test in tools/e2e/ it
# makes a fresh app with vex new --app, puts the test's screen, assets and
# package.toml lines into it, builds it, installs and launches it on an iOS
# simulator (through idb) and on an Android device (through adb), runs the
# test's steps there and uninstalls it. Screenshots stay in
# build/e2e/<test>-<platform>-<n>.png, and the last accessibility tree
# a step matched in build/e2e/<test>-<platform>-tree.json (iOS) or .xml
# (Android), and the one a failed step last read in -tree-failed.
#
# The apps are made with a copy of the toolchain VEX_COMMIT names, with
# this checkout installed as its ui extension, so the run never changes the
# toolchain other worktrees share.
#
# A test folder holds:
#   home.vx       replaces the app's lib/screens/home.vx; E2E_SERVER in it
#                 becomes the address of served/
#   steps         what to do and check, one step a line, the same on both
#                 platforms (default: check checks); steps-ios or
#                 steps-android, when present, replaces it on that platform
#   checks        rings and colours the screen must show, as
#                 tools/e2e_screen.vx reads them; other names may be used,
#                 and <name>-ios or <name>-android, when present, replaces
#                 <name> on that platform
#   assets/       copied into the app's assets/ (optional)
#   package.toml  lines added to the end of the app's package.toml (optional)
#   served/       files served over HTTP on 127.0.0.1 while the test runs;
#                 an Android device reaches them through adb reverse
#                 (optional)
#
# Before the first step and after the last, while the test's app has the
# focus, an Android device is put back in touch mode with a tap on the
# status bar, so a key one test sends can't change how the next starts.
#
# Steps, each retried for up to 40 seconds until it can be done:
#   expect <text>   an element's accessibility label, value, text or hint is <text>
#   expect <text> selected
#                   the item named <text> (its text, label or resource id)
#                   is read by accessibility as selected; on iOS also a
#                   segmented control or wheel showing <text>
#   tap <text>      taps the middle of that element
#   tapat <x> <y> <text>
#                   taps that element at <x> and <y>, fractions of its
#                   width and height: 0.92 0.5 is the switch of a row
#                   with a title, 0.08 0.5 the box of a checkbox, 0.5 0.7
#                   the row below a wheel's middle
#   type <text>     types <text> into the focused field
#   back            goes back: the system back key on Android, the
#                   navigation bar's back button on iOS
#   back up         taps the navigation bar's back button, "Navigate up"
#                   on Android
#   swipe <left|right> <text>
#                   drags across the screen at the height of that
#                   element's middle, from 0.9 to 0.1 of the screen's width
#                   for left and back for right
#   size <w> <h> <text>
#                   that element is <w> by <h> points, give or take one;
#                   >n means more than n, and a dash skips that length
#   check <file>    a screenshot passes the pixel checks in <file>
#   appearance light|dark
#                   switches the system to light or dark mode
#   absent <text>   no element shows <text>
#   longpress <text>
#                   presses the middle of that element for a second, as
#                   for the edit menu
#   clipboard <text>
#                   puts <text> on the clipboard (iOS only)
#   motion reduce|full
#                   turns Reduce Motion on or off (on Android, the animator
#                   duration scale to 0 or 1) and starts the app again
#   keyboard on|off turns the simulator's Full Keyboard Access on or off
#                   and starts the app again (nothing on Android)
#   keyfocus        moves the focus by keyboard: Tab on iOS, the D-pad's
#                   down key on Android, which leaves touch mode
#   relaunch        starts the app again, with no touch in between
#   blink <text>    two screenshots 0.45 s apart differ, and only within
#                   one box-sized part of that element: a blinking cursor
#   steady <text>   two screenshots 0.45 s apart are the same within that
#                   element
#   shake <field> after <button>
#                   taps <button>, and a screenshot within its first 0.4 s
#                   shows <field> moved sideways out of its frame
#   still <field> after <button>
#                   taps <button>, and no screenshot shows <field> moved
#   save <tag>      keeps the screenshot and accessibility tree as
#                   build/e2e/<test>-<platform>-<tag>.png and .json/.xml
# <text> may be "<label> = <value>": the element labelled <label> holds
# <value> (on Android, the node described as <label> has the text
# <value>, as a field does, or the group described as <label> has the
# selected node with text <value>).
# <text> may be "#<id>": the element marked .testId("<id>"), found by
# its AXUniqueId on iOS and its resource-id on Android, bare or as
# <package>:id/<id>.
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
#
# On Android nothing is captured unless the test's app holds the focused
# window: a shade, dialog or other app in front is closed or waited out,
# and a run in which another window took the foreground is invalid, not
# failed or passed, and exits with status 3.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock e2e "$@"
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

# Returns whether the test's app holds the Android device's focused
# window.
in_front() {
	case $(front) in
	*" $id/"* | *" $id}"*) return 0 ;;
	esac
	return 1
}

# Prints the Android device's focused window.
front() {
	"$adb" -s "$serial" shell dumpsys window 2>/dev/null | grep -m 1 'mCurrentFocus' | tr -d '\r' | sed 's/^ *//'
}

# Marks the run invalid when a window other than the test's app is in
# front; no focused window at all, as while the app starts, doesn't.
interrupted() {
	w=$(front)
	case $w in
	*null* | "") return 0 ;;
	esac
	[ -f "$work/invalid" ] || echo "e2e: foreground lost: $w; the run is invalid" >&2
	: >"$work/invalid"
}

# Returns whether the screen may be captured: on Android the test's app
# must be in front, after closing the shade and waiting up to 10 seconds.
capturable() {
	[ "$platform" = android ] || return 0
	for _ in 1 2 3 4 5; do
		in_front && return 0
		interrupted
		"$adb" -s "$serial" shell cmd statusbar collapse >/dev/null 2>&1 || true
		sleep 2
	done
	echo "e2e: the app isn't in front: $(front); nothing captured" >&2
	return 1
}

# Keeps the capture in the file [1] only if the test's app was still in
# front once it was taken.
kept() {
	[ "$platform" = android ] || return 0
	in_front && return 0
	rm -f "$1"
	"$adb" -s "$serial" shell rm -f /sdcard/vex-e2e.xml >/dev/null 2>&1 || true
	interrupted
	echo "e2e: capture dropped" >&2
	return 1
}

# Writes a screenshot to the file [1].
screenshot() {
	capturable || return 1
	if [ "$platform" = ios ]; then
		# idb's companion sometimes stops capturing; simctl takes the same
		# picture.
		idb screenshot --udid "$udid" "$1" >/dev/null 2>&1 ||
			xcrun simctl io "$udid" screenshot --type=png "$1" >/dev/null 2>&1
	else
		"$adb" -s "$serial" exec-out screencap -p >"$1" 2>/dev/null && kept "$1"
	fi
}

# Writes the accessibility tree to the file [1].
tree() {
	capturable || return 1
	if [ "$platform" = ios ]; then
		idb ui describe-all --udid "$udid" >"$1" 2>/dev/null
	else
		"$adb" -s "$serial" shell uiautomator dump /sdcard/vex-e2e.xml >/dev/null 2>&1 &&
			"$adb" -s "$serial" exec-out cat /sdcard/vex-e2e.xml >"$1" 2>/dev/null && kept "$1"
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

# Sends the Android device's back key.
press_back() {
	focused || {
		echo "e2e: the app lost focus; no input sent" >&2
		return 1
	}
	"$adb" -s "$serial" shell input keyevent KEYCODE_BACK
}

# Moves the focus by keyboard: the D-pad's down key on Android, which
# leaves touch mode, or Tab on iOS, which moves it with Full Keyboard
# Access on.
key_focus() {
	if [ "$platform" = ios ]; then
		idb ui key --udid "$udid" 43
	else
		focused || {
			echo "e2e: the app lost focus; no input sent" >&2
			return 1
		}
		"$adb" -s "$serial" shell input keyevent KEYCODE_DPAD_DOWN
	fi
}

# Turns Full Keyboard Access on or off for the simulator, as [1] says, and
# starts the app again; Android needs no setting.
set_keyboard_access() {
	[ "$platform" = ios ] || return 0
	[ "$1" = on ] && on=YES || on=NO
	xcrun simctl spawn "$udid" defaults write com.apple.Accessibility FullKeyboardAccessEnabled -bool "$on" &&
		xcrun simctl launch --terminate-running-process "$udid" "$id" >/dev/null
}

# Starts the app again, without a touch, so on Android it starts out of
# touch mode when a key left the device so.
relaunch() {
	if [ "$platform" = ios ]; then
		xcrun simctl launch --terminate-running-process "$udid" "$id" >/dev/null
	else
		"$adb" -s "$serial" shell am force-stop "$id" &&
			"$adb" -s "$serial" shell am start -W -n "$id/.MainActivity" >/dev/null
	fi
}

# Puts an Android device back in touch mode, which a key sent by an
# earlier test leaves, with a tap on the status bar's middle.
touch_mode() {
	[ "$platform" = android ] || return 0
	focused || {
		echo "e2e: the app lost focus; no input sent" >&2
		return 1
	}
	w=$("$adb" -s "$serial" shell wm size | sed -n 's/.*: \([0-9]*\)x.*/\1/p' | tail -n 1)
	"$adb" -s "$serial" shell input tap "$((${w:-1080} / 2))" 4
}

# Drags from the point [1], [2] to [3], [4]: points on iOS, pixels on
# Android.
swipe_from() {
	if [ "$platform" = ios ]; then
		idb ui swipe --udid "$udid" --duration 0.3 "$1" "$2" "$3" "$4"
	else
		focused || {
			echo "e2e: the app lost focus; no input sent" >&2
			return 1
		}
		"$adb" -s "$serial" shell input swipe "$1" "$2" "$3" "$4" 300
	fi
}

# Prints the screen's width: points on iOS, pixels on Android.
screen_width() {
	if [ "$platform" = ios ]; then
		python3 -c 'import json, sys; print([e for e in json.load(open(sys.argv[1])) if e.get("type") == "Application"][0]["frame"]["width"])' "$work/tree"
	else
		"$adb" -s "$serial" shell wm size | sed -n 's/.*: \([0-9]*\)x.*/\1/p' | tail -n 1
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
		focused || {
			echo "e2e: the app lost focus; appearance not changed" >&2
			return 1
		}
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

# Writes a screenshot to the file [1] as fast as the platform takes one.
quick_shot() {
	capturable || return 1
	if [ "$platform" = ios ]; then
		xcrun simctl io "$udid" screenshot --type=png "$1" >/dev/null 2>&1
	else
		"$adb" -s "$serial" exec-out screencap -p >"$1" 2>/dev/null && kept "$1"
	fi
}

# Prints the frame of the element showing [1] as "left top right bottom"
# in screenshot pixels, the screenshot in the file [2] giving the scale.
frame_px() {
	a=$("$work/screen" find "$platform" "$work/tree" "$1" 0 0) || return 1
	b=$("$work/screen" find "$platform" "$work/tree" "$1" 1 1) || return 1
	per=1
	if [ "$platform" = ios ]; then
		px=$("$work/screen" diff "$2" "$2" | awk '{ print $1 }')
		per=$(echo "$px $(screen_width)" | awk '{ print $1 / $2 }')
	fi
	echo "$a $b $per" | awk '{ printf "%d %d %d %d", $1 * $5, $2 * $5, $3 * $5, $4 * $5 }'
}

# Turns Reduce Motion on for [1] = reduce, off for full, and starts the app
# again so it reads the setting.
set_motion() {
	if [ "$platform" = ios ]; then
		[ "$1" = reduce ] && on=YES || on=NO
		xcrun simctl spawn "$udid" defaults write com.apple.Accessibility ReduceMotionEnabled -bool "$on" &&
			xcrun simctl launch --terminate-running-process "$udid" "$id" >/dev/null
	else
		[ "$1" = reduce ] && scale=0 || scale=1
		for k in animator_duration_scale transition_animation_scale window_animation_scale; do
			"$adb" -s "$serial" shell settings put global "$k" "$scale" || return 1
		done
		"$adb" -s "$serial" shell am force-stop "$id" &&
			"$adb" -s "$serial" shell am start -W -n "$id/.MainActivity" >/dev/null
	fi
}

# Taps the element showing [2], then compares screenshots taken during its
# first 0.4 s with one taken after; succeeds when one shows the element
# showing [1] moved sideways out of its frame, or for [3] = still when none
# does.
watch_shake() {
	tree "$work/tree" || return 1
	at=$("$work/screen" find "$platform" "$work/tree" "$2" 0.5 0.5) || return 1
	tap_at $at || return 1
	for k in 1 2 3; do quick_shot "$work/shake-$k.png"; done
	sleep 1
	quick_shot "$work/shake-end.png"
	f=$(frame_px "$1" "$work/shake-end.png") || return 1
	moved=
	for k in 1 2 3; do
		d=$("$work/screen" diff "$work/shake-$k.png" "$work/shake-end.png") || return 1
		echo "$d $f" | awk '$2 != "none" {
			l = $2; t = $3; r = $2 + $4; b = $3 + $5
			# The row overlaps the frame vertically and passes its side.
			if (b > $7 && t < $9 && (l < $6 - 4 || r > $8 + 4)) exit 0
		} { exit 1 }' && moved=1
	done
	cp "$work/shake-1.png" "$shots/$name-$platform-shake.png"
	if [ "$3" = still ]; then [ -z "$moved" ]; else [ -n "$moved" ]; fi
}

# Takes two screenshots 0.45 s apart and prints how they differ within the
# element showing [1]: "none", or "one" when only a box-sized part does,
# or "more".
blink_diff() {
	tree "$work/tree" || return 1
	quick_shot "$work/blink-a.png"
	sleep 0.45
	quick_shot "$work/blink-b.png"
	f=$(frame_px "$1" "$work/blink-a.png") || return 1
	cp "$work/blink-a.png" "$shots/$name-$platform-blink-a.png"
	cp "$work/blink-b.png" "$shots/$name-$platform-blink-b.png"
	d=$("$work/screen" diff "$work/blink-a.png" "$work/blink-b.png") || return 1
	echo "$d $f" | awk '$2 == "none" { print "none"; exit }
	{
		l = $2; t = $3; r = $2 + $4; b = $3 + $5
		if (r <= $6 || l >= $8 || b <= $7 || t >= $9) { print "none"; exit }
		inside = l >= $6 && r <= $8 && t >= $7 && b <= $9
		print (inside && $4 * 3 <= $8 - $6) ? "one" : "more"
	}'
}

# Runs the step [1] with the argument [2], retrying it for up to 40
# seconds; prints why it failed.
step() {
	tries=0
	while :; do
		case "$1" in
		expect | tap | tapat)
			text=$2
			case "$1 $2" in
			"expect "*" selected")
				text=${2% selected}
				if tree "$work/tree" && "$work/screen" selected "$platform" "$work/tree" "$text"; then
					cp "$work/tree" "$shots/$name-$platform-tree.$ext"
					return 0
				fi
				why="\"$text\" isn't read as selected"
				tries=$((tries + 1))
				if [ "$tries" -ge 20 ]; then
					echo "$why" >&2
					return 1
				fi
				sleep 2
				continue
				;;
			esac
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
		back)
			if [ "$platform" = android ] && [ "$2" != up ]; then
				press_back && return 0
				return 1
			fi
			if tree "$work/tree" && at=$("$work/screen" up "$platform" "$work/tree"); then
				tap_at $at || return 1
				return 0
			fi
			why="no back button"
			;;
		swipe)
			way=${2%% *}
			text=${2#* }
			if tree "$work/tree" && at=$("$work/screen" find "$platform" "$work/tree" "$text" 0.5 0.5) &&
				wide=$(screen_width); then
				y=${at#* }
				from=$(echo "$wide" | awk '{ printf "%d", $1 * 0.9 }')
				to=$(echo "$wide" | awk '{ printf "%d", $1 * 0.1 }')
				[ "$way" = left ] || {
					t=$from
					from=$to
					to=$t
				}
				swipe_from "$from" "$y" "$to" "$y" && return 0
			fi
			why="no element shows \"$text\" to swipe at"
			;;
		type)
			type_text "$2" && return 0
			why="typing failed"
			;;
		appearance)
			set_appearance "$2" && return 0
			why="switching to $2 mode failed"
			;;
		absent)
			if tree "$work/tree" && ! "$work/screen" find "$platform" "$work/tree" "$2" >/dev/null; then
				return 0
			fi
			why="an element shows \"$2\""
			;;
		longpress)
			if tree "$work/tree" && at=$("$work/screen" find "$platform" "$work/tree" "$2" 0.5 0.5); then
				if [ "$platform" = ios ]; then
					idb ui tap --udid "$udid" --duration 1.0 $at && return 0
				else
					"$adb" -s "$serial" shell input swipe $at $at 1000 && return 0
				fi
			fi
			why="no element shows \"$2\" to press"
			;;
		clipboard)
			if [ "$platform" = ios ]; then
				printf '%s' "$2" | xcrun simctl pbcopy "$udid" && return 0
				why="setting the clipboard failed"
			else
				echo "e2e: the clipboard step runs on iOS only" >&2
				return 1
			fi
			;;
		motion)
			set_motion "$2" && wait_tree && return 0
			why="switching motion to $2 failed"
			;;
		keyfocus)
			key_focus && return 0
			why="the key wasn't sent"
			;;
		relaunch)
			relaunch && wait_tree && return 0
			why="starting the app again failed"
			;;
		keyboard)
			set_keyboard_access "$2" && wait_tree && return 0
			why="switching Full Keyboard Access $2 failed"
			;;
		blink | steady)
			got=$(blink_diff "$2") || got="no element"
			[ "$1" = blink ] && want=one || want=none
			[ "$got" = "$want" ] && return 0
			why="\"$2\" changed $got between two screenshots, not $want"
			;;
		shake | still)
			field=${2%% after *}
			button=${2#* after }
			watch_shake "$field" "$button" "$1" && return 0
			why="\"$field\" didn't $([ "$1" = shake ] && echo move || echo "stay still") after \"$button\""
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
			spec="$dir/$2"
			[ -f "$spec-$platform" ] && spec="$spec-$platform"
			if screenshot "$shot" && "$work/screen" pixels "$shot" "$spec" >"$work/pixels.log" 2>&1; then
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
			# The tree the step last read, as -tree holds the last match.
			[ ! -f "$work/tree" ] || cp "$work/tree" "$shots/$name-$platform-tree-failed.$ext"
			return 1
		fi
		sleep 2
	done
}

# Runs the test's steps on [$platform].
run_steps() {
	checks=0
	wait_tree || return 1
	touch_mode || return 1
	steps="$dir/steps"
	[ ! -f "$dir/steps-$platform" ] || steps="$dir/steps-$platform"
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
		arg=
		[ $# -lt 2 ] || arg=$(echo "$line" | sed -E 's/^[[:space:]]*[a-z]+[[:space:]]+//; s/[[:space:]]+$//')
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
	# An app left with the same id could stay in front of the new one.
	"$adb" -s "$serial" uninstall "$id" >/dev/null 2>&1 || true
	[ -n "$apk" ] && "$adb" -s "$serial" install -r -t "$apk" >/dev/null || {
		echo "e2e: installing ${apk:-the APK} failed" >&2
		return 1
	}
	[ -z "$port" ] || "$adb" -s "$serial" reverse "tcp:$port" "tcp:$port" >/dev/null
	"$adb" -s "$serial" shell cmd statusbar collapse >/dev/null 2>&1 || true
	"$adb" -s "$serial" shell am start -W -n "$id/.MainActivity" >/dev/null
	status=0
	run_steps || status=1
	# Touch mode again before the app goes, so the next one starts in it.
	touch_mode >/dev/null 2>&1 || true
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
	app="$work/apps/e2e_$name"
	(cd "$work/apps" && "$vex" new --app "e2e_$name" --id "org.vexlang.e2e.$name" >/dev/null)
	cp "$dir/home.vx" "$app/lib/screens/home.vx"
	[ ! -d "$dir/assets" ] || cp -R "$dir/assets/." "$app/assets/"
	[ ! -f "$dir/package.toml" ] || cat "$dir/package.toml" >>"$app/package.toml"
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
	if [ -n "$ios" ]; then
		echo " ios"
		run_ios || failed="$failed $name-ios"
	fi
	if [ -n "$android" ]; then
		echo " android"
		run_android || failed="$failed $name-android"
	fi
	if [ -n "$server" ]; then
		kill "$server" 2>/dev/null || true
		server=
	fi
done

if [ -f "$work/invalid" ]; then
	printf '\nInvalid: another window took the foreground; its screen was not captured. Run again.\nFailed or stopped:%s\n' "$failed" >&2
	exit 3
fi
if [ -n "$failed" ]; then
	printf '\nFailed:%s\nScreenshots: %s\n' "$failed" "$shots" >&2
	exit 1
fi
printf '\nThe end-to-end tests passed. Screenshots: %s\n' "$shots"
