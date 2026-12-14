#!/bin/bash
# guard.sh SECONDS cmd...  — run cmd in its own process group at nice 10 and kill that whole group at the
# limit and again on exit. Only processes in that group are ever touched: a decoder belonging to the owner's
# own MCVault (or a live `mcraw4vulkan dng` mount server) is never signalled.
limit=$1; shift
perl -e '
  my $limit = shift @ARGV;
  my $pid = fork();
  if ($pid == 0) { setpgrp(0, 0); exec("nice", "-n", "10", @ARGV) or exit 127; }
  local $SIG{ALRM} = sub { print STDERR "guard: time limit $limit s, killing group $pid\n"; kill("TERM", -$pid); sleep 2; kill("KILL", -$pid); };
  alarm $limit;
  waitpid($pid, 0); my $st = ($? & 127) ? 128 + ($? & 127) : ($? >> 8); alarm 0;
  kill("KILL", -$pid);   # anything the command left behind in its own group
  sleep 1;
  my @left = grep { /\S/ } `pgrep -g $pid 2>/dev/null`;
  print STDERR "guard: WARNING ".scalar(@left)." process(es) of this run survived\n" if @left;
  exit $st;
' "$limit" "$@"
st=$?
echo "guard: exit $st, $(memory_pressure | tail -1)" >&2
exit $st
