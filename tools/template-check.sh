#!/bin/sh
# Checks the app template: creates an app from it with tools/create-app.sh,
# checks the app's formatting, runs its tests and integration tests, builds
# its Xcode project for the iOS simulator in Debug and Release, checks that a
# .vx edit reaches the app in both, and checks that git sees no build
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
perl -pi -e 's/"TAPS"/"EDITED TAPS"/' lib/screens/home.vx
if xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Debug \
	-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath build/ios build >"$out/xcodebuild2.log" 2>&1 &&
	strings build/ios/Build/Products/Debug-iphonesimulator/Runner.app/Runner | grep -q 'EDITED TAPS'; then
	echo "the rebuilt app has the edited text"
else
	echo "template-check: the incremental build didn't relink the edited code" >&2
	failed="$failed relink"
fi
git checkout -q -- lib/screens/home.vx 2>/dev/null || perl -pi -e 's/"EDITED TAPS"/"TAPS"/' lib/screens/home.vx

# Release links the Vex code as App.framework, which the Embed Vex phase
# copies into the app. Switching from Debug changes the link flags, so the
# first build may stop and ask for another. The simulator build is arm64
# only: vex can't yet join architectures for the framework.
release() {
	xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Release \
		-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ARCHS=arm64 \
		-derivedDataPath build/ios build >"$out/$1.log" 2>&1 ||
		{ grep -q 'build again' "$out/$1.log" &&
			xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Release \
				-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ARCHS=arm64 \
				-derivedDataPath build/ios build >"$out/$1.log" 2>&1; }
}
app=build/ios/Build/Products/Release-iphonesimulator/Runner.app
step "release build embeds App.framework"
if release xcodebuild-release && otool -L "$app/Runner" | grep -q '@rpath/App.framework/App' &&
	codesign -v --deep "$app"; then
	grep -E ': (warning|error):' "$out/xcodebuild-release.log" | sort -u || true
	echo "built and signed Runner.app with App.framework"
else
	grep -E ': error:|^error:' "$out/xcodebuild-release.log" | sort -u >&2 || tail -n 30 "$out/xcodebuild-release.log" >&2
	failed="$failed release"
fi

step "a .vx edit replaces App.framework"
perl -pi -e 's/"TAPS"/"RELEASE TAPS"/' lib/screens/home.vx
if xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Release \
	-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ARCHS=arm64 \
	-derivedDataPath build/ios build >"$out/xcodebuild-release2.log" 2>&1 &&
	strings "$app/Frameworks/App.framework/App" | grep -q 'RELEASE TAPS' &&
	codesign -v --deep "$app"; then
	echo "the rebuilt framework has the edited text"
else
	echo "template-check: the incremental build didn't replace App.framework" >&2
	failed="$failed embed"
fi
git checkout -q -- lib/screens/home.vx 2>/dev/null || perl -pi -e 's/"RELEASE TAPS"/"TAPS"/' lib/screens/home.vx

step "git ignores generated files"
untracked=$(git status --porcelain --untracked-files=all | sed 's/^?? //')
leaked=$(echo "$untracked" | grep -E '^(build/|ios/Vex/(Generated\.xcconfig|lib.*\.a|.*\.h|App\.framework/)|android/vex\.properties)|xcuserdata|DerivedData' || true)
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
