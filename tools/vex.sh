#!/bin/sh
# Runs the vex command built from the vex-lang commit named in VEX_COMMIT,
# building it the first time into the repository's git folder, so every
# worktree shares one build.
#
# The source comes from $VEX_LANG, a vex-lang checkout (default ../VEX next
# to the main checkout), when it has the commit; otherwise from a clone of
# the vex-lang repository kept next to the build.
#
# tools/vex.sh --root prints the toolchain's folder, the one holding
# bin/vex, building it first if needed.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
commit=$(tr -d ' \n' < "$root/VEX_COMMIT")
common=$(cd "$root" && cd "$(git rev-parse --git-common-dir)" && pwd)
cache="$common/vex-toolchain"
dir="$cache/$commit"
exe="$dir/bin/vex"

if [ ! -x "$exe" ]; then
	command -v go >/dev/null || { echo "tools/vex.sh: Go is needed to build vex" >&2; exit 1; }
	src=${VEX_LANG:-$(dirname "$common")/../VEX}
	if ! git -C "$src" cat-file -e "$commit^{commit}" 2>/dev/null; then
		src="$cache/vex-lang"
		if [ ! -d "$src/.git" ]; then
			git clone -q --filter=blob:none https://github.com/vex-language/vex-lang.git "$src" ||
				{ echo "tools/vex.sh: cloning vex-lang into $src failed" >&2; exit 1; }
		fi
		git -C "$src" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$src" fetch -q origin ||
			{ echo "tools/vex.sh: fetching vex-lang into $src failed" >&2; exit 1; }
		git -C "$src" cat-file -e "$commit^{commit}" 2>/dev/null ||
			{ echo "tools/vex.sh: vex-lang has no commit $commit (VEX_COMMIT)" >&2; exit 1; }
	fi
	echo "tools/vex.sh: building vex at ${commit%"${commit#???????}"}" >&2
	rm -rf "$dir.tmp"
	mkdir -p "$dir.tmp/src" "$dir.tmp/bin"
	git -C "$src" archive "$commit" | tar -x -C "$dir.tmp/src"
	(cd "$dir.tmp/src" && go build -trimpath \
		-ldflags "-s -w -X main.version=0.1.0-dev+${commit%"${commit#???????}"}" \
		-o "$dir.tmp/bin/vex" ./cmd/vex) || {
		rm -rf "$dir.tmp"
		echo "tools/vex.sh: building vex at ${commit%"${commit#???????}"} from $src failed" >&2
		exit 1
	}
	rm -rf "$dir.tmp/src"
	mv "$dir.tmp" "$dir"
	# Keep the three most recently built compilers, so worktrees pinned to
	# different commits don't keep removing each other's builds.
	# shellcheck disable=SC2012
	ls -1t "$cache" | grep -v -x -e vex-lang -e "$commit" | tail -n +3 | while read -r old; do
		rm -rf "${cache:?}/$old"
	done
fi

if [ "${1:-}" = "--root" ]; then
	echo "$dir"
	exit 0
fi
exec "$exe" "$@"
