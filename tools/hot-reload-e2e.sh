#!/bin/sh
# Checks the developer loop of a fresh app on an iOS simulator: makes an app
# with vex new --app, starts vex run, taps the counter to 3 (idb), edits a
# Text and sends r to vex run's input. The new text must show within 2
# seconds of the edit with the count still 3; then a second edit and R must
# show it with the count back at 0. Timings are written to
# build/hot-reload/timings.txt.
#
# It runs only on the simulator named "vex-temp" (VEXUI_SIMULATOR names
# another by UDID), through idb, and uninstalls the app at the end.
#
# Usage: tools/hot-reload-e2e.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
PATH="$PATH:$HOME/.local/bin"
command -v idb >/dev/null && command -v idb_companion >/dev/null || {
	echo "hot-reload-e2e: needs idb and idb_companion" >&2
	exit 1
}
udid=${VEXUI_SIMULATOR:-$(xcrun simctl list devices | sed -n 's/.*vex-temp (\([0-9A-F-]*\)).*/\1/p' | head -n 1)}
[ -n "$udid" ] || {
	echo "hot-reload-e2e: no simulator named vex-temp" >&2
	exit 1
}
xcrun simctl bootstatus "$udid" -b >/dev/null

# shellcheck source=tools/simulator-lock.sh
. "$root/tools/simulator-lock.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/vex-reload.XXXXXX")
out="$root/build/hot-reload"
mkdir -p "$out"
id="org.vexlang.e2e.reload$(od -An -N3 -tu4 /dev/urandom | tr -d ' ')"
pid=
cleanup() {
	exec 3>&- 2>/dev/null || true
	[ -n "$pid" ] && kill "$pid" 2>/dev/null
	xcrun simctl uninstall "$udid" "$id" 2>/dev/null || true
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
(cd "$work" && "$vex" new --app reload_app --id "$id" >/dev/null)
app="$work/reload_app"
home="$app/lib/screens/home.vx"

now() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }

# Reads the tree into $work/tree and prints the centre of the element
# showing [1]; fails when none does.
find_at() {
	idb ui describe-all --udid "$udid" >"$work/tree" 2>/dev/null &&
		"$work/screen" find ios "$work/tree" "$1" 0.5 0.5
}

# Waits up to [2] seconds for an element showing [1].
await_text() {
	i=0
	until find_at "$1" >/dev/null; do
		i=$((i + 1))
		[ "$i" -lt "$(($2 * 4))" ] || return 1
		sleep 0.25
	done
}

# Waits up to [2] seconds for a line matching [1] in the run's output.
await_log() {
	i=0
	until grep -Eq -- "$1" "$out/run.jsonl" 2>/dev/null; do
		kill -0 "$pid" 2>/dev/null || return 1
		i=$((i + 1))
		[ "$i" -lt "$2" ] || return 1
		sleep 1
	done
}

failed=
fail() {
	printf 'FAIL  %s\n' "$*"
	failed="$failed
  $*"
}
: >"$out/timings.txt"

lock_simulator "$udid"
mkfifo "$work/commands"
echo "== run"
"$vex" run --device "$udid" --json "$app" <"$work/commands" >"$out/run.jsonl" 2>"$out/run.err" &
pid=$!
exec 3>"$work/commands"
await_log '"event":"launched"' 900 || {
	tail -n 20 "$out/run.err" "$out/run.jsonl" >&2
	echo "hot-reload-e2e: the app never launched" >&2
	exit 1
}
await_text TAPS 60 || fail "the first screen never showed"

for n in 1 2 3; do
	at=$(find_at "+") && idb ui tap --udid "$udid" --duration 0.1 $at
	sleep 0.5
done
await_text 3 10 || fail "the count didn't reach 3"
idb screenshot --udid "$udid" "$out/before.png" >/dev/null 2>&1 || true

# Edits the text [1] to [2], sends the key [3] and prints the milliseconds
# until [2] shows; fails when it never does within 30 seconds.
edit_and_send() {
	sed -i '' "s/\"$1\"/\"$2\"/" "$home"
	t0=$(now)
	echo "$3" >&3
	until find_at "$2" >/dev/null; do
		[ "$(($(now) - t0))" -lt 30000 ] || return 1
	done
	echo "$(($(now) - t0))"
}

echo "== reload (r)"
if ms=$(edit_and_send TAPS RELOADED r); then
	echo "reload: new text after $ms ms"
	echo "reload text ms $ms" >>"$out/timings.txt"
	[ "$ms" -le 2000 ] || fail "reload took $ms ms, the bar is 2000"
	await_log '"event":"reloaded".*"kind":"reload"' 10 || fail "no reloaded event"
	find_at 3 >/dev/null || fail "reload lost the count (state not kept)"
	idb screenshot --udid "$udid" "$out/after-reload.png" >/dev/null 2>&1 || true
else
	fail "the reloaded text never showed"
	echo "reload text ms never" >>"$out/timings.txt"
fi
sed -n 's/.*"event":"reloaded".*"kind":"reload".*"total":\([0-9]*\).*/reload tool total ms \1/p' "$out/run.jsonl" | tail -n 1 >>"$out/timings.txt"

echo "== restart (R)"
if ms=$(edit_and_send RELOADED RESTARTED R); then
	echo "restart: new text after $ms ms"
	echo "restart text ms $ms" >>"$out/timings.txt"
	find_at 0 >/dev/null && ! find_at 3 >/dev/null || fail "restart didn't reset the count"
	idb screenshot --udid "$udid" "$out/after-restart.png" >/dev/null 2>&1 || true
else
	fail "the restarted text never showed"
	echo "restart text ms never" >>"$out/timings.txt"
fi
sed -n 's/.*"event":"reloaded".*"kind":"restart".*"total":\([0-9]*\).*/restart tool total ms \1/p' "$out/run.jsonl" | tail -n 1 >>"$out/timings.txt"

echo "== warm reload (r)"
at=$(find_at "+") && idb ui tap --udid "$udid" --duration 0.1 $at
sleep 0.5
if ms=$(edit_and_send RESTARTED WARM r); then
	echo "warm reload: new text after $ms ms"
	echo "warm reload text ms $ms" >>"$out/timings.txt"
	[ "$ms" -le 2000 ] || fail "warm reload took $ms ms, the bar is 2000"
	find_at 1 >/dev/null || fail "warm reload lost the count"
else
	fail "the warm reload's text never showed"
fi

echo q >&3
await_log '"event":"exited"' 30 || true
pid=
cat "$out/timings.txt"
if [ -n "$failed" ]; then
	printf '\nFailed:%s\nOutput: %s\n' "$failed" "$out" >&2
	exit 1
fi
printf '\nThe developer loop passed. Output: %s\n' "$out"
