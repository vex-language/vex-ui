#!/bin/sh
# Checks that release builds carry no DevTools: builds examples/counter as
# a release program, checks that it holds no DevTools symbols or protocol
# strings, and that its stripped sections are within 1 KB of the same build
# from a copy of the package with the DevTools sources taken out.
#
# Usage: tools/release-size-check.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
vex="$root/tools/vex.sh"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
limit=1024
failed=

# Builds the counter example against the ui package in $1 into $2, stripped.
build() {
	mkdir -p "$out/app-$3"
	cp -R "$root/examples/counter/lib" "$out/app-$3/"
	sed "s|path = \"[^\"]*\"|path = \"$1\"|" "$root/examples/counter/package.toml" >"$out/app-$3/package.toml"
	(cd "$out/app-$3" && "$vex" build . -o "$2.full" >/dev/null)
	strip -o "$2" "$2.full"
}

build "$root/packages/ui" "$out/with" with

# The same package without the DevTools server, its socket and its
# property printer.
plain="$out/ui"
mkdir -p "$plain"
cp -R "$root/packages/ui/lib" "$root/packages/ui/runtime" "$root/packages/ui/platform" "$root/packages/ui/package.toml" "$plain/"
rm -rf "$plain/lib/src/debug/devtools" "$plain/runtime/devtools.c" "$plain/lib/src/render/describe.vx"
mkdir -p "$plain/lib/src/debug/devtools"
printf 'internal fn start() {}\n' >"$plain/lib/src/debug/devtools/stub.vx"
sed 's|"runtime/devtools.c", ||' "$root/packages/ui/package.toml" >"$plain/package.toml"
build "$plain" "$out/without" without

if nm "$out/with.full" | grep -q vxui_devtools_; then
	echo "release build has vxui_devtools_ symbols" >&2
	failed=1
fi
for s in vxui-devtools '"method"' tree.get VEXUI_DEVTOOLS_TOKEN capabilities; do
	if strings "$out/with" | grep -v '^/' | grep -qF "$s"; then
		echo "release build holds the DevTools string $s" >&2
		failed=1
	fi
done
# Returns the bytes of [1]'s sections, which, unlike its file size, don't
# jump by a whole page when a segment crosses a page boundary; the file
# size where size -m isn't there.
bytes() {
	if size -m "$1" >/dev/null 2>&1; then
		size -m "$1" | awk '/^[[:space:]]+Section/ && !/zerofill/ { n += $3 } END { print n }'
	else
		wc -c <"$1" | tr -d ' '
	fi
}
with=$(bytes "$out/with")
without=$(bytes "$out/without")
diff=$((with - without))
echo "release size: $with bytes with DevTools sources, $without without ($diff)"
if [ "$diff" -gt "$limit" ]; then
	echo "the DevTools sources add $diff bytes to a release build, over $limit" >&2
	failed=1
fi
[ -z "$failed" ]
