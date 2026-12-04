#!/bin/sh
# Creates an app project from packages/ui/templates/app. It stands in for
# `vex new --app` until the SDK's templates (V-515) exist.
#
# Usage: tools/create-app.sh <dir> [--name name] [--id com.example.app] [--ui-path path]
#   --name     the package name: lowercase letters, digits and underscores;
#              default the folder's name
#   --id       the iOS bundle id and Android application id; default
#              com.example.<name without underscores>
#   --ui-path  package:ui's folder, written into package.toml as a path
#              dependency until SDK dependencies exist; default this
#              repository's packages/ui
#   VEX_ROOT   the toolchain the Xcode build uses (its bin/vex); default the
#              one tools/vex.sh builds for VEX_COMMIT
#
# The template's files ending in .tmpl lose the suffix; in every text file
# {{name}} becomes the package name, {{Name}} the display name, {{id}} the
# app id and {{ui}} package:ui's folder. The new folder becomes a git
# repository with nothing staged or committed.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
template="$root/packages/ui/templates/app"

usage() {
	echo "usage: tools/create-app.sh <dir> [--name name] [--id com.example.app] [--ui-path path]" >&2
	exit 2
}

dir=
name=
id=
ui="$root/packages/ui"
while [ $# -gt 0 ]; do
	case "$1" in
	--name) [ $# -ge 2 ] || usage; name=$2; shift 2 ;;
	--id) [ $# -ge 2 ] || usage; id=$2; shift 2 ;;
	--ui-path) [ $# -ge 2 ] || usage; ui=$2; shift 2 ;;
	-*) usage ;;
	*) [ -z "$dir" ] || usage; dir=$1; shift ;;
	esac
done
[ -n "$dir" ] || usage

if [ -e "$dir" ] && [ -n "$(ls -A "$dir" 2>/dev/null)" ]; then
	echo "create-app: $dir isn't empty" >&2
	exit 1
fi
[ -n "$name" ] || name=$(basename "$dir")
if ! echo "$name" | grep -Eq '^[a-z][a-z0-9_]*$'; then
	echo "create-app: \"$name\" isn't a valid package name: use lowercase letters, digits and underscores, starting with a letter" >&2
	exit 1
fi
[ -n "$id" ] || id="com.example.$(echo "$name" | tr -d _)"
if ! echo "$id" | grep -Eq '^[A-Za-z][A-Za-z0-9]*(\.[A-Za-z][A-Za-z0-9]*)+$'; then
	echo "create-app: \"$id\" isn't a valid app id: use two or more dot-separated parts of letters and digits, such as com.example.notes" >&2
	exit 1
fi
[ -d "$ui" ] || { echo "create-app: no package:ui at $ui" >&2; exit 1; }
ui=$(cd "$ui" && pwd)
# my_notes becomes My Notes.
display=$(echo "$name" | tr _ ' ' | awk '{ for (i = 1; i <= NF; i++) $i = toupper(substr($i, 1, 1)) substr($i, 2); print }')

if [ -z "${VEX_ROOT:-}" ]; then
	VEX_ROOT=$("$root/tools/vex.sh" --root)
fi
[ -x "$VEX_ROOT/bin/vex" ] || { echo "create-app: no vex at $VEX_ROOT/bin/vex" >&2; exit 1; }

mkdir -p "$dir"
dir=$(cd "$dir" && pwd)
cp -R "$template/." "$dir/"

find "$dir" -name '*.tmpl' | while read -r f; do
	mv "$f" "${f%.tmpl}"
done
kotlin="$dir/android/app/src/main/kotlin"
mkdir -p "$kotlin/$(echo "$id" | tr . /)"
mv "$kotlin/{{id}}/MainActivity.kt" "$kotlin/$(echo "$id" | tr . /)/"
rmdir "$kotlin/{{id}}"

export CREATE_NAME="$name" CREATE_DISPLAY="$display" CREATE_ID="$id" CREATE_UI="$ui"
find "$dir" -type f ! -name '*.png' -exec perl -pi -e '
	s/\{\{name\}\}/$ENV{CREATE_NAME}/g;
	s/\{\{Name\}\}/$ENV{CREATE_DISPLAY}/g;
	s/\{\{id\}\}/$ENV{CREATE_ID}/g;
	s/\{\{ui\}\}/$ENV{CREATE_UI}/g;
' {} +

# Writes ios/Vex before the first Xcode build, so it links on the first try,
# with the link mode the project's xcconfig sets, as Xcode's build passes it.
link=$(sed -n 's/^VEX_LINK *= *//p' "$dir/ios/Vex/Debug.xcconfig")
(cd "$dir/ios" && VEX_ROOT=$VEX_ROOT VEX_LINK=$link "$VEX_ROOT/bin/vex" build --xcode "$dir" \
	--platform iphonesimulator --archs arm64 --configuration Debug >/dev/null)

# Writes android/vex.properties from the version and API levels vex
# resolves, until `vex build --gradle` writes it.
info=$("$VEX_ROOT/bin/vex" build --print-app-info --json "$dir")
value() {
	echo "$info" | plutil -extract "$1" raw -o - - 2>/dev/null || true
}
# The Android SDK and its newest NDK, which Gradle and vex build with.
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
ndk=
if [ -d "$sdk/ndk" ]; then
	ndk=$(ls -1 "$sdk/ndk" | sort -t . -k 1,1n -k 2,2n -k 3,3n | tail -n 1)
fi
cat >"$dir/android/vex.properties" <<EOF
# Written by vex for this machine; never edit or commit it.
vex.sdk=$VEX_ROOT
vex.ui=$ui
version.name=$(value versionName)
version.code=$(value buildNumber)
sdk.min=$(value androidMin)
sdk.target=$(value androidTarget)
sdk.compile=$(value androidCompile)
ndk.version=$ndk
EOF
if [ -d "$sdk" ]; then
	printf '# Written for this machine; never commit it.\nsdk.dir=%s\n' "$sdk" >"$dir/android/local.properties"
fi

# The Gradle wrapper, the same for every app, which the app's .gitignore
# keeps out of its repository.
cp "$ui/platform/android/wrapper/gradlew" "$ui/platform/android/wrapper/gradlew.bat" "$dir/android/"
cp "$ui/platform/android/wrapper/gradle/wrapper/gradle-wrapper.jar" "$dir/android/gradle/wrapper/"

git_note=
if command -v git >/dev/null 2>&1; then
	if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
		git_note="It is inside an existing git repository, so no new one was made."
	else
		git -C "$dir" init -q
		git_note="It is a new git repository with nothing committed: review the files and make the first commit."
	fi
fi

cat <<EOF
Created $display ($id) in $dir.
$git_note

Next steps:
  cd $dir
  $root/tools/vex.sh test
  open ios/Runner.xcodeproj        # press Run in Xcode, or build with xcodebuild (see README.md)
  (cd android && ./gradlew assembleDebug)   # the debug APK, in build/android/app/outputs/apk/debug
EOF
