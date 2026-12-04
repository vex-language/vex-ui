#!/bin/sh
# Runs every check a change must pass: formatting, the generated ops.vx, the
# tests of every module in debug and release builds, a release build's lack
# of DevTools, and the C runtime's tests with sanitizers.
#
# Usage: tools/check.sh [--sanitize]
#   --sanitize  also run the debug build's Vex tests with the address and
#               undefined behaviour sanitizers
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
vex="$root/tools/vex.sh"
pkg=packages/ui
sanitize=
[ "${1:-}" = "--sanitize" ] && sanitize=1

failed=
step() { printf '\n== %s\n' "$*"; }

files=$(git ls-files -co --exclude-standard '*.vx')

step format
if [ -n "$files" ]; then
	# shellcheck disable=SC2086
	"$vex" fmt --check $files || failed="$failed format"
fi

step "ops.vx and Ops.kt up to date"
if [ -f "$pkg/runtime/ops.def" ]; then
	tools/opsgen.sh | cmp -s - "$pkg/lib/src/render/ops.vx" || {
		echo "$pkg/lib/src/render/ops.vx differs from $pkg/runtime/ops.def: run tools/opsgen.sh > $pkg/lib/src/render/ops.vx" >&2
		failed="$failed opsgen"
	}
	kt="$pkg/platform/android/kotlin/org/vexlang/ui/Ops.kt"
	tools/opsgen.sh --kotlin | cmp -s - "$kt" || {
		echo "$kt differs from $pkg/runtime/ops.def: run tools/opsgen.sh --kotlin > $kt" >&2
		failed="$failed opsgen"
	}
fi

# Type checks of the package's library, tests and benchmarks, which no test
# builds.
step check
"$vex" check $pkg || failed="$failed check"
"$vex" check tools/bench_compare.vx || failed="$failed check"

# Vex tests: every project under the root, such as packages/ui and the
# examples, and in each every module with tests in test/ or beside it. The
# release pass runs the tests of the paths that debug builds stop at.
step "test"
"$vex" test ./... || failed="$failed test"
if [ -n "$sanitize" ]; then
	step "test (sanitizers)"
	"$vex" test ./... --sanitize=address,undefined || failed="$failed sanitize"
fi
step "test (release)"
"$vex" test ./... --release || failed="$failed release"

step "release has no DevTools"
tools/release-size-check.sh || failed="$failed release-size"

# C tests: each runtime/tests/*_test.c is a program built with the runtime's
# sources and run under the sanitizers.
rt="$pkg/runtime"
if [ -d "$rt/tests" ]; then
	cc=${CC:-clang}
	out=$(mktemp -d)
	trap 'rm -rf "$out"' EXIT
	for t in "$rt"/tests/*_test.c; do
		[ -e "$t" ] || continue
		step "c $t"
		name=$(basename "$t" .c)
		# shellcheck disable=SC2046
		if "$cc" -std=c11 -g -O1 -Wall -Wextra -Werror \
			-fsanitize=address,undefined -fno-omit-frame-pointer \
			-I"$rt" -o "$out/$name" "$t" $(ls "$rt"/*.c 2>/dev/null); then
			"$out/$name" || failed="$failed c:$name"
		else
			failed="$failed c:$name"
		fi
	done
fi

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nAll checks passed.\n'
