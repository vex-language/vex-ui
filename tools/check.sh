#!/bin/sh
# Runs every check a change must pass: formatting, the generated ops.vx, the
# tests of each module folder, and the C runtime's tests with sanitizers.
#
# Usage: tools/check.sh [--sanitize]
#   --sanitize  also run the Vex tests with the address and undefined
#               behaviour sanitizers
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

step "ops.vx up to date"
if [ -f "$pkg/runtime/ops.def" ]; then
	tools/opsgen.sh | cmp -s - "$pkg/lib/src/render/ops.vx" || {
		echo "$pkg/lib/src/render/ops.vx differs from $pkg/runtime/ops.def: run tools/opsgen.sh > $pkg/lib/src/render/ops.vx" >&2
		failed="$failed opsgen"
	}
fi

# Each folder with tests is a module, such as packages/ui/lib/src/core or
# packages/ui/lib/testing, and is tested on its own; folders under examples/
# are projects of their own and are tested by their own checks.
dirs=$(printf '%s\n' "$files" | grep '_test\.vx$' | grep -v '^examples/' | xargs -n1 dirname | sort -u)
for dir in $dirs; do
	step "test $dir"
	"$vex" test "$dir" || failed="$failed test:$dir"
	if [ -n "$sanitize" ]; then
		step "test $dir (sanitizers)"
		"$vex" test "$dir" --sanitize=address,undefined || failed="$failed sanitize:$dir"
	fi
done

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
