#!/bin/sh
# Checks that every app command, run with --json through vex with this
# checkout as its ui extension, ends a failure with exactly one error
# event, holding a message, the exit status as its code and "ui" as its
# source, and then exits with that status; and that a run's status follows
# how its app ended. Needs no device: the commands fail before they would
# reach one, and the apps run on the headless device.
#
# Usage: tools/cli-errors-check.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
sdk="$out/sdk"
cp -R "$("$root/tools/vex.sh" --root)" "$sdk"
rm -rf "$sdk/extensions/ui"
"$root/tools/install-extension.sh" "$sdk" >/dev/null
cli="$sdk/bin/vex"
app="$out/app"
cp -R "$root/packages/ui/tools/cli/test/fixtures/app" "$app"

failed=
n=0

# Checks the output in $out/<n>.jsonl of a command that exited with
# [status]: one error event, matching it, and nothing after it but the
# exited event.
expect_error() {
	name=$1
	status=$2
	file="$out/$n.jsonl"
	errors=$(grep -c '"event":"error"' "$file" || true)
	line=$(grep '"event":"error"' "$file" | head -n 1)
	after=$(sed -n '/"event":"error"/,$p' "$file" | sed 1d | grep -v '"event":"exited"' || true)
	if [ "$status" -ne 0 ] && [ "$errors" -eq 1 ] && [ -z "$after" ] &&
		printf '%s' "$line" | grep -Eq "^\{\"event\":\"error\",\"message\":\"[^\"]+.*\"code\":$status,\"source\":\"ui\"[,}]"; then
		printf 'ok    %s: exit %s, %s\n' "$name" "$status" "$line"
	else
		printf 'FAIL  %s: exit %s, %s error events\n' "$name" "$status" "$errors"
		cat "$file" "$out/$n.err"
		failed="$failed
  $name"
	fi
}

# Runs vex with the arguments after [1] in $app and checks its failure.
check() {
	name=$1
	shift
	n=$((n + 1))
	status=0
	(cd "$app" && "$cli" "$@" >"$out/$n.jsonl" 2>"$out/$n.err") || status=$?
	expect_error "$name" "$status"
}

check "run on an unknown device" run --device no-such-device --json
check "run in an unknown mode" run --device headless --mode fast --json
check "run with an unknown flag" run --nope --json
check "test on an unknown device" test --device no-such-device --json
check "devices boots an unknown device" devices --boot no-such-device --json
check "build without a target" build --json
check "build for an unknown target" build --target pdp-11 --json
check "logs from an unknown device" logs --device no-such-device --json

# Makes an app project in $out/prog<n> whose headless run, which runs its
# view tests, runs the test body [1].
headless_app() {
	n=$((n + 1))
	dir="$out/prog$n"
	mkdir "$dir"
	printf '[package]\nname = "prog%s"\nversion = "0.1.0"\n\n[app]\n' "$n" >"$dir/package.toml"
	printf '%s\n' "$1" >"$dir/prog_test.vx"
}

# Runs the test [2] as an app on the headless device and checks that the
# run exits with [3]: with one error event when it isn't 0, with none when
# it is.
app_ends() {
	name=$1
	headless_app "$2"
	status=0
	"$cli" run --device headless --json "$dir" >"$out/$n.jsonl" 2>"$out/$n.err" || status=$?
	if [ "$3" -ne 0 ]; then
		[ "$status" -eq "$3" ] || { printf 'FAIL  %s: exit %s, not %s\n' "$name" "$status" "$3"; failed="$failed
  $name"; }
		expect_error "$name" "$status"
	elif [ "$status" -eq 0 ] && ! grep -q '"event":"error"' "$out/$n.jsonl"; then
		printf 'ok    %s: exit 0, no error event\n' "$name"
	else
		printf 'FAIL  %s: exit %s\n' "$name" "$status"
		cat "$out/$n.jsonl" "$out/$n.err"
		failed="$failed
  $name"
	fi
}

# How the app ends decides the run's status: a signal no stop asked for
# gives 128 plus the signal, a crash report without one 1, and an app that
# exits on its own, whatever its code, 0.
app_ends "an app ended by SIGKILL" 'import "vex:process"

// Ends the process the headless run started, script(1) on macOS or vex
// test elsewhere, as a crash would.
test "killed" {
    let script = "p=$PPID; top=; while [ $p -gt 1 ]; do case $(ps -o command= -p $p) in */vex\\ test* | script\\ -q*) top=$p;; esac; p=$(($(ps -o ppid= -p $p))); done; kill -KILL $top; sleep 5"
    let _ = try? run(process.output(["sh", "-c", script]))
}' 137
app_ends "an app with a crash report" 'import "vex:os"

test "crash" {
    println("FATAL EXCEPTION: main")
    os.exit(1)
}' 1
app_ends "an app that exits with code 3" 'import "vex:os"

test "exit" {
    os.exit(3)
}' 0

# A run stopped with SIGINT, as Ctrl-C stops it, exits 0.
headless_app 'import "vex:time"

test "wait" {
    println("up")
    run(time.sleep(60000))
}'
set -m
"$cli" run --device headless --json "$dir" >"$out/$n.jsonl" 2>"$out/$n.err" &
job=$!
waited=0
until grep -q '"text":"up"' "$out/$n.jsonl" 2>/dev/null || [ "$waited" -ge 120 ]; do
	sleep 1
	waited=$((waited + 1))
done
kill -INT "$job" 2>/dev/null || true
status=0
wait "$job" || status=$?
set +m
if [ "$status" -eq 0 ] && grep -q '"stopped":true' "$out/$n.jsonl" && ! grep -q '"event":"error"' "$out/$n.jsonl"; then
	printf 'ok    a run stopped with SIGINT: exit 0, no error event\n'
else
	printf 'FAIL  a run stopped with SIGINT: exit %s\n' "$status"
	cat "$out/$n.jsonl" "$out/$n.err"
	failed="$failed
  SIGINT stop"
fi

# A program that dies without a word still ends with an error event.
n=$((n + 1))
status=0
set -m
"$cli" devices --watch --json >"$out/$n.jsonl" 2>"$out/$n.err" &
job=$!
waited=0
until grep -q '"protocol"' "$out/$n.jsonl" 2>/dev/null || [ "$waited" -ge 60 ]; do
	sleep 1
	waited=$((waited + 1))
done
pkill -KILL -g "$job" -f 'cli/build/vex-ui ' || true
wait "$job" || status=$?
set +m
expect_error "a killed program" "$status"

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nEvery failure ended with one error event.\n'
