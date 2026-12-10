#!/bin/sh
# Checks that every app command, run with --json through vex with this
# checkout as its ui extension, ends a failure with exactly one error
# event, holding a message, the exit status as its code and "ui" as its
# source, and then exits with that status. Needs no device: each command
# fails before it would reach one.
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
