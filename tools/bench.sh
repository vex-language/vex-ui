#!/bin/sh
# Builds and runs the core benchmarks in packages/ui/bench.
#
# The benchmark's fixtures implement the package's sealed and internal
# interfaces, so its files are compiled into the root module of a copy of
# the package, which is then built as a program.
#
# Usage: tools/bench.sh [--debug] [--keep dir] [size...] [scenario]
#   --debug     build with -O0 and debug information, for a profiler
#   --keep dir  build in dir and keep the program there
#   size        a list size to run, such as 1000 (default 100, 1000, 10000)
#   scenario    run only the scenarios whose names contain this text
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
pkg="$root/packages/ui"
debug=
keep=
while [ $# -gt 0 ]; do
	case $1 in
	--debug) debug=--debug; shift ;;
	--keep) keep=$2; shift 2 ;;
	*) break ;;
	esac
done

if [ -n "$keep" ]; then
	work=$keep
	# Only remove what this script made, never the folder itself.
	mkdir -p "$work"
	rm -rf "${work:?}/ui" "${work:?}/bench"
else
	work=$(mktemp -d)
	trap 'rm -rf "$work"' EXIT
fi
mkdir -p "$work/ui"
cp -R "$pkg/package.toml" "$pkg/runtime" "$pkg/lib" "$work/ui/"
cp "$pkg"/bench/*.vx "$work/ui/lib/"
# shellcheck disable=SC2086
"$root/tools/vex.sh" build "$work/ui" -o "$work/bench" $debug >/dev/null
"$work/bench" "$@"
