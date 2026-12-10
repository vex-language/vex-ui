#!/bin/sh
# Checks that packages/ui/runtime/ops.inc only appends to the last released
# table: every released entry keeps its section, position, name, value kind,
# native kinds, layout flag, default and version, or becomes a retired entry
# of the same name, unless the major version was raised. Unreleased entries
# may move freely.
#
# A released property's or event's native kinds may widen in a minor
# version when every kind added is itself new in the current version, as
# no older backend can be sent a view of it; narrowing them, or widening
# them with a kind released before, is a major change.
#
# The released table is the one at the newest abi-<major>.<minor> tag; with
# no such tag, the one where this branch left origin/main (or main). Release
# tags (v*) are never used, since they mark SDK releases, not the table.
#
# Usage: tools/opscheck.sh [ref]
#   ref  the commit whose table counts as released
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
path=packages/ui/runtime/ops.inc

base=${1:-}
if [ -z "$base" ]; then
	base=$(git describe --tags --abbrev=0 --match 'abi-[0-9]*' 2>/dev/null || true)
fi
if [ -z "$base" ]; then
	main=origin/main
	git rev-parse -q --verify "$main" >/dev/null || main=main
	base=$(git merge-base HEAD "$main" 2>/dev/null || true)
fi
if [ -z "$base" ]; then
	echo "opscheck: no released table to compare with"
	exit 0
fi

old=$(mktemp)
cur=$(mktemp)
rel=$(mktemp)
trap 'rm -f "$old" "$cur" "$rel"' EXIT
if ! git show "$base:$path" >"$old" 2>/dev/null; then
	echo "opscheck: $base has no $path"
	exit 0
fi

major() { sed -n 's/^VXUI_VERSION(\([0-9]*\),.*/\1/p' "$1"; }
old_major=$(major "$old")
new_major=$(major "$path")
if [ "$new_major" -gt "$old_major" ]; then
	echo "opscheck: major version $old_major at $base raised to $new_major; released entries may change"
	exit 0
fi
if [ "$new_major" -lt "$old_major" ]; then
	echo "opscheck: major version $new_major is lower than $old_major at $base" >&2
	exit 1
fi

# Prints each entry of a table as: section and position, retired or live,
# name, then its arguments with spaces removed.
entries() {
	awk '
	/^VXUI_[A-Z_]+\(/ {
		macro = $0
		sub(/\(.*/, "", macro)
		args = $0
		sub(/^[A-Z_]+\(/, "", args)
		sub(/\)[ \t]*$/, "", args)
		gsub(/[ \t]/, "", args)
		if (macro == "VXUI_VERSION") next
		split(args, a, ",")
		if (macro == "VXUI_CASES") { group = a[1]; next }
		state = macro ~ /^VXUI_RETIRED_/ ? "retired" : "live"
		section = macro
		sub(/^VXUI_(RETIRED_)?/, "", section)
		name = a[1]
		if (section == "CASE") { section = "CASE:" group; name = a[2] }
		if (!(section in count)) count[section] = section ~ /^(VALUE|SPAN|MENU|MENU_FLAG)$/ || section ~ /^CASE:/ ? 0 : 1
		printf "%s#%d\t%s\t%s\t%s\n", section, count[section]++, state, name, args
	}
	' "$1"
}

entries "$path" >"$cur"
entries "$old" >"$rel"
version=$(sed -n 's/^VXUI_VERSION(\([0-9]*\), *\([0-9]*\)).*/\1 \2/p' "$path" | awk '{ print $1 * 65536 + $2 }')
awk -F '\t' -v base="$base" -v version="$version" '
NR == FNR {
	state[$1] = $2; name[$1] = $3; args[$1] = $4
	# The version each native kind mask, such as CODE_FIELD, came in.
	if ($1 ~ /^KIND#/) { split($4, k, ","); since[k[2]] = k[3] }
	next
}
{
	key = $1
	if (!(key in name)) { problem(key, $3, "is gone") ; next }
	if (name[key] != $3) { problem(key, $3, "is now " name[key]); next }
	if ($2 == "retired") {
		if (state[key] != "retired") problem(key, $3, "was retired and is back")
		next
	}
	if (state[key] == "retired") next
	if (args[key] != $4 && !widened(key, $4, args[key])) problem(key, $3, "changed from (" $4 ") to (" args[key] ")")
}
# Returns whether the entry [key] changed from [was] to [now] only by
# native kinds added that are new in this version.
function widened(key, was, now,    field, n, a, b, i, oldk, newk, m, j, have) {
	if (key ~ /^PROP#/) field = 3
	else if (key ~ /^EVENT#/) field = 2
	else return 0
	n = split(was, a, ",")
	if (split(now, b, ",") != n) return 0
	for (i = 1; i <= n; i++) if (i != field && a[i] != b[i]) return 0
	split(a[field], oldk, "|")
	m = split(b[field], newk, "|")
	for (i in oldk) {
		have = 0
		for (j = 1; j <= m; j++) if (newk[j] == oldk[i]) have = 1
		if (!have) return 0
	}
	for (j = 1; j <= m; j++) {
		have = 0
		for (i in oldk) if (oldk[i] == newk[j]) have = 1
		if (!have && !(newk[j] in since && hex(since[newk[j]]) >= version + 0)) return 0
	}
	return 1
}
function hex(s,    i, c, v) {
	v = 0
	s = tolower(s)
	sub(/^0x/, "", s)
	for (i = 1; i <= length(s); i++) v = v * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1
	return v
}
function problem(key, entry, what) {
	sub(/#/, " ", key)
	printf "opscheck: %s, released in %s as %s at position %s, %s\n", entry, base, substr(key, 1, index(key, " ") - 1), substr(key, index(key, " ") + 1), what > "/dev/stderr"
	failed = 1
}
END {
	if (failed) {
		print "opscheck: append new entries at the end of their section, retire removed ones with VXUI_RETIRED_*, or raise the major version" > "/dev/stderr"
		exit 1
	}
}
' "$cur" "$rel"
echo "opscheck: ops.inc appends to the table at $base"
