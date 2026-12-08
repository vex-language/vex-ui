#!/bin/sh
# Installs this checkout as the ui extension of a Vex SDK, so that SDK's
# vex gains the app commands: vex new --app, vex run, vex devices and the
# rest. For development: the installed folder links back to this checkout,
# so edits to package:ui, the template or the command line apply at once.
#
# The SDK is the folder holding bin/vex: the argument, else $VEX_SDK, else
# ~/Documents/VEX. Its extensions/ui is replaced. The manifest's vex is set
# to that vex's version, which an extension must match.
#
# Usage: tools/install-extension.sh [sdk]
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
sdk=${1:-${VEX_SDK:-$HOME/Documents/VEX}}
[ -x "$sdk/bin/vex" ] || { echo "install-extension: no vex at $sdk/bin/vex" >&2; exit 1; }
sdk=$(cd "$sdk" && pwd)
version=$(VEX_EXTENSION= "$sdk/bin/vex" version | sed -n 's/^vex \([^+ ]*\).*/\1/p' | head -n 1)
[ -n "$version" ] || { echo "install-extension: can't tell the version of $sdk/bin/vex" >&2; exit 1; }

pinned=$(sed -n 's/^vex = "\(.*\)"$/\1/p' "$root/packages/ui/extension/extension.toml")
if [ "$version" != "$pinned" ]; then
	echo "install-extension: $sdk/bin/vex is $version; this framework is tested with $pinned (VEX_COMMIT)" >&2
fi

ext="$sdk/extensions/ui"
rm -rf "$ext.tmp"
mkdir -p "$ext.tmp/bin" "$ext.tmp/templates"
sed "s/^vex = \".*\"$/vex = \"$version\"/" "$root/packages/ui/extension/extension.toml" >"$ext.tmp/extension.toml"
ln -s "$root/packages/ui/extension/bin/vex-ui" "$ext.tmp/bin/vex-ui"
ln -s "$root/packages/ui" "$ext.tmp/package"
ln -s "$root/packages/ui/templates/app" "$ext.tmp/templates/app"
ln -s "$root/packages/ui/tools/cli" "$ext.tmp/cli"
rm -rf "$ext"
mv "$ext.tmp" "$ext"
echo "Installed the ui extension into $ext for vex $version."
