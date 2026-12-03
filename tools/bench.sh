#!/bin/sh
# Runs the core benchmarks in packages/ui/bench.
#
# Usage: tools/bench.sh [--debug] [--json] [size...] [scenario]
#   --debug   build with -O0 and debug information, for a profiler
#   --json    print one line of JSON per benchmark and size, for
#             tools/bench-compare.sh, instead of the table
#   size      a list size to run, such as 1000 (default 100, 1000, 10000)
#   scenario  run only the scenarios whose names contain this text
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
debug=
if [ "${1:-}" = "--debug" ]; then
	debug=--debug
	shift
fi
cd "$root/packages/ui"
# shellcheck disable=SC2086
exec "$root/tools/vex.sh" run $debug bench/main.vx -- "$@"
