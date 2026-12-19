#!/bin/sh
# Integration tests for scripts/install-dart-sass.sh on Linux (POSIX sh).
# Usage: sh scripts/tests/install-dart-sass.test.sh [installer] [workdir]
# Without arguments the installer next to this directory is used.
set -u

TEST_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd -P)
SASS_SCRIPT=${1:-"$TEST_DIR/../install-dart-sass.sh"}
case "$SASS_SCRIPT" in
  /*) : ;;
  *) SASS_SCRIPT="$(pwd)/$SASS_SCRIPT" ;;
esac
if [ ! -f "$SASS_SCRIPT" ]; then
  printf 'error: installer not found: %s\n' "$SASS_SCRIPT" >&2
  exit 1
fi
WORK=${2:-}
if [ -z "$WORK" ]; then
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/sass-installer-tests.XXXXXX") \
    || { printf 'error: could not create a temporary directory\n' >&2; exit 1; }
fi
KEEP=${KEEP:-0}

# Some fixtures make directories read-only to simulate a system prefix. They
# belong to the test runner, so restore write permission first; otherwise the
# cleanup cannot unlink their contents and prints misleading errors.
clean_work() {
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

finish_tests() {
  printf '\nDart Sass tests: %s checks, %s passed, %s failed\n' "$TOTAL" "$PASS" "$FAIL"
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

rc_is() { [ "$1" -eq "$2" ]; }
is_help_rc() { [ "$1" -eq 0 ] || [ "$1" -eq 64 ]; }
has_file() { [ -s "$1" ]; }
has_no_file() { [ ! -e "$1" ]; }
has_lines() { [ "$(wc -l < "$1" | tr -d ' ')" -eq "$2" ]; }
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
version_is() { [ "$("$1" --version 2>/dev/null | head -n 1)" = "$2" ]; }
url_ok() { curl -fsIL --max-time 30 -o /dev/null "$1"; }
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

run_sass() {
  rs_out=$1
  rs_err=$2
  shift 2
  sh "$SASS_SCRIPT" "$@" >"$rs_out" 2>"$rs_err"
  RS_RC=$?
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
# temporarily makes FAKE_SUDO_SYSROOT writable and runs the command as the
# current user, simulating a successful privileged write. "authfail" passes
# the passwordless probe but fails the real write; none of the modes may ever
# run sudo without -n, which would mean an interactive prompt was attempted.
# A failing run0 and busctl shim are added as well so hosts that run systemd
# with polkit still select sudo/doas/pfexec in these cases; make_fake_run0
# replaces both when a test wants run0.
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
esac
if [ -n "${FAKE_SUDO_SYSROOT:-}" ]; then
  chmod 0755 "$FAKE_SUDO_SYSROOT" 2>/dev/null || true
fi
"$@"
fs_rc=$?
if [ -n "${FAKE_SUDO_SYSROOT:-}" ]; then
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
# makes FAKE_RUN0_SYSROOT writable and runs the command as the current user,
# simulating a successful privileged write. The probe and the non-interactive
# write must use --no-ask-password; any other invocation records a prompt.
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
case "${1:-}" in
  --no-ask-password) shift ;;
  *) : > "$(dirname "$0")/prompted" ;;
esac
if [ -n "${FAKE_RUN0_SYSROOT:-}" ]; then
  chmod 0755 "$FAKE_RUN0_SYSROOT" 2>/dev/null || true
fi
"$@"
fr_rc=$?
if [ -n "${FAKE_RUN0_SYSROOT:-}" ]; then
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

# make_fake_no_polkit DIR -- keep the run0 shim but hide polkit, reproducing a
# minimal systemd installation (such as Arch WSL) where run0 cannot work.
make_fake_no_polkit() {
  printf '#!/bin/sh\nexit 1\n' > "$1/busctl"
  chmod +x "$1/busctl"
}

# posix_nonroot -- permission-failure tests need chmod to have effect
posix_nonroot() {
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) return 1 ;;
  esac
  [ "$(id -u 2>/dev/null || printf '1')" != '0' ]
}

# pty_supported -- util-linux script(1) with -q -e -c. BSD/macOS script(1)
# takes different flags, so the pseudo-terminal tests are skipped there.
pty_supported() {
  command -v script >/dev/null 2>&1 || return 1
  [ "$(script -qec 'printf probe-ok' /dev/null 2>/dev/null)" = 'probe-ok' ]
}

# pty_link SCRIPT -- symlink the installer into WORK so the command string
# handed to script(1) never contains spaces from the checkout path.
pty_link() {
  pl_link="$WORK/pty-installer"
  ln -sf "$1" "$pl_link" 2>/dev/null || cp "$1" "$pl_link" || return 1
  printf '%s' "$pl_link"
}

# run_pty OUT ERR SCRIPT PATH HOME ARG... -- run the installer under a
# pseudo-terminal with the CI markers removed, so may_prompt() sees an
# interactive session. script(1) merges the child's stdout and stderr into the
# terminal, so OUT receives both streams.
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

# run_pipe_pty OUT ERR SCRIPT PATH HOME ARG... -- run a piped installer under a
# pseudo-terminal, so /dev/tty is available while stdin carries the script.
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

# run_pipe_pty_input OUT ERR INPUT SCRIPT PATH HOME ARG... -- like run_pipe_pty,
# but type INPUT at the prompt. script(1) forwards its stdin to the
# pseudo-terminal, so the installer's /dev/tty reads the answer.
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

case "$(uname -m)" in
  x86_64 | amd64) ARCH=x64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) ARCH=unknown ;;
esac

printf 'Dart Sass installer tests\n'
printf '  script : %s\n' "$SASS_SCRIPT"
printf '  sha256 : %s\n' "$(hash_of "$SASS_SCRIPT")"
printf '  system : %s %s (asset arch: %s)\n\n' "$(uname -s)" "$(uname -m)" "$ARCH"

# ---------------------------------------------------------------------------
# Help, dry-run, and argument validation
# ---------------------------------------------------------------------------

run_sass "$WORK/help.out" "$WORK/help.err" --help
t "help exits 0" rc_is "$RS_RC" 0
t "help documents --libc" contains_text '--libc' "$WORK/help.out"
t "help documents Termux" contains_text 'Termux' "$WORK/help.out"
t "help documents --print-path" contains_text '--print-path' "$WORK/help.out"
t "help documents --user" contains_text '--user' "$WORK/help.out"
t "help documents --yes" contains_text '--yes' "$WORK/help.out"
t "help documents --uninstall" contains_text '--uninstall' "$WORK/help.out"

run_pipe "$WORK/pipe-help.out" "$WORK/pipe-help.err" "$SASS_SCRIPT" \
  env -u CI -u GITHUB_ACTIONS -u GITLAB_CI -u NETLIFY -u CF_PAGES \
  -u BUILD_ID -u TRAVIS -u CIRCLECI sh -s -- --help
t "help works when the installer is piped" rc_is "$PIPE_RC" 0
t "piped help prints the usage line" has_text 'install-dart-sass\.sh' "$WORK/pipe-help.out"

BIN="$WORK/bin"
run_sass "$WORK/d1.out" "$WORK/d1.err" --dry-run --version 1.108.2 --install-dir "$BIN"
t "dry-run default exits 0" rc_is "$RS_RC" 0
t "dry-run reports the requested version" has_line 'version=1.108.2' "$WORK/d1.out"
t "dry-run reports the glibc asset" \
  has_line "asset=dart-sass-1.108.2-linux-${ARCH}.tar.gz" "$WORK/d1.out"
t "dry-run reports the matching URL" \
  has_line "url=https://github.com/sass/dart-sass/releases/download/1.108.2/dart-sass-1.108.2-linux-${ARCH}.tar.gz" \
  "$WORK/d1.out"
t "dry-run reports the binary method" has_line 'method=binary' "$WORK/d1.out"
t "dry-run reports the host libc" has_line 'libc=glibc' "$WORK/d1.out"
t "dry-run reports the install dir" has_line "install_dir=$BIN" "$WORK/d1.out"
t "dry-run reports the sass entry point" has_line "bin=$BIN/sass" "$WORK/d1.out"
t "dry-run reports the default download proxy plan" \
  has_line 'download_proxy=auto' "$WORK/d1.out"
t "dry-run reports the default API proxy plan" has_line 'api_proxy=auto' "$WORK/d1.out"

run_sass "$WORK/d1-off.out" "$WORK/d1-off.err" --dry-run --version 1.108.2 \
  --install-dir "$BIN" --github-proxy off --github-api-proxy off
t "explicit proxy off exits 0" rc_is "$RS_RC" 0
t "download proxy off is reported" has_line 'download_proxy=off' "$WORK/d1-off.out"
t "API proxy off is reported" has_line 'api_proxy=off' "$WORK/d1-off.out"

run_sass "$WORK/d1-badproxy.out" "$WORK/d1-badproxy.err" --dry-run \
  --version 1.108.2 --install-dir "$BIN" --github-proxy 'ftp://example.test'
t "invalid GitHub proxy URL is rejected" rc_is "$RS_RC" 1
t "invalid GitHub proxy URL is explained" \
  has_text 'invalid GitHub proxy value' "$WORK/d1-badproxy.err"

run_sass "$WORK/d1-badapiproxy.out" "$WORK/d1-badapiproxy.err" --dry-run \
  --version 1.108.2 --install-dir "$BIN" --github-api-proxy ghfast
t "download-only API proxy is rejected" rc_is "$RS_RC" 1
t "download-only API proxy is explained" \
  has_text 'does not proxy the GitHub API' "$WORK/d1-badapiproxy.err"

run_sass "$WORK/d2.out" "$WORK/d2.err" --dry-run --version v1.108.2 --install-dir "$BIN"
t "v-prefixed version is accepted" rc_is "$RS_RC" 0
t "v-prefix is normalised away" has_line 'version=1.108.2' "$WORK/d2.out"

run_sass "$WORK/d3.out" "$WORK/d3.err" --dry-run --version 1.108.2 --install-dir "$BIN" \
  --libc glibc
t "explicit glibc exits 0" rc_is "$RS_RC" 0
t "explicit glibc is reported" has_line 'libc=glibc' "$WORK/d3.out"
t "explicit glibc does not warn" lacks_text 'requested the glibc build' "$WORK/d3.err"

run_sass "$WORK/d4.out" "$WORK/d4.err" --dry-run --version 1.108.2 --install-dir "$BIN" \
  --libc android
t "android libc on a glibc host exits 0" rc_is "$RS_RC" 0
t "android libc warns and uses the host libc" has_text "'android' is only valid on Termux" "$WORK/d4.err"
t "android libc falls back to glibc" has_line 'libc=glibc' "$WORK/d4.out"

run_sass "$WORK/d5.out" "$WORK/d5.err" --dry-run --version 1.108.2 --install-dir "$BIN" \
  --libc xyz
t "invalid libc is rejected" rc_is "$RS_RC" 1
t "invalid libc explains the choices" has_text 'invalid libc' "$WORK/d5.err"

run_sass "$WORK/d6.out" "$WORK/d6.err" --dry-run --version 1..2.3 --install-dir "$BIN"
t "malformed version is rejected" rc_is "$RS_RC" 1
t "malformed version is named" has_text 'invalid Dart Sass version' "$WORK/d6.err"

DART_SASS_VERSION=1.108.2 DART_SASS_INSTALL_DIR="$WORK/env-bin" \
  sh "$SASS_SCRIPT" --dry-run >"$WORK/d7.out" 2>"$WORK/d7.err"
RS_RC=$?
t "env version and install dir exit 0" rc_is "$RS_RC" 0
t "env version is honoured" has_line 'version=1.108.2' "$WORK/d7.out"
t "env install dir is honoured" has_line "install_dir=$WORK/env-bin" "$WORK/d7.out"

# A transient GitHub failure must be distinguishable from a missing build: a
# failed probe reports the HTTP status in the error message.
FAKE_CURL_404="$WORK/probe/curl-404"
mkdir -p "$FAKE_CURL_404"
cat > "$FAKE_CURL_404/curl" <<'EOF'
#!/bin/sh
case " $* " in
  *"/releases/tag/"*) printf '200' ;;
  *) printf '404' ;;
esac
EOF
chmod +x "$FAKE_CURL_404/curl"

run_cmd "$WORK/probe.out" "$WORK/probe.err" \
  env RUNNER_ARCH= PATH="$FAKE_CURL_404:$PATH" sh "$SASS_SCRIPT" \
  --dry-run --version 1.108.2 --install-dir "$WORK/probe-bin"
t "failed asset probe exits 1" rc_is "$RC" 1
t "failed asset probe reports the HTTP status" \
  has_text 'Last asset probe returned HTTP 404' "$WORK/probe.err"

# A 0.x request is a likely typo: Dart Sass releases start at 1.0.0. When the
# 1.x spelling exists, the error points at it instead of only saying 404.
FAKE_CURL_ZERO="$WORK/probe/curl-zero"
mkdir -p "$FAKE_CURL_ZERO"
cat > "$FAKE_CURL_ZERO/curl" <<'EOF'
#!/bin/sh
case " $* " in
  *"/releases/tag/1.108.2"*) printf '200' ;;
  *) printf '404' ;;
esac
EOF
chmod +x "$FAKE_CURL_ZERO/curl"

run_cmd "$WORK/zero.out" "$WORK/zero.err" \
  env RUNNER_ARCH= PATH="$FAKE_CURL_ZERO:$PATH" sh "$SASS_SCRIPT" \
  --dry-run --version 0.108.2 --install-dir "$WORK/zero-bin"
t "0.x version exits 1" rc_is "$RC" 1
t "0.x version keeps the HTTP status" has_text 'HTTP 404' "$WORK/zero.err"
t "0.x version suggests the 1.x release" \
  has_text 'did you mean 1.108.2' "$WORK/zero.err"

# A non-standard proxy status (HTTP 618) is transient, not a missing asset:
# the probe must retry it instead of failing the install.
FAKE_CURL_618="$WORK/probe/curl-618"
mkdir -p "$FAKE_CURL_618"
cat > "$FAKE_CURL_618/curl" <<'EOF'
#!/bin/sh
count=0
[ -f "$FAKE_CURL_COUNT" ] && count=$(cat "$FAKE_CURL_COUNT")
count=$((count + 1))
printf '%s' "$count" > "$FAKE_CURL_COUNT"
if [ "$count" -eq 1 ]; then
  printf '618'
else
  printf '200'
fi
EOF
chmod +x "$FAKE_CURL_618/curl"

run_cmd "$WORK/retry.out" "$WORK/retry.err" \
  env RUNNER_ARCH= FAKE_CURL_COUNT="$WORK/probe/curl-618.count" \
  PATH="$FAKE_CURL_618:$PATH" sh "$SASS_SCRIPT" \
  --dry-run --version 1.108.2 --install-dir "$WORK/retry-bin"
t "transient probe status is retried" rc_is "$RC" 0
t "retried probe selects an asset" \
  has_text '^asset=dart-sass-1.108.2-linux-' "$WORK/retry.out"

run_cmd "$WORK/user.out" "$WORK/user.err" \
  env HOME="$WORK/user-home" RUNNER_ARCH= sh "$SASS_SCRIPT" \
  --dry-run --user --version 1.108.2
t "--user dry-run exits 0" rc_is "$RC" 0
t "--user targets the per-user bin directory" \
  has_line "install_dir=$WORK/user-home/.local/bin" "$WORK/user.out"
t "--user disables escalation" has_line 'escalation=none' "$WORK/user.out"

run_sass "$WORK/user-system.out" "$WORK/user-system.err" \
  --dry-run --user --system --version 1.108.2
t "--user refuses --system" rc_is "$RS_RC" 1
t "--user/--system conflict is explained" \
  has_text 'cannot combine --user' "$WORK/user-system.err"

run_sass "$WORK/user-dir.out" "$WORK/user-dir.err" \
  --dry-run --user --install-dir "$WORK/explicit-user" --version 1.108.2
t "--user refuses --install-dir" rc_is "$RS_RC" 1
t "--user/--install-dir conflict is explained" \
  has_text 'cannot combine --user' "$WORK/user-dir.err"

run_sass "$WORK/user-escalate.out" "$WORK/user-escalate.err" \
  --dry-run --user --escalate --version 1.108.2
t "--user refuses --escalate" rc_is "$RS_RC" 1
t "--user/--escalate conflict is explained" \
  has_text 'cannot combine --user' "$WORK/user-escalate.err"

# ---------------------------------------------------------------------------
# BSD/Solaris gaps and privilege escalation
# ---------------------------------------------------------------------------

FAKE_BSD="$WORK/platform/uname-bsd"
make_uname "$FAKE_BSD" FreeBSD amd64
run_cmd "$WORK/bsd-help.out" "$WORK/bsd-help.err" \
  env RUNNER_ARCH= PATH="$FAKE_BSD:$PATH" sh "$SASS_SCRIPT" --help
t "BSD --help still works without an official binary" rc_is "$RC" 0
t "BSD --help documents --no-escalate" contains_text '--no-escalate' "$WORK/bsd-help.out"

run_cmd "$WORK/bsd.out" "$WORK/bsd.err" \
  env RUNNER_ARCH= PATH="$FAKE_BSD:$PATH" sh "$SASS_SCRIPT" \
  --dry-run --version 1.108.2
t "BSD install is rejected" rc_is "$RC" 1
t "BSD rejection recommends npm" \
  contains_text "npm install -g sass" "$WORK/bsd.err"

FAKE_SOLARIS="$WORK/platform/uname-solaris"
make_uname "$FAKE_SOLARIS" SunOS i86pc
run_cmd "$WORK/solaris.out" "$WORK/solaris.err" \
  env RUNNER_ARCH= PATH="$FAKE_SOLARIS:$PATH" sh "$SASS_SCRIPT" \
  --dry-run --version 1.108.2
t "Solaris install is rejected" rc_is "$RC" 1
t "Solaris rejection recommends the OS package manager" \
  contains_text "OS package manager" "$WORK/solaris.err"

DART_SASS_ESCALATE='sometimes' sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --install-dir "$WORK/escalate-bin" >"$WORK/escalate-bad.out" 2>"$WORK/escalate-bad.err"
RS_RC=$?
t "invalid DART_SASS_ESCALATE is rejected" rc_is "$RS_RC" 1
t "invalid DART_SASS_ESCALATE explains the choices" \
  has_text 'invalid DART_SASS_ESCALATE' "$WORK/escalate-bad.err"

DART_SASS_ESCALATE='never' sh "$SASS_SCRIPT" --dry-run --system --version 1.108.2 \
  --install-dir "$WORK/escalate-bin" >"$WORK/system-never.out" 2>"$WORK/system-never.err"
RS_RC=$?
t "--system refuses no-escalate mode" rc_is "$RS_RC" 1
t "--system/--no-escalate conflict is explained" \
  has_text 'cannot combine --system' "$WORK/system-never.err"

DART_SASS_ESCALATION_TOOL='ksu' sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --install-dir "$WORK/escalate-bin" \
  >"$WORK/tool-bad.out" 2>"$WORK/tool-bad.err"
RS_RC=$?
t "invalid DART_SASS_ESCALATION_TOOL is rejected" rc_is "$RS_RC" 1
t "invalid DART_SASS_ESCALATION_TOOL explains the choices" \
  has_text 'invalid DART_SASS_ESCALATION_TOOL' "$WORK/tool-bad.err"

sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --install-dir "$WORK/escalate-bin" --escalation-tool=ksu \
  >"$WORK/tool-bad-flag.out" 2>"$WORK/tool-bad-flag.err"
RS_RC=$?
t "invalid --escalation-tool is rejected" rc_is "$RS_RC" 1
t "invalid --escalation-tool explains the choices" \
  has_text 'invalid DART_SASS_ESCALATION_TOOL' "$WORK/tool-bad-flag.err"

sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --install-dir "$WORK/escalate-bin" --escalation-tool=sudo --no-escalate \
  >"$WORK/tool-noesc.out" 2>"$WORK/tool-noesc.err"
RS_RC=$?
t "--escalation-tool refuses --no-escalate" rc_is "$RS_RC" 1
t "--escalation-tool/--no-escalate conflict is explained" \
  has_text 'cannot combine --escalation-tool' "$WORK/tool-noesc.err"

env HOME="$WORK/home" sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --user --escalation-tool=sudo \
  >"$WORK/tool-user.out" 2>"$WORK/tool-user.err"
RS_RC=$?
t "--escalation-tool refuses --user" rc_is "$RS_RC" 1
t "--escalation-tool/--user conflict is explained" \
  has_text 'cannot combine --escalation-tool' "$WORK/tool-user.err"

if posix_nonroot; then
  ROOT_DIR="$WORK/ro-root"
  mkdir -p "$ROOT_DIR"
  chmod 0555 "$ROOT_DIR"

  FAKE_SUDO_OK="$WORK/fake-sudo-ok"
  make_fake_sudo "$FAKE_SUDO_OK" ok
  run_cmd "$WORK/sudo-dry.out" "$WORK/sudo-dry.err" \
    env RUNNER_ARCH= PATH="$FAKE_SUDO_OK:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "non-writable directory plans passwordless sudo" rc_is "$RC" 0
  t "sudo is reported in dry-run" has_line 'escalation=sudo' "$WORK/sudo-dry.out"

  # systemd hosts prefer sudo over run0 when both can work passwordlessly.
  FAKE_SYSTEMD="$WORK/fake-systemd"
  mkdir -p "$FAKE_SYSTEMD"
  RUN0_PATCHED="$WORK/install-dart-sass-systemd.sh"
  sed "s|/run/systemd/system|$FAKE_SYSTEMD|g" "$SASS_SCRIPT" > "$RUN0_PATCHED"
  chmod +x "$RUN0_PATCHED"
  FAKE_RUN0="$WORK/fake-run0"
  make_fake_sudo "$FAKE_RUN0" ok
  make_fake_run0 "$FAKE_RUN0" ok
  run_cmd "$WORK/run0-dry.out" "$WORK/run0-dry.err" \
    env RUNNER_ARCH= PATH="$FAKE_RUN0:$PATH" sh "$RUN0_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "systemd prefers sudo over run0" rc_is "$RC" 0
  t "sudo is reported in dry-run" has_line 'escalation=sudo' "$WORK/run0-dry.out"
  t "the preferred probe never asks for a password" has_no_file "$FAKE_RUN0/prompted"

  # Without systemd, run0 is ignored even when it is installed and usable.
  RUN0_OFF_PATCHED="$WORK/install-dart-sass-nosystemd.sh"
  sed "s|/run/systemd/system|$WORK/no-systemd|g" "$SASS_SCRIPT" > "$RUN0_OFF_PATCHED"
  chmod +x "$RUN0_OFF_PATCHED"
  run_cmd "$WORK/run0-off.out" "$WORK/run0-off.err" \
    env RUNNER_ARCH= PATH="$FAKE_RUN0:$PATH" sh "$RUN0_OFF_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "non-systemd hosts ignore run0" rc_is "$RC" 0
  t "non-systemd hosts fall back to sudo" has_line 'escalation=sudo' "$WORK/run0-off.out"

  # run0 authorizes transient units through polkit. A minimal systemd install
  # without polkit (Arch WSL) fails with "Access denied", so it must not be
  # preferred over a working sudo.
  FAKE_NO_POLKIT="$WORK/fake-no-polkit"
  make_fake_sudo "$FAKE_NO_POLKIT" ok
  make_fake_run0 "$FAKE_NO_POLKIT" ok
  make_fake_no_polkit "$FAKE_NO_POLKIT"
  run_cmd "$WORK/no-polkit.out" "$WORK/no-polkit.err" \
    env RUNNER_ARCH= PATH="$FAKE_NO_POLKIT:$PATH" sh "$RUN0_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "systemd without polkit exits 0" rc_is "$RC" 0
  t "systemd without polkit skips run0" has_line 'escalation=sudo' "$WORK/no-polkit.out"

  # polkit that is installed but idle is D-Bus-activatable, so run0 remains
  # the fallback there when sudo cannot be used.
  FAKE_IDLE_POLKIT="$WORK/fake-idle-polkit"
  make_fake_sudo "$FAKE_IDLE_POLKIT" fail
  make_fake_run0 "$FAKE_IDLE_POLKIT" ok
  cat > "$FAKE_IDLE_POLKIT/busctl" <<'EOF'
#!/bin/sh
case "$*" in
  *' status org.freedesktop.PolicyKit1') exit 1 ;;
  *' ListActivatableNames'*)
    printf '%s\n' 'as 2 "org.freedesktop.DBus" "org.freedesktop.PolicyKit1"'
    exit 0
    ;;
esac
exit 1
EOF
  chmod +x "$FAKE_IDLE_POLKIT/busctl"
  run_cmd "$WORK/idle-polkit.out" "$WORK/idle-polkit.err" \
    env RUNNER_ARCH= PATH="$FAKE_IDLE_POLKIT:$PATH" sh "$RUN0_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "activatable polkit keeps run0" rc_is "$RC" 0
  t "activatable polkit reports run0" has_line 'escalation=run0' "$WORK/idle-polkit.out"

  # Shadow sudo with a failing shim: on a runner with passwordless sudo the
  # real tool would otherwise win before doas is considered.
  FAKE_DOAS="$WORK/fake-doas"
  make_fake_sudo "$FAKE_DOAS" fail
  printf '#!/bin/sh\nexit 0\n' > "$FAKE_DOAS/doas"
  chmod +x "$FAKE_DOAS/doas"
  run_cmd "$WORK/doas-dry.out" "$WORK/doas-dry.err" \
    env RUNNER_ARCH= PATH="$FAKE_DOAS:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "passwordless doas is used when sudo fails" rc_is "$RC" 0
  t "doas is reported in dry-run" has_line 'escalation=doas' "$WORK/doas-dry.out"

  FAKE_PFEXEC="$WORK/fake-pfexec"
  make_fake_sudo "$FAKE_PFEXEC" fail
  printf '#!/bin/sh\nexit 1\n' > "$FAKE_PFEXEC/doas"
  chmod +x "$FAKE_PFEXEC/doas"
  printf '#!/bin/sh\nexit 0\n' > "$FAKE_PFEXEC/pfexec"
  chmod +x "$FAKE_PFEXEC/pfexec"
  run_cmd "$WORK/pfexec-dry.out" "$WORK/pfexec-dry.err" \
    env RUNNER_ARCH= PATH="$FAKE_PFEXEC:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "passwordless pfexec is the last escalation resort" rc_is "$RC" 0
  t "pfexec is reported in dry-run" has_line 'escalation=pfexec' "$WORK/pfexec-dry.out"

  # An explicit --escalation-tool is exclusive: doas wins even when sudo is
  # also usable, and an unavailable tool is an error instead of a silent
  # fallback to another tool.
  FAKE_BOTH="$WORK/fake-both"
  make_fake_sudo "$FAKE_BOTH" ok
  printf '#!/bin/sh\nexit 0\n' > "$FAKE_BOTH/doas"
  printf '#!/bin/sh\nexit 0\n' > "$FAKE_BOTH/pfexec"
  chmod +x "$FAKE_BOTH/doas" "$FAKE_BOTH/pfexec"
  run_cmd "$WORK/tool-doas.out" "$WORK/tool-doas.err" \
    env RUNNER_ARCH= PATH="$FAKE_BOTH:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
    --escalation-tool=doas
  t "explicit doas overrides the auto order" rc_is "$RC" 0
  t "explicit doas is reported in dry-run" has_line 'escalation=doas' "$WORK/tool-doas.out"

  run_cmd "$WORK/tool-auto.out" "$WORK/tool-auto.err" \
    env RUNNER_ARCH= PATH="$FAKE_BOTH:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "auto still prefers sudo when both are usable" \
    has_line 'escalation=sudo' "$WORK/tool-auto.out"

  run_cmd "$WORK/tool-env.out" "$WORK/tool-env.err" \
    env RUNNER_ARCH= DART_SASS_ESCALATION_TOOL=pfexec PATH="$FAKE_BOTH:$PATH" \
    sh "$SASS_SCRIPT" --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin"
  t "DART_SASS_ESCALATION_TOOL is honoured" rc_is "$RC" 0
  t "DART_SASS_ESCALATION_TOOL selects the tool" \
    has_line 'escalation=pfexec' "$WORK/tool-env.out"

  # Pick a tool that this host does not provide so the missing-tool check is
  # portable across Linux, BSD, and Solaris.
  MISSING_TOOL=''
  for mt_candidate in doas pfexec; do
    if ! command -v "$mt_candidate" >/dev/null 2>&1; then
      MISSING_TOOL="$mt_candidate"
      break
    fi
  done
  if [ -n "$MISSING_TOOL" ]; then
    run_cmd "$WORK/tool-missing.out" "$WORK/tool-missing.err" \
      env RUNNER_ARCH= PATH="$FAKE_SUDO_OK:$PATH" sh "$SASS_SCRIPT" \
      --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
      --escalation-tool="$MISSING_TOOL"
    t "an unavailable explicit tool is rejected" rc_is "$RC" 1
    t "an unavailable explicit tool is named" \
      has_text "escalation tool '$MISSING_TOOL' is not installed" "$WORK/tool-missing.err"
  else
    printf 'SKIP  unavailable explicit tool test (doas and pfexec are installed)\n'
  fi

  run_cmd "$WORK/tool-run0-off.out" "$WORK/tool-run0-off.err" \
    env RUNNER_ARCH= PATH="$FAKE_RUN0:$PATH" sh "$RUN0_OFF_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
    --escalation-tool=run0
  t "explicit run0 requires systemd" rc_is "$RC" 1
  t "explicit run0 without systemd is explained" \
    has_text "escalation tool 'run0' requires systemd" "$WORK/tool-run0-off.err"

  run_cmd "$WORK/tool-run0-nopolkit.out" "$WORK/tool-run0-nopolkit.err" \
    env RUNNER_ARCH= PATH="$FAKE_NO_POLKIT:$PATH" sh "$RUN0_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
    --escalation-tool=run0
  t "explicit run0 requires polkit" rc_is "$RC" 1
  t "explicit run0 without polkit is explained" \
    has_text "escalation tool 'run0' requires polkit" "$WORK/tool-run0-nopolkit.err"

  run_cmd "$WORK/tool-run0.out" "$WORK/tool-run0.err" \
    env RUNNER_ARCH= PATH="$FAKE_RUN0:$PATH" sh "$RUN0_PATCHED" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
    --escalation-tool=run0
  t "explicit run0 is used on systemd with polkit" rc_is "$RC" 0
  t "explicit run0 is reported in dry-run" has_line 'escalation=run0' "$WORK/tool-run0.out"

  run_cmd "$WORK/noesc-dry.out" "$WORK/noesc-dry.err" \
    env RUNNER_ARCH= PATH="$FAKE_SUDO_OK:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$WORK/noesc-bin" --no-escalate
  t "--no-escalate exits 0 in dry-run" rc_is "$RC" 0
  t "--no-escalate reports no escalation" has_line 'escalation=none' "$WORK/noesc-dry.out"

  run_cmd "$WORK/noesc-ro.out" "$WORK/noesc-ro.err" \
    env RUNNER_ARCH= PATH="$FAKE_SUDO_OK:$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" --no-escalate
  t "a read-only explicit directory fails in dry-run without escalation" rc_is "$RC" 1
  t "the read-only explicit directory is named" \
    has_text 'cannot write to .*explicit --install-dir' "$WORK/noesc-ro.err"
  t "the disabled escalation is explained" \
    has_text 'escalation is disabled by --no-escalate' "$WORK/noesc-ro.err"

  FAKE_SUDO_FAIL="$WORK/fake-sudo-fail"
  make_fake_sudo "$FAKE_SUDO_FAIL" fail
  run_cmd "$WORK/system-fail.out" "$WORK/system-fail.err" \
    env RUNNER_ARCH= PATH="$FAKE_SUDO_FAIL:$PATH" sh "$SASS_SCRIPT" \
    --system --version 1.108.2 --install-dir "$ROOT_DIR/bin" --no-verify
  t "--system fails without a usable escalation tool" rc_is "$RC" 1
  t "--system failure explains the missing authentication" \
    has_text 'authentication is required for sudo' "$WORK/system-fail.err"
  t "--system failure explains the options" \
    has_text 'run as root, or use --install-dir' "$WORK/system-fail.err"

  # A dry run must plan what a real run in the same session would do. These
  # tests run the installer under a pseudo-terminal with the CI markers removed
  # so may_prompt() sees an interactive session; a tool that is installed but
  # needs a password must be planned instead of silently skipped.
  if pty_supported; then
    PTY_LINK="$(pty_link "$SASS_SCRIPT")"
    mkdir -p "$WORK/pty-home"

    run_pty "$WORK/pty-system.out" "$WORK/pty-system.err" "$PTY_LINK" \
      "$FAKE_SUDO_FAIL:$PATH" "$WORK/pty-home" \
      --dry-run --system --version 1.108.2 --install-dir "$ROOT_DIR/bin"
    t "a terminal dry-run accepts --system without passwordless sudo" \
      rc_is "$PTY_RC" 0
    t "a terminal dry-run plans sudo when only sudo can prompt" \
      has_text 'escalation=sudo' "$WORK/pty-system.out"
    t "a terminal dry-run says the tool will ask for authentication" \
      has_text 'sudo will ask for authentication' "$WORK/pty-system.out"

    run_pty "$WORK/pty-tool.out" "$WORK/pty-tool.err" "$PTY_LINK" \
      "$FAKE_SUDO_FAIL:$PATH" "$WORK/pty-home" \
      --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
      --escalation-tool=sudo
    t "a terminal dry-run honours an explicit tool that must prompt" \
      rc_is "$PTY_RC" 0
    t "an explicit tool that must prompt is reported" \
      has_text 'escalation=sudo' "$WORK/pty-tool.out"

    run_pipe_pty "$WORK/pipe-pty-system.out" "$WORK/pipe-pty-system.err" \
      "$PTY_LINK" "$FAKE_SUDO_FAIL:$PATH" "$WORK/pty-home" \
      --dry-run --system --version 1.108.2 --install-dir "$ROOT_DIR/bin"
    t "a piped terminal dry-run accepts --system without passwordless sudo" \
      rc_is "$PIPE_PTY_RC" 0
    t "a piped terminal dry-run plans sudo when only sudo can prompt" \
      has_text 'escalation=sudo' "$WORK/pipe-pty-system.out"
    t "a piped terminal dry-run says the tool will ask for authentication" \
      has_text 'sudo will ask for authentication' "$WORK/pipe-pty-system.out"

    run_cmd "$WORK/notty-tool.out" "$WORK/notty-tool.err" \
      env RUNNER_ARCH= PATH="$FAKE_SUDO_FAIL:$PATH" sh "$SASS_SCRIPT" \
      --dry-run --version 1.108.2 --install-dir "$ROOT_DIR/bin" \
      --escalation-tool=sudo
    t "a non-interactive dry-run rejects an explicit tool that needs a password" \
      rc_is "$RC" 1
    t "the rejected explicit tool is named" \
      has_text 'authentication is required for sudo' "$WORK/notty-tool.err"

    # GitHub-hosted Linux runners chmod /usr/local/bin to 0777, so the system
    # directory would be writable and the auto fallback would not trigger.
    # Fail only that mkdir call to keep this test independent of the host.
    FAKE_MKDIR="$WORK/fake-mkdir-system"
    mkdir -p "$FAKE_MKDIR"
    REAL_MKDIR=$(command -v mkdir)
    cat > "$FAKE_MKDIR/mkdir" <<EOF
#!/bin/sh
for fm_arg in "\$@"; do
  case "\$fm_arg" in
    /usr/local/bin) exit 1 ;;
  esac
done
exec "$REAL_MKDIR" "\$@"
EOF
    chmod +x "$FAKE_MKDIR/mkdir"

    mkdir -p "$WORK/notty-home"
    run_cmd "$WORK/notty-auto.out" "$WORK/notty-auto.err" \
      env RUNNER_ARCH= HOME="$WORK/notty-home" \
      PATH="$FAKE_MKDIR:$FAKE_SUDO_FAIL:$PATH" sh "$SASS_SCRIPT" \
      --dry-run --version 1.108.2
    t "a non-interactive dry-run keeps the auto fallback" \
      has_line 'escalation=none' "$WORK/notty-auto.out"
    t "a non-interactive dry-run falls back to the user directory" \
      has_line "install_dir=$WORK/notty-home/.local/bin" "$WORK/notty-auto.out"
  else
    printf 'SKIP  pseudo-terminal dry-run tests (script(1) with -q -e -c not available)\n'
  fi

  TERMUX_ROOT="$WORK/termux"
  mkdir -p "$TERMUX_ROOT/prefix/bin" "$TERMUX_ROOT/home"
  chmod 0555 "$TERMUX_ROOT/prefix/bin"
  run_cmd "$WORK/termux-system.out" "$WORK/termux-system.err" \
    env RUNNER_ARCH= TERMUX_VERSION=0.118 PREFIX="$TERMUX_ROOT/prefix" \
    HOME="$TERMUX_ROOT/home" PATH="$PATH" sh "$SASS_SCRIPT" \
    --dry-run --version 1.108.2 --system
  t "Termux --system fails without a writable \$PREFIX/bin" rc_is "$RC" 1
  t "Termux --system failure explains the requirement" \
    has_text 'PREFIX/bin on Termux' "$WORK/termux-system.err"

  chmod 0755 "$TERMUX_ROOT/prefix/bin"
  run_cmd "$WORK/termux-ok.out" "$WORK/termux-ok.err" \
    env RUNNER_ARCH= TERMUX_VERSION=0.118 PREFIX="$TERMUX_ROOT/prefix" \
    HOME="$TERMUX_ROOT/home" PATH="$PATH" sh "$SASS_SCRIPT" \
    --dry-run --system --version 1.108.2 --print-path
  t "Termux --system uses a writable \$PREFIX/bin" rc_is "$RC" 0
  t "Termux --system prints the prefix directory" \
    has_line "$TERMUX_ROOT/prefix/bin" "$WORK/termux-ok.out"

  SYSROOT="$WORK/fake-sysroot"
  mkdir -p "$SYSROOT"
  chmod 0555 "$SYSROOT"
  PATCHED="$WORK/install-dart-sass-patched.sh"
  sed "s|/usr/local/bin|$SYSROOT/bin|g" "$SASS_SCRIPT" > "$PATCHED"
  chmod +x "$PATCHED"
  FAKE_AUTH="$WORK/fake-sudo-authfail"
  make_fake_sudo "$FAKE_AUTH" authfail
  mkdir -p "$WORK/fallback-home"
  run_cmd "$WORK/fallback.out" "$WORK/fallback.err" \
    env RUNNER_ARCH= HOME="$WORK/fallback-home" PATH="$FAKE_AUTH:$PATH" \
    sh "$PATCHED" --version 1.108.2 --no-verify
  t "failed privileged write falls back to the user directory" rc_is "$RC" 0
  t "fallback installs sass in \$HOME/.local/bin" \
    has_file "$WORK/fallback-home/.local/bin/sass"
  t "fallback warns about the directory change" \
    contains_text 'falling back to' "$WORK/fallback.err"
  t "non-interactive fallback never prompts" \
    has_no_file "$FAKE_AUTH/prompted"
  t "fallback sass runs" \
    version_is "$WORK/fallback-home/.local/bin/sass" '1.108.2'
  t "failed escalation does not attempt an unprivileged write" \
    lacks_text 'Permission denied' "$WORK/fallback.err"

  # A legitimate privileged write must still be accepted after verification.
  GOOD_ROOT="$WORK/good-sysroot"
  mkdir -p "$GOOD_ROOT/bin"
  chmod 0555 "$GOOD_ROOT" "$GOOD_ROOT/bin"
  GOOD_PATCHED="$WORK/install-dart-sass-good.sh"
  sed "s|/usr/local/bin|$GOOD_ROOT/bin|g" "$SASS_SCRIPT" > "$GOOD_PATCHED"
  chmod +x "$GOOD_PATCHED"
  FAKE_WRITE="$WORK/fake-sudo-write"
  make_fake_sudo "$FAKE_WRITE" write
  mkdir -p "$WORK/good-home"
  run_cmd "$WORK/good.out" "$WORK/good.err" \
    env RUNNER_ARCH= HOME="$WORK/good-home" \
    FAKE_SUDO_SYSROOT="$GOOD_ROOT/bin" PATH="$FAKE_WRITE:$PATH" \
    sh "$GOOD_PATCHED" --version 1.108.2 --no-verify
  t "verified privileged install succeeds" rc_is "$RC" 0
  t "verified privileged install writes the system sass" \
    has_file "$GOOD_ROOT/bin/sass"
  t "verified privileged install skips the user fallback" \
    has_no_file "$WORK/good-home/.local/bin/sass"
  t "verified system sass runs" \
    version_is "$GOOD_ROOT/bin/sass" '1.108.2'
  t "verified privileged install reports the system path" \
    contains_text "installed at $GOOD_ROOT/bin/sass" "$WORK/good.err"
  t "verified privileged install does not fall back" \
    lacks_text 'falling back to' "$WORK/good.err"

  # A legitimate run0-assisted write on a systemd host must be accepted too.
  RUN0_ROOT="$WORK/run0-sysroot"
  mkdir -p "$RUN0_ROOT"
  chmod 0555 "$RUN0_ROOT"
  RUN0_INSTALL_PATCHED="$WORK/install-dart-sass-run0.sh"
  sed -e "s|/usr/local/bin|$RUN0_ROOT/bin|g" \
    -e "s|/run/systemd/system|$FAKE_SYSTEMD|g" "$SASS_SCRIPT" \
    > "$RUN0_INSTALL_PATCHED"
  chmod +x "$RUN0_INSTALL_PATCHED"
  FAKE_RUN0_WRITE="$WORK/fake-run0-write"
  make_fake_run0 "$FAKE_RUN0_WRITE" write
  printf '#!/bin/sh\nexit 1\n' > "$FAKE_RUN0_WRITE/sudo"
  chmod +x "$FAKE_RUN0_WRITE/sudo"
  mkdir -p "$WORK/run0-home"
  run_cmd "$WORK/run0-install.out" "$WORK/run0-install.err" \
    env RUNNER_ARCH= HOME="$WORK/run0-home" \
    FAKE_RUN0_SYSROOT="$RUN0_ROOT" PATH="$FAKE_RUN0_WRITE:$PATH" \
    sh "$RUN0_INSTALL_PATCHED" --version 1.108.2 --no-verify
  t "run0-assisted install succeeds" rc_is "$RC" 0
  t "run0-assisted install writes the system sass" \
    has_file "$RUN0_ROOT/bin/sass"
  t "run0-assisted install skips the user fallback" \
    has_no_file "$WORK/run0-home/.local/bin/sass"
  t "run0-assisted sass runs" version_is "$RUN0_ROOT/bin/sass" '1.108.2'
  t "run0-assisted install never prompts non-interactively" \
    has_no_file "$FAKE_RUN0_WRITE/prompted"

  # A tool that exits 0 without writing must not be mistaken for a successful
  # install. Without the post-write verification this run would print "payload
  # installed" and then fail only because no sass exists yet.
  FAKE_NOOP="$WORK/fake-sudo-noop"
  make_fake_sudo "$FAKE_NOOP" ok
  mkdir -p "$WORK/noop-home"
  run_cmd "$WORK/noop.out" "$WORK/noop.err" \
    env RUNNER_ARCH= HOME="$WORK/noop-home" PATH="$FAKE_NOOP:$PATH" \
    sh "$PATCHED" --version 1.108.2 --no-verify
  t "silent successful escalation is verified" rc_is "$RC" 0
  t "silent escalation falls back to the user directory" \
    has_file "$WORK/noop-home/.local/bin/sass"
  t "silent escalation fallback sass runs" \
    version_is "$WORK/noop-home/.local/bin/sass" '1.108.2'
  t "silent escalation warns about the fallback" \
    contains_text 'falling back to' "$WORK/noop.err"
  t "silent escalation explains the missing payload" \
    contains_text 'reported success but did not produce' "$WORK/noop.err"
  t "silent escalation does not claim a system payload" \
    lacks_text "payload installed in ${SYSROOT}" "$WORK/noop.err"

  # An old payload can make the smoke test succeed even when the privileged
  # write did nothing. The staged-tree check must still detect it and fall
  # back, without partially deleting the user-owned old payload first.
  STALE_ROOT="$WORK/stale-sysroot"
  mkdir -p "$STALE_ROOT/bin/.dart-sass/src"
  printf '#!/bin/sh\nprintf "1.108.2\\n"\n' \
    > "$STALE_ROOT/bin/.dart-sass/sass"
  chmod +x "$STALE_ROOT/bin/.dart-sass/sass"
  ln -s .dart-sass/sass "$STALE_ROOT/bin/sass"
  ln -s .dart-sass/sass "$STALE_ROOT/bin/dart-sass"
  chmod 0555 "$STALE_ROOT" "$STALE_ROOT/bin"
  STALE_PATCHED="$WORK/install-dart-sass-stale.sh"
  sed "s|/usr/local/bin|$STALE_ROOT/bin|g" "$SASS_SCRIPT" > "$STALE_PATCHED"
  chmod +x "$STALE_PATCHED"
  mkdir -p "$WORK/stale-home"
  run_cmd "$WORK/stale.out" "$WORK/stale.err" \
    env RUNNER_ARCH= HOME="$WORK/stale-home" PATH="$FAKE_NOOP:$PATH" \
    sh "$STALE_PATCHED" --version 1.108.2 --no-verify
  t "an old payload does not mask a silent escalation" rc_is "$RC" 0
  t "old payload install falls back to the user directory" \
    has_file "$WORK/stale-home/.local/bin/sass"
  t "old payload install leaves the old system payload usable" \
    version_is "$STALE_ROOT/bin/sass" '1.108.2'
  t "old payload install warns about the fallback" \
    contains_text 'falling back to' "$WORK/stale.err"

  # An explicit directory must fail, not report success, when the privileged
  # command returns 0 without writing anything.
  EXPLICIT_ROOT="$WORK/explicit-ro"
  mkdir -p "$EXPLICIT_ROOT"
  chmod 0555 "$EXPLICIT_ROOT"
  mkdir -p "$WORK/explicit-home"
  run_cmd "$WORK/explicit.out" "$WORK/explicit.err" \
    env RUNNER_ARCH= HOME="$WORK/explicit-home" PATH="$FAKE_NOOP:$PATH" \
    sh "$SASS_SCRIPT" --version 1.108.2 --no-verify \
    --install-dir "$EXPLICIT_ROOT/bin"
  t "silent escalation cannot fake an explicit install" rc_is "$RC" 1
  t "silent escalation explicit install explains the failure" \
    contains_text 'cannot write to' "$WORK/explicit.err"
  t "silent escalation explicit install writes nothing" \
    has_no_file "$EXPLICIT_ROOT/bin/sass"
else
  printf 'SKIP  escalation permission tests (needs POSIX and a non-root user)\n'
fi

# ---------------------------------------------------------------------------
# Machine-readable output contracts (dry-run)
# ---------------------------------------------------------------------------

run_sass "$WORK/d8.out" "$WORK/d8.err" --dry-run --print-path --version 1.108.2 \
  --install-dir "$WORK/pp-bin"
t "--print-path dry-run exits 0" rc_is "$RS_RC" 0
t "--print-path dry-run prints one stdout line" has_lines "$WORK/d8.out" 1
t "--print-path dry-run prints only the install dir" file_is "$WORK/d8.out" "$WORK/pp-bin"
t "--print-path dry-run keeps details on stderr" has_line 'version=1.108.2' "$WORK/d8.err"

run_sass "$WORK/d9.out" "$WORK/d9.err" --dry-run --print-env --version 1.108.2 \
  --install-dir "$WORK/pe-bin"
t "--print-env dry-run exits 0" rc_is "$RS_RC" 0
t "--print-env dry-run prints three stdout lines" has_lines "$WORK/d9.out" 3
t "--print-env dry-run prints the env contract" file_is "$WORK/d9.out" "DART_SASS_VERSION=1.108.2
DART_SASS_BIN=$WORK/pe-bin/sass
DART_SASS_DIR=$WORK/pe-bin"
t "--print-env dry-run keeps details on stderr" has_line 'version=1.108.2' "$WORK/d9.err"

run_sass "$WORK/d10.out" "$WORK/d10.err" --dry-run --install-dir "$BIN"
t "dry-run without a version resolves latest" rc_is "$RS_RC" 0
latest_ver=$(sed -n 's/^version=//p' "$WORK/d10.out" | head -n 1)
t "latest resolves to a numeric version" has_text '^version=[0-9][0-9.]*[0-9]$' "$WORK/d10.out"
t "latest URL uses the resolved version" contains_text "/${latest_ver}/" "$WORK/d10.out"

# ---------------------------------------------------------------------------
# Platform detection
# ---------------------------------------------------------------------------

# GitHub Actions advertises the runner's native architecture in RUNNER_ARCH.
# It must win over `uname -m`, which reports x86_64 inside the emulated x64 Git
# Bash on a Windows ARM64 runner.
RUNNER_ARCH=ARM64 sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --install-dir "$BIN" >"$WORK/d11.out" 2>"$WORK/d11.err"
RS_RC=$?
t "RUNNER_ARCH=ARM64 dry-run exits 0" rc_is "$RS_RC" 0
t "RUNNER_ARCH=ARM64 selects arm64" has_line 'arch=arm64' "$WORK/d11.out"
t "RUNNER_ARCH=ARM64 selects an arm64 asset" has_text '^asset=.*-arm64\.' "$WORK/d11.out"

RUNNER_ARCH=X64 sh "$SASS_SCRIPT" --dry-run --version 1.108.2 \
  --install-dir "$BIN" >"$WORK/d12.out" 2>"$WORK/d12.err"
RS_RC=$?
t "RUNNER_ARCH=X64 dry-run exits 0" rc_is "$RS_RC" 0
t "RUNNER_ARCH=X64 selects x64" has_line 'arch=x64' "$WORK/d12.out"
t "RUNNER_ARCH=X64 selects an x64 asset" has_text '^asset=.*-x64\.' "$WORK/d12.out"

# ---------------------------------------------------------------------------
# Actual installation
# ---------------------------------------------------------------------------

run_sass "$WORK/i1.out" "$WORK/i1.err" --version 1.108.2 --install-dir "$BIN"
t "default install exits 0" rc_is "$RS_RC" 0
t "sass entry point is installed" has_file "$BIN/sass"
t "sass reports the requested version" version_is "$BIN/sass" '1.108.2'
run_cmd "$WORK/i1.help" "$WORK/i1.help.err" "$BIN/sass" --help
t "sass --help prints usage" contains_text 'Usage:' "$WORK/i1.help"
t "sass --help is a clean help invocation (0 or 64)" is_help_rc "$RC"
t "dart-sass payload is present" has_file "$BIN/.dart-sass/sass"
t "dart-sass runtime is present" has_file "$BIN/.dart-sass/src/dart"

run_sass "$WORK/i2.out" "$WORK/i2.err" --version 1.108.2 --install-dir "$BIN"
t "already-installed run exits 0" rc_is "$RS_RC" 0
t "already-installed run says nothing to do" contains_text 'already installed' "$WORK/i2.err"
t "already-installed run keeps the version" version_is "$BIN/sass" '1.108.2'

run_sass "$WORK/i3.out" "$WORK/i3.err" --version 1.108.2 --install-dir "$BIN" --print-path
t "real --print-path exits 0" rc_is "$RS_RC" 0
t "real --print-path prints one stdout line" has_lines "$WORK/i3.out" 1
t "real --print-path prints only the install dir" file_is "$WORK/i3.out" "$BIN"

run_sass "$WORK/i4.out" "$WORK/i4.err" --version 1.108.2 --install-dir "$BIN" --print-env
t "real --print-env exits 0" rc_is "$RS_RC" 0
t "real --print-env prints three stdout lines" has_lines "$WORK/i4.out" 3
t "real --print-env prints the env contract" file_is "$WORK/i4.out" "DART_SASS_VERSION=1.108.2
DART_SASS_BIN=$BIN/sass
DART_SASS_DIR=$BIN"

run_sass "$WORK/i5.out" "$WORK/i5.err" --version 1.108.2 --install-dir "$BIN" --force
t "--force reinstall exits 0" rc_is "$RS_RC" 0
t "--force reinstall keeps the version" version_is "$BIN/sass" '1.108.2'

BIN_SPACE="$WORK/dir with space/sass-bin"
run_sass "$WORK/i6.out" "$WORK/i6.err" --version 1.108.2 --install-dir "$BIN_SPACE"
t "install dir with spaces exits 0" rc_is "$RS_RC" 0
t "install dir with spaces produces a working sass" version_is "$BIN_SPACE/sass" '1.108.2'

# ---------------------------------------------------------------------------
# Older releases and recovery from a broken layout
# ---------------------------------------------------------------------------

BIN_OLD="$WORK/sass-1.69.0"
run_sass "$WORK/i7.out" "$WORK/i7.err" --version 1.69.0 --install-dir "$BIN_OLD"
t "older release install exits 0" rc_is "$RS_RC" 0
t "older release reports 1.69.0" version_is "$BIN_OLD/sass" '1.69.0'

# Updating an existing different version needs confirmation. Without a
# terminal, the installer refuses instead of replacing the old version.
sh "$SASS_SCRIPT" --version 1.108.2 --install-dir "$BIN_OLD" --no-verify \
  </dev/null >"$WORK/u1.out" 2>"$WORK/u1.err"
RS_RC=$?
t "update without a terminal requires --yes" rc_is "$RS_RC" 1
t "update refusal explains --yes" contains_text 'pass --yes' "$WORK/u1.err"
t "declined update keeps the old version" version_is "$BIN_OLD/sass" '1.69.0'

sh "$SASS_SCRIPT" --version 1.108.2 --install-dir "$BIN_OLD" --no-verify --yes \
  </dev/null >"$WORK/u2.out" 2>"$WORK/u2.err"
RS_RC=$?
t "--yes updates the old version" rc_is "$RS_RC" 0
t "updated sass reports the new version" version_is "$BIN_OLD/sass" '1.108.2'
t "--yes update reports the replacement" \
  contains_text 'replacing Dart Sass 1.69.0' "$WORK/u2.err"

rm -rf "$BIN/.dart-sass"
run_sass "$WORK/i8.out" "$WORK/i8.err" --version 1.108.2 --install-dir "$BIN"
t "broken payload layout is repaired" rc_is "$RS_RC" 0
t "repaired install still runs" version_is "$BIN/sass" '1.108.2'

rm -f "$BIN/sass"
run_sass "$WORK/i9.out" "$WORK/i9.err" --version 1.108.2 --install-dir "$BIN"
t "missing sass entry point is repaired" rc_is "$RS_RC" 0
t "repaired entry point still runs" version_is "$BIN/sass" '1.108.2'

# ---------------------------------------------------------------------------
# musl asset naming (probed with HEAD requests)
# ---------------------------------------------------------------------------

run_sass "$WORK/m1.out" "$WORK/m1.err" --dry-run --version 1.108.2 --install-dir "$WORK/musl-1" \
  --libc musl
t "musl 1.108.2 dry-run exits 0" rc_is "$RS_RC" 0
t "musl 1.108.2 uses the new asset name" \
  has_line "asset=dart-sass-1.108.2-linux-${ARCH}-musl.tar.gz" "$WORK/m1.out"
t "musl 1.108.2 asset exists" url_ok "https://github.com/sass/dart-sass/releases/download/1.108.2/dart-sass-1.108.2-linux-${ARCH}-musl.tar.gz"

run_sass "$WORK/m2.out" "$WORK/m2.err" --dry-run --version 1.70.0 --install-dir "$WORK/musl-2" \
  --libc musl
t "musl 1.70.0 dry-run exits 0" rc_is "$RS_RC" 0
t "musl 1.70.0 uses the legacy asset name" \
  has_line "asset=dart-sass-1.70.0-linux-musl-${ARCH}.tar.gz" "$WORK/m2.out"
t "musl 1.70.0 asset exists" url_ok "https://github.com/sass/dart-sass/releases/download/1.70.0/dart-sass-1.70.0-linux-musl-${ARCH}.tar.gz"

run_sass "$WORK/m3.out" "$WORK/m3.err" --dry-run --version 1.80.0 --install-dir "$WORK/musl-3" \
  --libc musl
t "musl 1.80.0 uses the new asset name" \
  has_line "asset=dart-sass-1.80.0-linux-${ARCH}-musl.tar.gz" "$WORK/m3.out"
t "musl 1.80.0 asset exists" url_ok "https://github.com/sass/dart-sass/releases/download/1.80.0/dart-sass-1.80.0-linux-${ARCH}-musl.tar.gz"

run_sass "$WORK/m4.out" "$WORK/m4.err" --dry-run --version 1.90.0 --install-dir "$WORK/musl-4" \
  --libc musl
t "musl 1.90.0 uses the new asset name" \
  has_line "asset=dart-sass-1.90.0-linux-${ARCH}-musl.tar.gz" "$WORK/m4.out"
t "musl 1.90.0 asset exists" url_ok "https://github.com/sass/dart-sass/releases/download/1.90.0/dart-sass-1.90.0-linux-${ARCH}-musl.tar.gz"

# ---------------------------------------------------------------------------
# Failure isolation and validation
# ---------------------------------------------------------------------------

run_sass "$WORK/f1.out" "$WORK/f1.err" --version 1.108.2 --install-dir "$WORK/missing/../missing"
t "fresh nested install dir is created" rc_is "$RS_RC" 0
t "fresh nested install dir produces sass" has_file "$WORK/missing/sass"

printf 'not a directory\n' >"$WORK/blockfile"
run_sass "$WORK/f2.out" "$WORK/f2.err" --version 1.108.2 --install-dir "$WORK/blockfile/sass-bin"
t "unwritable install dir fails" rc_is "$RS_RC" 1
t "unwritable install dir explains the problem" has_text 'cannot write to' "$WORK/f2.err"

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------

run_sass_stdin() {
  rss_out=$1
  rss_err=$2
  shift 2
  sh "$SASS_SCRIPT" "$@" </dev/null >"$rss_out" 2>"$rss_err"
  RS_RC=$?
}

UBIN="$WORK/uninstall-bin"
mkdir -p "$UBIN/.dart-sass/src"
printf '#!/bin/sh\necho "1.108.2"\n' >"$UBIN/.dart-sass/sass"
printf 'runtime\n' >"$UBIN/.dart-sass/src/dart"
printf 'snapshot\n' >"$UBIN/.dart-sass/src/sass.snapshot"
chmod +x "$UBIN/.dart-sass/sass" "$UBIN/.dart-sass/src/dart"
ln -s .dart-sass/sass "$UBIN/sass"
ln -s .dart-sass/sass "$UBIN/dart-sass"

run_sass "$WORK/x1.out" "$WORK/x1.err" --uninstall --dry-run --install-dir "$UBIN"
t "uninstall dry-run exits 0" rc_is "$RS_RC" 0
t "uninstall dry-run reports the binary layout" has_line 'method=binary' "$WORK/x1.out"
t "uninstall dry-run reports the install dir" has_line "install_dir=$UBIN" "$WORK/x1.out"
t "uninstall dry-run lists the sass link" has_line "remove=$UBIN/sass" "$WORK/x1.out"
t "uninstall dry-run lists the dart-sass link" has_line "remove=$UBIN/dart-sass" "$WORK/x1.out"
t "uninstall dry-run lists the payload" has_line "remove=$UBIN/.dart-sass" "$WORK/x1.out"
t "uninstall dry-run keeps the payload" has_file "$UBIN/.dart-sass/sass"

if pty_supported; then
  mkdir -p "$WORK/pty-home"
  UB_PTY_LINK="$(pty_link "$SASS_SCRIPT")"
  run_pipe_pty_input "$WORK/x1-pty.out" "$WORK/x1-pty.err" n \
    "$UB_PTY_LINK" "$PATH" "$WORK/pty-home" \
    --uninstall --install-dir "$UBIN"
  t "a piped uninstall asks on the terminal and can be declined" \
    rc_is "$PIPE_PTY_RC" 0
  t "the declined piped uninstall is reported" \
    has_text 'uninstall cancelled' "$WORK/x1-pty.out"
  t "the declined piped uninstall keeps the payload" \
    has_file "$UBIN/.dart-sass/sass"
fi

run_sass_stdin "$WORK/x2.out" "$WORK/x2.err" --uninstall --install-dir "$UBIN"
t "uninstall without --yes fails without a terminal" rc_is "$RS_RC" 1
t "uninstall without --yes explains --yes" has_text 'pass --yes' "$WORK/x2.err"
t "uninstall without --yes keeps the payload" has_file "$UBIN/.dart-sass/sass"

run_sass_stdin "$WORK/x3.out" "$WORK/x3.err" --uninstall --yes --install-dir "$UBIN"
t "uninstall exits 0" rc_is "$RS_RC" 0
t "uninstall removes the sass link" has_no_file "$UBIN/sass"
t "uninstall removes the dart-sass link" has_no_file "$UBIN/dart-sass"
t "uninstall removes the payload" has_no_file "$UBIN/.dart-sass"
t "uninstall keeps the install directory" [ -d "$UBIN" ]
t "uninstall reports the removal" contains_text 'Dart Sass removed from' "$WORK/x3.err"

run_sass_stdin "$WORK/x4.out" "$WORK/x4.err" --uninstall --yes --install-dir "$UBIN"
t "repeated uninstall exits 0" rc_is "$RS_RC" 0
t "repeated uninstall reports nothing to remove" \
  contains_text 'nothing to remove' "$WORK/x4.err"

PMBIN="$WORK/uninstall-pm-bin"
PMGLOBAL="$WORK/uninstall-pm-global"
mkdir -p "$PMBIN" "$PMGLOBAL"
printf '#!/bin/sh\necho "1.108.2"\n' >"$PMGLOBAL/sass"
chmod +x "$PMGLOBAL/sass"
ln -s "$PMGLOBAL/sass" "$PMBIN/sass"
ln -s "$PMGLOBAL/sass" "$PMBIN/dart-sass"
printf 'manager=npm\nversion=1.108.2\n' >"$PMBIN/.dart-sass-package-manager"

run_sass_stdin "$WORK/x5.out" "$WORK/x5.err" --uninstall --yes --install-dir "$PMBIN"
t "package-manager uninstall exits 0" rc_is "$RS_RC" 0
t "package-manager uninstall removes the marker" \
  has_no_file "$PMBIN/.dart-sass-package-manager"
t "package-manager uninstall removes the sass link" has_no_file "$PMBIN/sass"
t "package-manager uninstall keeps the global package" has_file "$PMGLOBAL/sass"
t "package-manager uninstall explains the left package" \
  contains_text 'npm uninstall -g sass' "$WORK/x5.err"

FOREIGN_BIN="$WORK/uninstall-foreign-bin"
mkdir -p "$FOREIGN_BIN"
printf '#!/bin/sh\necho "1.108.2"\n' >"$FOREIGN_BIN/sass"
chmod +x "$FOREIGN_BIN/sass"
run_sass_stdin "$WORK/x6.out" "$WORK/x6.err" --uninstall --yes --install-dir "$FOREIGN_BIN"
t "foreign sass entry point is not removed" has_file "$FOREIGN_BIN/sass"
t "foreign layout reports nothing to remove" \
  contains_text 'nothing to remove' "$WORK/x6.err"

run_sass "$WORK/x7.out" "$WORK/x7.err" --uninstall --print-env --install-dir "$UBIN"
t "uninstall refuses --print-env" rc_is "$RS_RC" 1
t "uninstall/--print-env conflict is explained" \
  has_text 'cannot combine --uninstall' "$WORK/x7.err"

run_sass "$WORK/x8.out" "$WORK/x8.err" --uninstall 1.108.2 --install-dir "$UBIN"
t "uninstall refuses a version argument" rc_is "$RS_RC" 1
t "uninstall/version conflict is explained" \
  has_text 'not valid with --uninstall' "$WORK/x8.err"

printf '\n'
