#!/bin/sh
# Checks hot restart on an iOS simulator: a fresh vex new --app app is run
# with --json, a restart is sent the moment it reports launched, then more
# one after another. Each must swap the code in the same process in under
# 10 s; the median and the slowest are printed. With --launches N it
# instead starts the app N times and sends one restart right after each
# launch, counting the restarts the app never answered, which is how a
# checkout from before launch ids shows the miss.
#
# It runs on the simulator named "vex-temp", or VEXUI_SIMULATOR, through a
# copy of the toolchain with VEXUI_EXTENSION_ROOT (this checkout by
# default) installed as its ui extension.
#
# Usage: tools/restart-check.sh [--restarts N | --launches N]
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
ext=${VEXUI_EXTENSION_ROOT:-$root}
restarts=20
launches=
case "${1:-}" in
--restarts) restarts=$2 ;;
--launches) launches=$2 ;;
"") ;;
*) echo "usage: tools/restart-check.sh [--restarts N | --launches N]" >&2; exit 2 ;;
esac

out=$(mktemp -d)
sdk="$out/sdk"
cp -R "$("$root/tools/vex.sh" --root)" "$sdk"
rm -rf "$sdk/extensions/ui"
"$ext/tools/install-extension.sh" "$sdk" >/dev/null
cli="$sdk/bin/vex"
appid="com.example.vexui.restart$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')"
app="$out/restart_check"
device=${VEXUI_SIMULATOR:-$(xcrun simctl list devices available | sed -n 's/^ *vex-temp (\([0-9A-F-]*\)).*/\1/p' | head -n 1)}
[ -n "$device" ] || { echo "restart-check: no simulator named vex-temp" >&2; exit 1; }

. "$root/tools/simulator-lock.sh"
cleanup() {
	set +e
	exec 3>&- 2>/dev/null
	for j in $(jobs -p); do kill -TERM -"$j" 2>/dev/null; done
	xcrun simctl uninstall "$device" "$appid" 2>/dev/null
	unlock_simulator
	rm -rf "$out"
}
trap cleanup EXIT
lock_simulator "$device"
(cd "$out" && "$cli" new --app restart_check --id "$appid" >/dev/null)
set -m

# Starts a run of the app reading commands from a new fifo, into
# $out/run-[1].jsonl, and waits up to 600 s for it to launch.
start() {
	log="$out/run-$1.jsonl"
	rm -f "$out/commands"
	mkfifo "$out/commands"
	"$cli" run --device "$device" --json "$app" <"$out/commands" >"$log" 2>"$out/run-$1.err" &
	pid=$!
	exec 3>"$out/commands"
	waited=0
	until grep -q '"event":"launched"' "$log" 2>/dev/null; do
		kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 6000 ] || return 1
		sleep 0.1
		waited=$((waited + 1))
	done
}

# Sends restart [1] and waits up to 60 s for its answer, printed as
# "<id> <total ms> <same process: yes|no> <fallback>".
restart() {
	echo "{\"command\":\"restart\",\"id\":$1}" >&3
	waited=0
	until grep -Eq "\"event\":\"(reloaded|reloadFailed)\",\"id\":$1," "$log"; do
		kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 600 ] || { echo "$1 none no no-answer"; return; }
		sleep 0.1
		waited=$((waited + 1))
	done
	line=$(grep -E "\"event\":\"(reloaded|reloadFailed)\",\"id\":$1," "$log")
	total=$(printf '%s' "$line" | sed -n 's/.*"total":\([0-9]*\).*/\1/p')
	fallback=$(printf '%s' "$line" | sed -n 's/.*"fallback":"\([^"]*\)".*/\1/p')
	same=no
	printf '%s' "$line" | grep -q "\"swap\":" && [ -z "$fallback" ] && same=yes
	echo "$1 ${total:-none} $same ${fallback:--}"
}

# Stops the run started last and waits for it to end.
stop() {
	echo '{"command":"stop"}' >&3 2>/dev/null || true
	exec 3>&-
	waited=0
	while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 30 ]; do
		sleep 1
		waited=$((waited + 1))
	done
	kill -0 "$pid" 2>/dev/null && kill -KILL -"$pid" 2>/dev/null
	status=0
	wait "$pid" || status=$?
}

if [ -n "$launches" ]; then
	missed=0
	for n in $(seq 1 "$launches"); do
		start "$n" || { echo "launch $n: the run didn't launch"; tail -n 20 "$out/run-$n.err"; exit 1; }
		r=$(restart 1)
		echo "launch $n: restart $r"
		case "$r" in *"didn't answer"* | *no-answer*) missed=$((missed + 1)) ;; esac
		stop
		echo "launch $n: run exited $status"
	done
	echo "missed $missed of $launches restarts sent right after launch"
	exit 0
fi

start 1 || { echo "the run didn't launch"; tail -n 20 "$out/run-1.err"; exit 1; }
failed=0
: >"$out/totals"
for id in $(seq 1 "$restarts"); do
	r=$(restart "$id")
	echo "restart $r"
	set -- $r
	if [ "$3" = yes ] && [ "$2" != none ] && [ "$2" -lt 10000 ]; then
		echo "$2" >>"$out/totals"
	else
		failed=$((failed + 1))
	fi
done
stop
grep -v '"event":"log"' "$out/run-1.jsonl"
echo "run exited $status"
n=$(wc -l <"$out/totals" | tr -d ' ')
if [ "$n" -gt 0 ]; then
	median=$(sort -n "$out/totals" | sed -n "$(((n + 1) / 2))p")
	max=$(sort -n "$out/totals" | tail -n 1)
	echo "answered $n of $restarts in the same process under 10 s; median $median ms, max $max ms"
fi
[ "$failed" -eq 0 ] && [ "$status" -eq 0 ] || { echo "FAIL: $failed restarts missed, slow or relaunched" >&2; exit 1; }
echo "All restarts swapped in the same process."
