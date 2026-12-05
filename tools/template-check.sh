#!/bin/sh
# Checks the app template: creates an app from it with tools/create-app.sh,
# checks the app's formatting, runs its tests and integration tests, builds
# its Xcode project for the iOS simulator in Debug and Release, checks that a
# .vx edit reaches the app in both, builds its Gradle project's debug APK
# when the Android SDK, an NDK and a vex that builds for Android are there
# (Gradle needs JDK 17 or later: JAVA_HOME, else the java on PATH) and
# checks that its release build brings no Material Components and only the
# AndroidX libraries on the allowlist and that its shrunk release APK keeps
# the drawables found by name,
# checks that git sees no build outputs or machine-specific files, and
# checks that the examples' ios/ folders match the template. Needs a Mac
# with Xcode; installs and runs nothing on a simulator or emulator.
#
# Usage: tools/template-check.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
vex="$root/tools/vex.sh"
out=$(mktemp -d)
trap 'chmod -R u+w "$out" 2>/dev/null; rm -rf "$out"' EXIT
app="$out/template_check"
failed=
step() { printf '\n== %s\n' "$*"; }

sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
android=
if "$vex" help build 2>&1 | grep -q android-arm64 && [ -n "$(ls "$sdk/ndk" 2>/dev/null)" ]; then
	android=1
fi

# Gradle needs JDK 17 or later; checked before any build, so an older JDK
# fails in seconds rather than after the iOS builds.
if [ -n "$android" ]; then
	java=java
	[ -n "${JAVA_HOME:-}" ] && java="$JAVA_HOME/bin/java"
	jdk=$("$java" -version 2>&1 | sed -n 's/.*version "\([^"]*\)".*/\1/p' | head -n 1)
	major=${jdk%%.*}
	[ "$major" = 1 ] && major=$(echo "$jdk" | cut -d . -f 2)
	if [ -z "$major" ] || [ "$major" -lt 17 ]; then
		echo "template-check: the Gradle step needs JDK 17 or later, and found ${jdk:-no JDK} at $java." >&2
		echo "Point JAVA_HOME at a JDK 17 or later: export JAVA_HOME=\$(/usr/libexec/java_home -v 17+)" >&2
		found=$(/usr/libexec/java_home -v 17+ 2>/dev/null || true)
		if [ -n "$found" ]; then
			echo "This machine has one at $found." >&2
		fi
		exit 1
	fi
fi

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
# first build may stop and ask for another.
release() {
	xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Release \
		-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
		-derivedDataPath build/ios build >"$out/$1.log" 2>&1 ||
		{ grep -q 'build again' "$out/$1.log" &&
			xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Release \
				-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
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
	-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath build/ios build >"$out/xcodebuild-release2.log" 2>&1 &&
	strings "$app/Frameworks/App.framework/App" | grep -q 'RELEASE TAPS' &&
	codesign -v --deep "$app"; then
	echo "the rebuilt framework has the edited text"
else
	echo "template-check: the incremental build didn't replace App.framework" >&2
	failed="$failed embed"
fi
git checkout -q -- lib/screens/home.vx 2>/dev/null || perl -pi -e 's/"RELEASE TAPS"/"TAPS"/' lib/screens/home.vx

# The wrapper jar and the distribution the template pins are the ones
# Gradle publishes.
step "Gradle wrapper checksums"
gradle=$(sed -n 's|^distributionUrl=.*/gradle-\(.*\)\.zip$|\1|p' android/gradle/wrapper/gradle-wrapper.properties)
pinned=$(sed -n 's/^distributionSha256Sum=//p' android/gradle/wrapper/gradle-wrapper.properties)
version=${gradle%-bin}
if ! jar=$(curl -fsSL "https://services.gradle.org/distributions/gradle-$version-wrapper.jar.sha256") ||
	! dist=$(curl -fsSL "https://services.gradle.org/distributions/gradle-$gradle.zip.sha256"); then
	echo "skipped: can't reach services.gradle.org"
elif [ "$gradle" != "$version-bin" ]; then
	echo "template-check: the wrapper isn't the bin distribution: $gradle" >&2
	failed="$failed wrapper"
elif [ "$(shasum -a 256 android/gradle/wrapper/gradle-wrapper.jar | cut -d ' ' -f 1)" != "$jar" ]; then
	echo "template-check: gradle-wrapper.jar isn't Gradle $version's" >&2
	failed="$failed wrapper"
elif [ "$pinned" != "$dist" ]; then
	echo "template-check: distributionSha256Sum isn't gradle-$gradle.zip's: $dist" >&2
	failed="$failed wrapper"
else
	echo "gradle-wrapper.jar and gradle-$gradle.zip match Gradle's checksums"
fi

# The debug APK holds libapp.so for each ABI and the host's classes. It is
# built against a read-only copy of package:ui, so a build that writes into
# the package fails.
step "gradle (Android debug APK)"
readonly_ui="$out/ui"
if ! "$vex" help build 2>&1 | grep -q android-arm64; then
	echo "skipped: this vex doesn't build for Android yet (V-400)"
elif [ -z "$(ls "$sdk/ndk" 2>/dev/null)" ]; then
	echo "skipped: no NDK in $sdk"
elif cp -R "$root/packages/ui" "$readonly_ui" && chmod -R a-w "$readonly_ui" &&
	perl -pi -e "s|^vex\.ui=.*|vex.ui=$readonly_ui|" android/vex.properties &&
	(cd android && ./gradlew -q assembleDebug) >"$out/gradle.log" 2>&1; then
	apk=build/android/app/outputs/apk/debug/app-debug.apk
	missing=
	for abi in arm64-v8a armeabi-v7a x86_64; do
		unzip -l "$apk" | grep -q "lib/$abi/libapp.so" || missing="$missing lib/$abi/libapp.so"
	done
	unzip -p "$apk" 'classes*.dex' | strings | grep -q 'Lorg/vexlang/ui/VexActivity;' || missing="$missing VexActivity"
	if [ -n "$missing" ]; then
		echo "template-check: the APK lacks$missing" >&2
		failed="$failed apk"
	else
		echo "built $apk"
	fi
else
	grep -E '^e: |error:|What went wrong' -A 5 "$out/gradle.log" >&2 || tail -n 30 "$out/gradle.log" >&2
	failed="$failed gradle"
fi

# The release build's libraries: no Material Components, and only the
# AndroidX artifacts the host needs (androidx.activity, androidx.core) and
# the ones they bring.
step "release dependencies"
androidx_allowed="activity:activity annotation:annotation annotation:annotation-experimental
annotation:annotation-jvm arch.core:core-common arch.core:core-runtime collection:collection
collection:collection-jvm compose.runtime:runtime-annotation compose.runtime:runtime-annotation-android
concurrent:concurrent-futures core:core core:core-ktx core:core-viewtree interpolator:interpolator
lifecycle:lifecycle-common lifecycle:lifecycle-livedata-core lifecycle:lifecycle-runtime
lifecycle:lifecycle-viewmodel lifecycle:lifecycle-viewmodel-savedstate navigationevent:navigationevent
navigationevent:navigationevent-android profileinstaller:profileinstaller savedstate:savedstate
startup:startup-runtime tracing:tracing versionedparcelable:versionedparcelable"
if [ ! -f "$out/gradle.log" ] || grep -q 'What went wrong' "$out/gradle.log"; then
	echo "skipped: no Gradle build"
elif (cd android && ./gradlew -q :app:dependencies --configuration releaseRuntimeClasspath) >"$out/deps.log" 2>&1; then
	artifacts=$(grep -oE -- '--- [A-Za-z0-9._-]+:[A-Za-z0-9._-]+' "$out/deps.log" | cut -c 5- | sort -u)
	stray=
	for a in $artifacts; do
		case "$a" in
		com.google.android.material:*) stray="$stray $a" ;;
		androidx.*) echo "$androidx_allowed" | tr ' ' '\n' | grep -qxF "${a#androidx.}" || stray="$stray $a" ;;
		esac
	done
	if [ -n "$stray" ]; then
		echo "template-check: the release build brings libraries outside the allowlist:$stray" >&2
		failed="$failed dependencies"
	else
		echo "$(echo "$artifacts" | wc -l | tr -d ' ') libraries, none outside the allowlist"
	fi
else
	tail -n 20 "$out/deps.log" >&2
	failed="$failed dependencies"
fi

# The release build shrinks code and resources. The backend finds images'
# drawables by name, so the shrunk APK must still hold the template's.
step "release APK keeps drawables found by name"
aapt2=$(ls -d "$sdk"/build-tools/*/aapt2 2>/dev/null | sort -V | tail -n 1)
if [ ! -f "$out/gradle.log" ] || grep -q 'What went wrong' "$out/gradle.log"; then
	echo "skipped: no Gradle build"
elif [ -z "$aapt2" ]; then
	echo "skipped: no aapt2 in $sdk/build-tools"
elif (cd android && ./gradlew -q assembleRelease -Pandroid.injected.build.abi=arm64-v8a) >"$out/release.log" 2>&1; then
	apk=$(find build/android/app -name 'app-release*.apk' | head -n 1)
	if "$aapt2" dump resources "$apk" | grep -q 'drawable/vexmark$'; then
		echo "built $apk ($(wc -c <"$apk" | tr -d ' ') bytes) with drawable/vexmark"
	else
		echo "template-check: the release APK lost drawable/vexmark to the resource shrinker" >&2
		failed="$failed shrink"
	fi
else
	grep -E '^e: |error:|What went wrong' -A 5 "$out/release.log" >&2 || tail -n 30 "$out/release.log" >&2
	failed="$failed release-apk"
fi

step "git ignores generated files"
untracked=$(git status --porcelain --untracked-files=all | sed 's/^?? //')
leaked=$(echo "$untracked" | grep -E '^(build/|ios/Vex/(Generated\.xcconfig|lib.*\.a|.*\.h|App\.framework/|Stubs/)|android/((vex|local)\.properties|gradlew|gradlew\.bat|gradle/wrapper/gradle-wrapper\.jar|\.gradle/|\.kotlin/))|xcuserdata|DerivedData' || true)
if [ -n "$leaked" ]; then
	echo "template-check: git would commit generated files:" >&2
	echo "$leaked" >&2
	failed="$failed gitignore"
else
	echo "$(echo "$untracked" | wc -l | tr -d ' ') files to commit, none generated"
fi

# The examples' committed ios/ folders are the template's, so a change to
# the template must reach them too. Xcode leaves an empty swiftpm folder
# in projects it has opened, which git doesn't see.
step "examples' ios/ match the template"
for example in "$root"/examples/*/ios; do
	dir=$(dirname "$example")
	name=$(basename "$dir")
	id=$(sed -n 's/.*PRODUCT_BUNDLE_IDENTIFIER = \(.*\);/\1/p' "$example/Runner.xcodeproj/project.pbxproj" | head -n 1)
	"$root/tools/create-app.sh" "$out/examples/$name" --name "$name" --id "$id" >/dev/null
	if diff -r -x Generated.xcconfig -x 'lib*.a' -x '*.h' -x App.framework -x Stubs -x '.vex-*' -x xcuserdata -x swiftpm \
		"$out/examples/$name/ios" "$example" >"$out/examples-$name.diff"; then
		echo "examples/$name/ios matches the template"
	else
		echo "template-check: examples/$name/ios differs from the template; copy the template's ios/ into it:" >&2
		head -n 20 "$out/examples-$name.diff" >&2
		failed="$failed examples/$name"
	fi
done

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nThe app template checks passed.\n'
