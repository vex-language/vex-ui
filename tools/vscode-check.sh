#!/bin/sh
# Checks the editor extension in editors/vscode: a clean install of its
# locked dependencies, lint, type check, unit tests against a fake CLI, and a
# .vsix package. Needs Node.js and npm; tools/check.sh doesn't.
#
# Usage: tools/vscode-check.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root/editors/vscode"

failed=
step() { printf '\n== %s\n' "$*"; }

step "npm ci"
npm ci --no-audit --no-fund

step lint
npm run -s lint || failed="$failed lint"

step typecheck
npm run -s typecheck || failed="$failed typecheck"

step "unit tests"
npm test -s || failed="$failed test"

step package
rm -f ./*.vsix
npx --no-install vsce package --skip-license || failed="$failed package"

if [ -n "$failed" ]; then
	printf '\nFailed:%s\n' "$failed" >&2
	exit 1
fi
printf '\nAll extension checks passed: %s\n' "$(ls ./*.vsix)"
