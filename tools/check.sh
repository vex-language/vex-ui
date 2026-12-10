#!/bin/sh
# Runs every check a change must pass: formatting, the files generated from
# ops.inc, its append-only rule, the tests of every module in debug and
# release builds, an app's [assets]
# reaching package:ui, a release build's lack of DevTools, the C runtime's
# tests with sanitizers, the Android host's plain Kotlin on the JVM and, on a
# Mac, a simulator compile of the iOS platform sources.
#
# Usage: tools/check.sh [--sanitize]
#   --sanitize  also run the debug build's Vex tests with the address and
#               undefined behaviour sanitizers
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/heavy-lock.sh"
heavy_lock check "$@"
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

step "ops.vx, Ops.kt and ops_hash.h up to date"
if [ -f "$pkg/runtime/ops.inc" ]; then
	tools/opsgen.sh | cmp -s - "$pkg/lib/src/render/ops.vx" || {
		echo "$pkg/lib/src/render/ops.vx differs from $pkg/runtime/ops.inc: run tools/opsgen.sh > $pkg/lib/src/render/ops.vx" >&2
		failed="$failed opsgen"
	}
	kt="$pkg/platform/android/kotlin/org/vexlang/ui/Ops.kt"
	tools/opsgen.sh --kotlin | cmp -s - "$kt" || {
		echo "$kt differs from $pkg/runtime/ops.inc: run tools/opsgen.sh --kotlin > $kt" >&2
		failed="$failed opsgen"
	}
	tools/opsgen.sh --c | cmp -s - "$pkg/runtime/ops_hash.h" || {
		echo "$pkg/runtime/ops_hash.h differs from $pkg/runtime/ops.inc: run tools/opsgen.sh --c > $pkg/runtime/ops_hash.h" >&2
		failed="$failed opsgen"
	}

	step "ops.inc appends to the released table"
	tools/opscheck.sh || failed="$failed opscheck"
	tools/opscheck-test.sh || failed="$failed opscheck-test"
fi

# vex reuses a cached C object while its source and the package's .h and
# .inc files are unchanged, so a file included under any other name could
# leave stale objects behind after an update.
step "C includes hashed"
stray=$(git ls-files "$pkg/runtime" "$pkg/platform" "$pkg/lib" | grep -E '\.(c|m)$' | grep -v '/tests/' |
	xargs grep -nE '^#(include|import) "' | grep -vE '\.(h|inc)"' || true)
if [ -n "$stray" ]; then
	echo "$stray" >&2
	echo "include only .h or .inc files from package C code" >&2
	failed="$failed includes"
fi

# Type checks of the package's library, tests and benchmarks, which no test
# builds.
step check
"$vex" check $pkg || failed="$failed check"
"$vex" check tools/bench_compare.vx || failed="$failed check"

# The iOS sources and hosts of package.toml's [c.ios], compiled for the
# simulator with the section's flags, as an app's debug and release builds
# compile them, so a broken include fails here and not only in app builds.
# A release app links the hosts apart from the program's library, which
# exports only the names in exports, so every runtime function a host calls
# must be there. Skipped without the iOS simulator SDK.
if xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1; then
	step "iOS platform C compiles"
	# Prints the strings of the list <key> in package.toml's [c.ios].
	ios_list() {
		awk -v key="$1" '
			/^\[/ { in_ios = ($0 == "[c.ios]") }
			in_ios && $1 == key { sub(/^[^=]*= *\[/, ""); sub(/\] *$/, ""); gsub(/[",]/, " "); print }
		' "$pkg/package.toml"
	}
	ios_flags=$(ios_list flags)
	ios_min=$(sed -n 's/^ios *= *"\(.*\)"$/\1/p' "$pkg/package.toml")
	ios_out=$(mktemp -d)
	for f in $(ios_list sources) $(ios_list host); do
		lang=
		case "$f" in *.m) lang="-x objective-c -fobjc-arc" ;; esac
		for debug in -DVEX_DEBUG=1 ""; do
			# shellcheck disable=SC2086
			xcrun --sdk iphonesimulator clang -target "arm64-apple-ios$ios_min-simulator" \
				-std=gnu11 -fwrapv -pthread $lang $ios_flags $debug \
				-c "$pkg/$f" -o "$ios_out/obj.o" || {
				failed="$failed ios-compile"
				break
			}
			# A debug app links the whole archive, so only release counts.
			if [ -z "$debug" ]; then
				case " $(ios_list host) " in *" $f "*)
					nm -u "$ios_out/obj.o" >>"$ios_out/undefined"
					nm -gU "$ios_out/obj.o" | awk '{ print $3 }' >>"$ios_out/defined"
					;;
				esac
			fi
		done
	done
	touch "$ios_out/undefined" "$ios_out/defined"
	sort -u "$ios_out/defined" -o "$ios_out/defined"
	for sym in $(sort -u "$ios_out/undefined" | comm -23 - "$ios_out/defined" | sed -n 's/^_\(vxui_.*\)$/\1/p'); do
		case " $(ios_list exports) " in
		*" $sym "*) ;;
		*) echo "a host calls $sym, which [c.ios] exports in $pkg/package.toml lacks" >&2; failed="$failed ios-exports" ;;
		esac
	done
	rm -rf "$ios_out"
fi

# Vex tests: every project under the root, such as packages/ui and the
# examples, and in each every module with tests in test/ or beside it. The
# release pass runs the tests of the paths that debug builds stop at.
step "test"
"$root/tools/vex-test.sh" ./... || failed="$failed test"
if [ -n "$sanitize" ]; then
	step "test (sanitizers)"
	"$root/tools/vex-test.sh" ./... --sanitize=address,undefined || failed="$failed sanitize"
fi
step "test (release)"
"$root/tools/vex-test.sh" ./... --release || failed="$failed release"

# An app's [assets] tables, which package:ui owns, reach its tools through
# vex build --print-app-info.
step "an app's [assets] reaches package:ui"
app=$(mktemp -d)
cat >"$app/package.toml" <<EOF
[package]
name = "assets_check"
version = "0.1.0"

[dependencies]
ui = { path = "$root/$pkg" }

[assets]
images = ["images"]

[assets.fonts]
"Inter Bold" = { file = "fonts/inter.ttf", weight = 700 }
EOF
printf 'fn main() {}\n' >"$app/main.vx"
info=$("$vex" build --print-app-info --json "$app") || failed="$failed assets"
rm -rf "$app"
for want in '"assets":{"package":"ui","values":{"images":["images"]}}' \
	'"assets.fonts":{"package":"ui","values":{"Inter Bold":{"file":"fonts/inter.ttf","weight":700}}}'; do
	case $info in
	*"$want"*) ;;
	*)
		echo "print-app-info lacks $want: $info" >&2
		failed="$failed assets"
		;;
	esac
done

step "command line failures end with one error event"
tools/cli-errors-check.sh || failed="$failed cli-errors"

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

# The Android host's plain Kotlin, tested on the JVM with no device or
# Android SDK. Skipped without kotlinc.
android="$pkg/platform/android"
if command -v kotlinc >/dev/null 2>&1 && [ -d "$android/tests" ]; then
	step "android host on the JVM"
	jar=$(mktemp -d)/host-tests.jar
	if kotlinc -nowarn "$android/kotlin/org/vexlang/ui/Attachment.kt" "$android/kotlin/org/vexlang/ui/BarStyle.kt" "$android/kotlin/org/vexlang/ui/Clock.kt" "$android/kotlin/org/vexlang/ui/CodeModel.kt" "$android/kotlin/org/vexlang/ui/ListModel.kt" "$android/kotlin/org/vexlang/ui/ListLayout.kt" "$android/kotlin/org/vexlang/ui/ListQueue.kt" "$android/kotlin/org/vexlang/ui/Snap.kt" "$android/kotlin/org/vexlang/ui/StackModel.kt" "$android/kotlin/org/vexlang/ui/TestId.kt" "$android"/tests/*Test.kt -d "$jar" 2>/dev/null; then
		for t in "$android"/tests/*Test.kt; do
			kotlin -cp "$jar" "org.vexlang.ui.$(basename "$t" .kt)Kt" || failed="$failed kotlin:$(basename "$t" .kt)"
		done
	else
		failed="$failed kotlin"
	fi
	rm -rf "$(dirname "$jar")"
fi

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nAll checks passed.\n'
