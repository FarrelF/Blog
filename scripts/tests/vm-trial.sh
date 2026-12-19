#!/bin/sh
# vm-trial.sh -- smoke driver for the vmactions VM trial workflow
# (.github/workflows/vm-trial.yml).
#
# This is deliberately NOT the full installer suites: it proves the POSIX
# installers behave on a real BSD/Solaris guest (dry-run contracts, one
# pinned real install + smoke per supported tool, the documented refusals,
# and uninstall). The full suites keep running on Linux/WSL/macOS runners.
#
# The guest OS is detected from the real uname, so every VM job runs this
# same script verbatim. Exit status is 0 only when every applicable case
# passes; documented refusals count as passes.

set -u

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P) || exit 1
HUGO_SCRIPT="$ROOT/scripts/install-hugo.sh"
SASS_SCRIPT="$ROOT/scripts/install-dart-sass.sh"
RCLONE_SCRIPT="$ROOT/scripts/install-rclone.sh"
HUGO_VER='0.170.1'
RCLONE_VER='1.76.1'

WORK=$(mktemp -d "${TMPDIR:-/tmp}/vm-trial.XXXXXX") || exit 1
cleanup() {
  if [ "${KEEP_WORK:-}" != '1' ]; then
    rm -rf "$WORK"
  else
    printf 'kept trial workdir: %s\n' "$WORK"
  fi
}
trap cleanup EXIT

PASSES=0
FAILS=0
ok() { PASSES=$((PASSES + 1)); printf 'PASS %s\n' "$1"; }
bad() { FAILS=$((FAILS + 1)); printf 'FAIL %s\n' "$1"; }
note() { printf 'NOTE %s\n' "$1"; }
contains() {
  # contains HAYSTACK NEEDLE
  case "$1" in
    *"$2"*) return 0 ;;
    *) return 1 ;;
  esac
}

OS_NAME=$(uname -s)
OS_ARCH=$(uname -m)
printf 'guest: %s %s\n' "$OS_NAME" "$OS_ARCH"
uname -a
for tool in curl wget tar gzip unzip sha256 digest; do
  if command -v "$tool" >/dev/null 2>&1; then
    note "tool present: $tool"
  else
    note "tool missing: $tool"
  fi
done
if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
  bad 'a download tool (curl or wget) is required by the installers'
fi

HUGO_SUPPORTED=1
RCLONE_SUPPORTED=1
case "$OS_NAME" in
  FreeBSD | OpenBSD | NetBSD | SunOS) ;;
  DragonFly) RCLONE_SUPPORTED=0 ;;
  *)
    bad "unexpected trial guest OS: $OS_NAME"
    OS_NAME='unknown'
    ;;
esac
if [ "$OS_NAME" = 'SunOS' ] && [ "$OS_ARCH" != 'i86pc' ]; then
  note "solaris/$OS_ARCH has no official binary for either tool; only refusal cases apply"
  HUGO_SUPPORTED=0
  RCLONE_SUPPORTED=0
fi

# ---------------------------------------------------------------------------
# Hugo: dry-run contract, pinned install, smoke, extras note, uninstall
# ---------------------------------------------------------------------------
if [ "$HUGO_SUPPORTED" -eq 1 ]; then
  hugo_bin="$WORK/hugo-bin"
  hugo_share="$WORK/hugo-share"
  hugo_path=$(sh "$HUGO_SCRIPT" --dry-run --version "$HUGO_VER" \
    --install-dir "$hugo_bin" --print-path 2>/dev/null)
  if [ "$hugo_path" = "$hugo_bin" ]; then
    ok 'hugo --dry-run --print-path prints the install dir'
  else
    bad "hugo --print-path printed '$hugo_path', expected '$hugo_bin'"
  fi

  hugo_ok=0
  if sh "$HUGO_SCRIPT" --version "$HUGO_VER" --install-dir "$hugo_bin" \
      --share-dir "$hugo_share" --yes >"$WORK/hugo-install.log" 2>&1; then
    ok 'hugo pinned install exits 0'
  else
    bad 'hugo pinned install failed (see log below)'
    sed 's/^/    /' "$WORK/hugo-install.log"
  fi

  if [ -x "$hugo_bin/hugo" ]; then
    hugo_line=$("$hugo_bin/hugo" version 2>/dev/null | head -n 1)
    if contains "$hugo_line" "$HUGO_VER"; then
      hugo_ok=1
      ok "hugo version runs and reports $HUGO_VER"
    else
      bad "hugo version printed '$hugo_line'"
    fi
  else
    bad 'hugo binary missing after install'
  fi

  if ls "$hugo_share"/man/man1/hugo.1* >/dev/null 2>&1; then
    ok 'hugo manpage installed under the share dir'
  elif command -v gzip >/dev/null 2>&1; then
    bad 'hugo manpage missing although gzip is available'
  else
    note 'hugo manpage skipped (gzip not available in guest)'
  fi

  if [ "$hugo_ok" -ne 1 ]; then
    note 'hugo uninstall assert skipped (install already failed)'
  elif sh "$HUGO_SCRIPT" --uninstall --yes --install-dir "$hugo_bin" \
      --share-dir "$hugo_share" >"$WORK/hugo-uninstall.log" 2>&1 \
      && [ ! -e "$hugo_bin/hugo" ]; then
    ok 'hugo uninstall removes the binary'
  else
    bad 'hugo uninstall did not remove the binary cleanly'
    sed 's/^/    /' "$WORK/hugo-uninstall.log"
  fi
fi

# ---------------------------------------------------------------------------
# Rclone: dry-run contract + pinned install, or the DragonFly refusal
# ---------------------------------------------------------------------------
rclone_bin="$WORK/rclone-bin"
rclone_share="$WORK/rclone-share"
if [ "$RCLONE_SUPPORTED" -eq 1 ]; then
  rclone_path=$(sh "$RCLONE_SCRIPT" --dry-run --version "$RCLONE_VER" \
    --install-dir "$rclone_bin" --print-path 2>/dev/null)
  if [ "$rclone_path" = "$rclone_bin" ]; then
    ok 'rclone --dry-run --print-path prints the install dir'
  else
    bad "rclone --print-path printed '$rclone_path', expected '$rclone_bin'"
  fi
  sh "$RCLONE_SCRIPT" --dry-run --version "$RCLONE_VER" \
      --install-dir "$rclone_bin" --print-env >"$WORK/rclone-print-env.txt" 2>/dev/null
  rclone_env_ok=0
  while IFS= read -r _env_line || [ -n "${_env_line}" ]; do
    if [ "${_env_line}" = "RCLONE_DIR=$rclone_bin" ]; then
      rclone_env_ok=1
    fi
  done < "$WORK/rclone-print-env.txt"
  if [ "$rclone_env_ok" -eq 1 ]; then
    ok 'rclone --print-env reports the same dir'
  else
    bad 'rclone --print-env RCLONE_DIR mismatch'
    sed 's/^/    /' "$WORK/rclone-print-env.txt"
  fi

  rclone_ok=0
  if sh "$RCLONE_SCRIPT" --version "$RCLONE_VER" --install-dir "$rclone_bin" \
      --share-dir "$rclone_share" --yes >"$WORK/rclone-install.log" 2>&1; then
    ok 'rclone pinned install exits 0'
  else
    bad 'rclone pinned install failed (see log below)'
    sed 's/^/    /' "$WORK/rclone-install.log"
  fi

  if [ -x "$rclone_bin/rclone" ]; then
    rclone_line=$(unset RCLONE_VERSION; "$rclone_bin/rclone" version 2>/dev/null | head -n 1)
    if contains "$rclone_line" "$RCLONE_VER"; then
      rclone_ok=1
      ok "rclone version runs and reports $RCLONE_VER"
    else
      bad "rclone version printed '$rclone_line'"
    fi
  else
    bad 'rclone binary missing after install'
  fi

  if [ -f "$rclone_share/powershell/completions/rclone.ps1" ]; then
    ok 'rclone PowerShell completion installed'
  else
    note 'rclone PowerShell completion not auto-detected in this guest (informational)'
  fi

  if [ "$rclone_ok" -ne 1 ]; then
    note 'rclone uninstall assert skipped (install already failed)'
  elif sh "$RCLONE_SCRIPT" --uninstall --yes --install-dir "$rclone_bin" \
      --share-dir "$rclone_share" >"$WORK/rclone-uninstall.log" 2>&1 \
      && [ ! -e "$rclone_bin/rclone" ]; then
    ok 'rclone uninstall removes the binary'
  else
    bad 'rclone uninstall did not remove the binary cleanly'
    sed 's/^/    /' "$WORK/rclone-uninstall.log"
  fi
else
  rclone_out=$(sh "$RCLONE_SCRIPT" --version "$RCLONE_VER" \
    --install-dir "$rclone_bin" --yes 2>&1)
  rclone_rc=$?
  if [ "$rclone_rc" -ne 0 ] && contains "$rclone_out" 'no DragonFly BSD binary'; then
    ok 'rclone refuses DragonFly BSD (no official binary)'
  else
    bad "rclone on DragonFly should refuse (rc=$rclone_rc, output: $rclone_out)"
  fi
fi

# ---------------------------------------------------------------------------
# Dart Sass: documented refusal on BSD/Solaris (no native binary exists)
# ---------------------------------------------------------------------------
sass_out=$(sh "$SASS_SCRIPT" --version latest \
  --install-dir "$WORK/sass-bin" --yes 2>&1)
sass_rc=$?
if [ "$sass_rc" -ne 0 ] \
    && contains "$sass_out" "publishes no official binary for $OS_NAME"; then
  ok "dart-sass refuses $OS_NAME with package-manager guidance"
else
  bad "dart-sass on $OS_NAME should refuse (rc=$sass_rc, output: $sass_out)"
fi

printf 'vm-trial: %s passed, %s failed (guest %s %s)\n' "$PASSES" "$FAILS" "$OS_NAME" "$OS_ARCH"
[ "$FAILS" -eq 0 ]
