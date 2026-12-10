#!/bin/sh
# Tests tools/opscheck.sh on a small table in a scratch repository: a
# property's native kinds widened with a kind new in this version passes;
# narrowed, or widened with a kind from an earlier version, fails.
#
# Usage: tools/opscheck-test.sh
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/opscheck-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tools" "$work/packages/ui/runtime"
cp "$root/tools/opscheck.sh" "$work/tools/"
table="$work/packages/ui/runtime/ops.inc"

# Writes the table, version 3.1, with the kinds [1] on the property text
# and the kind codeField at the version [2] when it is set.
write() {
	{
		echo "VXUI_VERSION(3, 1)"
		echo "VXUI_KIND(label, LABEL, 0x10000)"
		echo "VXUI_KIND(button, BUTTON, 0x10000)"
		echo "VXUI_KIND(image, IMAGE, 0x10000)"
		[ -z "$2" ] || echo "VXUI_KIND(codeField, CODE_FIELD, $2)"
		echo "VXUI_PROP(text, string, $1, 1, \"\", 0x10000)"
		echo "VXUI_EVENT(tap, LABEL, 0x10000)"
	} >"$table"
}

git -C "$work" init -q
write "LABEL | BUTTON" ""
git -C "$work" add -A
git -C "$work" -c user.name=t -c user.email=t@t commit -qm base

failed=0
# Runs opscheck against the base and checks its exit status is [1]; [2]
# names the case.
expect() {
	if (cd "$work" && sh tools/opscheck.sh HEAD >/dev/null 2>&1); then got=0; else got=1; fi
	if [ "$got" = "$1" ]; then
		echo "ok   $2"
	else
		echo "FAIL $2: opscheck exited $got, want $1"
		failed=1
	fi
}

write "LABEL | BUTTON" 0x30001
expect 0 "a kind appended, the property unchanged"
write "LABEL | BUTTON | CODE_FIELD" 0x30001
expect 0 "widening with a kind new in this version"
write "LABEL | BUTTON | CODE_FIELD" 0x30000
expect 1 "widening with a kind from an earlier minor version"
write "LABEL | BUTTON | IMAGE" ""
expect 1 "widening with a kind released before"
write "LABEL" ""
expect 1 "narrowing"
exit "$failed"
