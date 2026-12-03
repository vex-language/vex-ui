#!/bin/sh
# Builds an app's Vex library from its Xcode build phase, and writes the
# app's ios/Vex/Generated.xcconfig.
#
# Usage:
#   xcode-build.sh
#       From the "Build Vex" phase of an app's Runner project, which runs the
#       script named by VEX_XCODE_BUILD. Reads Xcode's PLATFORM_NAME, ARCHS,
#       CONFIGURATION, IPHONEOS_DEPLOYMENT_TARGET and BUILT_PRODUCTS_DIR and
#       writes lib<name>.a into BUILT_PRODUCTS_DIR.
#   xcode-build.sh generate <app folder> <vex root>
#       Writes <app folder>/ios/Vex/Generated.xcconfig for this machine.
#
# It stands in for `vex build --xcode` until vex-lang has it; then this
# script only runs that command, and app projects don't change.
set -eu

ui=$(cd "$(dirname "$0")/../.." && pwd)
template_version=1
min_ios=18.0
seed_link_flags="-framework UIKit -framework QuartzCore -framework CoreGraphics -lm"

fail() {
	echo "error: $*" >&2
	exit 1
}

# Prints the first value of key $2 in the [section] $3 of the TOML file $1.
toml() {
	awk -v key="$2" -v section="[$3]" '
		/^\[/ { in_section = ($0 == section); next }
		in_section && $1 == key {
			sub(/^[^=]*=[ \t]*/, ""); gsub(/"/, ""); sub(/[ \t]*#.*$/, ""); print; exit
		}' "$1"
}

# Writes Generated.xcconfig for the app in $1, the toolchain in $2 and the
# link flags in $3.
generate() {
	app=$1
	vex_root=$2
	link_flags=$3
	manifest="$app/package.toml"
	[ -f "$manifest" ] || fail "no package.toml in $app"
	name=$(toml "$manifest" name package)
	version=$(toml "$manifest" version package)
	mkdir -p "$app/ios/Vex"
	cat >"$app/ios/Vex/Generated.xcconfig" <<-EOF
		// Written by vex for this machine and build; never edit or commit it.
		VEX_ROOT = $vex_root
		VEX_APP_ROOT = $app
		VEX_APP_NAME = $name
		VEX_UI_ROOT = $ui
		VEX_XCODE_BUILD = \$(VEX_UI_ROOT)/platform/ios/xcode-build.sh
		VEX_LINK_FLAGS = $link_flags
		MARKETING_VERSION = ${version:-1.0.0}
		CURRENT_PROJECT_VERSION = 1
		OTHER_LDFLAGS = \$(inherited) "\$(BUILT_PRODUCTS_DIR)/lib\$(VEX_APP_NAME).a" \$(VEX_LINK_FLAGS)
	EOF
}

if [ "${1:-}" = generate ]; then
	[ $# -eq 3 ] || fail "usage: xcode-build.sh generate <app folder> <vex root>"
	app=$(cd "$2" && pwd)
	generate "$app" "$3" "$seed_link_flags"
	exit 0
fi

: "${VEX_ROOT:?ios/Vex/Generated.xcconfig is missing: run vex build ios once, or set VEX_ROOT}"
vex="$VEX_ROOT/bin/vex"
[ -x "$vex" ] || fail "no vex at $vex: run vex build ios once, or set VEX_ROOT"

if [ "${VEX_TEMPLATE_VERSION:-0}" -lt "$template_version" ]; then
	echo "warning: this project's VEX_TEMPLATE_VERSION is ${VEX_TEMPLATE_VERSION:-unset}; package:ui expects $template_version. See the upgrade steps in package:ui's release notes."
fi

target_major=${IPHONEOS_DEPLOYMENT_TARGET%%.*}
if [ "$target_major" -lt "${min_ios%%.*}" ]; then
	fail "the deployment target is iOS $IPHONEOS_DEPLOYMENT_TARGET; package:ui needs $min_ios or later"
fi

mode=
[ "$CONFIGURATION" = Debug ] && mode=--debug

out="$BUILT_PRODUCTS_DIR/lib$VEX_APP_NAME.a"
work="$DERIVED_FILE_DIR/vex"
mkdir -p "$work" "$BUILT_PRODUCTS_DIR"

libs=
link_flags=
for arch in $ARCHS; do
	case "$PLATFORM_NAME/$arch" in
	iphoneos/arm64) target=ios-arm64 ;;
	iphonesimulator/arm64) target=ios-sim-arm64 ;;
	iphonesimulator/x86_64) target=ios-sim-x64 ;;
	*) fail "Vex can't build for $PLATFORM_NAME $arch" ;;
	esac
	lib="$work/$target/lib$VEX_APP_NAME.a"
	mkdir -p "$work/$target"
	# shellcheck disable=SC2086
	log=$(cd "$VEX_APP_ROOT" && "$vex" build --target "$target" --archive \
		--min-os "$IPHONEOS_DEPLOYMENT_TARGET" $mode -o "$lib" 2>&1) || {
		echo "$log" >&2
		fail "vex build --target $target failed"
	}
	echo "$log"
	link_flags=$(echo "$log" | sed -n 's/^Link it with: //p' | tail -n 1)
	libs="$libs $lib"
done

# shellcheck disable=SC2086
set -- $libs
if [ $# -eq 1 ]; then
	cp "$1" "$out"
else
	lipo -create "$@" -output "$out"
fi

if [ -n "$link_flags" ] && [ "$link_flags" != "${VEX_LINK_FLAGS:-}" ]; then
	generate "$VEX_APP_ROOT" "$VEX_ROOT" "$link_flags"
	fail "the Vex library's link flags changed to \"$link_flags\"; ios/Vex/Generated.xcconfig is updated, so build again"
fi
