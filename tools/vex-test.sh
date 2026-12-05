#!/bin/sh
# Runs `vex test` with the given arguments through tools/vex.sh and names
# how it ended when it fails. A test program ended by SIGINT, SIGTERM or
# SIGHUP from outside the run makes vex exit with 128 plus the signal and
# print nothing, and the results the program wrote to a file are lost in
# its buffer, so without this the failure is silent.
#
# Usage: tools/vex-test.sh [vex test arguments]
set -u

"$(dirname "$0")/vex.sh" test "$@"
status=$?
if [ "$status" -gt 128 ]; then
	sig=$(kill -l $((status - 128)) 2>/dev/null || echo $((status - 128)))
	echo "vex test $*: ended by SIG$sig (exit status $status); a signal sent from outside the run stopped it, and the results it had printed were lost" >&2
elif [ "$status" -ne 0 ]; then
	echo "vex test $*: exit status $status" >&2
fi
exit "$status"
