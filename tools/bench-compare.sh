#!/bin/sh
# Compares results of tools/bench.sh --json with the stored baseline, and
# exits with status 1 when a benchmark regressed beyond the tolerances.
#
# Usage: tools/bench-compare.sh [--baseline file] [--time-factor x]
#                               [--alloc-tolerance fraction] results.jsonl
#   --baseline         the results to compare with (default
#                      packages/ui/bench/baseline.jsonl)
#   --time-factor      how many times slower a median may get (default 2)
#   --alloc-tolerance  the fraction by which allocations may grow (default
#                      0.01)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
baseline="$root/packages/ui/bench/baseline.jsonl"
opts=
results=
while [ $# -gt 0 ]; do
	case "$1" in
	--baseline) baseline=$2; shift 2 ;;
	--time-factor | --alloc-tolerance) opts="$opts $1 $2"; shift 2 ;;
	*) results=$1; shift ;;
	esac
done
[ -n "$results" ] || { sed -n '5,11s/^# \{0,1\}//p' "$0" >&2; exit 2; }
# Absolute paths, since the program runs from the repository's root.
case "$baseline" in /*) ;; *) baseline="$PWD/$baseline" ;; esac
case "$results" in /*) ;; *) results="$PWD/$results" ;; esac
cd "$root"
# shellcheck disable=SC2086
exec "$root/tools/vex.sh" run tools/bench_compare.vx -- $opts "$baseline" "$results"
