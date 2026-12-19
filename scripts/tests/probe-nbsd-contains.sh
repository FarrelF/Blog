#!/bin/sh
# NetBSD contains_text probe: run inside the VM by the Hugo workflow.
set -u
. scripts/tests/test-helpers.sh
probe_file=$HOME/vm-suite-work/x1-pty.out
echo '--- helper probe (NetBSD contains_text) ---'
if [ -f "$probe_file" ]; then
  printf 'probe file size: '
  wc -c < "$probe_file" || true
  printf 'probe bytes od:\n'
  od -c "$probe_file" | head -n 12 || true
  awk --version 2>&1 | head -n 1 || awk -W version 2>&1 | head -n 1 || true
  LC_NEEDLE='uninstall cancelled' export LC_NEEDLE
  printf 'direct awk ENVIRON test: '
  awk '{ sub(/\r$/, "") } index($0, ENVIRON["LC_NEEDLE"]) { found=1 } END { print found ? "FOUND" : "MISS" }' "$probe_file" || true
  if contains_text 'uninstall cancelled' "$probe_file"; then
    echo 'contains_text: MATCH'
  else
    echo 'contains_text: MISS'
  fi
  if line_contains 'uninstall cancelled' "$probe_file"; then
    echo 'line_contains: MATCH'
  else
    echo 'line_contains: MISS'
  fi
else
  echo "probe file missing: $probe_file"
fi
