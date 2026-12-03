#!/bin/sh
# Runs the vex command built from the vex-lang commit named in VEX_COMMIT,
# building it into build/toolchain/ the first time.
#
# The source comes from $VEX_LANG, a vex-lang checkout (default ../VEX next
# to this repo), when it has the commit; otherwise from a clone of the
# vex-lang repository kept in build/.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
commit=$(tr -d ' \n' < "$root/VEX_COMMIT")
dir="$root/build/toolchain/$commit"
exe="$dir/bin/vex"

if [ ! -x "$exe" ]; then
	command -v go >/dev/null || { echo "tools/vex.sh: Go is needed to build vex" >&2; exit 1; }
	src=${VEX_LANG:-$root/../VEX}
	if ! git -C "$src" cat-file -e "$commit^{commit}" 2>/dev/null; then
		src="$root/build/vex-lang"
		if [ ! -d "$src/.git" ]; then
			git clone -q --filter=blob:none https://github.com/vex-language/vex-lang.git "$src"
		fi
		git -C "$src" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$src" fetch -q origin
	fi
	echo "tools/vex.sh: building vex at ${commit%"${commit#???????}"}" >&2
	rm -rf "$dir.tmp"
	mkdir -p "$dir.tmp/src" "$dir.tmp/bin"
	git -C "$src" archive "$commit" | tar -x -C "$dir.tmp/src"
	(cd "$dir.tmp/src" && go build -trimpath \
		-ldflags "-s -w -X main.version=0.1.0-dev+${commit%"${commit#???????}"}" \
		-o "$dir.tmp/bin/vex" ./cmd/vex)
	rm -rf "$dir.tmp/src"
	mv "$dir.tmp" "$dir"
fi

exec "$exe" "$@"
