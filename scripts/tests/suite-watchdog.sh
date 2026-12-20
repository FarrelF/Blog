#!/bin/sh
# Suite watchdog: sleep SECONDS (arg1), then dump process/file diagnostics
# to $HOME/vm-watchdog.out. Invoked in background by the NetBSD VM workflow
# with stdout/stderr redirected to that same side file so it never holds
# the step pipe open; on fuse expiry it kills the parent shell so a wedged
# suite fails fast with evidence instead of hanging to the job timeout.
set -u
secs=${1:-420}
sleep "$secs" || exit 0
{
  echo '--- suite watchdog: dumping state ---'
  ps aux 2>/dev/null || ps -ef 2>/dev/null || true
  ls -la "$HOME/vm-suite-work" 2>/dev/null || true
  for f in "$HOME/vm-suite-work"/*.out "$HOME/vm-suite-work"/*.err; do
    if [ -f "$f" ]; then
      echo "== $f"
      tail -n 30 "$f"
    fi
  done
} > "$HOME/vm-watchdog.out" 2>&1 || true
# The parent is the workflow run shell; killing it ends the wedged step.
kill -9 "$PPID" 2>/dev/null || true
