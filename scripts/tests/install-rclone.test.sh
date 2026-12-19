#!/bin/sh
# Integration tests for scripts/install-rclone.sh on Linux (POSIX sh).
# Usage: sh scripts/tests/install-rclone.test.sh [installer] [workdir]
# Without arguments the installer next to this directory is used.
#
# Most install cases run against a local fixture release (a tiny dummy
# rclone zip served from 127.0.0.1) so the suite does not download the real
# 30 MB archives repeatedly. A smaller set of dry-run/dry-probe cases uses
# the real hosts. Set RCLONE_TEST_NO_NETWORK=1 to skip the network cases.
set -u

TEST_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
RCLONE_SCRIPT=${1:-"$TEST_DIR/../install-rclone.sh"}
case "$RCLONE_SCRIPT" in
  /*) : ;;
  *) RCLONE_SCRIPT="$(pwd)/$RCLONE_SCRIPT" ;;
esac
if [ ! -f "$RCLONE_SCRIPT" ]; then
  printf 'error: installer not found: %s\n' "$RCLONE_SCRIPT" >&2
  exit 1
fi
WORK=${2:-}
if [ -z "$WORK" ]; then
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/rclone-installer-tests.XXXXXX") \
    || { printf 'error: could not create a temporary directory\n' >&2; exit 1; }
fi
KEEP=${KEEP:-0}
NO_NETWORK=${RCLONE_TEST_NO_NETWORK:-0}

clean_work() {
  if [ -n "${SERVER_PID:-}" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
  fi
  if [ -d "$WORK" ]; then
    chmod -R u+rwX "$WORK" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}

clean_work
mkdir -p "$WORK" || exit 1

TOTAL=0
PASS=0
FAIL=0
SERVER_PID=''

finish_tests() {
  printf '\nRclone tests: %s checks, %s passed, %s failed\n' "$TOTAL" "$PASS" "$FAIL"
  if [ "$KEEP" -ne 1 ] && [ "$FAIL" -eq 0 ]; then
    clean_work
  else
    printf 'artifacts kept in %s\n' "$WORK"
  fi
  [ "$FAIL" -eq 0 ] || exit 1
  exit 0
}
trap finish_tests EXIT

t() { # t "description" command args...
  tt_desc=$1
  shift
  TOTAL=$((TOTAL + 1))
  if "$@" >/dev/null 2>&1; then
    PASS=$((PASS + 1))
    printf 'PASS  %s\n' "$tt_desc"
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  %s\n' "$tt_desc"
  fi
}

skip() {
  printf 'SKIP  %s\n' "$1"
}

rc_is() { [ "$1" -eq "$2" ]; }
has_file() { [ -s "$1" ]; }
has_no_file() { [ ! -e "$1" ]; }
# Line-based text helpers in pure shell: BSD/Solaris grep(1) lacks the GNU
# -E/-F/-x flags these suites relied on, which made every regex assertion
# fail on illumos even when the installer output was correct.
line_matches() {
  [ -f "$2" ] || return 1
  LM_PAT=$1 awk '$0 ~ ENVIRON["LM_PAT"] { found=1 } END { exit(found ? 0 : 1) }' "$2"
}
line_contains() {
  [ -f "$2" ] || return 1
  while IFS= read -r _lc_line || [ -n "${_lc_line}" ]; do
    case "${_lc_line}" in
      *"$1"*) return 0 ;;
    esac
  done < "$2"
  return 1
}
line_equals() {
  [ -f "$2" ] || return 1
  while IFS= read -r _le_line || [ -n "${_le_line}" ]; do
    [ "${_le_line}" = "$1" ] && return 0
  done < "$2"
  return 1
}
line_count_is() {
  [ -f "$2" ] || return 1
  LM_PAT=$1 LM_N=$3 awk '$0 ~ ENVIRON["LM_PAT"] { n++ } END { exit((n+0) == ENVIRON["LM_N"] ? 0 : 1) }' "$2"
}
has_text() { line_matches "$1" "$2"; }
lacks_text() { ! line_matches "$1" "$2"; }
has_line() { line_equals "$1" "$2"; }
contains_text() { line_contains "$1" "$2"; }
file_is() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
gzip_is_man() { gzip -dc "$1" 2>/dev/null | head -n 3 | grep -q '^\.TH'; }
rclone_version_has() { "$1" version 2>&1 | grep -q -- "$2"; }
hash_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v sha256 >/dev/null 2>&1; then
    sha256 "$1" 2>/dev/null | awk '{print $NF}'
  elif command -v digest >/dev/null 2>&1; then
    digest -a sha256 "$1" 2>/dev/null | awk '{print $NF}'
  else
    printf 'unknown'
  fi
}

detect_shells() {
  ds=''
  for xs in bash fish zsh powershell; do
    if [ "$xs" = powershell ]; then
      if command -v powershell >/dev/null 2>&1 \
        || command -v powershell.exe >/dev/null 2>&1 \
        || command -v pwsh >/dev/null 2>&1; then
        ds="$ds powershell"
      fi
    else
      if command -v "$xs" >/dev/null 2>&1; then
        ds="$ds $xs"
      elif [ -r /etc/shells ] \
        && grep -Eq "^[[:space:]]*/[^[:space:]]*/${xs}[[:space:]]*$" /etc/shells; then
        ds="$ds $xs"
      fi
    fi
  done
  printf '%s' "${ds# }"
}

run_rclone() {
  rh_out=$1
  rh_err=$2
  shift 2
  sh "$RCLONE_SCRIPT" "$@" >"$rh_out" 2>"$rh_err"
  RH_RC=$?
}

run_cmd() {
  rc_out=$1
  rc_err=$2
  shift 2
  "$@" >"$rc_out" 2>"$rc_err"
  RC=$?
}

run_pipe() {
  rpp_out=$1
  rpp_err=$2
  rpp_script=$3
  shift 3
  cat "$rpp_script" | "$@" >"$rpp_out" 2>"$rpp_err"
  PIPE_RC=$?
}

# make_uname DIR SYSTEM ARCH -- fake uname for platform-specific dry runs
make_uname() {
  mu_dir=$1
  mu_sys=$2
  mu_arch=$3
  mkdir -p "$mu_dir"
  cat > "$mu_dir/uname" <<EOF
#!/bin/sh
case "\$1" in
  -s) echo "$mu_sys" ;;
  -m) echo "$mu_arch" ;;
  -o) echo "$mu_sys" ;;
  *) echo "$mu_sys" ;;
esac
EOF
  chmod +x "$mu_dir/uname"
}

# make_fake_sudo DIR MODE -- MODE is ok, write, authfail, or fail. "write"
# temporarily makes FAKE_SUDO_SYSROOT (and its bin/share) writable and runs
# the command as the current user, simulating a successful privileged write.
# "authfail" passes the passwordless probe but fails the real write; no mode
# may ever run sudo without -n (that would be an interactive prompt attempt).
# A failing run0 and busctl shim are added too; make_fake_run0 replaces them.
make_fake_sudo() {
  mf_dir=$1
  mf_mode=$2
  mkdir -p "$mf_dir"
  case "$mf_mode" in
    ok)
      cat > "$mf_dir/sudo" <<'EOF'
#!/bin/sh
exit 0
EOF
      ;;
    write)
      cat > "$mf_dir/sudo" <<'EOF'
#!/bin/sh
for fs_arg in "$@"; do
  case "$fs_arg" in
    *'id -u'*) exit 0 ;;
  esac
done
case "${1:-}" in
  -n) shift ;;
  *) : > "$(dirname "$0")/prompted" ;;
esac
if [ -n "${FAKE_SUDO_SYSROOT:-}" ]; then
  chmod 0755 "$FAKE_SUDO_SYSROOT" 2>/dev/null || true
  for fs_dir in "$FAKE_SUDO_SYSROOT/bin" "$FAKE_SUDO_SYSROOT/share"; do
    [ -d "$fs_dir" ] && chmod 0755 "$fs_dir" 2>/dev/null || true
  done
fi
"$@"
fs_rc=$?
if [ -n "${FAKE_SUDO_SYSROOT:-}" ]; then
  for fs_dir in "$FAKE_SUDO_SYSROOT/bin" "$FAKE_SUDO_SYSROOT/share"; do
    [ -d "$fs_dir" ] && chmod 0555 "$fs_dir" 2>/dev/null || true
  done
  chmod 0555 "$FAKE_SUDO_SYSROOT" 2>/dev/null || true
fi
exit "$fs_rc"
EOF
      ;;
    authfail)
      cat > "$mf_dir/sudo" <<'EOF'
#!/bin/sh
for fs_arg in "$@"; do
  case "$fs_arg" in
    *'id -u'*) exit 0 ;;
  esac
done
case "${1:-}" in
  -n) : ;;
  *) : > "$(dirname "$0")/prompted" ;;
esac
exit 1
EOF
      ;;
    *)
      cat > "$mf_dir/sudo" <<'EOF'
#!/bin/sh
case "${1:-}" in
  -n) : ;;
  *) : > "$(dirname "$0")/prompted" ;;
esac
exit 1
EOF
      ;;
  esac
  printf '#!/bin/sh\nexit 1\n' > "$mf_dir/run0"
  printf '#!/bin/sh\nexit 1\n' > "$mf_dir/busctl"
  chmod +x "$mf_dir/sudo" "$mf_dir/run0" "$mf_dir/busctl"
}

# make_fake_run0 DIR MODE -- MODE is ok, write, or fail. "write" temporarily
# makes FAKE_RUN0_SYSROOT writable and runs the command as the current user.
# The probe and the non-interactive write must use --no-ask-password; any
# other invocation records a prompt.
make_fake_run0() {
  mr_dir=$1
  mr_mode=$2
  mkdir -p "$mr_dir"
  case "$mr_mode" in
    ok)
      cat > "$mr_dir/run0" <<'EOF'
#!/bin/sh
case "${1:-}" in
  --no-ask-password) shift ;;
  *) : > "$(dirname "$0")/prompted"; exit 1 ;;
esac
exit 0
EOF
      ;;
    write)
      cat > "$mr_dir/run0" <<'EOF'
#!/bin/sh
for fr_arg in "$@"; do
  case "$fr_arg" in
    *'id -u'*) exit 0 ;;
  esac
done
printf 'call\n' >> "$(dirname "$0")/calls"
case "${1:-}" in
  --no-ask-password) shift ;;
  *) : > "$(dirname "$0")/prompted" ;;
esac
if [ -n "${FAKE_RUN0_SYSROOT:-}" ]; then
  chmod 0755 "$FAKE_RUN0_SYSROOT" 2>/dev/null || true
  for fr_dir in "$FAKE_RUN0_SYSROOT/bin" "$FAKE_RUN0_SYSROOT/share"; do
    [ -d "$fr_dir" ] && chmod 0755 "$fr_dir" 2>/dev/null || true
  done
fi
"$@"
fr_rc=$?
if [ -n "${FAKE_RUN0_SYSROOT:-}" ]; then
  for fr_dir in "$FAKE_RUN0_SYSROOT/bin" "$FAKE_RUN0_SYSROOT/share"; do
    [ -d "$fr_dir" ] && chmod 0555 "$fr_dir" 2>/dev/null || true
  done
  chmod 0555 "$FAKE_RUN0_SYSROOT" 2>/dev/null || true
fi
exit "$fr_rc"
EOF
      ;;
    *)
      cat > "$mr_dir/run0" <<'EOF'
#!/bin/sh
case "${1:-}" in
  --no-ask-password) : ;;
  *) : > "$(dirname "$0")/prompted" ;;
esac
exit 1
EOF
      ;;
  esac
  printf '#!/bin/sh\nexit 0\n' > "$mr_dir/busctl"
  chmod +x "$mr_dir/run0" "$mr_dir/busctl"
}

make_fake_no_polkit() {
  printf '#!/bin/sh\nexit 1\n' > "$1/busctl"
  chmod +x "$1/busctl"
}

posix_nonroot() {
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) return 1 ;;
  esac
  [ "$(id -u 2>/dev/null || printf '1')" != '0' ]
}

pty_supported() {
  command -v script >/dev/null 2>&1 || return 1
  [ "$(script -qec 'printf probe-ok' /dev/null 2>/dev/null)" = 'probe-ok' ]
}

pty_link() {
  pl_link="$WORK/pty-installer"
  ln -sf "$1" "$pl_link" 2>/dev/null || cp "$1" "$pl_link" || return 1
  printf '%s' "$pl_link"
}

run_pty() {
  rp_out=$1
  rp_err=$2
  rp_script=$3
  rp_path=$4
  rp_home=$5
  shift 5
  rp_cmd="env PATH='$rp_path' HOME='$rp_home' sh '$rp_script'"
  for rp_arg in "$@"; do
    rp_cmd="$rp_cmd '$rp_arg'"
  done
  env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u NETLIFY -u CF_PAGES \
    -u BUILD_ID -u TRAVIS -u CIRCLECI \
    script -qec "$rp_cmd" /dev/null >"$rp_out" 2>"$rp_err"
  PTY_RC=$?
}

run_pipe_pty() {
  rpp_out=$1
  rpp_err=$2
  rpp_script=$3
  rpp_path=$4
  rpp_home=$5
  shift 5
  rpp_cmd="cat '$rpp_script' | env PATH='$rpp_path' HOME='$rpp_home' sh -s --"
  for rpp_arg in "$@"; do
    rpp_cmd="$rpp_cmd '$rpp_arg'"
  done
  env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u NETLIFY -u CF_PAGES \
    -u BUILD_ID -u TRAVIS -u CIRCLECI \
    script -qec "$rpp_cmd" /dev/null >"$rpp_out" 2>"$rpp_err"
  PIPE_PTY_RC=$?
}

run_pipe_pty_input() {
  rppi_out=$1
  rppi_err=$2
  rppi_input=$3
  rppi_script=$4
  rppi_path=$5
  rppi_home=$6
  shift 6
  rppi_cmd="cat '$rppi_script' | env PATH='$rppi_path' HOME='$rppi_home' sh -s --"
  for rppi_arg in "$@"; do
    rppi_cmd="$rppi_cmd '$rppi_arg'"
  done
  printf '%s\n' "$rppi_input" | env -u CI -u GITHUB_ACTIONS -u GITLAB_CI \
    -u NETLIFY -u CF_PAGES -u BUILD_ID -u TRAVIS -u CIRCLECI \
    script -qec "$rppi_cmd" /dev/null >"$rppi_out" 2>"$rppi_err"
  PIPE_PTY_RC=$?
}

DETECTED="$(detect_shells)"
printf 'Rclone installer tests\n'
printf '  script : %s\n' "$RCLONE_SCRIPT"
printf '  sha256 : %s\n' "$(hash_of "$RCLONE_SCRIPT")"
printf '  system : %s %s\n' "$(uname -s)" "$(uname -m)"
printf '  sh     : %s\n' "$(readlink -f /bin/sh 2>/dev/null || printf /bin/sh)"
printf '  shells : %s\n\n' "${DETECTED:-none}"

# Expected asset OS/arch tokens for the host, so dry-run and fixture
# assertions follow the real host instead of assuming Linux.
case "$(uname -s)" in
  Linux) EXPECT_ASSET_OS='linux' ;;
  Darwin) EXPECT_ASSET_OS='osx' ;;
  FreeBSD) EXPECT_ASSET_OS='freebsd' ;;
  OpenBSD) EXPECT_ASSET_OS='openbsd' ;;
  NetBSD) EXPECT_ASSET_OS='netbsd' ;;
  DragonFly) EXPECT_ASSET_OS='dragonfly' ;;
  SunOS) EXPECT_ASSET_OS='solaris' ;;
  MINGW*|MSYS*|CYGWIN*) EXPECT_ASSET_OS='windows' ;;
  *) EXPECT_ASSET_OS='linux' ;;
esac
case "$(uname -m)" in
  x86_64|amd64) EXPECT_ASSET_ARCH='amd64' ;;
  aarch64|arm64) EXPECT_ASSET_ARCH='arm64' ;;
  i386|i486|i586|i686|x86) EXPECT_ASSET_ARCH='386' ;;
  *) EXPECT_ASSET_ARCH='amd64' ;;
esac
# Oldest Rclone release publishing an asset for this OS (Solaris starts at
# v1.40; the other BSDs at v0.96-era names follow the linux-style scheme).
case "$EXPECT_ASSET_OS" in
  solaris) OLDEST_VER='1.40' ;;
  *) OLDEST_VER='0.96' ;;
esac

# The fixture builder/server need a Python 3 interpreter; BSD package names
# differ (python313 on NetBSD, python3 elsewhere), so resolve it once here.
PYTHON_BIN=''
for _py in python3 python3.13 python3.12 python3.11 python3.10; do
  if command -v "$_py" >/dev/null 2>&1; then
    PYTHON_BIN=$_py
    break
  fi
done

# ---------------------------------------------------------------------------
# Help and argument validation (no network)
# ---------------------------------------------------------------------------

run_rclone "$WORK/help.out" "$WORK/help.err" --help
t "help exits 0" rc_is "$RH_RC" 0
t "help prints a usage line" has_text 'Usage:' "$WORK/help.out"
t "help documents --beta" contains_text '--beta' "$WORK/help.out"
t "help documents --mandb" contains_text '--mandb' "$WORK/help.out"
t "help documents --uninstall" contains_text '--uninstall' "$WORK/help.out"
t "help documents --user" contains_text '--user' "$WORK/help.out"
t "help prefers sudo over run0" contains_text 'auto prefers sudo' "$WORK/help.out"

run_pipe "$WORK/pipe-help.out" "$WORK/pipe-help.err" "$RCLONE_SCRIPT" \
  env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u NETLIFY -u CF_PAGES \
  -u BUILD_ID -u TRAVIS -u CIRCLECI sh -s -- --help
t "help works when the installer is piped" rc_is "$PIPE_RC" 0
t "piped help prints the usage line" has_text 'Usage:' "$WORK/pipe-help.out"

run_rclone "$WORK/unknown.out" "$WORK/unknown.err" --bogus-option
t "unknown option is rejected" rc_is "$RH_RC" 1
t "unknown option is explained" has_text 'unknown option' "$WORK/unknown.err"

run_rclone "$WORK/beta-pin.out" "$WORK/beta-pin.err" --beta --version 1.76.1 --dry-run
t "--beta with a pinned version is rejected" rc_is "$RH_RC" 1
t "--beta/pinned conflict is explained" has_text 'cannot combine --beta' "$WORK/beta-pin.err"

run_rclone "$WORK/method.out" "$WORK/method.err" --method deb --dry-run --user
t "--method deb is rejected for now" rc_is "$RH_RC" 1
t "--method deb rejection is explained" has_text 'not supported' "$WORK/method.err"

run_rclone "$WORK/conflict1.out" "$WORK/conflict1.err" --user --system
t "--user refuses --system" rc_is "$RH_RC" 1
run_rclone "$WORK/conflict2.out" "$WORK/conflict2.err" --user --install-dir "$WORK/x"
t "--user refuses --install-dir" rc_is "$RH_RC" 1
run_rclone "$WORK/conflict3.out" "$WORK/conflict3.err" --uninstall --print-env
t "uninstall refuses --print-env" rc_is "$RH_RC" 1
run_rclone "$WORK/badtool.out" "$WORK/badtool.err" --escalation-tool=bogus --dry-run --user
t "invalid escalation tool is rejected" rc_is "$RH_RC" 1
t "invalid escalation tool explains choices" has_text 'use auto, sudo, run0, doas, or pfexec' "$WORK/badtool.err"
run_rclone "$WORK/badcomp.out" "$WORK/badcomp.err" --completions tcsh --dry-run --user
t "invalid completion shell is rejected" rc_is "$RH_RC" 1

# ---------------------------------------------------------------------------
# Dry-run contracts against the real hosts
# ---------------------------------------------------------------------------

net_ok() {
  [ "$NO_NETWORK" -ne 1 ] || return 1
  curl -fsS --max-time 15 -o /dev/null "https://downloads.rclone.org/version.txt" 2>/dev/null
}

if net_ok; then
  run_rclone "$WORK/dry.out" "$WORK/dry.err" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "pinned dry-run exits 0" rc_is "$RH_RC" 0
  t "pinned dry-run reports the version" has_line 'version=1.76.1' "$WORK/dry.out"
  t "pinned dry-run reports the asset" has_line "asset=rclone-v1.76.1-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip" "$WORK/dry.out"
  t "pinned dry-run reports the GitHub URL" has_text "github.com/rclone/rclone/releases/download/v1.76.1/rclone-v1.76.1-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip" "$WORK/dry.out"
  t "--user targets the per-user bin directory" has_line "install_dir=$HOME/.local/bin" "$WORK/dry.out"
  t "--user disables escalation" has_line 'escalation=none' "$WORK/dry.out"

  run_rclone "$WORK/dry-old.out" "$WORK/dry-old.err" --dry-run --version "$OLDEST_VER" --user --no-man --no-completions
  t "oldest version dry-run exits 0" rc_is "$RH_RC" 0
  t "oldest version resolves its asset" has_line "asset=rclone-v${OLDEST_VER}-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip" "$WORK/dry-old.out"

  run_rclone "$WORK/dry-140.out" "$WORK/dry-140.err" --dry-run --version 1.40 --user --no-man --no-completions
  t "v1.40 dry-run exits 0" rc_is "$RH_RC" 0
  t "v1.40 resolves its asset" has_line "asset=rclone-v1.40-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip" "$WORK/dry-140.out"

  run_rclone "$WORK/dry-latest.out" "$WORK/dry-latest.err" --dry-run --user --no-man --no-completions
  t "latest dry-run exits 0" rc_is "$RH_RC" 0
  t "latest resolves a concrete version" has_text '^version=1\.' "$WORK/dry-latest.out"

  run_rclone "$WORK/dry-beta.out" "$WORK/dry-beta.err" --dry-run --beta --user --no-man --no-completions
  t "beta dry-run exits 0" rc_is "$RH_RC" 0
  t "beta dry-run reports the rolling asset" has_line "asset=rclone-beta-latest-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip" "$WORK/dry-beta.out"
  t "beta dry-run reports a beta version" has_text '^version=.*-beta\.' "$WORK/dry-beta.out"

  run_rclone "$WORK/printenv.out" "$WORK/printenv.err" --print-env --dry-run --version 1.76.1 --user --no-man --no-completions
  t "--print-env exits 0" rc_is "$RH_RC" 0
  t "--print-env reports RCLONE_VERSION" has_text '^RCLONE_VERSION=1\.76\.1$' "$WORK/printenv.out"
  t "--print-env reports RCLONE_BIN" has_text '^RCLONE_BIN=' "$WORK/printenv.out"

  # Platform dry-runs with a fake uname (real asset probes, no downloads).
  make_uname "$WORK/uname-linux-arm64" Linux aarch64
  run_cmd "$WORK/plat1.out" "$WORK/plat1.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-linux-arm64:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "Linux arm64 dry-run exits 0" rc_is "$RC" 0
  t "Linux arm64 resolves the arm64 asset" has_line 'asset=rclone-v1.76.1-linux-arm64.zip' "$WORK/plat1.out"

  make_uname "$WORK/uname-darwin-arm64" Darwin arm64
  run_cmd "$WORK/plat2.out" "$WORK/plat2.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-darwin-arm64:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "macOS arm64 dry-run exits 0" rc_is "$RC" 0
  t "macOS arm64 resolves the osx-arm64 asset" has_line 'asset=rclone-v1.76.1-osx-arm64.zip' "$WORK/plat2.out"

  run_cmd "$WORK/plat3.out" "$WORK/plat3.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-darwin-arm64:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.54.0 --user --no-man --no-completions
  t "pre-arm64 macOS dry-run exits 0" rc_is "$RC" 0
  t "pre-arm64 macOS falls back to osx-amd64" has_line 'asset=rclone-v1.54.0-osx-amd64.zip' "$WORK/plat3.out"

  make_uname "$WORK/uname-freebsd" FreeBSD amd64
  run_cmd "$WORK/plat4.out" "$WORK/plat4.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-freebsd:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "FreeBSD dry-run exits 0" rc_is "$RC" 0
  t "FreeBSD resolves the freebsd asset" has_line 'asset=rclone-v1.76.1-freebsd-amd64.zip' "$WORK/plat4.out"

  make_uname "$WORK/uname-openbsd-arm64" OpenBSD aarch64
  run_cmd "$WORK/plat5.out" "$WORK/plat5.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-openbsd-arm64:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "OpenBSD arm64 has no asset and fails" rc_is "$RC" 1

  make_uname "$WORK/uname-solaris" SunOS i86pc
  run_cmd "$WORK/plat6.out" "$WORK/plat6.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-solaris:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "Solaris dry-run exits 0" rc_is "$RC" 0
  t "Solaris resolves the solaris asset" has_line 'asset=rclone-v1.76.1-solaris-amd64.zip' "$WORK/plat6.out"

  make_uname "$WORK/uname-dragonfly" DragonFly amd64
  run_cmd "$WORK/plat7.out" "$WORK/plat7.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-dragonfly:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "DragonFly is rejected" rc_is "$RC" 1
  t "DragonFly rejection is explained" has_text 'no DragonFly BSD binary' "$WORK/plat7.err"

  make_uname "$WORK/uname-aix" AIX ppc64
  run_cmd "$WORK/plat8.out" "$WORK/plat8.err" \
    env RUNNER_ARCH= PATH="$WORK/uname-aix:$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "AIX is rejected in this version" rc_is "$RC" 1
  t "AIX rejection is explained" has_text 'does not support AIX' "$WORK/plat8.err"

  run_cmd "$WORK/plat9.out" "$WORK/plat9.err" \
    env RUNNER_ARCH= TERMUX_VERSION=2024.01 PATH="$PATH" HOME="$WORK/plat-home" \
    sh "$RCLONE_SCRIPT" --dry-run --version 1.76.1 --user --no-man --no-completions
  t "Termux is rejected with pkg guidance" rc_is "$RC" 1
  t "Termux rejection names pkg" has_text 'pkg install rclone' "$WORK/plat9.err"
else
  skip "network dry-run contracts (downloads.rclone.org unreachable or RCLONE_TEST_NO_NETWORK=1)"
fi

# ---------------------------------------------------------------------------
# Fixture release server (no large downloads)
# ---------------------------------------------------------------------------

FIXTURE_OK=0
if [ -n "$PYTHON_BIN" ]; then
  FIX_ROOT="$WORK/fixture-root"
  FIX_BUILD="$WORK/fixture-build"
  mkdir -p "$FIX_ROOT/v9.9.9" "$FIX_ROOT/rclone/rclone/releases/download/v9.9.9" \
    "$FIX_ROOT/v9.9.8" "$FIX_ROOT/rclone/rclone/releases/download/v9.9.8" \
    "$FIX_ROOT/beta" "$FIX_BUILD"
  cat > "$FIX_BUILD/rclone-dummy" <<'EOF'
#!/bin/sh
# Mimic real rclone: it reads RCLONE_VERSION as its --version flag and
# refuses to run while a non-boolean value is present in its environment.
if [ -n "${RCLONE_VERSION:-}" ]; then
  printf '%s\n' "CRITICAL: Invalid value when setting --version from environment variable RCLONE_VERSION=\"${RCLONE_VERSION}\"" >&2
  exit 1
fi
case "${1:-}" in
  version)
    printf '%s\n' 'rclone v9.9.9' '- os/version: linux (64 bit)'
    ;;
  completion)
    case "${2:-}" in
      powershell)
        printf '%s\n' 'dummy-completion-powershell'
        ;;
      bash | fish | zsh)
        if [ -n "${3:-}" ] && [ "${3}" != '-' ]; then
          printf '%s\n' "dummy-completion-$2" > "$3"
        else
          printf '%s\n' "dummy-completion-$2"
        fi
        ;;
      *) exit 1 ;;
    esac
    ;;
  *)
    printf '%s\n' "dummy rclone $*"
    ;;
esac
EOF
  printf '%s\n' '.TH RCLONE 1' '.SH NAME' 'rclone - dummy fixture manpage' > "$FIX_BUILD/rclone.1"
  FIX_ASSET="rclone-v9.9.9-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip"
  if "$PYTHON_BIN" - "$FIX_BUILD" "$WORK/$FIX_ASSET" <<'PYEOF'
import pathlib, sys, zipfile
build = pathlib.Path(sys.argv[1])
zip_path = sys.argv[2]
dummy = (build / "rclone-dummy").read_bytes()
man = (build / "rclone.1").read_bytes()
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
    info = zipfile.ZipInfo("rclone-v9.9.9-linux-amd64/rclone")
    info.external_attr = 0o755 << 16
    z.writestr(info, dummy)
    z.writestr("rclone-v9.9.9-linux-amd64/rclone.1", man)
    z.writestr("rclone-v9.9.9-linux-amd64/README.txt", "dummy fixture\n")
PYEOF
  then
    FIX_ZIP_HASH="$(hash_of "$WORK/$FIX_ASSET")"
    cp "$WORK/$FIX_ASSET" "$FIX_ROOT/v9.9.9/$FIX_ASSET"
    cp "$WORK/$FIX_ASSET" "$FIX_ROOT/rclone/rclone/releases/download/v9.9.9/$FIX_ASSET"
    cp "$WORK/$FIX_ASSET" "$FIX_ROOT/v9.9.8/rclone-v9.9.8-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip"
    cp "$WORK/$FIX_ASSET" "$FIX_ROOT/rclone/rclone/releases/download/v9.9.8/rclone-v9.9.8-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip"
    cp "$WORK/$FIX_ASSET" "$FIX_ROOT/beta/rclone-beta-latest-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip"
    printf '%s\n' 'rclone v9.9.9-beta.1.abc1234' > "$FIX_ROOT/beta/version.txt"
    for d in "$FIX_ROOT/v9.9.9" "$FIX_ROOT/rclone/rclone/releases/download/v9.9.9"; do
      {
        printf '%s\n' '-----BEGIN PGP SIGNED MESSAGE-----' 'Hash: SHA256' ''
        printf '%s  %s\n' "$FIX_ZIP_HASH" "$FIX_ASSET"
        printf '%s\n' '-----BEGIN PGP SIGNATURE-----' '' 'dummy-signature' '-----END PGP SIGNATURE-----'
      } > "$d/SHA256SUMS"
    done
    for d in "$FIX_ROOT/v9.9.8" "$FIX_ROOT/rclone/rclone/releases/download/v9.9.8"; do
      {
        printf '%s\n' '-----BEGIN PGP SIGNED MESSAGE-----' 'Hash: SHA256' ''
        printf '%s  %s\n' '0000000000000000000000000000000000000000000000000000000000000000' "rclone-v9.9.8-${EXPECT_ASSET_OS}-${EXPECT_ASSET_ARCH}.zip"
        printf '%s\n' '-----BEGIN PGP SIGNATURE-----' '' 'dummy-signature' '-----END PGP SIGNATURE-----'
      } > "$d/SHA256SUMS"
    done
    FIXTURE_OK=1
  fi
fi

PORT=''
if [ "$FIXTURE_OK" -eq 1 ]; then
  PORT=$("$PYTHON_BIN" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')
  "$PYTHON_BIN" -m http.server "$PORT" --bind 127.0.0.1 --directory "$FIX_ROOT" \
    >"$WORK/http.log" 2>&1 &
  SERVER_PID=$!
  fix_try=0
  while [ "$fix_try" -lt 50 ]; do
    if curl -fsS -o /dev/null "http://127.0.0.1:${PORT}/" 2>/dev/null; then
      break
    fi
    fix_try=$((fix_try + 1))
    sleep 0.2 2>/dev/null || sleep 1
  done
  if ! curl -fsS -o /dev/null "http://127.0.0.1:${PORT}/v9.9.9/$FIX_ASSET" 2>/dev/null; then
    FIXTURE_OK=0
    printf 'fixture server did not come up; log follows\n' >&2
    cat "$WORK/http.log" >&2 2>/dev/null || true
  fi
fi

# make_patched OUT -- installer copy wired to the fixture server hosts
make_patched() {
  mp_out=$1
  sed -e "s|https://github.com/\${RCLONE_REPO}|http://127.0.0.1:${PORT}/\${RCLONE_REPO}|g" \
      -e "s|https://downloads.rclone.org|http://127.0.0.1:${PORT}|g" \
      -e "s|https://beta.rclone.org|http://127.0.0.1:${PORT}/beta|g" \
      "$RCLONE_SCRIPT" > "$mp_out"
  chmod +x "$mp_out"
}

if [ "$FIXTURE_OK" -eq 1 ]; then
  PATCHED="$WORK/install-rclone-fixture.sh"
  make_patched "$PATCHED"

  # --- user install with manpage + completions ---
  run_cmd "$WORK/fix1.out" "$WORK/fix1.err" \
    env HOME="$WORK/home1" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.9 --user --yes --completions bash,fish,zsh,powershell
  t "fixture user install exits 0" rc_is "$RC" 0
  t "fixture binary is installed" has_file "$WORK/home1/.local/bin/rclone"
  t "fixture binary runs and reports its version" rclone_version_has "$WORK/home1/.local/bin/rclone" 'v9.9.9'
  t "checksum verification succeeded" has_text 'checksum verification succeeded' "$WORK/fix1.err"
  t "manpage is installed gzipped" gzip_is_man "$WORK/home1/.local/share/man/man1/rclone.1.gz"
  t "bash completion is installed" has_file "$WORK/home1/.local/share/bash-completion/completions/rclone"
  t "fish completion is installed" has_file "$WORK/home1/.config/fish/completions/rclone.fish"
  t "powershell completion is installed" has_file "$WORK/home1/.local/share/powershell/completions/rclone.ps1"

  # --- idempotent second run ---
  fix_before="$(hash_of "$WORK/home1/.local/bin/rclone")"
  run_cmd "$WORK/fix2.out" "$WORK/fix2.err" \
    env HOME="$WORK/home1" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.9 --user --yes --completions bash,fish,zsh,powershell
  t "second run exits 0" rc_is "$RC" 0
  t "second run reports already installed" has_text 'already installed' "$WORK/fix2.err"
  t "second run leaves the binary untouched" test "$fix_before" = "$(hash_of "$WORK/home1/.local/bin/rclone")"

  # --- --no-man --no-completions ---
  run_cmd "$WORK/fix3.out" "$WORK/fix3.err" \
    env HOME="$WORK/home3" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.9 --user --yes --no-man --no-completions
  t "no-man install exits 0" rc_is "$RC" 0
  t "no-man install skips the manpage" has_no_file "$WORK/home3/.local/share/man/man1/rclone.1.gz"
  t "no-completions install skips completion files" has_no_file "$WORK/home3/.local/share/bash-completion/completions/rclone"

  # --- custom share dir ---
  run_cmd "$WORK/fix4.out" "$WORK/fix4.err" \
    env HOME="$WORK/home4" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.9 --user --yes --no-completions --share-dir "$WORK/share4"
  t "custom share-dir install exits 0" rc_is "$RC" 0
  t "custom share-dir receives the manpage" gzip_is_man "$WORK/share4/man/man1/rclone.1.gz"

  # --- checksum mismatch fails, --no-verify bypasses ---
  run_cmd "$WORK/fix5.out" "$WORK/fix5.err" \
    env HOME="$WORK/home5" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.8 --user --yes --no-man --no-completions
  t "checksum mismatch fails the install" rc_is "$RC" 1
  t "checksum mismatch is explained" has_text 'checksum mismatch' "$WORK/fix5.err"
  t "checksum mismatch leaves no binary" has_no_file "$WORK/home5/.local/bin/rclone"

  run_cmd "$WORK/fix6.out" "$WORK/fix6.err" \
    env HOME="$WORK/home5" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.8 --user --yes --no-man --no-completions --no-verify
  t "--no-verify installs despite the bad checksum file" rc_is "$RC" 0
  t "--no-verify binary is installed" has_file "$WORK/home5/.local/bin/rclone"

  # --- replace confirmation: no terminal means --yes is required ---
  mkdir -p "$WORK/home6/.local/bin"
  printf '%s\n' '#!/bin/sh' 'echo "rclone v1.0.0"' > "$WORK/home6/.local/bin/rclone"
  chmod +x "$WORK/home6/.local/bin/rclone"
  run_cmd "$WORK/fix7.out" "$WORK/fix7.err" \
    env HOME="$WORK/home6" RUNNER_ARCH= sh "$PATCHED" \
    --version 9.9.9 --user --no-man --no-completions </dev/null
  t "replace without terminal and without --yes fails" rc_is "$RC" 1
  t "replace failure explains --yes" has_text 'pass --yes' "$WORK/fix7.err"
  t "declined replace keeps the old binary" rclone_version_has "$WORK/home6/.local/bin/rclone" 'v1.0.0'

  # --- beta fixture install (no checksum on the beta channel) ---
  run_cmd "$WORK/fix8.out" "$WORK/fix8.err" \
    env HOME="$WORK/home8" RUNNER_ARCH= sh "$PATCHED" \
    --beta --user --yes --no-man --no-completions
  t "beta fixture install exits 0" rc_is "$RC" 0
  t "beta install warns about missing checksum" has_text 'no checksum file' "$WORK/fix8.err"
  t "beta binary is installed" has_file "$WORK/home8/.local/bin/rclone"

  # --- RCLONE_VERSION env must not break the installer's rclone calls ---
  run_cmd "$WORK/env1.out" "$WORK/env1.err" \
    env HOME="$WORK/home-env" RUNNER_ARCH= RCLONE_VERSION=9.9.9 sh "$PATCHED" \
    --user --yes --no-man --completions bash
  t "install with RCLONE_VERSION env exits 0" rc_is "$RC" 0
  t "env-version fixture binary is installed" has_file "$WORK/home-env/.local/bin/rclone"
  t "env-version completion still generates" has_file "$WORK/home-env/.local/share/bash-completion/completions/rclone"
  run_cmd "$WORK/env2.out" "$WORK/env2.err" \
    env HOME="$WORK/home-env" RUNNER_ARCH= RCLONE_VERSION=9.9.9 sh "$PATCHED" \
    --user --yes --no-man --completions bash
  t "already-installed probe works with RCLONE_VERSION env" rc_is "$RC" 0
  t "already-installed probe reports the installed version" has_text 'already installed' "$WORK/env2.err"

  # --- scoped mandb: default off, --mandb runs mandb -c -p only (Linux) or
# makewhatis on BSD. Solaris/illumos have neither command, and the
# installer deliberately does nothing there, so skip the cases on SunOS.
if [ "$(uname -s)" != 'SunOS' ]; then
  FAKE_MANDB_DIR="$WORK/fake-mandb"
  mkdir -p "$FAKE_MANDB_DIR"
  cat > "$FAKE_MANDB_DIR/mandb" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$WORK/mandb.log"
exit 0
EOF
  chmod +x "$FAKE_MANDB_DIR/mandb"
  cat > "$FAKE_MANDB_DIR/makewhatis" <<EOF
#!/bin/sh
printf 'makewhatis %s\n' "\$*" >> "$WORK/mandb.log"
exit 0
EOF
  chmod +x "$FAKE_MANDB_DIR/makewhatis"
  run_cmd "$WORK/fix9.out" "$WORK/fix9.err" \
    env HOME="$WORK/home9" RUNNER_ARCH= PATH="$FAKE_MANDB_DIR:$PATH" \
    sh "$PATCHED" --version 9.9.9 --user --yes --no-completions
  t "default install exits 0 with fake mandb present" rc_is "$RC" 0
  t "mandb is not run by default" has_no_file "$WORK/mandb.log"
  run_cmd "$WORK/fix10.out" "$WORK/fix10.err" \
    env HOME="$WORK/home10" RUNNER_ARCH= PATH="$FAKE_MANDB_DIR:$PATH" \
    sh "$PATCHED" --version 9.9.9 --user --yes --no-completions --mandb
  t "--mandb install exits 0" rc_is "$RC" 0
  t "--mandb runs a scoped mandb" has_text '^(-c -p |makewhatis )' "$WORK/mandb.log"
  t "--mandb note mentions scoped" has_text 'scoped (mandb|makewhatis)' "$WORK/fix10.err"
fi

  # --- uninstall (fixture home1) ---
  run_cmd "$WORK/un1.out" "$WORK/un1.err" \
    env HOME="$WORK/home1" RUNNER_ARCH= sh "$PATCHED" \
    --uninstall --user --dry-run
  t "uninstall dry-run exits 0" rc_is "$RC" 0
  t "uninstall dry-run lists the binary" has_text 'remove=.*/.local/bin/rclone' "$WORK/un1.out"
  t "uninstall dry-run lists the manpage" has_text 'remove=.*/man/man1/rclone\.1\.gz' "$WORK/un1.out"
  t "uninstall dry-run keeps the binary" has_file "$WORK/home1/.local/bin/rclone"

  run_cmd "$WORK/un2.out" "$WORK/un2.err" \
    env HOME="$WORK/home1" RUNNER_ARCH= sh "$PATCHED" \
    --uninstall --user </dev/null
  t "uninstall without --yes and without terminal fails" rc_is "$RC" 1
  t "uninstall refusal explains --yes" has_text 'pass --yes' "$WORK/un2.err"

  run_cmd "$WORK/un3.out" "$WORK/un3.err" \
    env HOME="$WORK/home1" RUNNER_ARCH= sh "$PATCHED" \
    --uninstall --user --yes
  t "uninstall exits 0" rc_is "$RC" 0
  t "uninstall removes the binary" has_no_file "$WORK/home1/.local/bin/rclone"
  t "uninstall removes the manpage" has_no_file "$WORK/home1/.local/share/man/man1/rclone.1.gz"
  t "uninstall removes the bash completion" has_no_file "$WORK/home1/.local/share/bash-completion/completions/rclone"

  # --- piped uninstall can be declined at the terminal ---
  if pty_supported; then
    run_cmd "$WORK/pipehome.out" "$WORK/pipehome.err" \
      env HOME="$WORK/home-pipe" RUNNER_ARCH= sh "$PATCHED" \
      --version 9.9.9 --user --yes --no-man --no-completions
    t "pipe-decline fixture install exits 0" rc_is "$RC" 0
    PIPE_LINK="$(pty_link "$PATCHED")"
    run_pipe_pty_input "$WORK/pipe-un.out" "$WORK/pipe-un.err" n \
      "$PIPE_LINK" "$PATH" "$WORK/home-pipe" \
      --uninstall --user
    t "piped uninstall asks on the terminal and can be declined" rc_is "$PIPE_PTY_RC" 0
    cat "$WORK/pipe-un.out" "$WORK/pipe-un.err" > "$WORK/pipe-un.both"
    # BSD script(1) may route the prompt to either stream; the combined
    # capture plus the installer log cover both.
    cat "$WORK/pipe-un.both" "$WORK/home-pipe/.local/share/rclone/install.log" >> "$WORK/pipe-un.both" 2>/dev/null || true
  t "declined piped uninstall is reported" has_text 'uninstall cancelled' "$WORK/pipe-un.both"
    t "declined piped uninstall keeps the binary" has_file "$WORK/home-pipe/.local/bin/rclone"
  else
    skip "PTY piped uninstall decline (script(1) unavailable)"
  fi
else
  skip "fixture install/uninstall cases (python3 unavailable)"
fi

# ---------------------------------------------------------------------------
# Escalation planning and privileged writes (fixture sysroot)
# ---------------------------------------------------------------------------

if [ "$FIXTURE_OK" -eq 1 ] && posix_nonroot; then
  SYSROOT="$WORK/sysroot"
  mkdir -p "$SYSROOT/bin" "$SYSROOT/share"
  chmod 0555 "$SYSROOT" "$SYSROOT/bin" "$SYSROOT/share"
  PATCHED_SYS="$WORK/install-rclone-sysroot.sh"
  make_patched "$PATCHED_SYS"
  sed "s|/usr/local/bin|$SYSROOT/bin|g" "$PATCHED_SYS" > "$PATCHED_SYS.tmp" \
    && mv "$PATCHED_SYS.tmp" "$PATCHED_SYS"

  FAKE_SUDO_WRITE="$WORK/fake-sudo-write"
  mkdir -p "$FAKE_SUDO_WRITE"
  make_fake_sudo "$FAKE_SUDO_WRITE" write

  run_cmd "$WORK/sys1.out" "$WORK/sys1.err" \
    env HOME="$WORK/home-sys" RUNNER_ARCH= FAKE_SUDO_SYSROOT="$SYSROOT" \
    PATH="$FAKE_SUDO_WRITE:$PATH" \
    sh "$PATCHED_SYS" --dry-run --version 9.9.9 --install-dir "$SYSROOT/bin" --no-man --no-completions
  t "non-writable sysroot dry-run exits 0" rc_is "$RC" 0
  t "non-writable sysroot plans sudo" has_line 'escalation=sudo' "$WORK/sys1.out"

  run_cmd "$WORK/sys2.out" "$WORK/sys2.err" \
    env HOME="$WORK/home-sys" RUNNER_ARCH= FAKE_SUDO_SYSROOT="$SYSROOT" \
    PATH="$FAKE_SUDO_WRITE:$PATH" \
    sh "$PATCHED_SYS" --version 9.9.9 --install-dir "$SYSROOT/bin" --yes --completions bash
  t "privileged fixture install exits 0" rc_is "$RC" 0
  t "privileged install writes the system binary" has_file "$SYSROOT/bin/rclone"
  t "privileged install writes the system manpage" gzip_is_man "$SYSROOT/share/man/man1/rclone.1.gz"
  # The fake-sudo write shim restored 0555 already; keep the sysroot
  # read-only so the dry-runs below still plan escalation.

  # sudo before run0 when both work passwordlessly (systemd patched in).
  FAKE_SYSTEMD="$WORK/fake-systemd"
  mkdir -p "$FAKE_SYSTEMD"
  PATCHED_SYS_RUN0="$WORK/install-rclone-sysroot-run0.sh"
  sed "s|/run/systemd/system|$FAKE_SYSTEMD|g" "$PATCHED_SYS" > "$PATCHED_SYS_RUN0"
  chmod +x "$PATCHED_SYS_RUN0"
  FAKE_BOTH="$WORK/fake-both2"
  make_fake_sudo "$FAKE_BOTH" ok
  make_fake_run0 "$FAKE_BOTH" ok
  run_cmd "$WORK/sys3.out" "$WORK/sys3.err" \
    env HOME="$WORK/home-sys" RUNNER_ARCH= PATH="$FAKE_BOTH:$PATH" \
    sh "$PATCHED_SYS_RUN0" --dry-run --version 9.9.9 --install-dir "$SYSROOT/bin" --no-man --no-completions
  t "sudo and run0 both usable exits 0" rc_is "$RC" 0
  t "auto prefers sudo over run0" has_line 'escalation=sudo' "$WORK/sys3.out"

  # run0 remains the fallback when sudo cannot be used.
  FAKE_RUN0_ONLY="$WORK/fake-run0-only"
  make_fake_sudo "$FAKE_RUN0_ONLY" fail
  make_fake_run0 "$FAKE_RUN0_ONLY" ok
  run_cmd "$WORK/sys4.out" "$WORK/sys4.err" \
    env HOME="$WORK/home-sys" RUNNER_ARCH= PATH="$FAKE_RUN0_ONLY:$PATH" \
    sh "$PATCHED_SYS_RUN0" --dry-run --version 9.9.9 --install-dir "$SYSROOT/bin" --no-man --no-completions
  t "sudo unusable exits 0 via run0" rc_is "$RC" 0
  t "run0 is the fallback when sudo cannot be used" has_line 'escalation=run0' "$WORK/sys4.out"
  t "run0 fallback probe never prompts" has_no_file "$FAKE_RUN0_ONLY/prompted"

  # Explicit run0 without systemd is an explicit error.
  PATCHED_NOSYS="$WORK/install-rclone-nosystemd.sh"
  sed "s|/run/systemd/system|$WORK/no-systemd|g" "$PATCHED_SYS" > "$PATCHED_NOSYS"
  chmod +x "$PATCHED_NOSYS"
  run_cmd "$WORK/sys5.out" "$WORK/sys5.err" \
    env HOME="$WORK/home-sys" RUNNER_ARCH= PATH="$FAKE_BOTH:$PATH" \
    sh "$PATCHED_NOSYS" --dry-run --version 9.9.9 --install-dir "$SYSROOT/bin" \
    --escalation-tool=run0 --no-man --no-completions
  t "explicit run0 requires systemd" rc_is "$RC" 1
  t "explicit run0 without systemd is explained" has_text "escalation tool 'run0' requires systemd" "$WORK/sys5.err"

  # Piped terminal dry-run plans the prompting tool (sudo) like a real run.
  if pty_supported; then
    FAKE_SUDO_FAIL="$WORK/fake-sudo-fail2"
    make_fake_sudo "$FAKE_SUDO_FAIL" fail
    PIPE_LINK2="$(pty_link "$PATCHED_SYS")"
    run_pipe_pty "$WORK/sys6.out" "$WORK/sys6.err" \
      "$PIPE_LINK2" "$FAKE_SUDO_FAIL:$PATH" "$WORK/home-sys" \
      --dry-run --system --version 9.9.9 --install-dir "$SYSROOT/bin" \
      --no-man --no-completions
    t "piped terminal dry-run accepts --system" rc_is "$PIPE_PTY_RC" 0
    t "piped terminal dry-run plans sudo" has_text 'escalation=sudo' "$WORK/sys6.out"
    t "piped terminal dry-run announces the prompt" has_text 'sudo will ask for authentication' "$WORK/sys6.out"

    run_pty "$WORK/sys7.out" "$WORK/sys7.err" \
      "$PIPE_LINK2" "$FAKE_SUDO_FAIL:$PATH" "$WORK/home-sys" \
      --dry-run --system --version 9.9.9 --install-dir "$SYSROOT/bin" \
      --no-man --no-completions
    t "terminal dry-run accepts --system" rc_is "$PTY_RC" 0
    t "terminal dry-run plans sudo" has_text 'escalation=sudo' "$WORK/sys7.out"
  else
    skip "PTY piped escalation planning (script(1) unavailable)"
  fi
elif [ "$FIXTURE_OK" -eq 1 ]; then
  skip "escalation sysroot cases (needs a non-root POSIX host)"
else
  skip "escalation sysroot cases (fixture unavailable)"
fi

# ---------------------------------------------------------------------------
# Download topology: GitHub dead -> downloads.rclone.org fallback (network)
# ---------------------------------------------------------------------------

if [ "$NO_NETWORK" -ne 1 ] \
  && curl -fsS --max-time 15 -o /dev/null "https://downloads.rclone.org/version.txt" 2>/dev/null; then
  FALLBACK_PATCHED="$WORK/install-rclone-fallback.sh"
  sed "s|https://github.com/\${RCLONE_REPO}|http://127.0.0.1:9/\${RCLONE_REPO}|" \
    "$RCLONE_SCRIPT" > "$FALLBACK_PATCHED"
  chmod +x "$FALLBACK_PATCHED"
  run_cmd "$WORK/fb1.out" "$WORK/fb1.err" \
    env HOME="$WORK/home-fb" RUNNER_ARCH= sh "$FALLBACK_PATCHED" \
    --version 1.76.1 --user --yes --no-man --no-completions
  t "downloads.rclone.org fallback installs when GitHub is unreachable" rc_is "$RC" 0
  t "fallback binary runs" rclone_version_has "$WORK/home-fb/.local/bin/rclone" 'v1.76.1'
else
  skip "downloads.rclone.org fallback topology (network unavailable)"
fi
