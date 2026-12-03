#!/bin/sh
# Checks the app template: creates an app from it with tools/create-app.sh,
# checks the app's formatting, runs its tests and integration tests, builds
# its Xcode project for the iOS simulator, checks that a .vx edit relinks the
# app, and checks that git sees no build
# outputs or machine-specific files. Needs a Mac with Xcode; installs and runs nothing
# on a simulator.
#
# Usage: tools/template-check.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
vex="$root/tools/vex.sh"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
app="$out/template_check"
failed=
step() { printf '\n== %s\n' "$*"; }

step create
"$root/tools/create-app.sh" "$app" --id com.example.templatecheck >/dev/null

cd "$app"
step format
# shellcheck disable=SC2046
"$vex" fmt --check $(find lib test integration_test -name '*.vx') || failed="$failed format"

step test
"$vex" test ./... || failed="$failed test"

# vex test runs integration_test/ on this computer until the device runner
# exists (U-309).
step "integration test"
"$vex" test integration_test || failed="$failed integration"

step "xcodebuild (iOS simulator)"
if xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Debug \
	-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath build/ios build >"$out/xcodebuild.log" 2>&1; then
	grep -E ': (warning|error):' "$out/xcodebuild.log" | sort -u || true
	echo "built ios/Runner.xcodeproj"
else
	grep -E ': error:|^error:' "$out/xcodebuild.log" | sort -u >&2 || tail -n 30 "$out/xcodebuild.log" >&2
	failed="$failed xcodebuild"
fi

# A .vx edit must reach the app: build again in the same derived data after
# changing a string, and look for it in the linked binary.
step "a .vx edit relinks the app"
perl -pi -e 's/"Count: /"Edited count: /' lib/screens/home.vx
if xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Debug \
	-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath build/ios build >"$out/xcodebuild2.log" 2>&1 &&
	strings build/ios/Build/Products/Debug-iphonesimulator/Runner.app/Runner | grep -q 'Edited count: '; then
	echo "the rebuilt app has the edited text"
else
	echo "template-check: the incremental build didn't relink the edited code" >&2
	failed="$failed relink"
fi
git checkout -q -- lib/screens/home.vx 2>/dev/null || perl -pi -e 's/"Edited count: /"Count: /' lib/screens/home.vx

step "git ignores generated files"
untracked=$(git status --porcelain --untracked-files=all | sed 's/^?? //')
leaked=$(echo "$untracked" | grep -E '^(build/|ios/Vex/(Generated\.xcconfig|lib.*\.a|.*\.h)|android/vex\.properties)|xcuserdata|DerivedData' || true)
if [ -n "$leaked" ]; then
	echo "template-check: git would commit generated files:" >&2
	echo "$leaked" >&2
	failed="$failed gitignore"
else
	echo "$(echo "$untracked" | wc -l | tr -d ' ') files to commit, none generated"
fi

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nThe app template checks passed.\n'
