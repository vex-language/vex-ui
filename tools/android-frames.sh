#!/bin/sh
# Runs the tap stress benchmark (P1 in docs/design/performance.md) on an
# Android phone: taps a button of an installed app at about 50 a second,
# after a fresh start each run, and reports its frames from
# `dumpsys gfxinfo ... framestats`. Exits 1 when a frame was over budget.
# With --fling it runs the list fling benchmark (P2) instead: flings down
# and up the app's first screen, a list, 400 ms apart.
#
# Usage: tools/android-frames.sh [options] <apk>
#   --runs n      runs of taps (default 5)
#   --taps n      taps per run (default 100)
#   --label text  the content description or text of the button (default +)
#   --out dir     keep each run's framestats and gfxinfo in dir
#   --keep        leave the app installed afterwards
#   --from dir    report on the files a run kept with --out, without a phone
#   --hz 60       run at 60 Hz, putting the refresh rate settings back after
#   --fling n     fling n times down, then n times up, instead of tapping
#
# The phone is the one adb sees, or ANDROID_SERIAL's; emulators are refused.
# The app's package comes from the APK, and its activity is
# <package>/.MainActivity, as in the app template. Nothing on the phone
# is changed but the app, which is uninstalled at the end, and with --hz
# the refresh rate settings, which are restored and read back on any exit.
# Input goes only to the app: before each fling, and every ten taps, the
# focused window is checked. Before a batch the app is started again when
# it lacks focus, as when the phone's owner has picked it up; a batch that
# loses focus stops the run with exit 3.
#
# A frame is over budget when it completed after its deadline. A frame
# completes when the display has let go of the buffer it draws into, so
# the time to hand the frame to the display is reported too. This is the
# quick check of section 1 of performance.md; FrameTimeline in a Perfetto
# trace is the gate.
set -eu

runs=5
taps=100
label=+
out=
keep=
from=
hz=
fling=
apk=
while [ $# -gt 0 ]; do
	case "$1" in
	--runs) runs=$2; shift 2 ;;
	--taps) taps=$2; shift 2 ;;
	--label) label=$2; shift 2 ;;
	--out) out=$2; shift 2 ;;
	--keep) keep=1; shift ;;
	--from) from=$2; shift 2 ;;
	--hz) hz=$2; shift 2 ;;
	--fling) fling=$2; shift 2 ;;
	-*) sed -n '9,19s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
	*) apk=$1; shift ;;
	esac
done
[ -z "$hz" ] || [ "$hz" = 60 ] || { echo "android-frames: --hz takes 60" >&2; exit 2; }
work=$(mktemp -d)
# Set to 1 by restore when a setting didn't come back, read by the trap.
# shellcheck disable=SC2034
status=0
rc=0

# Puts back the refresh rate settings saved in $work/rates, as
# `namespace key value` lines, deleting those that were unset, and reads
# them back. adb reads no input here, which is the file's.
restore() {
	[ -f "$work/rates" ] || return 0
	while read -r ns key value; do
		if [ "$value" = null ]; then
			adb shell settings delete "$ns" "$key" </dev/null >/dev/null
		else
			adb shell settings put "$ns" "$key" "$value" </dev/null
		fi
	done <"$work/rates"
	while read -r ns key value; do
		now=$(adb shell settings get "$ns" "$key" </dev/null | tr -d '\r')
		if [ "$now" = "$value" ]; then
			echo "restored $ns $key: $now"
		else
			echo "android-frames: $ns $key is $now, not $value as before" >&2
			status=1
		fi
	done <"$work/rates"
	rm -f "$work/rates"
}
trap 'rc=$?; restore; rm -rf "$work"; [ "$status" -eq 0 ] || rc=1; exit $rc' EXIT
trap 'exit 130' INT TERM HUP

if [ -n "$from" ]; then
	runs=$(find "$from" -name '*-framestats.txt' | wc -l | tr -d ' ')
	[ "$runs" -gt 0 ] || { echo "android-frames: no framestats in $from" >&2; exit 2; }
	cp "$from"/*-framestats.txt "$work/"
else
[ -n "$apk" ] && [ -f "$apk" ] || { sed -n '9,19s/^# \{0,1\}//p' "$0" >&2; exit 2; }

if [ -z "${ANDROID_SERIAL:-}" ]; then
	ANDROID_SERIAL=$(adb devices | awk 'NR > 1 && $2 == "device" { print $1 }')
	[ "$(echo "$ANDROID_SERIAL" | wc -w)" -eq 1 ] || {
		echo "android-frames: connect one phone, or set ANDROID_SERIAL" >&2
		exit 2
	}
fi
export ANDROID_SERIAL
case "$ANDROID_SERIAL" in emulator-*)
	echo "android-frames: $ANDROID_SERIAL is an emulator; frame times need a phone" >&2
	exit 2
	;;
esac

sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
aapt2=$(find "$sdk/build-tools" -name aapt2 2>/dev/null | sort -V | tail -1)
[ -n "$aapt2" ] || { echo "android-frames: no aapt2 under $sdk/build-tools" >&2; exit 2; }
pkg=$("$aapt2" dump packagename "$apk")
[ -n "$out" ] && mkdir -p "$out"
sh() { adb shell "$@"; }
# Run on the phone before input; leaves the shell with 3 unless the app has
# focus.
guard="dumpsys window | grep mCurrentFocus | grep -q ' $pkg/' || exit 3"
# Waits for the app to have focus: launches it again, then once more after
# ten minutes, and stops with 3 if it still hasn't.
focused() {
	for wait in 0 600; do
		sh "$guard" && return 0
		echo "android-frames: $pkg lost focus; no input sent, starting it again" >&2
		sleep "$wait"
		sh am start -W -n "$pkg/.MainActivity" >/dev/null
		sleep 2
	done
	sh "$guard" && return 0
	echo "android-frames: $pkg still lacks focus; stopping" >&2
	exit 3
}

if [ -n "$hz" ]; then
	# Saved before anything changes, so a failure part way restores all.
	for setting in system/peak_refresh_rate system/min_refresh_rate secure/refresh_rate_mode; do
		ns=${setting%/*}
		key=${setting#*/}
		echo "$ns $key $(sh settings get "$ns" "$key" | tr -d '\r')"
	done >"$work/rates.new"
	mv "$work/rates.new" "$work/rates"
	sed 's/^/saved /' "$work/rates"
	sh settings put system peak_refresh_rate 60.0
	sh settings put system min_refresh_rate 60.0
	sh settings put secure refresh_rate_mode 0
fi

adb install -r "$apk" >/dev/null
echo "device $(sh getprop ro.product.model | tr -d '\r') $(sh getprop ro.build.display.id | tr -d '\r'), $(sh dumpsys battery | tr -d '\r' | awk '/^  level:/ && !l { l = $2 } /^  status:/ && !s { s = $2 } END { print "battery " l "%, status " s }')"

for i in $(seq "$runs"); do
	sh am force-stop "$pkg"
	sleep 1
	sh am start -W -n "$pkg/.MainActivity" >/dev/null
	sleep 2
	focused
	if [ -z "${x:-}" ] && [ -z "$fling" ]; then
		sh uiautomator dump /data/local/tmp/frames-ui.xml >/dev/null
		sh cat /data/local/tmp/frames-ui.xml >"$work/ui.xml"
		sh rm -f /data/local/tmp/frames-ui.xml
		# The centre of the first node whose description or text is the label.
		# shellcheck disable=SC2046
		set -- $(tr '>' '\n' <"$work/ui.xml" | grep -F -e "content-desc=\"$label\"" -e "text=\"$label\"" | head -1 |
			sed 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/')
		[ $# -eq 4 ] || { echo "android-frames: no view reads \"$label\"" >&2; exit 1; }
		x=$((($1 + $3) / 2))
		y=$((($2 + $4) / 2))
	fi
	thermal=$(sh dumpsys thermalservice | awk '/Thermal Status:/ { print $3; exit }' | tr -d '\r')
	sh dumpsys gfxinfo "$pkg" reset >/dev/null
	# framestats keeps the last 120 frames, so it is read every 0.3 s.
	sh "rm -f /data/local/tmp/frames.txt; nohup sh -c 'echo \$\$ >/data/local/tmp/frames.pid; while :; do dumpsys gfxinfo $pkg framestats; sleep 0.3; done' </dev/null >/data/local/tmp/frames.txt 2>&1 &"
	sleep 0.5
	if [ -n "$fling" ]; then
		# A 50 ms swipe over 1,600 pixels is the fastest repeatable fling.
		sh "for k in \$(seq $fling); do $guard; input swipe 540 1900 540 300 50; sleep 0.4; done; for k in \$(seq $fling); do $guard; input swipe 540 300 540 1900 50; sleep 0.4; done" ||
			{ echo "android-frames: $pkg lost focus; input stopped" >&2; exit 3; }
	else
		sh "for k in \$(seq $taps); do [ \$((k % 10)) -ne 1 ] || { $guard; }; input tap $x $y; done" ||
			{ echo "android-frames: $pkg lost focus; input stopped" >&2; exit 3; }
	fi
	sleep 1
	sh 'kill $(cat /data/local/tmp/frames.pid); rm -f /data/local/tmp/frames.pid'
	sh cat /data/local/tmp/frames.txt >"$work/$i-framestats.txt"
	sh rm -f /data/local/tmp/frames.txt
	sh dumpsys gfxinfo "$pkg" >"$work/$i-gfxinfo.txt"
	[ -n "$out" ] && cp "$work/$i-framestats.txt" "$work/$i-gfxinfo.txt" "$out/"
	echo "run $i: thermal status ${thermal:-?}, $(grep -m1 'Janky frames:' "$work/$i-gfxinfo.txt" | tr -d '\r' | sed 's/^ *//')"
done
sh am force-stop "$pkg"
[ -n "$keep" ] || adb uninstall "$pkg" >/dev/null
fi

# Each frame once, by run and intended vsync, from the latest read: a frame
# still in flight when it was read has no completion time yet. The run's
# first frames, before the taps, are kept, as a user's first tap meets them
# too.
for i in $(seq "$runs"); do
	tr -d '\r' <"$work/$i-framestats.txt" | awk -F, -v run="$i" '
		/^Flags,/ { for (c = 1; c <= NF; c++) col[$c] = c; next }
		col["Flags"] && $1 ~ /^[0-9]+$/ && NF >= 20 {
			key = $col["IntendedVsync"]
			if (!(key in row)) order[++n] = key
			row[key] = run " " $col["Flags"] " " key " " $col["HandleInputStart"] " " $col["SyncQueued"] " " \
				$col["SyncStart"] " " $col["FrameCompleted"] " " $col["FrameDeadline"] " " \
				$col["SwapBuffersCompleted"] " " $col["FrameInterval"]
		}
		END {
			for (k = 1; k <= n; k++) {
				split(row[order[k]], f, " ")
				if (f[7] > f[3] && f[7] - f[3] < 1e9) print row[order[k]]
			}
		}'
done >"$work/frames"

unit=tap
if [ -n "$fling" ]; then
	taps=$((fling * 2))
	unit=fling
fi
awk -v runs="$runs" -v taps="$taps" -v unit="$unit" '
	function sort(a, n,   i, j, t) {
		for (i = 2; i <= n; i++) { t = a[i]; for (j = i - 1; j > 0 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
	}
	function pct(a, n, q,   k, f) {
		if (n == 0) return 0
		k = (n - 1) * q; f = int(k)
		return f + 1 < n ? a[f + 1] + (a[f + 2] - a[f + 1]) * (k - f) : a[n]
	}
	function line(name, a, n) {
		sort(a, n)
		printf "%-28s p50 %5.2f  p90 %5.2f  p99 %5.2f  max %5.2f ms\n", name, pct(a, n, .5), pct(a, n, .9), pct(a, n, .99), a[n]
	}
	# Flags other than 2 (a render thread animation) mark frames framestats
	# leaves out of its own counts.
	$2 != 0 && $2 != 2 { next }
	{
		n++
		total[n] = ($7 - $3) / 1e6
		ui[n] = ($5 - $4) / 1e6
		render[n] = ($7 - $6) / 1e6
		if ($2 == 2) rt++
		if ($7 > $8) over++
		budget[n] = ($8 - $3) / 1e6
		work[n] = ($9 - $3) / 1e6
		if ($9 - $3 > $10) slow++
	}
	END {
		sort(budget, n)
		printf "%d runs of %d %ss: %d frames, %.2f per %s, %d drawn by the render thread alone, budget %.2f ms\n", runs, taps, unit, n, n / (runs * taps), unit, rt, pct(budget, n, .5)
		printf "frames over budget: %d\n", over
		line("frame (vsync to completed)", total, n)
		line("UI thread (input to sync)", ui, n)
		line("render thread (sync to done)", render, n)
		printf "frames handed over after an interval: %d\n", slow
		line("work (vsync to handed over)", work, n)
		exit (over > 0)
	}' "$work/frames"
