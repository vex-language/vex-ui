#!/bin/sh
# Runs `vex build --xcode` for an app's Xcode build phase and writes
# ios/Vex/Versions.xcconfig: the version from the app's package.toml and the
# minimum iOS from package:ui's platforms.toml, which vex doesn't write into
# Generated.xcconfig yet. Once it does, this file and Versions.xcconfig go
# away and app projects don't change.
#
# Usage:
#   xcode-build.sh
#       From the "Build Vex" phase, which runs the script VEX_XCODE_BUILD
#       names.
#   xcode-build.sh generate <app folder> <vex root>
#       Before the first Xcode build: writes ios/Vex for the simulator, so
#       the first build links with the right settings.
set -eu

ui=$(cd "$(dirname "$0")/../.." && pwd)
template_version=1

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

# Writes $1/ios/Vex/Versions.xcconfig for the app in $1; returns 1 when the
# file changed.
versions() {
	version=$(toml "$1/package.toml" version package)
	name=${version%%+*}
	number=1
	case "$version" in *+*) number=${version#*+} ;; esac
	file="$1/ios/Vex/Versions.xcconfig"
	new=$(
		cat <<-EOF
			// Written by vex for this machine and build; never edit or commit it.
			VEX_XCODE_BUILD = $ui/platform/ios/xcode-build.sh
			MARKETING_VERSION = ${name:-1.0.0}
			CURRENT_PROJECT_VERSION = $number
			VEX_IOS_DEPLOYMENT_TARGET = $(toml "$ui/platforms.toml" ios platforms)
		EOF
	)
	[ -f "$file" ] && [ "$(cat "$file")" = "$new" ] && return 0
	mkdir -p "$1/ios/Vex"
	echo "$new" >"$file"
	return 1
}

if [ "${1:-}" = generate ]; then
	[ $# -eq 3 ] || fail "usage: xcode-build.sh generate <app folder> <vex root>"
	app=$(cd "$2" && pwd)
	versions "$app" || true
	min=$(toml "$ui/platforms.toml" ios platforms)
	(cd "$app/ios" && VEX_ROOT=$3 "$3/bin/vex" build --xcode "$app" --platform iphonesimulator \
		--archs arm64 --configuration Debug --min-os "$min")
	exit 0
fi

: "${VEX_ROOT:?ios/Vex/Generated.xcconfig is missing: run vex build ios once, or set VEX_ROOT}"
if [ "${VEX_TEMPLATE_VERSION:-0}" -lt "$template_version" ]; then
	echo "warning: this project's VEX_TEMPLATE_VERSION is ${VEX_TEMPLATE_VERSION:-unset}; package:ui expects $template_version. See the upgrade steps in package:ui's release notes."
fi
"$VEX_ROOT/bin/vex" build --xcode
app=${VEX_PROJECT:-$(cd "$SRCROOT/.." && pwd)}
versions "$app" || fail "ios/Vex/Versions.xcconfig changed, and Xcode read the old one before this build began; build again"
