# shellcheck shell=sh
# Sourced by the tools that run Xcode or Gradle builds or the whole test
# suite. Only one of them runs at a time on this Mac, across every
# worktree and every checkout: builds that share the Gradle and Xcode
# caches and the simulators slow each other down past their timeouts.
#
# heavy_lock <purpose> "$@" runs the calling script again holding an
# exclusive flock(2) on the lock file, $VEXUI_HEAVY_LOCK or
# /tmp/vexui-heavy.lock, waiting for its holder first. While it holds the
# lock the file says who: holder=, pid=, start= and purpose= lines. A tool
# that another holding tool runs doesn't take it again.
#   VEXUI_HEAVY_LOCK    the lock file
#   VEXUI_HEAVY_HOLDER  the name written as holder=, by default the user
#                       and the checkout's folder

heavy_lock() {
	[ -n "${VEXUI_HEAVY_LOCK_HELD:-}" ] && return 0
	heavy_purpose=$1
	shift
	VEXUI_HEAVY_LOCK=${VEXUI_HEAVY_LOCK:-/tmp/vexui-heavy.lock}
	VEXUI_HEAVY_HOLDER=${VEXUI_HEAVY_HOLDER:-$(id -un)@$(basename "$(cd "$(dirname "$0")/.." && pwd)")}
	export VEXUI_HEAVY_LOCK VEXUI_HEAVY_HOLDER
	# perl holds the lock on a descriptor that survives its exec of the
	# script, so the lock lasts exactly as long as the script.
	exec perl -MFcntl=:flock,:DEFAULT -e '
		my ($file, $holder, $purpose) = splice(@ARGV, 0, 3);
		$^F = 255;
		sysopen(my $fh, $file, O_RDWR | O_CREAT, 0666) or die "heavy lock: $file: $!\n";
		my $said = 0;
		until (flock($fh, LOCK_EX | LOCK_NB)) {
			unless ($said++) {
				seek($fh, 0, 0);
				local $/;
				my $who = <$fh> // "";
				$who =~ s/\n/ /g;
				print STDERR "waiting for the heavy lock ($file): $who\n";
			}
			sleep 5;
		}
		my @t = localtime;
		my $start = sprintf("%04d-%02d-%02dT%02d:%02d:%02d", $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0]);
		truncate($fh, 0);
		seek($fh, 0, 0);
		syswrite($fh, "holder=$holder\npid=$$\nstart=$start\npurpose=$purpose\n");
		$ENV{VEXUI_HEAVY_LOCK_HELD} = 1;
		exec { $ARGV[0] } @ARGV or die "heavy lock: $ARGV[0]: $!\n";
	' "$VEXUI_HEAVY_LOCK" "$VEXUI_HEAVY_HOLDER" "$heavy_purpose" /bin/sh "$0" "$@"
}
