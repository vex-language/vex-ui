#!/bin/sh
# Runs `vex test` with the given arguments through tools/vex.sh, so that a
# failure is never silent. A test program ended by SIGINT, SIGTERM or SIGHUP
# from outside the run makes vex exit with 128 plus the signal and print
# nothing, and the results the program wrote to a file are lost in its
# buffer; this names the signal. A run still going after 30 minutes is
# stopped by tools/watchdog.sh, which names it and its processes.
#
# Usage: tools/vex-test.sh [vex test arguments]
#   VEX  the vex to run; else tools/vex.sh
set -u

tools=$(dirname "$0")
"$tools/watchdog.sh" 1800 "${VEX:-$tools/vex.sh}" test "$@"
status=$?
if [ "$status" -eq 124 ]; then
	echo "vex test $*: stopped after 30 minutes" >&2
elif [ "$status" -gt 128 ]; then
	sig=$(kill -l $((status - 128)) 2>/dev/null || echo $((status - 128)))
	echo "vex test $*: ended by SIG$sig (exit status $status); a signal sent from outside the run stopped it, and the results it had printed were lost" >&2
elif [ "$status" -ne 0 ]; then
	echo "vex test $*: exit status $status" >&2
fi
exit "$status"
