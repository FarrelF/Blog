#!/bin/sh

set -eu
trap '[ -p /dev/stdin ] 2>/dev/null && cat >/dev/null 2>&1 || true' EXIT

DART_SASS_REPO='sass/dart-sass'
DART_SASS_REPO_URL="https://github.com/${DART_SASS_REPO}"
DART_SASS_API="https://api.github.com/repos/${DART_SASS_REPO}"
DART_SASS_RELEASE_BASE="${DART_SASS_REPO_URL}/releases/download"

DART_SASS_VERSION="${DART_SASS_VERSION:-latest}"
DART_SASS_INSTALL_DIR="${DART_SASS_INSTALL_DIR:-}"
# Canonical elevation env; DART_SASS_ESCALATE remains a deprecated alias.
DART_SASS_ELEVATE="${DART_SASS_ELEVATE:-}"
DART_SASS_LIBC="${DART_SASS_LIBC:-auto}"
DART_SASS_VERIFY="${DART_SASS_VERIFY:-1}"
DART_SASS_FORCE="${DART_SASS_FORCE:-0}"
DART_SASS_YES="${DART_SASS_YES:-0}"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"
DART_SASS_GITHUB_PROXY="${DART_SASS_GITHUB_PROXY:-auto}"
DART_SASS_GITHUB_API_PROXY="${DART_SASS_GITHUB_API_PROXY:-auto}"
GITHUB_PROXY_MODE=''
GITHUB_PROXY_BASES=''
GITHUB_API_PROXY_MODE=''
GITHUB_API_PROXY_BASES=''
GITHUB_ACTIVE_DOWNLOAD_BASE=''
DOWNLOADER="${DOWNLOADER:-auto}"
DOWNLOADER_ARGS="${DOWNLOADER_ARGS:-}"

QUIET=0
DRY_RUN=0
PRINT_ENV=0
PRINT_PATH=0
TERMUX_FALLBACK=0
PKG_MANAGER=''
POSITIONAL_SET=0
WORK_DIR=''
INSTALL_DIR_EXPLICIT=0
# Deprecated env aliases: DART_SASS_ESCALATE / DART_SASS_ELEVATION_TOOL still
# work when the canonical *_ELEVATE / *_ELEVATION_TOOL are unset.
if [ -z "${DART_SASS_ELEVATE}" ] && [ -n "${DART_SASS_ESCALATE:-}" ]; then
  DART_SASS_ELEVATE="${DART_SASS_ESCALATE}"
  warn_deprecated_once=1
fi
DART_SASS_ELEVATION_TOOL="${DART_SASS_ELEVATION_TOOL:-}"
if [ -z "${DART_SASS_ELEVATION_TOOL}" ] && [ -n "${DART_SASS_ELEVATION_TOOL:-}" ]; then
  DART_SASS_ELEVATION_TOOL="${DART_SASS_ELEVATION_TOOL}"
  warn_deprecated_once=1
fi
if [ "${warn_deprecated_once:-0}" -eq 1 ]; then
  printf 'warning: DART_SASS_ESCALATE/DART_SASS_ELEVATION_TOOL are deprecated; use DART_SASS_ELEVATE/DART_SASS_ELEVATION_TOOL instead.\n' >&2
fi
DART_SASS_ELEVATE="${DART_SASS_ELEVATE:-auto}"
DART_SASS_ELEVATION_TOOL="${DART_SASS_ELEVATION_TOOL:-auto}"
unset warn_deprecated_once
ELEVATE_MODE="${DART_SASS_ELEVATE:-auto}"
ELEVATION_TOOL="${DART_SASS_ELEVATION_TOOL:-auto}"
ELEVATE_NAME=''
ELEVATE_CMD=''
ELEVATE_NONINTERACTIVE=0
ELEVATE_FAIL_REASON=''
SYSTEM_ONLY=0
USER_ONLY=0
ASSUME_YES=0
UNINSTALL=0
[ -n "${DART_SASS_INSTALL_DIR}" ] && INSTALL_DIR_EXPLICIT=1

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

note() {
  [ "${QUIET}" -eq 1 ] && return 0
  printf '==> %s\n' "$*" >&2
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

usage() {
  cat <<'EOF'
install-dart-sass.sh installs Dart Sass on Linux, macOS, Windows
(Git Bash/MSYS/Cygwin), and Termux. It runs on plain sh.

Usage:
  sh install-dart-sass.sh [options] [version]
  curl -fsSL https://scripts.farrelf.blog/install-dart-sass.sh | sh -s -- [options] [version]

Options:
  --version VERSION         Dart Sass version, with or without "v". By
                            default you get the latest release. Env:
                            $DART_SASS_VERSION.
  --install-dir DIR         Where sass goes. By default that is
                            /usr/local/bin when you can write there (or
                            reach it as root, or through sudo, run0, doas,
                            or pfexec); otherwise $HOME/.local/bin. Termux
                            uses $PREFIX/bin when it is safe to do so;
                            Windows uses Program Files or %LOCALAPPDATA%.
                            A path you name yourself is never swapped for
                            another one just because it cannot be written.
                            Env: $DART_SASS_INSTALL_DIR.
  --no-elevate              Never use sudo, run0, doas, or pfexec. Use a
                            writable user directory instead.
  --system                  Install system-wide, and fail rather than fall
                            back if the target is not writable and no
                            elevation tool is available.
  --user                    Install into $HOME/.local/bin (or
                            %LOCALAPPDATA%\Programs\Dart Sass on Windows) and
                            never elevate. Cannot be combined with --system,
                            --install-dir, or --elevate.
  --elevate                 Elevate instead of falling back when a system
                            directory is not writable. Env:
                            $DART_SASS_ELEVATE. (DART_SASS_ESCALATE is a
                            deprecated alias.)
  --elevation-tool TOOL     Elevate with TOOL only: auto, sudo, run0, doas,
                            or pfexec. With auto we try sudo first, then
                            run0 on systemd hosts with polkit, then doas or
                            pfexec. A tool you name must be installed and
                            usable; it cannot be combined with --no-elevate
                            or --user. Env: $DART_SASS_ELEVATION_TOOL.
  --libc LIBC               Which libc to build for: auto (default), glibc,
                            musl, or android. Termux uses the native Android
                            build when one exists. On Linux, auto works it
                            out from ldd, /etc/alpine-release, or
                            /lib/ld-musl-*. Env: $DART_SASS_LIBC.
  --no-verify               Skip SHA-256 digest verification.
  --force                   Reinstall even when the version matches.
  --yes, -y                 Replace or remove a version without asking. Env:
                            $DART_SASS_YES.
  --uninstall               Remove the entry-point links, the .dart-sass
                            payload, and the package-manager marker, then
                            exit. --install-dir or --user chooses where to
                            look; --dry-run only lists the files. A "sass"
                            package you installed yourself with bun, pnpm,
                            or npm on Termux is left alone.
  --dry-run                 Show the plan a real run would use, without
                            downloading or writing anything.
  --print-env               Print DART_SASS_VERSION, DART_SASS_BIN, and
                            DART_SASS_DIR.
  --print-path              Print only the bin directory, for PATH.
  --quiet                   Stay quiet about progress. Warnings still show.
  --downloader NAME         Download with NAME: auto (default), aria2/2c,
                            curl, wget, axel, or mwget. Something else works
                            too if it takes the same arguments, but then you
                            have to pass --downloader-args yourself.
  --downloader-args ARGS    Arguments for the downloader, split on whitespace.
  --github-token TOKEN      GitHub API token, for resolving "latest" and
                            release digests. Your token is never sent to a
                            proxy.
  --github-proxy VALUE      Where downloads come from: auto (default), off, a
                            service name, or an https:// base URL. With auto
                            we try GitHub directly first, then the built-in
                            list. A name or URL you give is tried first. Env:
                            $DART_SASS_GITHUB_PROXY.
  --github-api-proxy VALUE  Where API calls go: auto (default), off, an
                            API-capable name, or an https:// base URL. We
                            always try the official API first. If you set
                            GITHUB_TOKEN, auto never uses a proxy; a proxy
                            you name yourself is tried after a direct request
                            fails. Env: $DART_SASS_GITHUB_API_PROXY.
  -h, --help                Show this help.

GitHub Proxy Note:
  API-capable proxies: gh-proxy, gh-proxy-org, gh-proxy-cc, nxnow, cnxiaobai,
  yylx, jiashu, dpik, and geekertao-file.

  Download-only proxies: ghfast, chjina, monlor, fastgit, ghproxy-net,
  xzhouqd, mlmle, and boringhex.

  Either kind can also be given as an https:// base URL.

Environment:
  DART_SASS_ELEVATE (auto|never|always), DART_SASS_ELEVATION_TOOL
  (DART_SASS_ESCALATE/DART_SASS_ESCALATION_TOOL are deprecated aliases)
  (auto|sudo|run0|doas|pfexec), DART_SASS_VERSION, DART_SASS_INSTALL_DIR,
  DART_SASS_LIBC, DART_SASS_VERIFY, DART_SASS_FORCE, DART_SASS_YES,
  GITHUB_TOKEN, DART_SASS_GITHUB_PROXY, DART_SASS_GITHUB_API_PROXY, DOWNLOADER,
  DOWNLOADER_ARGS.

Notes:
  Dart Sass itself publishes no checksum file, so the archive is checked
  against the SHA-256 digest GitHub publishes for it (1.89.1 and newer),
  and the extracted binary gets a smoke test. An older release, or a
  GitHub API you cannot reach, installs with a warning; only a digest
  mismatch stops it.

  On Termux, native Android builds start at 1.69.7, with 1.70.0 as the
  supported floor. Below that, or when a release ships no Android build
  at all, this script installs the JavaScript package with bun, pnpm,
  or npm (in that order) and links sass and dart-sass into the install
  directory. Get one of them first with "pkg install bun", "pkg install
  pnpm", or "pkg install nodejs".

  BSD and Solaris have no native Dart Sass binary at all: install the
  JavaScript package with npm, bun, or pnpm, or use your OS package
  manager, because this installer will only refuse and say so.

  On Windows the archive is extracted as is (sass.bat and src), with a
  small POSIX sass wrapper written beside it for Git Bash/MSYS; Hugo
  finds sass.bat through PATHEXT.

  When elevation is needed we try sudo first, then run0 on systemd with
  polkit, then doas or pfexec, in a single staged write. CI runs only
  ever get passwordless elevation; an interactive terminal may be asked
  once. The default directory falls back to $HOME/.local/bin when it
  has to; a path you name yourself does not.

Exit status: 0 on success, 1 on error.
EOF
}

# is_true VALUE -- succeeds for the usual truthy spellings
is_true() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    1 | true | yes | on) return 0 ;;
    *) return 1 ;;
  esac
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command '$1' is not installed."
}

# version_ge A B -- succeeds when A >= B (dotted numeric versions)
version_ge() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, A, ".");
    m = split(b, B, ".");
    for (i = 1; i <= 3; i++) {
      ai = (i <= n) ? A[i] : 0;
      bi = (i <= m) ? B[i] : 0;
      sub(/-.*/, "", ai);
      sub(/-.*/, "", bi);
      if (ai !~ /^[0-9]+$/) ai = 0;
      if (bi !~ /^[0-9]+$/) bi = 0;
      ai = ai + 0;
      bi = bi + 0;
      if (ai > bi) exit 0;
      if (ai < bi) exit 1;
    }
    exit 0;
  }'
}

# ---------------------------------------------------------------------------
# HTTP helpers
# ---------------------------------------------------------------------------

# Public GitHub proxies are prefix services: a GitHub URL is appended to the
# service base. Only API-capable services may be used for the API. The GitHub
# token is never forwarded to any of them.
GITHUB_DEFAULT_API_PROXIES='gh-proxy gh-proxy-org nxnow cnxiaobai jiashu yylx'
GITHUB_DEFAULT_DOWNLOAD_PROXIES='gh-proxy ghfast chjina monlor fastgit dpik nxnow ghproxy-net'

# github_proxy_service_base NAME -- print the base URL for a known service
github_proxy_service_base() {
  case "$1" in
    gh-proxy)        printf '%s' 'https://gh-proxy.com' ;;
    gh-proxy-org)    printf '%s' 'https://gh-proxy.org' ;;
    gh-proxy-cc)     printf '%s' 'https://gh-proxy.cc' ;;
    nxnow)           printf '%s' 'https://gh.nxnow.top' ;;
    cnxiaobai)       printf '%s' 'https://github.cnxiaobai.com' ;;
    yylx)            printf '%s' 'https://git.yylx.win' ;;
    jiashu)          printf '%s' 'https://jiashu.1win.eu.org' ;;
    dpik)            printf '%s' 'https://gh.dpik.top' ;;
    geekertao-file)  printf '%s' 'https://ghfile.geekertao.top' ;;
    ghfast)          printf '%s' 'https://ghfast.top' ;;
    chjina)          printf '%s' 'https://gh.chjina.com' ;;
    monlor)          printf '%s' 'https://gh.monlor.com' ;;
    fastgit)         printf '%s' 'https://fastgit.cc' ;;
    ghproxy-net)     printf '%s' 'https://ghproxy.net' ;;
    xzhouqd)         printf '%s' 'https://ghproxy.xzhouqd.com' ;;
    mlmle)           printf '%s' 'https://github.mlmle.cn' ;;
    boringhex)       printf '%s' 'https://github.boringhex.top' ;;
    *) return 1 ;;
  esac
}

# github_proxy_service_is_api NAME -- true when the service proxies the API
github_proxy_service_is_api() {
  case "$1" in
    gh-proxy | gh-proxy-org | gh-proxy-cc | nxnow | cnxiaobai | yylx | \
      jiashu | dpik | geekertao-file)
      return 0
      ;;
  esac
  return 1
}

# github_proxy_url_ok VALUE -- require https, or http only for loopback tests.
github_proxy_url_ok() {
  ghp_url="$1"
  case "${ghp_url}" in
    *[[:space:]]* | *\?* | *'#'*) return 1 ;;
  esac
  case "${ghp_url}" in
    https://?*) ghp_rest="${ghp_url#https://}" ;;
    http://?*) ghp_rest="${ghp_url#http://}" ;;
    *) return 1 ;;
  esac
  ghp_host="${ghp_rest%%/*}"
  [ -n "${ghp_host}" ] || return 1
  case "${ghp_host}" in
    *@*) return 1 ;;
  esac
  if [ "${ghp_url#https://}" != "${ghp_url}" ]; then
    return 0
  fi
  case "${ghp_host}" in
    127.0.0.1 | 127.0.0.1:* | localhost | localhost:* | '[::1]' | '[::1]':*)
      return 0
      ;;
  esac
  return 1
}

# github_proxy_parse VALUE FOR_API -- set GHP_MODE and GHP_BASES
github_proxy_parse() {
  ghp_value="$1"
  ghp_for_api="$2"
  [ -n "${ghp_value}" ] || ghp_value='auto'
  ghp_key="$(printf '%s' "${ghp_value}" | tr '[:upper:]' '[:lower:]')"
  case "${ghp_key}" in
    '') ghp_key='auto' ;;
    none | direct | false | 0) ghp_key='off' ;;
    ghproxy | gh-proxy.com | ghproxy.com) ghp_key='gh-proxy' ;;
    gh-proxy.org) ghp_key='gh-proxy-org' ;;
    gh-proxy.cc) ghp_key='gh-proxy-cc' ;;
    gh.nxnow.top) ghp_key='nxnow' ;;
    github.cnxiaobai.com) ghp_key='cnxiaobai' ;;
    git.yylx.win) ghp_key='yylx' ;;
    jiashu.1win.eu.org) ghp_key='jiashu' ;;
    geekertao | geekertao.top | gh.dpik.top) ghp_key='dpik' ;;
    ghfile.geekertao.top) ghp_key='geekertao-file' ;;
    ghfast.top) ghp_key='ghfast' ;;
    gh.chjina.com) ghp_key='chjina' ;;
    gh.monlor.com) ghp_key='monlor' ;;
    fastgit.cc) ghp_key='fastgit' ;;
    ghproxy.net) ghp_key='ghproxy-net' ;;
    ghproxy.xzhouqd.com) ghp_key='xzhouqd' ;;
    github.mlmle.cn) ghp_key='mlmle' ;;
    github.boringhex.top) ghp_key='boringhex' ;;
  esac

  if [ "${ghp_key}" = 'auto' ]; then
    GHP_MODE='auto'
    GHP_BASES=''
    if [ "${ghp_for_api}" -eq 1 ]; then
      ghp_names="${GITHUB_DEFAULT_API_PROXIES}"
    else
      ghp_names="${GITHUB_DEFAULT_DOWNLOAD_PROXIES}"
    fi
    for ghp_name in ${ghp_names}; do
      if [ "${ghp_for_api}" -eq 0 ] || github_proxy_service_is_api "${ghp_name}"; then
        ghp_base="$(github_proxy_service_base "${ghp_name}")"
        GHP_BASES="${GHP_BASES}${GHP_BASES:+ }${ghp_base}"
      fi
    done
    return 0
  fi
  if [ "${ghp_key}" = 'off' ]; then
    GHP_MODE='off'
    GHP_BASES=''
    return 0
  fi

  ghp_base="$(github_proxy_service_base "${ghp_key}" || true)"
  if [ -n "${ghp_base}" ]; then
    if [ "${ghp_for_api}" -eq 1 ] && ! github_proxy_service_is_api "${ghp_key}"; then
      die "the '${ghp_key}' GitHub proxy does not proxy the GitHub API. Choose an API-capable service (gh-proxy, gh-proxy-org, gh-proxy-cc, nxnow, cnxiaobai, yylx, jiashu, dpik, or geekertao-file) or pass an https:// API proxy URL."
    fi
    GHP_MODE='explicit'
    GHP_BASES="${ghp_base}"
    return 0
  fi

  if ! github_proxy_url_ok "${ghp_value}"; then
    die "invalid GitHub proxy value: '${ghp_value}' (use auto, off, a known service name, or an https:// base URL; http:// is accepted only for loopback test servers)"
  fi
  ghp_base="${ghp_value%/}"
  GHP_MODE='explicit'
  GHP_BASES="${ghp_base}"
}

resolve_github_download_proxy() {
  github_proxy_parse "$1" 0
  GITHUB_PROXY_MODE="${GHP_MODE}"
  GITHUB_PROXY_BASES="${GHP_BASES}"
}

resolve_github_api_proxy() {
  github_proxy_parse "$1" 1
  GITHUB_API_PROXY_MODE="${GHP_MODE}"
  GITHUB_API_PROXY_BASES="${GHP_BASES}"
  if [ -n "${GITHUB_TOKEN}" ] && [ "${GITHUB_API_PROXY_MODE}" = 'auto' ]; then
    # With a token the official API is preferred; auto must not fall back to a
    # third-party proxy. An explicit --github-api-proxy still falls back after
    # a failed direct request.
    GITHUB_API_PROXY_BASES=''
  fi
}

# github_url_is_github URL -- true for the hosts a prefix proxy can serve
github_url_is_github() {
  case "$1" in
    https://github.com/* | https://api.github.com/* | \
      https://raw.githubusercontent.com/* | https://objects.githubusercontent.com/*)
      return 0
      ;;
  esac
  return 1
}

# github_download_candidates URL -- one candidate per line, preferred first
github_download_candidates() {
  ghp_url="$1"
  if [ "${GITHUB_PROXY_MODE}" = 'explicit' ]; then
    for ghp_base in ${GITHUB_PROXY_BASES}; do
      printf '%s/%s\n' "${ghp_base}" "${ghp_url}"
    done
    printf '%s\n' "${ghp_url}"
    return 0
  fi
  printf '%s\n' "${ghp_url}"
  if [ "${GITHUB_PROXY_MODE}" = 'auto' ] && github_url_is_github "${ghp_url}"; then
    for ghp_base in ${GITHUB_PROXY_BASES}; do
      printf '%s/%s\n' "${ghp_base}" "${ghp_url}"
    done
  fi
}

# github_api_candidates URL -- the official API first, then the proxies
github_api_candidates() {
  ghp_url="$1"
  printf '%s\n' "${ghp_url}"
  if [ "${GITHUB_API_PROXY_MODE}" = 'explicit' ] \
    || { [ "${GITHUB_API_PROXY_MODE}" = 'auto' ] && github_url_is_github "${ghp_url}"; }; then
    for ghp_base in ${GITHUB_API_PROXY_BASES}; do
      printf '%s/%s\n' "${ghp_base}" "${ghp_url}"
    done
  fi
}

# github_download_active_set URL CANDIDATE -- remember the base that worked
github_download_active_set() {
  if [ "$2" = "$1" ]; then
    GITHUB_ACTIVE_DOWNLOAD_BASE='direct'
    return 0
  fi
  case "$2" in
    *"/$1") GITHUB_ACTIVE_DOWNLOAD_BASE="${2%/$1}" ;;
  esac
}

# github_download_candidates_ordered URL -- put the last working base first
github_download_candidates_ordered() {
  ghp_url="$1"
  ghp_list="$(github_download_candidates "${ghp_url}")"
  if [ -n "${GITHUB_ACTIVE_DOWNLOAD_BASE}" ]; then
    if [ "${GITHUB_ACTIVE_DOWNLOAD_BASE}" = 'direct' ]; then
      ghp_preferred="${ghp_url}"
    else
      ghp_preferred="${GITHUB_ACTIVE_DOWNLOAD_BASE}/${ghp_url}"
    fi
    ghp_found=0
    ghp_rest=''
    while IFS= read -r ghp_line; do
      if [ "${ghp_line}" = "${ghp_preferred}" ]; then
        ghp_found=1
      else
        ghp_rest="${ghp_rest}${ghp_line}
"
      fi
    done <<EOF
${ghp_list}
EOF
    if [ "${ghp_found}" -eq 1 ]; then
      printf '%s\n' "${ghp_preferred}"
    fi
    [ -z "${ghp_rest}" ] || printf '%s' "${ghp_rest}"
    return 0
  fi
  printf '%s\n' "${ghp_list}"
}

# http_get_one URL [token] DIRECT -- fetch one URL with curl or wget
http_get_one() {
  ds_one_url="$1"
  ds_one_token="${2:-}"
  ds_one_direct="$3"
  if command -v curl >/dev/null 2>&1; then
    if [ "${ds_one_token}" = 'token' ] && [ "${ds_one_direct}" -eq 1 ] && [ -n "${GITHUB_TOKEN}" ]; then
      curl -fsSL --retry 2 --connect-timeout 15 \
        -H "Authorization: Bearer ${GITHUB_TOKEN}" "${ds_one_url}"
    else
      curl -fsSL --retry 2 --connect-timeout 15 "${ds_one_url}"
    fi
    return
  fi
  if command -v wget >/dev/null 2>&1; then
    if [ "${ds_one_token}" = 'token' ] && [ "${ds_one_direct}" -eq 1 ] && [ -n "${GITHUB_TOKEN}" ]; then
      wget -q -t 2 -T 15 --header="Authorization: Bearer ${GITHUB_TOKEN}" \
        -O - "${ds_one_url}"
    else
      wget -q -t 2 -T 15 -O - "${ds_one_url}"
    fi
    return
  fi
  return 1
}

# http_get URL [token] -- print the response body; token only goes direct
http_get() {
  ds_http_url="$1"
  ds_http_token="${2:-}"
  ds_http_candidates="$(github_api_candidates "${ds_http_url}")"
  ds_http_count="$(printf '%s\n' "${ds_http_candidates}" | wc -l | tr -d ' ')"
  ds_http_warned=0
  while IFS= read -r ds_http_candidate; do
    [ -n "${ds_http_candidate}" ] || continue
    ds_http_direct=0
    [ "${ds_http_candidate}" = "${ds_http_url}" ] && ds_http_direct=1
    if http_get_one "${ds_http_candidate}" "${ds_http_token}" "${ds_http_direct}"; then
      return 0
    fi
    if [ "${ds_http_direct}" -eq 1 ] && [ "${ds_http_count}" -gt 1 ] && [ "${ds_http_warned}" -eq 0 ]; then
      warn "the GitHub API request failed; trying the configured proxy."
      ds_http_warned=1
    fi
  done <<EOF
${ds_http_candidates}
EOF
  return 1
}

# resolve_latest -- print the latest release tag (for example 1.108.2)
resolve_latest() {
  if command -v curl >/dev/null 2>&1; then
    ds_redirect="${DART_SASS_REPO_URL}/releases/latest"
    ds_candidates="$(github_download_candidates "${ds_redirect}")"
    while IFS= read -r ds_candidate; do
      [ -n "${ds_candidate}" ] || continue
      ds_tag="$(curl -sIL -o /dev/null -w '%{url_effective}' \
        "${ds_candidate}" 2>/dev/null \
        | sed -n 's#.*/tag/##p')"
      if [ -n "${ds_tag}" ]; then
        github_download_active_set "${ds_redirect}" "${ds_candidate}"
        printf '%s\n' "${ds_tag}"
        return 0
      fi
    done <<EOF
${ds_candidates}
EOF
  fi
  warn "could not resolve 'latest' through the releases redirect; falling back to the GitHub API"
  ds_json="$(http_get "${DART_SASS_API}/releases/latest" token)" || return 1
  printf '%s\n' "${ds_json}" | grep '"tag_name"' | head -n 1 | cut -d'"' -f4
}

# probe_url_once URL -- one probe; sets ds_probe_status (curl only)
probe_url_once() {
  ds_probe_once_url="$1"
  ds_probe_status=''
  if command -v curl >/dev/null 2>&1; then
    ds_probe_attempt=1
    while [ "${ds_probe_attempt}" -le 3 ]; do
      ds_code="$(curl -sIL --retry 2 --retry-connrefused --connect-timeout 10 \
        -o /dev/null -w '%{http_code}' "${ds_probe_once_url}" 2>/dev/null || true)"
      ds_probe_status="${ds_code}"
      case "${ds_code}" in
        2?? | 3??) return 0 ;;
        404 | 410) return 1 ;;
      esac
      if [ "${ds_probe_attempt}" -lt 3 ]; then
        sleep 2
      fi
      ds_probe_attempt=$((ds_probe_attempt + 1))
    done
    return 1
  fi
  if command -v wget >/dev/null 2>&1; then
    wget --spider -q --tries=2 --timeout=15 "${ds_probe_once_url}" 2>/dev/null \
      && return 0
    return 1
  fi
  die "either curl or wget is required to probe Dart Sass release assets."
}

# probe_url URL -- succeeds when a candidate exists (final status 2xx/3xx).
# ds_probe_status keeps the HTTP status of the last probe (curl only).
# 404/410 on the direct URL mean the asset is definitely absent; a proxy 404
# may just mean the proxy does not serve the path, so keep trying.
probe_url() {
  ds_probe_target="$1"
  ds_probe_status=''
  ds_probe_list="$(github_download_candidates "${ds_probe_target}")"
  while IFS= read -r ds_probe_candidate; do
    [ -n "${ds_probe_candidate}" ] || continue
    if probe_url_once "${ds_probe_candidate}"; then
      github_download_active_set "${ds_probe_target}" "${ds_probe_candidate}"
      return 0
    fi
    if [ "${ds_probe_candidate}" = "${ds_probe_target}" ]; then
      case "${ds_probe_status}" in
        404 | 410) return 1 ;;
      esac
    fi
  done <<EOF
${ds_probe_list}
EOF
  return 1
}

# missing_version_message VERSION STATUS -- explain a tag that does not exist.
# A leading 0 is the common typo: Dart Sass releases start at 1.0.0, so point
# at the 1.x spelling when that release exists.
missing_version_message() {
  ds_missing_version="$1"
  ds_missing_status="$2"
  ds_missing_hint=''
  case "${ds_missing_version}" in
    0.*)
      ds_suggested="1.${ds_missing_version#0.}"
      if probe_url "${DART_SASS_REPO_URL}/releases/tag/${ds_suggested}"; then
        ds_missing_hint=" Dart Sass releases start at 1.0.0; did you mean ${ds_suggested}?"
      else
        ds_missing_hint=' Dart Sass releases start at 1.0.0.'
      fi
      ;;
  esac
  printf 'Dart Sass %s does not exist.%s%s Check the version against %s/releases.\n' \
    "${ds_missing_version}" \
    "${ds_missing_status:+ Last probe returned HTTP ${ds_missing_status}.}" \
    "${ds_missing_hint}" \
    "${DART_SASS_REPO_URL}"
}

# ---------------------------------------------------------------------------
# SHA-256 helpers
# ---------------------------------------------------------------------------

# --- BEGIN SHA-256 helpers (also extracted by the digest harness) ---

# sha256_of FILE -- the file's SHA-256 digest (bare lowercase hex)
sha256_of() {
  ds_hash=''
  if command -v sha256sum >/dev/null 2>&1; then
    ds_hash="$(sha256sum "$1" 2>/dev/null | awk '{print $1}')"
  elif command -v sha256 >/dev/null 2>&1; then
    # FreeBSD and OpenBSD ship "sha256 -q"; NetBSD's sha256 is cksum(1)-based
    # and prints "SHA256 (file) = <hex>" instead.
    ds_hash="$(sha256 -q "$1" 2>/dev/null || true)"
    if [ -z "${ds_hash}" ]; then
      ds_hash="$(sha256 "$1" 2>/dev/null | awk 'END {print $NF}')"
    fi
  elif command -v shasum >/dev/null 2>&1; then
    ds_hash="$(shasum -a 256 "$1" 2>/dev/null | awk '{print $1}')"
  elif command -v digest >/dev/null 2>&1 && digest -a sha256 "$1" >/dev/null 2>&1; then
    # Solaris/illumos ships digest(1); the hex digest is the last field.
    ds_hash="$(digest -a sha256 "$1" 2>/dev/null | awk 'END {print $NF}')"
  elif command -v openssl >/dev/null 2>&1; then
    ds_hash="$(openssl dgst -sha256 "$1" 2>/dev/null | sed 's/^.*= //')"
  else
    die "no SHA-256 tool found (sha256sum, sha256, shasum, digest, or openssl)."
  fi
  [ -n "${ds_hash}" ] || die "could not compute the SHA-256 digest of $1."
  printf '%s\n' "${ds_hash}"
}

# verify_sha256 EXPECTED FILE -- prints both digests, fails on mismatch
verify_sha256() {
  ds_expected="$1"
  ds_file="$2"
  ds_actual="$(sha256_of "${ds_file}")"
  printf 'Expected SHA256: %s\n' "${ds_expected}" >&2
  printf 'Actual SHA256:   %s\n' "${ds_actual}" >&2
  [ "${ds_expected}" = "${ds_actual}" ]
}

# release_asset_sha256 REPO TAG ASSET -- the SHA-256 digest that GitHub
# publishes for a release asset. Exit status: 0 = digest printed on stdout,
# 1 = no digest published for that release/asset, 2 = the API could not be
# queried.
release_asset_sha256() {
  ds_repo="$1"
  ds_tag="$2"
  ds_asset="$3"
  ds_url="https://api.github.com/repos/${ds_repo}/releases/tags/${ds_tag}"

  ds_json="$(http_get "${ds_url}" token 2>/dev/null)" || return 2

  # The API answers with pretty-printed JSON (one field per line), so a small
  # state machine is enough and jq is not needed. Asset objects start with a
  # lone "{" indented by four spaces; within an object the "name" field comes
  # before the "digest" field.
  printf '%s\n' "${ds_json}" | awk -v want="${ds_asset}" '
    { sub(/\r$/, "") }
    $0 == "    {" {
      if (found) { exit }
      found = 0
      digest = ""
      next
    }
    /^ *"name": "/ && !found {
      line = $0
      sub(/^ *"name": "/, "", line)
      sub(/".*$/, "", line)
      if (line == want) { found = 1 }
    }
    /^ *"digest": "sha256:/ && found && digest == "" {
      line = $0
      sub(/^.*"digest": "sha256:/, "", line)
      sub(/".*$/, "", line)
      digest = line
    }
    END {
      if (found && digest != "") { print digest } else { exit 1 }
    }
  ' || return 1
}

# --- END SHA-256 helpers ---

# ---------------------------------------------------------------------------
# Platform detection
# ---------------------------------------------------------------------------

case "$(uname -s)" in
  Linux)                    OS_NAME='linux' ;;
  Darwin)                   OS_NAME='macos' ;;
  FreeBSD | OpenBSD | NetBSD | DragonFly | SunOS)
    # Record the platform and fail after argument parsing, so --help still
    # works on systems that have no official Dart Sass binary.
    UNSUPPORTED_OS_NAME="$(uname -s)"
    OS_NAME='unsupported'
    ;;
  MINGW* | MSYS* | CYGWIN*) OS_NAME='windows' ;;
  *) die "unsupported operating system: $(uname -s)" ;;
esac

# GitHub Actions reports the runner's native architecture in RUNNER_ARCH.
# On Windows ARM64, Git Bash may be an x64 process, so `uname -m` can report
# x86_64 even though the host is ARM64. Prefer RUNNER_ARCH when it is set.
ARCH_NAME=''
case "${RUNNER_ARCH:-}" in
  X64)   ARCH_NAME='x64' ;;
  X86)   ARCH_NAME='ia32' ;;
  ARM64) ARCH_NAME='arm64' ;;
  ARM)   ARCH_NAME='arm' ;;
esac

# Outside GitHub Actions, PROCESSOR_ARCHITEW6432 carries the native Windows
# architecture when an x86 or x64 process runs on Windows on ARM.
if [ -z "${ARCH_NAME}" ] && [ "${OS_NAME}" = 'windows' ]; then
  case "${PROCESSOR_ARCHITEW6432:-}" in
    ARM64) ARCH_NAME='arm64' ;;
    AMD64) ARCH_NAME='x64' ;;
    x86)   ARCH_NAME='ia32' ;;
    ARM)   ARCH_NAME='arm' ;;
  esac
fi

if [ -z "${ARCH_NAME}" ]; then
  case "$(uname -m)" in
    x86_64 | amd64)       ARCH_NAME='x64' ;;
    aarch64 | arm64)      ARCH_NAME='arm64' ;;
    armv7l | armv6l | arm) ARCH_NAME='arm' ;;
    i386 | i686 | x86)    ARCH_NAME='ia32' ;;
    i86pc)                ARCH_NAME='x64' ;; # Solaris/illumos names x86 "i86pc"
    riscv64)              ARCH_NAME='riscv64' ;;
    *) die "unsupported architecture: $(uname -m)" ;;
  esac
fi

TERMUX=0
is_termux() {
  [ -n "${TERMUX_VERSION:-}" ] && return 0
  if [ -n "${PREFIX:-}" ]; then
    case "${PREFIX}" in
      *com.termux*) return 0 ;;
    esac
  fi
  [ "$(uname -o 2>/dev/null || true)" = 'Android' ] && return 0
  return 1
}
is_termux && TERMUX=1

# termux_package_managers -- available JavaScript package managers, in order
termux_package_managers() {
  for ds_pm in bun pnpm npm; do
    if command -v "${ds_pm}" >/dev/null 2>&1; then
      printf '%s\n' "${ds_pm}"
    fi
  done
}

# package_manager_command MANAGER VERSION -- the global install command
package_manager_command() {
  case "$1" in
    bun)  printf 'bun add -g sass@%s' "$2" ;;
    pnpm) printf 'pnpm add -g sass@%s' "$2" ;;
    npm)  printf 'npm install -g sass@%s' "$2" ;;
  esac
}

MUSL=0
is_musl() {
  if ldd --version 2>&1 | grep -qi musl; then return 0; fi
  if [ -f /etc/alpine-release ]; then return 0; fi
  if ls /lib/ld-musl-* >/dev/null 2>&1; then return 0; fi
  return 1
}
is_musl && MUSL=1

# ---------------------------------------------------------------------------
# Privilege elevation
# ---------------------------------------------------------------------------

# is_root_user -- true when the effective user is root
is_root_user() {
  [ "$(id -u 2>/dev/null || printf '1')" = '0' ]
}

# is_ci_env -- true inside common non-interactive build environments
is_ci_env() {
  [ -n "${CI:-}" ] && return 0
  [ -n "${GITHUB_ACTIONS:-}" ] && return 0
  [ -n "${GITLAB_CI:-}" ] && return 0
  [ -n "${NETLIFY:-}" ] && return 0
  [ -n "${CF_PAGES:-}" ] && return 0
  [ -n "${BUILD_ID:-}" ] && return 0
  [ -n "${TRAVIS:-}" ] && return 0
  [ -n "${CIRCLECI:-}" ] && return 0
  return 1
}

# prompt_fd -- confirmation answers come from the terminal. A piped script
# reads its source from stdin, so it asks on the controlling terminal instead;
# redirected stdin (</dev/null or a file) still means non-interactive. The
# -t 2 fallback covers hosts without /dev/stdin or /dev/fd (for example
# NetBSD without fdescfs), where the pipe test cannot run but stderr is
# still a terminal that can carry the prompt.
PROMPT_FD=''
if ! is_ci_env; then
  if [ -t 0 ]; then
    exec 3<&0
    PROMPT_FD=3
  elif [ -p /dev/stdin ] 2>/dev/null || [ -p /dev/fd/0 ] 2>/dev/null || [ -t 2 ]; then
    if (exec 3</dev/tty && [ -t 3 ]) 2>/dev/null; then
      exec 3</dev/tty
      PROMPT_FD=3
    fi
  fi
fi

# may_prompt -- true when an authentication prompt cannot hang a build.
# Planning never prompts, so --dry-run and the print modes plan the same way a
# real run would in this session. The only question is whether the session can
# answer a prompt.
may_prompt() {
  [ "${ELEVATE_MODE}" = 'never' ] && return 1
  [ "${OS_NAME}" = 'windows' ] && return 1
  [ "${TERMUX}" -eq 1 ] && return 1
  if is_ci_env; then
    return 1
  fi
  [ -n "${PROMPT_FD}" ] && [ -t 2 ] || return 1
  return 0
}

# is_systemd_running -- true when systemd is the running init system. run0 is
# only usable there; auto prefers sudo and falls back to run0 there.
is_systemd_running() {
  [ -d /run/systemd/system ]
}

# is_polkit_available -- true when polkit is running or can be activated. run0
# authorizes transient units through polkit; on a system without it (for
# example, a minimal Arch WSL install) every invocation fails with "Access
# denied", so run0 must not be offered there.
is_polkit_available() {
  command -v busctl >/dev/null 2>&1 || return 1
  if busctl --system status org.freedesktop.PolicyKit1 >/dev/null 2>&1; then
    return 0
  fi
  busctl --system call \
    org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus ListActivatableNames 2>/dev/null \
    | grep -q 'org.freedesktop.PolicyKit1'
}

# elevation_tool_names -- elevation tools in preference order, one per line.
# An explicit --elevation-tool narrows the list to that tool only.
elevation_tool_names() {
  if [ -n "${ELEVATION_TOOL}" ]; then
    printf '%s\n' "${ELEVATION_TOOL}"
    return 0
  fi
  printf '%s\n' sudo
  if is_systemd_running && is_polkit_available; then
    printf '%s\n' run0
  fi
  printf '%s\n' doas pfexec
}

# elevation_tool_list -- human-readable tool list for error messages
elevation_tool_list() {
  if [ -n "${ELEVATION_TOOL}" ]; then
    printf '%s' "${ELEVATION_TOOL}"
  else
    printf '%s' 'sudo, run0, doas, or pfexec'
  fi
}

# elevation_tool_path NAME -- absolute path of an available tool
elevation_tool_path() {
  case "$1" in
    sudo | run0 | doas | pfexec) ;;
    *) return 1 ;;
  esac
  command -v "$1" 2>/dev/null
}

# elevation_tools_installed -- candidate tools that exist on PATH, one per line
elevation_tools_installed() {
  for sass_elv_name in $(elevation_tool_names); do
    if [ -n "$(elevation_tool_path "${sass_elv_name}" || true)" ]; then
      printf '%s\n' "${sass_elv_name}"
    fi
  done
}

# elevation_tools_installed_list -- comma-separated form of the list above
elevation_tools_installed_list() {
  sass_elv_installed=''
  for sass_elv_name in $(elevation_tools_installed); do
    sass_elv_installed="${sass_elv_installed}${sass_elv_installed:+, }${sass_elv_name}"
  done
  printf '%s' "${sass_elv_installed}"
}

# elevation_failure_detail -- explain a failed plan_elevation. A tool that is
# installed but needs authentication in a session that cannot prompt is a
# different problem from a tool that is missing, and the message must say so.
elevation_failure_detail() {
  case "${ELEVATE_FAIL_REASON}" in
    auth)
      printf 'authentication is required for %s, but this session cannot prompt (no terminal or CI); run from an interactive terminal, configure passwordless elevation, run as root, or use --install-dir' \
        "$(elevation_tools_installed_list)"
      ;;
    never)
      printf 'elevation is disabled by --no-elevate; choose a writable directory or run as root'
      ;;
    *)
      printf 'no usable %s; install an elevation tool, run as root, or use --install-dir' \
        "$(elevation_tool_list)"
      ;;
  esac
}

# validate_elevation_tool -- fail early when an explicitly selected tool cannot
# work here. auto keeps the existing preference order and never reaches this.
validate_elevation_tool() {
  [ -n "${ELEVATION_TOOL}" ] || return 0
  if [ "${OS_NAME}" = 'windows' ] || [ "${TERMUX}" -eq 1 ]; then
    die "elevation tool '${ELEVATION_TOOL}' is not supported on this platform."
  fi
  if [ "${ELEVATION_TOOL}" = 'run0' ]; then
    is_systemd_running \
      || die "elevation tool 'run0' requires systemd; use --elevation-tool=auto, sudo, doas, or pfexec."
    is_polkit_available \
      || die "elevation tool 'run0' requires polkit (org.freedesktop.PolicyKit1); use --elevation-tool=auto, sudo, doas, or pfexec."
  fi
  [ -n "$(elevation_tool_path "${ELEVATION_TOOL}" || true)" ] \
    || die "elevation tool '${ELEVATION_TOOL}' is not installed or not in PATH."
}

# privilege_root_probe CMD NAME -- non-interactive check for effective root.
# sudo and doas run with -n so a password prompt can never appear; run0 uses
# --no-ask-password instead (it predates the -n alias); pfexec has no password
# prompt, so it is checked by looking at the resulting uid.
privilege_root_probe() {
  ds_probe_cmd="$1"
  ds_probe_name="$2"
  [ -n "${ds_probe_cmd}" ] && [ -x "${ds_probe_cmd}" ] || return 1
  case "${ds_probe_name}" in
    sudo | doas)
      "${ds_probe_cmd}" -n sh -c '[ "$(id -u)" = 0 ]' >/dev/null 2>&1
      ;;
    run0)
      "${ds_probe_cmd}" --no-ask-password sh -c '[ "$(id -u)" = 0 ]' >/dev/null 2>&1
      ;;
    pfexec)
      "${ds_probe_cmd}" sh -c '[ "$(id -u)" = 0 ]' >/dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

# select_passwordless_elevation -- use a tool that already has effective root
select_passwordless_elevation() {
  for ds_elv_name in $(elevation_tool_names); do
    ds_elv_cmd="$(elevation_tool_path "${ds_elv_name}" || true)"
    [ -n "${ds_elv_cmd}" ] || continue
    if privilege_root_probe "${ds_elv_cmd}" "${ds_elv_name}"; then
      ELEVATE_NAME="${ds_elv_name}"
      ELEVATE_CMD="${ds_elv_cmd}"
      ELEVATE_NONINTERACTIVE=1
      return 0
    fi
  done
  return 1
}

# plan_elevation -- choose sudo, run0 (on systemd), doas, or pfexec for a
# system directory. Returns 1 when elevation is disabled, impossible, or not
# allowed to prompt; ELEVATE_FAIL_REASON then records whether a candidate tool
# is missing or merely unable to authenticate in this session.
plan_elevation() {
  ELEVATE_NAME=''
  ELEVATE_CMD=''
  ELEVATE_NONINTERACTIVE=0
  ELEVATE_FAIL_REASON=''
  if [ "${ELEVATE_MODE}" = 'never' ]; then
    ELEVATE_FAIL_REASON='never'
    return 1
  fi
  [ "${OS_NAME}" = 'windows' ] && return 1
  [ "${TERMUX}" -eq 1 ] && return 1
  if is_root_user; then
    return 1
  fi
  if select_passwordless_elevation; then
    return 0
  fi
  if may_prompt; then
    # The tool decides whether the user is allowed before it asks for a
    # password; the staged write below is the single prompt.
    for ds_elv_name in $(elevation_tool_names); do
      ds_elv_cmd="$(elevation_tool_path "${ds_elv_name}" || true)"
      if [ -n "${ds_elv_cmd}" ]; then
        ELEVATE_NAME="${ds_elv_name}"
        ELEVATE_CMD="${ds_elv_cmd}"
        ELEVATE_NONINTERACTIVE=0
        return 0
      fi
    done
    ELEVATE_FAIL_REASON='missing'
    return 1
  fi
  if [ -n "$(elevation_tools_installed_list)" ]; then
    ELEVATE_FAIL_REASON='auth'
  else
    ELEVATE_FAIL_REASON='missing'
  fi
  return 1
}

# elevation_label -- the dry-run/status label for the planned elevation
elevation_label() {
  if [ -n "${ELEVATE_NAME}" ]; then
    printf '%s' "${ELEVATE_NAME}"
  else
    printf '%s' 'none'
  fi
}

# run_privileged SCRIPT ARG... -- run a POSIX sh snippet, elevating only when
# a tool was selected. Paths are passed as positional arguments, never
# interpolated into the snippet.
run_privileged() {
  ds_rp_script="$1"
  shift
  if [ -z "${ELEVATE_CMD}" ]; then
    sh -c "${ds_rp_script}" sh "$@"
    return
  fi
  case "${ELEVATE_NAME}" in
    sudo | doas)
      if [ "${ELEVATE_NONINTERACTIVE}" -eq 1 ]; then
        "${ELEVATE_CMD}" -n sh -c "${ds_rp_script}" sh "$@"
      else
        "${ELEVATE_CMD}" sh -c "${ds_rp_script}" sh "$@"
      fi
      ;;
    run0)
      if [ "${ELEVATE_NONINTERACTIVE}" -eq 1 ]; then
        "${ELEVATE_CMD}" --no-ask-password sh -c "${ds_rp_script}" sh "$@"
      else
        "${ELEVATE_CMD}" sh -c "${ds_rp_script}" sh "$@"
      fi
      ;;
    pfexec)
      "${ELEVATE_CMD}" sh -c "${ds_rp_script}" sh "$@"
      ;;
    *)
      return 1
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

while [ $# -gt 0 ]; do
  case "$1" in
    --version)
      [ $# -ge 2 ] || die '--version requires an argument'
      DART_SASS_VERSION="$2"
      shift 2
      ;;
    --version=*)
      DART_SASS_VERSION="${1#*=}"
      shift
      ;;
    --install-dir)
      [ $# -ge 2 ] || die '--install-dir requires an argument'
      DART_SASS_INSTALL_DIR="$2"
      INSTALL_DIR_EXPLICIT=1
      shift 2
      ;;
    --install-dir=*)
      DART_SASS_INSTALL_DIR="${1#*=}"
      INSTALL_DIR_EXPLICIT=1
      shift
      ;;
    --no-elevate) ELEVATE_MODE='never'; shift ;;
    --elevate)    ELEVATE_MODE='always'; shift ;;
    # Deprecated aliases (kept for compatibility; removed in a future major).
    --no-escalate) ELEVATE_MODE='never'; shift ;;
    --escalate)    ELEVATE_MODE='always'; shift ;;
    --elevation-tool)
      [ $# -ge 2 ] || die '--elevation-tool requires an argument'
      ELEVATION_TOOL="$2"
      shift 2
      ;;
    --elevation-tool=*)
      ELEVATION_TOOL="${1#*=}"
      shift
      ;;
    --escalation-tool)
      [ $# -ge 2 ] || die '--elevation-tool requires an argument'
      ELEVATION_TOOL="$2"
      shift 2
      ;;
    --escalation-tool=*)
      ELEVATION_TOOL="${1#*=}"
      shift
      ;;
    --system)      SYSTEM_ONLY=1; shift ;;
    --user)        USER_ONLY=1; shift ;;
    -y | --yes)    ASSUME_YES=1; shift ;;
    --uninstall)   UNINSTALL=1; shift ;;
    --libc)
      [ $# -ge 2 ] || die '--libc requires an argument'
      DART_SASS_LIBC="$2"
      shift 2
      ;;
    --libc=*)
      DART_SASS_LIBC="${1#*=}"
      shift
      ;;
    --verify)    DART_SASS_VERIFY='1'; shift ;;
    --no-verify) DART_SASS_VERIFY='0'; shift ;;
    --force)     DART_SASS_FORCE='1'; shift ;;
    --no-force)  DART_SASS_FORCE='0'; shift ;;
    --dry-run)   DRY_RUN=1; shift ;;
    --print-env) PRINT_ENV=1; shift ;;
    --print-path) PRINT_PATH=1; shift ;;
    --quiet)     QUIET=1; shift ;;
    --downloader)
      [ $# -ge 2 ] || die '--downloader requires an argument'
      DOWNLOADER="$2"
      shift 2
      ;;
    --downloader=*)
      DOWNLOADER="${1#*=}"
      shift
      ;;
    --downloader-args)
      [ $# -ge 2 ] || die '--downloader-args requires an argument'
      DOWNLOADER_ARGS="$2"
      shift 2
      ;;
    --downloader-args=*)
      DOWNLOADER_ARGS="${1#*=}"
      shift
      ;;
    --github-token)
      [ $# -ge 2 ] || die '--github-token requires an argument'
      GITHUB_TOKEN="$2"
      shift 2
      ;;
    --github-token=*)
      GITHUB_TOKEN="${1#*=}"
      shift
      ;;
    --github-proxy)
      [ $# -ge 2 ] || die '--github-proxy requires an argument'
      DART_SASS_GITHUB_PROXY="$2"
      shift 2
      ;;
    --github-proxy=*)
      DART_SASS_GITHUB_PROXY="${1#*=}"
      shift
      ;;
    --github-api-proxy)
      [ $# -ge 2 ] || die '--github-api-proxy requires an argument'
      DART_SASS_GITHUB_API_PROXY="$2"
      shift 2
      ;;
    --github-api-proxy=*)
      DART_SASS_GITHUB_API_PROXY="${1#*=}"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      while [ $# -gt 0 ]; do
        [ "${POSITIONAL_SET}" -eq 1 ] && die "too many arguments: $1"
        DART_SASS_VERSION="$1"
        POSITIONAL_SET=1
        shift
      done
      ;;
    -*)
      die "unknown option: $1 (try --help)"
      ;;
    *)
      [ "${POSITIONAL_SET}" -eq 1 ] && die "too many arguments: $1"
      DART_SASS_VERSION="$1"
      POSITIONAL_SET=1
      shift
      ;;
  esac
done

resolve_github_download_proxy "${DART_SASS_GITHUB_PROXY}"
resolve_github_api_proxy "${DART_SASS_GITHUB_API_PROXY}"

if [ "${OS_NAME}" = 'unsupported' ] && [ "${UNINSTALL}" -ne 1 ]; then
  die "Dart Sass publishes no official binary for ${UNSUPPORTED_OS_NAME}. Install Node.js and run 'npm install -g sass' (or 'bun add -g sass' / 'pnpm add -g sass'), or use the OS package manager when it packages Dart Sass."
fi

case "$(printf '%s' "${ELEVATE_MODE}" | tr '[:upper:]' '[:lower:]')" in
  auto)   ELEVATE_MODE='auto' ;;
  never)  ELEVATE_MODE='never' ;;
  always) ELEVATE_MODE='always' ;;
  *) die "invalid DART_SASS_ELEVATE value: '${ELEVATE_MODE}' (use auto, never, or always)" ;;
esac
case "$(printf '%s' "${ELEVATION_TOOL}" | tr '[:upper:]' '[:lower:]')" in
  '' | auto)       ELEVATION_TOOL='' ;;
  run0)            ELEVATION_TOOL='run0' ;;
  sudo)            ELEVATION_TOOL='sudo' ;;
  doas)            ELEVATION_TOOL='doas' ;;
  pfexec)          ELEVATION_TOOL='pfexec' ;;
  *) die "invalid DART_SASS_ELEVATION_TOOL value: '${ELEVATION_TOOL}' (use auto, sudo, run0, doas, or pfexec)" ;;
esac
if [ "${SYSTEM_ONLY}" -eq 1 ]; then
  [ "${ELEVATE_MODE}" = 'never' ] \
    && die 'cannot combine --system with --no-elevate (or DART_SASS_ELEVATE=never).'
  ELEVATE_MODE='always'
fi
if [ "${USER_ONLY}" -eq 1 ]; then
  [ "${SYSTEM_ONLY}" -eq 1 ] && die 'cannot combine --user with --system.'
  [ "${INSTALL_DIR_EXPLICIT}" -eq 1 ] \
    && die 'cannot combine --user with --install-dir (or DART_SASS_INSTALL_DIR).'
  [ "${ELEVATE_MODE}" = 'always' ] \
    && die 'cannot combine --user with --elevate (or DART_SASS_ELEVATE=always).'
  ELEVATE_MODE='never'
fi
if [ -n "${ELEVATION_TOOL}" ] && [ "${ELEVATE_MODE}" = 'never' ]; then
  die 'cannot combine --elevation-tool with --no-elevate or --user (or DART_SASS_ELEVATE=never).'
fi
validate_elevation_tool

VERIFY=0
is_true "${DART_SASS_VERIFY}" && VERIFY=1
FORCE=0
is_true "${DART_SASS_FORCE}" && FORCE=1
if [ "${ASSUME_YES}" -ne 1 ]; then
  is_true "${DART_SASS_YES}" && ASSUME_YES=1
fi
if [ "${UNINSTALL}" -eq 1 ]; then
  [ "${PRINT_ENV}" -eq 1 ] && die 'cannot combine --uninstall with --print-env.'
  [ "${PRINT_PATH}" -eq 1 ] && die 'cannot combine --uninstall with --print-path.'
  [ "${POSITIONAL_SET}" -eq 1 ] \
    && die 'version arguments are not valid with --uninstall.'
fi

case "${DART_SASS_LIBC}" in
  auto | glibc | musl | android) ;;
  *) die "invalid libc '${DART_SASS_LIBC}' (use auto, glibc, musl, or android)" ;;
esac

if [ -n "${DART_SASS_PREFIX:-}" ]; then
  warn "DART_SASS_PREFIX is no longer supported and will be ignored; set DART_SASS_INSTALL_DIR to the bin directory instead."
fi

# ---------------------------------------------------------------------------
# libc selection
# ---------------------------------------------------------------------------

if [ "${TERMUX}" -eq 1 ]; then
  case "${DART_SASS_LIBC}" in
    auto | android)
      LIBC='android'
      ;;
    *)
      warn "Dart Sass on Termux always uses the Android build; ignoring DART_SASS_LIBC=${DART_SASS_LIBC}."
      LIBC='android'
      ;;
  esac
else
  case "${DART_SASS_LIBC}" in
    auto)
      if [ "${OS_NAME}" = 'linux' ] && [ "${MUSL}" -eq 1 ]; then
        LIBC='musl'
      else
        LIBC='glibc'
      fi
      ;;
    android)
      warn "'android' is only valid on Termux/Android; using the host libc."
      if [ "${OS_NAME}" = 'linux' ] && [ "${MUSL}" -eq 1 ]; then
        LIBC='musl'
      else
        LIBC='glibc'
      fi
      ;;
    musl)
      if [ "${OS_NAME}" = 'linux' ]; then
        LIBC='musl'
        if [ "${MUSL}" -ne 1 ]; then
          warn "requested the musl build on a glibc system; it will not run unless musl is installed."
        fi
      else
        warn "musl builds are Linux-only; using the host build."
        LIBC='glibc'
      fi
      ;;
    glibc)
      LIBC='glibc'
      if [ "${OS_NAME}" = 'linux' ] && [ "${MUSL}" -eq 1 ]; then
        warn "requested the glibc build on a musl system; it will not run."
      fi
      ;;
  esac
fi

if [ "${OS_NAME}" != 'linux' ]; then
  LIBC='native'
fi

# ---------------------------------------------------------------------------
# Downloader selection
# ---------------------------------------------------------------------------

DOWNLOADER_CMD="${DOWNLOADER:-auto}"
if [ "${UNINSTALL}" -ne 1 ]; then
case "${DOWNLOADER_CMD}" in
  aria2 | 2c) DOWNLOADER_CMD='aria2c' ;;
  auto)
    if command -v aria2c >/dev/null 2>&1; then
      DOWNLOADER_CMD='aria2c'
    elif command -v curl >/dev/null 2>&1; then
      DOWNLOADER_CMD='curl'
    elif command -v wget >/dev/null 2>&1; then
      DOWNLOADER_CMD='wget'
    else
      die "no downloader found; install curl, wget, or aria2."
    fi
    ;;
esac

if ! command -v "${DOWNLOADER_CMD}" >/dev/null 2>&1; then
  if [ "${DOWNLOADER_CMD}" = 'aria2c' ]; then
    warn "'aria2c' is not installed; falling back to curl or wget."
    if command -v curl >/dev/null 2>&1; then
      DOWNLOADER_CMD='curl'
    elif command -v wget >/dev/null 2>&1; then
      DOWNLOADER_CMD='wget'
    else
      die "no downloader found; install curl, wget, or aria2."
    fi
  else
    die "downloader '${DOWNLOADER_CMD}' is not installed."
  fi
fi

if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
  die "curl or wget is required to resolve and probe Dart Sass releases."
fi

if [ -z "${DOWNLOADER_ARGS}" ]; then
  case "${DOWNLOADER_CMD}" in
    aria2c) DOWNLOADER_ARGS='-c -x16 -s16 -j16 -U Mozilla/5.0' ;;
    curl)   DOWNLOADER_ARGS='-L -O -C - -A Mozilla/5.0' ;;
    wget)   DOWNLOADER_ARGS='-c -U Mozilla/5.0' ;;
    axel)   DOWNLOADER_ARGS='-a -n 16 -U Mozilla/5.0' ;;
    mwget)  DOWNLOADER_ARGS='-n 16 -c -U Mozilla/5.0' ;;
  esac
fi
fi

# download URL NAME -- no-op when the file already exists and is non-empty
download() {
  ds_url="$1"
  ds_name="$2"
  ds_candidates="$(github_download_candidates_ordered "${ds_url}")"
  ds_proxy_warned=0
  ds_previous_candidate=''
  while IFS= read -r ds_candidate; do
    [ -n "${ds_candidate}" ] || continue
    if [ "${ds_candidate}" != "${ds_url}" ] \
      && [ "${ds_previous_candidate}" = "${ds_url}" ] \
      && [ "${ds_proxy_warned}" -eq 0 ] \
      && [ "${GITHUB_PROXY_MODE}" = 'auto' ]; then
      ds_proxy_base="${ds_candidate%/${ds_url}}"
      warn "direct GitHub download failed; retrying through ${ds_proxy_base}."
      ds_proxy_warned=1
    fi
    ds_attempt=1
    while [ "${ds_attempt}" -le 2 ]; do
      # The argument list is intentionally word-split, matching the composite
      # action's downloader-args contract.
      # shellcheck disable=SC2086
      if ${DOWNLOADER_CMD} ${DOWNLOADER_ARGS} "${ds_candidate}"; then
        if [ -s "${ds_name}" ]; then
          github_download_active_set "${ds_url}" "${ds_candidate}"
          return 0
        fi
      fi
      warn "download attempt ${ds_attempt} failed for ${ds_name}."
      rm -f "${ds_name}" 2>/dev/null || true
      ds_attempt=$((ds_attempt + 1))
    done
    ds_previous_candidate="${ds_candidate}"
  done <<EOF
${ds_candidates}
EOF
  return 1
}

# ---------------------------------------------------------------------------
# Resolve the requested version
# ---------------------------------------------------------------------------

RESOLVED_VERSION=''
if [ "${UNINSTALL}" -ne 1 ]; then
if [ -z "${DART_SASS_VERSION}" ] || [ "${DART_SASS_VERSION}" = 'latest' ]; then
  note "resolving the latest Dart Sass release"
  DART_SASS_VERSION="$(resolve_latest)" \
    || die "failed to resolve the latest Dart Sass version."
fi

RESOLVED_VERSION="${DART_SASS_VERSION#v}"
case "${RESOLVED_VERSION}" in
  '' | *[!0-9A-Za-z.-]* | *..* | -)
    die "invalid Dart Sass version: '${RESOLVED_VERSION}'"
    ;;
esac

if [ "${TERMUX}" -eq 1 ] && ! version_ge "${RESOLVED_VERSION}" '1.70.0'; then
  TERMUX_FALLBACK=1
fi
fi

# ---------------------------------------------------------------------------
# Install directory
# ---------------------------------------------------------------------------

# can_install_to DIR -- true when DIR can be created and written to without
# elevated privileges. A successful mkdir proves little: it also succeeds for
# an existing directory that is not writable, so probe with a real file write.
can_install_to() {
  ds_dir="$1"
  ds_probe="${ds_dir}/.install-dir-test.$$"
  mkdir -p "${ds_dir}" 2>/dev/null || return 1
  if ( : > "${ds_probe}" ) 2>/dev/null; then
    rm -f "${ds_probe}" 2>/dev/null || true
    return 0
  fi
  return 1
}

# win_folder ID NAME -- resolve a Windows known folder through cygpath
win_folder() {
  ds_id="$1"
  ds_name="$2"
  ds_value=''
  if command -v cygpath >/dev/null 2>&1; then
    ds_value="$(cygpath -uF "${ds_id}" 2>/dev/null || true)"
  fi
  if [ -z "${ds_value}" ]; then
    ds_raw="$(printenv "${ds_name}" 2>/dev/null || true)"
    if [ -z "${ds_raw}" ]; then
      ds_raw="$(printenv "$(printf '%s' "${ds_name}" | tr '[:lower:]' '[:upper:]')" 2>/dev/null || true)"
    fi
    if [ -n "${ds_raw}" ]; then
      if command -v cygpath >/dev/null 2>&1; then
        ds_value="$(cygpath -u "${ds_raw}" 2>/dev/null || true)"
      fi
      [ -n "${ds_value}" ] || ds_value="${ds_raw}"
    fi
  fi
  printf '%s' "${ds_value}"
}

# termux_bin_dir TARGETS -- $PREFIX/bin when writable and no target is owned
# by dpkg, otherwise $HOME/.local/bin. TARGETS is a space-separated list of
# basenames to check.
termux_bin_dir() {
  ds_targets="$1"
  if [ -n "${PREFIX:-}" ] && [ -d "${PREFIX}/bin" ] && can_install_to "${PREFIX}/bin"; then
    ds_owned=0
    if command -v dpkg >/dev/null 2>&1; then
      for ds_target in ${ds_targets}; do
        for ds_file in "${PREFIX}/bin/${ds_target}" "${PREFIX}/bin/.${ds_target}"; do
          if [ -e "${ds_file}" ] && dpkg -S "${ds_file}" >/dev/null 2>&1; then
            ds_owned=1
          fi
        done
      done
    fi
    if [ "${ds_owned}" -eq 0 ]; then
      printf '%s' "${PREFIX}/bin"
      return 0
    fi
  fi
  [ -n "${HOME:-}" ] || die "HOME is not set; use --install-dir."
  printf '%s' "${HOME}/.local/bin"
}

# try_system_dir DIR -- use DIR directly or through the planned elevation
try_system_dir() {
  if can_install_to "$1"; then
    INSTALL_DIR="$1"
    return 0
  fi
  if plan_elevation; then
    INSTALL_DIR="$1"
    return 0
  fi
  return 1
}

# default_install_dir -- set INSTALL_DIR and the planned elevation tool
default_install_dir() {
  ELEVATE_NAME=''
  ELEVATE_CMD=''
  ELEVATE_NONINTERACTIVE=0

  if [ "${USER_ONLY}" -eq 1 ]; then
    if [ "${OS_NAME}" = 'windows' ]; then
      ds_local="$(win_folder 28 'LOCALAPPDATA')"
      [ -n "${ds_local}" ] || ds_local="${HOME}/AppData/Local"
      INSTALL_DIR="${ds_local}/Programs/Dart Sass"
    else
      [ -n "${HOME:-}" ] || die '--user requires HOME; use --install-dir.'
      INSTALL_DIR="${HOME}/.local/bin"
    fi
    return 0
  fi

  if [ -n "${DART_SASS_INSTALL_DIR}" ]; then
    # shellcheck disable=SC2088 # '~/.local/bin' is literal user input
    case "${DART_SASS_INSTALL_DIR}" in
      '~/.local/bin') INSTALL_DIR="${HOME}/.local/bin" ;;
      *) INSTALL_DIR="${DART_SASS_INSTALL_DIR}" ;;
    esac
    if ! can_install_to "${INSTALL_DIR}"; then
      # An explicit directory never falls back, so a dry run has to fail here
      # just as a real run would.
      if ! plan_elevation; then
        die "cannot write to ${INSTALL_DIR} (explicit --install-dir): $(elevation_failure_detail)."
      fi
    fi
    return 0
  fi

  if [ "${TERMUX}" -eq 1 ]; then
    INSTALL_DIR="$(termux_bin_dir 'sass dart-sass .dart-sass')"
    if [ "${SYSTEM_ONLY}" -eq 1 ] \
      && { [ -z "${PREFIX:-}" ] || [ "${INSTALL_DIR}" != "${PREFIX}/bin" ]; }; then
      die "cannot install into \$PREFIX/bin on Termux (unwritable or owned by dpkg); --system has no usable system directory. Use --install-dir."
    fi
    return 0
  fi

  if [ "${OS_NAME}" = 'windows' ]; then
    ds_base=''
    case "${ARCH_NAME}" in
      ia32) ds_base="$(win_folder 42 'ProgramFiles(x86)')" ;;
    esac
    [ -n "${ds_base}" ] || ds_base="$(win_folder 38 'PROGRAMFILES')"
    if [ -n "${ds_base}" ] && can_install_to "${ds_base}/Dart Sass"; then
      INSTALL_DIR="${ds_base}/Dart Sass"
      return 0
    fi
    if [ "${SYSTEM_ONLY}" -eq 1 ]; then
      die "cannot install into ${ds_base:-Program Files} for --system; start Git Bash/MSYS as Administrator (UAC cannot be triggered from sh) or pass --install-dir."
    fi
    ds_local="$(win_folder 28 'LOCALAPPDATA')"
    [ -n "${ds_local}" ] || ds_local="${HOME}/AppData/Local"
    INSTALL_DIR="${ds_local}/Programs/Dart Sass"
    return 0
  fi

  if try_system_dir '/usr/local/bin'; then
    return 0
  fi
  if [ "${ELEVATE_MODE}" = 'always' ] || [ -n "${ELEVATION_TOOL}" ]; then
    die "cannot install into a system directory: $(elevation_failure_detail)."
  fi
  [ -n "${HOME:-}" ] || die "HOME is not set; use --install-dir."
  INSTALL_DIR="${HOME}/.local/bin"
}

default_install_dir

if [ "${OS_NAME}" = 'windows' ]; then
  command -v cygpath >/dev/null 2>&1 \
    || die "cygpath is required on Windows (run this script from Git Bash or MSYS2)."
  INSTALL_DIR="$(cygpath -u "${INSTALL_DIR}")"
fi

if [ "${DRY_RUN}" -ne 1 ] && [ -d "${INSTALL_DIR}" ]; then
  INSTALL_DIR="$(CDPATH='' cd -- "${INSTALL_DIR}" && pwd -P)"
fi

# ---------------------------------------------------------------------------
# Uninstall
#
# Only files this script writes are removed: the "sass" and "dart-sass"
# entry points, the ".dart-sass" payload, the Windows "sass.bat" launcher plus
# "src/", and the package-manager marker. A "sass" package installed globally
# by bun, pnpm, or npm belongs to that package manager and stays in place.
# ---------------------------------------------------------------------------

# uninstall_layout -- detect an installation created by this script. Seeing a
# "sass" entry point does not prove this script installed it: it may come from
# a package manager or a manual copy, and removing it would break that
# installation.
uninstall_layout() {
  if [ -f "${INSTALL_DIR}/.dart-sass-package-manager" ]; then
    printf '%s' 'package-manager'
    return 0
  fi
  if [ "${OS_NAME}" = 'windows' ] \
    && [ -f "${INSTALL_DIR}/sass.bat" ] \
    && [ -f "${INSTALL_DIR}/src/sass.snapshot" ]; then
    printf '%s' 'windows'
    return 0
  fi
  if [ -f "${INSTALL_DIR}/.dart-sass/sass" ] \
    || { [ -f "${INSTALL_DIR}/src/sass.snapshot" ] \
      && [ -f "${INSTALL_DIR}/src/dart" ]; }; then
    printf '%s' 'binary'
  fi
}

# uninstall_targets LAYOUT -- the paths the uninstaller owns, one per line
uninstall_targets() {
  ut_layout="$1"
  ut_rels=''
  case "${ut_layout}" in
    package-manager) ut_rels='sass dart-sass .dart-sass-package-manager' ;;
    windows)         ut_rels='sass sass.bat src' ;;
    binary)          ut_rels='sass dart-sass .dart-sass' ;;
    *) return 0 ;;
  esac
  for ut_rel in ${ut_rels}; do
    ut_path="${INSTALL_DIR}/${ut_rel}"
    [ -e "${ut_path}" ] || [ -L "${ut_path}" ] || continue
    if [ "${ut_rel}" = 'src' ]; then
      # "src" is shared with other tools in a bin directory; remove it only
      # when it still holds the Dart Sass runtime.
      if [ -f "${ut_path}/sass.snapshot" ] \
        && { [ -f "${ut_path}/dart" ] || [ -f "${ut_path}/dart.exe" ]; }; then
        printf '%s\n' "${ut_path}"
      fi
      continue
    fi
    printf '%s\n' "${ut_path}"
  done
}

# remove_installed_files LAYOUT -- delete the owned paths, elevating only when
# the directory is not writable. Paths are resolved inside the snippet from
# fixed relative names, so no user input is interpolated into the shell.
remove_installed_files() {
  ds_layout="$1"
  ds_remove_script='
    set -e
    layout=$1
    dest=$2
    case "$layout" in
      package-manager)
        rm -f "$dest/sass" "$dest/dart-sass" "$dest/.dart-sass-package-manager"
        ;;
      windows)
        rm -f "$dest/sass" "$dest/sass.bat"
        rm -rf "$dest/src"
        ;;
      binary)
        rm -f "$dest/sass" "$dest/dart-sass"
        rm -rf "$dest/.dart-sass"
        if [ -d "$dest/src" ] && [ -f "$dest/src/sass.snapshot" ] && \
           { [ -f "$dest/src/dart" ] || [ -f "$dest/src/dart.exe" ]; }; then
          rm -rf "$dest/src"
        fi
        ;;
    esac
  '
  if run_privileged "${ds_remove_script}" "${ds_layout}" "${INSTALL_DIR}"; then
    return 0
  fi
  if [ -z "${ELEVATE_CMD}" ] && plan_elevation; then
    note "${INSTALL_DIR} is not writable; removing with ${ELEVATE_NAME} (you may be asked for a password once)."
    run_privileged "${ds_remove_script}" "${ds_layout}" "${INSTALL_DIR}"
    return
  fi
  return 1
}

# package_manager_remove_cmd MANAGER -- the command that removes the global
# JavaScript package left in place by a Termux fallback install
package_manager_remove_cmd() {
  case "$1" in
    bun)  printf '%s' 'bun remove -g sass' ;;
    pnpm) printf '%s' 'pnpm remove -g sass' ;;
    npm)  printf '%s' 'npm uninstall -g sass' ;;
  esac
}

if [ "${UNINSTALL}" -eq 1 ]; then
  UNINSTALL_LAYOUT="$(uninstall_layout)"
  if [ -z "${UNINSTALL_LAYOUT}" ]; then
    note "Dart Sass is not installed by this script in ${INSTALL_DIR}; nothing to remove."
    exit 0
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    printf 'uninstall=1\n'
    printf 'method=%s\n' "${UNINSTALL_LAYOUT}"
    printf 'install_dir=%s\n' "${INSTALL_DIR}"
    uninstall_targets "${UNINSTALL_LAYOUT}" | while IFS= read -r uninstall_target; do
      printf 'remove=%s\n' "${uninstall_target}"
    done
    exit 0
  fi

  if [ "${ASSUME_YES}" -ne 1 ]; then
    if is_ci_env || [ -z "${PROMPT_FD}" ] || ! [ -t 2 ]; then
      die "Dart Sass is installed in ${INSTALL_DIR}; pass --yes to remove it without confirmation."
    fi
    printf 'Remove Dart Sass from %s? [y/N] ' "${INSTALL_DIR}" >&2
    uninstall_answer=''
    IFS= read -r uninstall_answer <&3 || uninstall_answer=''
    case "${uninstall_answer}" in
      y | Y | yes | YES | Yes) ;;
      *)
        note "uninstall cancelled; Dart Sass remains installed in ${INSTALL_DIR}."
        exit 0
        ;;
    esac
  fi

  UNINSTALL_PM=''
  if [ "${UNINSTALL_LAYOUT}" = 'package-manager' ]; then
    UNINSTALL_PM="$(sed -n 's/^manager=//p' \
      "${INSTALL_DIR}/.dart-sass-package-manager" 2>/dev/null | head -n 1)"
  fi

  remove_installed_files "${UNINSTALL_LAYOUT}" \
    || die "cannot remove Dart Sass from ${INSTALL_DIR}; choose a writable directory or allow $(elevation_tool_list)."

  uninstall_left="$(uninstall_targets "${UNINSTALL_LAYOUT}")"
  if [ -n "${uninstall_left}" ]; then
    die "some Dart Sass files remain in ${INSTALL_DIR}: ${uninstall_left}"
  fi

  note "Dart Sass removed from ${INSTALL_DIR}."
  if [ "${UNINSTALL_LAYOUT}" = 'package-manager' ]; then
    uninstall_pm_remove="$(package_manager_remove_cmd "${UNINSTALL_PM}" || true)"
    if [ -n "${uninstall_pm_remove}" ]; then
      note "the 'sass' package installed globally with ${UNINSTALL_PM} was left in place; remove it with '${uninstall_pm_remove}' if it is no longer needed."
    else
      note "the 'sass' package installed globally by bun, pnpm, or npm was left in place; remove it with that package manager if it is no longer needed."
    fi
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# Asset candidate rules
#
# Dart Sass changed its asset names twice:
#   - musl releases used "linux-musl-ARCH" first and "linux-ARCH-musl" later;
#   - Windows ARM64 appeared in 1.89.0, while 32-bit x86 disappeared there.
# The candidates are probed in order with HEAD requests, so no version
# threshold has to be hardcoded.
# ---------------------------------------------------------------------------

# dart_sass_assets VERSION OS ARCH LIBC
dart_sass_assets() {
  ds_v="$1"
  ds_os="$2"
  ds_arch="$3"
  ds_libc="$4"

  case "${ds_os}" in
    android)
      printf '%s\n' "dart-sass-${ds_v}-android-${ds_arch}.tar.gz"
      ;;
    linux)
      case "${ds_libc}" in
        musl)
          printf '%s\n' "dart-sass-${ds_v}-linux-${ds_arch}-musl.tar.gz"
          printf '%s\n' "dart-sass-${ds_v}-linux-musl-${ds_arch}.tar.gz"
          ;;
        *)
          printf '%s\n' "dart-sass-${ds_v}-linux-${ds_arch}.tar.gz"
          ;;
      esac
      ;;
    macos)
      printf '%s\n' "dart-sass-${ds_v}-macos-${ds_arch}.tar.gz"
      if [ "${ds_arch}" = 'arm64' ]; then
        printf '%s\n' "dart-sass-${ds_v}-macos-x64.tar.gz"
      fi
      ;;
    windows)
      printf '%s\n' "dart-sass-${ds_v}-windows-${ds_arch}.zip"
      if [ "${ds_arch}" = 'arm64' ]; then
        printf '%s\n' "dart-sass-${ds_v}-windows-x64.zip"
      fi
      ;;
  esac
}

ASSET_OS="${OS_NAME}"
[ "${TERMUX}" -eq 1 ] && ASSET_OS='android'

ASSET=''
ds_asset_probe_status=''
if [ "${TERMUX_FALLBACK}" -eq 0 ]; then
  for ds_name in $(dart_sass_assets "${RESOLVED_VERSION}" "${ASSET_OS}" "${ARCH_NAME}" "${LIBC}"); do
    if probe_url "${DART_SASS_RELEASE_BASE}/${RESOLVED_VERSION}/${ds_name}"; then
      ASSET="${ds_name}"
      break
    fi
    ds_asset_probe_status="${ds_probe_status}"
  done

  if [ -z "${ASSET}" ]; then
    if ! probe_url "${DART_SASS_REPO_URL}/releases/tag/${RESOLVED_VERSION}"; then
      die "$(missing_version_message "${RESOLVED_VERSION}" "${ds_probe_status}")"
    fi
    if [ "${ASSET_OS}" = 'android' ]; then
      TERMUX_FALLBACK=1
    else
      if [ "${ARCH_NAME}" = 'ia32' ] && version_ge "${RESOLVED_VERSION}" '1.89.1'; then
        die "Dart Sass stopped publishing 32-bit x86 builds in 1.89.1; request 1.89.0 or older, or use a 64-bit system."
      fi
      if [ "${LIBC}" = 'musl' ]; then
        die "Dart Sass ${RESOLVED_VERSION} publishes no musl build for linux-${ARCH_NAME} (tried both 'linux-${ARCH_NAME}-musl' and 'linux-musl-${ARCH_NAME}').${ds_asset_probe_status:+ Last asset probe returned HTTP ${ds_asset_probe_status}.} Use a glibc build or a release that ships musl assets."
      fi
      die "Dart Sass ${RESOLVED_VERSION} publishes no build for ${ASSET_OS}-${ARCH_NAME}${LIBC:+ (libc: ${LIBC})}.${ds_asset_probe_status:+ Last asset probe returned HTTP ${ds_asset_probe_status}.} Check the release assets at ${DART_SASS_REPO_URL}/releases/tag/${RESOLVED_VERSION}."
    fi
  fi
fi

if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
  if ! probe_url "${DART_SASS_REPO_URL}/releases/tag/${RESOLVED_VERSION}"; then
    die "$(missing_version_message "${RESOLVED_VERSION}" "${ds_probe_status}")"
  fi
  PKG_MANAGER="$(termux_package_managers | head -n 1)"
  if [ -z "${PKG_MANAGER}" ]; then
    die "Dart Sass ${RESOLVED_VERSION} has no supported native Android build, and none of bun, pnpm, or npm is installed. Install one with 'pkg install bun', 'pkg install pnpm', or 'pkg install nodejs' and retry."
  fi
  note "Dart Sass ${RESOLVED_VERSION} will be installed with ${PKG_MANAGER} (native Android builds require 1.70.0 or newer)."
fi

CROSS_ARCH=0
if [ "${ARCH_NAME}" = 'arm64' ] && [ "${ASSET_OS}" != 'linux' ] && [ "${ASSET_OS}" != 'android' ]; then
  case "${ASSET}" in
    *-x64.*) CROSS_ARCH=1 ;;
  esac
fi

if [ "${CROSS_ARCH}" -eq 1 ]; then
  if [ "${ASSET_OS}" = 'windows' ]; then
    warn "no ARM64 build exists for Dart Sass ${RESOLVED_VERSION}; installing the x64 build (runs through x64 emulation on Windows on ARM). Native Windows ARM64 builds exist from 1.89.0."
  else
    warn "no ARM64 build exists for Dart Sass ${RESOLVED_VERSION}; installing the x64 build (requires Rosetta 2 on Apple Silicon)."
  fi
fi

if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
  URL=''
else
  URL="${DART_SASS_RELEASE_BASE}/${RESOLVED_VERSION}/${ASSET}"
fi

if [ "${OS_NAME}" = 'windows' ]; then
  SASS_BIN="${INSTALL_DIR}/sass.bat"
  SMOKE_BIN="${INSTALL_DIR}/sass"
else
  SASS_BIN="${INSTALL_DIR}/sass"
  SMOKE_BIN="${INSTALL_DIR}/sass"
fi

# dry_line TEXT -- dry-run detail on stdout, or stderr when a machine-readable
# flag (--print-env/--print-path) is also set
dry_line() {
  if [ "${PRINT_ENV}" -eq 1 ] || [ "${PRINT_PATH}" -eq 1 ]; then
    printf '%s\n' "$*" >&2
  else
    printf '%s\n' "$*"
  fi
}

# ---------------------------------------------------------------------------
# Dry run
# ---------------------------------------------------------------------------

if [ "${DRY_RUN}" -eq 1 ]; then
  dry_line "version=${RESOLVED_VERSION}"
  if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
    dry_line "method=package-manager"
    dry_line "manager=${PKG_MANAGER}"
    dry_line "command=$(package_manager_command "${PKG_MANAGER}" "${RESOLVED_VERSION}")"
  else
    dry_line "asset=${ASSET}"
    dry_line "url=${URL}"
    dry_line "download_proxy=${GITHUB_PROXY_MODE}"
    dry_line "api_proxy=${GITHUB_API_PROXY_MODE}"
    dry_line "method=binary"
  fi
  dry_line "os=${ASSET_OS}"
  dry_line "arch=${ARCH_NAME}"
  dry_line "libc=${LIBC}"
  dry_line "install_dir=${INSTALL_DIR}"
  dry_line "elevation=$(elevation_label)"
  if [ -n "${ELEVATE_NAME}" ] && [ "${ELEVATE_NONINTERACTIVE}" -eq 0 ]; then
    note "${ELEVATE_NAME} will ask for authentication before writing to ${INSTALL_DIR}."
  fi
  dry_line "bin=${SASS_BIN}"
  if [ "${PRINT_ENV}" -eq 1 ]; then
    printf 'DART_SASS_VERSION=%s\n' "${RESOLVED_VERSION}"
    printf 'DART_SASS_BIN=%s\n' "${SASS_BIN}"
    printf 'DART_SASS_DIR=%s\n' "${INSTALL_DIR}"
  fi
  if [ "${PRINT_PATH}" -eq 1 ]; then
    printf '%s\n' "${INSTALL_DIR}"
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------

write_github_output() {
  [ -n "${GITHUB_OUTPUT:-}" ] || return 0
  printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT}"
}

# path_contains ENTRY -- true when ENTRY is an exact colon-separated
# component of PATH. Pure shell: BSD/Solaris grep(1) has no -F/-x.
path_contains() {
  _pc_rest=${PATH:-}
  while [ -n "${_pc_rest}" ]; do
    case "${_pc_rest}" in
      *:*)
        _pc_cur=${_pc_rest%%:*}
        _pc_rest=${_pc_rest#*:}
        ;;
      *)
        _pc_cur=${_pc_rest}
        _pc_rest=
        ;;
    esac
    [ "${_pc_cur}" = "$1" ] && return 0
  done
  return 1
}

write_github_path() {
  [ -n "${GITHUB_PATH:-}" ] || return 0
  ds_path_entry="$1"
  if [ "${OS_NAME}" = 'windows' ]; then
    ds_path_entry="$(cygpath -w "${ds_path_entry}")"
  fi
  if ! path_contains "$1"; then
    printf '%s\n' "${ds_path_entry}" >> "${GITHUB_PATH}"
  fi
}

# installed_version -- the version reported by the entry point, if any
installed_version() {
  if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
    [ -e "${INSTALL_DIR}/sass" ] || return 1
  elif [ "${OS_NAME}" = 'windows' ]; then
    [ -f "${INSTALL_DIR}/sass.bat" ] || return 1
  else
    [ -e "${INSTALL_DIR}/sass" ] || return 1
  fi
  "${INSTALL_DIR}/sass" --version 2>/dev/null \
    | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' \
    | head -n 1
}

# layout_ok -- the installed payload matches the expected installation method
layout_ok() {
  if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
    [ -f "${INSTALL_DIR}/.dart-sass-package-manager" ] && [ -e "${INSTALL_DIR}/sass" ]
  elif [ "${OS_NAME}" = 'windows' ]; then
    [ -f "${INSTALL_DIR}/sass.bat" ] && [ -f "${INSTALL_DIR}/src/dart.exe" ]
  else
    [ -x "${INSTALL_DIR}/.dart-sass/sass" ] && [ -x "${INSTALL_DIR}/.dart-sass/src/dart" ]
  fi
}

# finish -- print outputs/env and exit successfully
finish() {
  if [ "${PRINT_ENV}" -eq 0 ] && [ "${PRINT_PATH}" -eq 0 ]; then
    if ! path_contains "${INSTALL_DIR}"; then
      note "${INSTALL_DIR} is not on PATH; add it to your shell profile:"
      if [ "${OS_NAME}" = 'windows' ]; then
        note "  setx PATH \"%PATH%;$(cygpath -w "${INSTALL_DIR}" 2>/dev/null || printf '%s' "${INSTALL_DIR}")\""
      else
        note "  export PATH=\"${INSTALL_DIR}:\$PATH\""
      fi
    fi
  fi
  if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
    SASS_BIN="${INSTALL_DIR}/sass"
  elif [ "${OS_NAME}" = 'windows' ]; then
    SASS_BIN="$(cygpath -w "${INSTALL_DIR}/sass.bat")"
  else
    SASS_BIN="${INSTALL_DIR}/sass"
  fi

  write_github_output 'dart-sass-version' "${INSTALLED_VERSION}"
  write_github_output 'dart-sass-path' "${SASS_BIN}"
  write_github_path "${INSTALL_DIR}"

  if [ "${PRINT_ENV}" -eq 1 ]; then
    printf 'DART_SASS_VERSION=%s\n' "${INSTALLED_VERSION}"
    printf 'DART_SASS_BIN=%s\n' "${SASS_BIN}"
    printf 'DART_SASS_DIR=%s\n' "${INSTALL_DIR}"
  fi
  if [ "${PRINT_PATH}" -eq 1 ]; then
    printf '%s\n' "${INSTALL_DIR}"
  fi

  note "Dart Sass ${INSTALLED_VERSION} installed at ${SASS_BIN}"
  exit 0
}

# install_via_package_manager MANAGER -- install the "sass" JavaScript package
# globally and link its entry point into INSTALL_DIR. Returns 1 when the
# manager is unavailable or does not produce a usable "sass" executable.
install_via_package_manager() {
  ds_pm="$1"
  ds_pkg="sass@${RESOLVED_VERSION}"
  ds_pm_bin=''

  note "installing ${ds_pkg} with ${ds_pm}"
  case "${ds_pm}" in
    bun)
      bun add -g "${ds_pkg}" 1>&2 || return 1
      ds_pm_bin="$(bun pm bin -g 2>/dev/null || true)"
      ;;
    pnpm)
      ds_pnpm_home="${PNPM_HOME:-${HOME}/.local/share/pnpm}"
      mkdir -p "${ds_pnpm_home}/bin" 2>/dev/null || true
      if ! PATH="${ds_pnpm_home}/bin:${PATH}" PNPM_HOME="${ds_pnpm_home}" \
        pnpm add -g "${ds_pkg}" 1>&2; then
        return 1
      fi
      ds_pm_bin="$(PATH="${ds_pnpm_home}/bin:${PATH}" PNPM_HOME="${ds_pnpm_home}" \
        pnpm bin -g 2>/dev/null || true)"
      [ -n "${ds_pm_bin}" ] || ds_pm_bin="${ds_pnpm_home}/bin"
      ;;
    npm)
      npm install -g "${ds_pkg}" 1>&2 || return 1
      ds_pm_bin="$(npm prefix -g 2>/dev/null || true)"
      if [ -n "${ds_pm_bin}" ] && [ "${OS_NAME}" != 'windows' ]; then
        ds_pm_bin="${ds_pm_bin}/bin"
      fi
      ;;
  esac

  if [ -z "${ds_pm_bin}" ] || [ ! -e "${ds_pm_bin}/sass" ]; then
    ds_pm_bin=''
    ds_found="$(command -v sass 2>/dev/null || true)"
    if [ -n "${ds_found}" ]; then
      ds_pm_bin="$(dirname "${ds_found}")"
    fi
  fi
  if [ -z "${ds_pm_bin}" ] || [ ! -e "${ds_pm_bin}/sass" ]; then
    warn "${ds_pm} finished but no 'sass' executable was found in its global bin directory or on PATH."
    return 1
  fi

  ds_real="${ds_pm_bin}/sass"
  [ ! -d "${INSTALL_DIR}/sass" ] \
    || die "cannot replace ${INSTALL_DIR}/sass: it is a directory."
  [ ! -d "${INSTALL_DIR}/dart-sass" ] \
    || die "cannot replace ${INSTALL_DIR}/dart-sass: it is a directory."

  if [ "${ds_pm}" = 'bun' ]; then
    # bun installs the npm package, whose "sass" entry point starts with
    # "#!/usr/bin/env node". Create a wrapper that runs it with bun itself so
    # Node.js does not have to be installed.
    ds_bun="$(command -v bun 2>/dev/null || true)"
    if [ -z "${ds_bun}" ]; then
      warn "bun is no longer on PATH; cannot create the sass wrapper."
      return 1
    fi
    rm -f "${INSTALL_DIR}/sass" "${INSTALL_DIR}/dart-sass" 2>/dev/null || true
    if ! printf '#!/bin/sh\nexec "%s" "%s" "$@"\n' "${ds_bun}" "${ds_real}" \
      > "${INSTALL_DIR}/sass"; then
      warn "could not write the sass wrapper in ${INSTALL_DIR}."
      return 1
    fi
    chmod +x "${INSTALL_DIR}/sass" 2>/dev/null || true
    ln -sf sass "${INSTALL_DIR}/dart-sass" \
      || { warn "could not link ${INSTALL_DIR}/dart-sass to sass."; return 1; }
  else
    if ! [ -e "${INSTALL_DIR}/sass" ] || ! [ "${INSTALL_DIR}/sass" -ef "${ds_real}" ]; then
      ln -sf "${ds_real}" "${INSTALL_DIR}/sass" \
        || { warn "could not link ${INSTALL_DIR}/sass to ${ds_real}."; return 1; }
    fi
    if ! [ -e "${INSTALL_DIR}/dart-sass" ] || ! [ "${INSTALL_DIR}/dart-sass" -ef "${ds_real}" ]; then
      ln -sf "${ds_real}" "${INSTALL_DIR}/dart-sass" \
        || { warn "could not link ${INSTALL_DIR}/dart-sass to ${ds_real}."; return 1; }
    fi
  fi

  rm -rf "${INSTALL_DIR}/.dart-sass" 2>/dev/null || true
  if ! printf 'manager=%s\nversion=%s\n' "${ds_pm}" "${RESOLVED_VERSION}" \
    > "${INSTALL_DIR}/.dart-sass-package-manager" 2>/dev/null; then
    warn "could not write ${INSTALL_DIR}/.dart-sass-package-manager."
    return 1
  fi
  return 0
}

# cleanup -- remove the temporary directory and drain a piped script.
cleanup() {
  if [ -p /dev/stdin ] 2>/dev/null; then
    cat >/dev/null 2>&1 || true
  fi
  if [ -n "${WORK_DIR:-}" ] && [ -d "${WORK_DIR}" ]; then
    # The main flow cd's into WORK_DIR; some rm(1) implementations (Solaris)
    # refuse to remove an ancestor of the current directory.
    cd / >/dev/null 2>&1 || true
    rm -rf "${WORK_DIR}"
  fi
  if [ -n "${PROMPT_FD:-}" ]; then
    exec 3<&-
  fi
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Skip work when the requested version is already installed
# ---------------------------------------------------------------------------

# can_prompt_update -- true when the update confirmation can be shown.
# CI runs and sessions without a controlling terminal are excluded so a piped
# script never waits for an answer that cannot arrive.
can_prompt_update() {
  [ "${ASSUME_YES}" -eq 1 ] && return 1
  [ "${FORCE}" -eq 1 ] && return 1
  is_ci_env && return 1
  [ -n "${PROMPT_FD}" ] && [ -t 2 ]
}

# confirm_replace CURRENT REQUESTED -- ask before replacing a different
# installed version. --yes and --force skip the question. Without a terminal
# the caller must pass --yes, so automated runs never replace an installation
# without notice.
confirm_replace() {
  cr_current="$1"
  cr_requested="$2"
  [ "${ASSUME_YES}" -eq 1 ] && return 0
  [ "${FORCE}" -eq 1 ] && return 0
  can_prompt_update || return 1
  printf 'Dart Sass %s is installed in %s. Replace it with %s? [y/N] ' \
    "${cr_current}" "${INSTALL_DIR}" "${cr_requested}" >&2
  cr_answer=''
  IFS= read -r cr_answer <&3 || cr_answer=''
  case "${cr_answer}" in
    y | Y | yes | YES | Yes) return 0 ;;
  esac
  return 1
}

if [ "${FORCE}" -ne 1 ]; then
  ds_current="$(installed_version || true)"
  if [ -n "${ds_current}" ]; then
    if [ "${ds_current}" = "${RESOLVED_VERSION}" ]; then
      if layout_ok; then
        INSTALLED_VERSION="${ds_current}"
        note "Dart Sass ${ds_current} is already installed in ${INSTALL_DIR}; nothing to do."
        finish
      fi
      note "repairing the Dart Sass ${ds_current} payload in ${INSTALL_DIR}."
    else
      if ! confirm_replace "${ds_current}" "${RESOLVED_VERSION}"; then
        if ! can_prompt_update; then
          die "Dart Sass ${ds_current} is already installed in ${INSTALL_DIR}; pass --yes to replace it with ${RESOLVED_VERSION} without confirmation."
        fi
        note "update cancelled; Dart Sass ${ds_current} remains installed in ${INSTALL_DIR}."
        exit 0
      fi
      note "replacing Dart Sass ${ds_current} in ${INSTALL_DIR} with ${RESOLVED_VERSION}."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Termux: JavaScript package fallback
# ---------------------------------------------------------------------------

if [ "${TERMUX_FALLBACK}" -eq 1 ]; then
  ds_pm=''
  ds_pm_tried=''
  ds_pm_ok=0
  for ds_pm in $(termux_package_managers); do
    if install_via_package_manager "${ds_pm}"; then
      ds_pm_ok=1
      break
    fi
    ds_pm_tried="${ds_pm_tried} ${ds_pm}"
    warn "${ds_pm} could not install Dart Sass ${RESOLVED_VERSION}; trying the next package manager."
  done
  if [ "${ds_pm_ok}" -ne 1 ]; then
    die "could not install Dart Sass ${RESOLVED_VERSION} with bun, pnpm, or npm (tried:${ds_pm_tried:- none}). Check the package manager output above and the network connection."
  fi

  INSTALLED_VERSION="$("${INSTALL_DIR}/sass" --version 2>/dev/null \
    | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' \
    | head -n 1 || true)"
  [ -n "${INSTALLED_VERSION}" ] \
    || die "the package manager installed 'sass' but '${INSTALL_DIR}/sass --version' produced no version."
  [ "${INSTALLED_VERSION}" = "${RESOLVED_VERSION}" ] \
    || die "installed version ${INSTALLED_VERSION} does not match the requested ${RESOLVED_VERSION}."
  note "smoke test passed: Dart Sass ${INSTALLED_VERSION} (JavaScript package installed with ${ds_pm})"
  finish
fi

# ---------------------------------------------------------------------------
# Download and verify
# ---------------------------------------------------------------------------

WORK_DIR="$(mktemp -d 2>/dev/null || mktemp -d -t dart-sass.XXXXXX 2>/dev/null || true)"
if [ -z "${WORK_DIR}" ]; then
  WORK_DIR="${TMPDIR:-/tmp}/dart-sass-install.$$"
  mkdir -p "${WORK_DIR}"
fi
cd "${WORK_DIR}"

note "downloading ${URL}"
download "${URL}" "${ASSET}" \
  || die "failed to download ${ASSET}. Check that Dart Sass ${RESOLVED_VERSION} publishes a build for ${ASSET_OS}-${ARCH_NAME}."

if [ "${VERIFY}" -eq 1 ]; then
  if version_ge "${RESOLVED_VERSION}" '1.89.1'; then
    DIGEST_RC=0
    DIGEST_HASH="$(release_asset_sha256 "${DART_SASS_REPO}" "${RESOLVED_VERSION}" "${ASSET}")" \
      || DIGEST_RC=$?
    case "${DIGEST_RC}" in
      0)
        verify_sha256 "${DIGEST_HASH}" "${ASSET}" \
          || die "SHA-256 mismatch for ${ASSET} (the digest published in the GitHub release does not match the downloaded archive)."
        note "SHA-256 verification succeeded (GitHub release asset digest)."
        ;;
      1)
        warn "the GitHub release for Dart Sass ${RESOLVED_VERSION} publishes no SHA-256 digest for ${ASSET}; skipping verification."
        ;;
      *)
        warn "the GitHub API could not be queried for the SHA-256 digest of ${ASSET} (network or rate limiting); skipping verification. Pass --github-token to avoid rate limits, or --github-api-proxy to use an API-capable proxy."
        ;;
    esac
  else
    warn "Dart Sass ${RESOLVED_VERSION} predates the first release with published SHA-256 asset digests (1.89.1); skipping verification."
  fi
else
  note "file verification is disabled (--no-verify)."
fi

# ---------------------------------------------------------------------------
# Extract
# ---------------------------------------------------------------------------

EXTRACT_DIR="${WORK_DIR}/extract"
rm -rf "${EXTRACT_DIR}"
mkdir -p "${EXTRACT_DIR}"

if [ "${OS_NAME}" = 'windows' ]; then
  SEVENZIP=''
  if command -v 7z >/dev/null 2>&1; then
    SEVENZIP='7z'
  else
    for ds_7z_dir in "$(win_folder 38 'PROGRAMFILES')" "$(win_folder 42 'ProgramFiles(x86)')"; do
      if [ -n "${ds_7z_dir}" ] && [ -x "${ds_7z_dir}/7-Zip/7z.exe" ]; then
        SEVENZIP="${ds_7z_dir}/7-Zip/7z.exe"
        break
      fi
    done
  fi
  [ -n "${SEVENZIP}" ] || die "7-Zip ('7z') is required to extract ${ASSET}."
  "${SEVENZIP}" x "${ASSET}" -o"${EXTRACT_DIR}" -y >/dev/null \
    || die "failed to extract ${ASSET}."
else
  require_cmd tar
  if ! ( cd "${EXTRACT_DIR}" && tar -xzf "${WORK_DIR}/${ASSET}" ); then
    note "tar -xzf failed; retrying with gzip -dc | tar -xf."
    command -v gzip >/dev/null 2>&1 \
      || die "gzip is required to extract ${ASSET}."
    ( cd "${EXTRACT_DIR}" \
      && gzip -dc "${WORK_DIR}/${ASSET}" | tar -xf - ) \
      || die "failed to extract ${ASSET}."
  fi
fi

EXTRACTED="${EXTRACT_DIR}/dart-sass"
[ -d "${EXTRACTED}" ] \
  || die "unexpected archive layout: ${ASSET} has no top-level 'dart-sass' directory."
if [ "${OS_NAME}" = 'windows' ]; then
  [ -f "${EXTRACTED}/sass.bat" ] \
    || die "unexpected archive layout: ${ASSET} has no 'dart-sass/sass.bat'."
else
  [ -f "${EXTRACTED}/sass" ] \
    || die "unexpected archive layout: ${ASSET} has no 'dart-sass/sass'."
fi

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

# Build the payload in WORK_DIR first. The same tree can then be written
# directly or through a single privileged shell, which keeps the install
# atomic enough to replace and avoids partial writes in a system directory.
STAGE_PAYLOAD="${WORK_DIR}/stage-payload"
rm -rf "${STAGE_PAYLOAD}"
mkdir -p "${STAGE_PAYLOAD}"
cp -R "${EXTRACTED}/." "${STAGE_PAYLOAD}/" \
  || die "failed to stage ${ASSET}."

if [ "${OS_NAME}" = 'windows' ]; then
  chmod +x "${STAGE_PAYLOAD}/sass.bat" "${STAGE_PAYLOAD}/src/dart.exe" 2>/dev/null || true
  # The archive's sass.bat already finds src/ next to itself. Add a POSIX
  # wrapper so Git Bash/MSYS can invoke sass without cmd.exe.
  printf '#!/bin/sh\nexec "$(dirname "$0")/sass.bat" "$@"\n' > "${STAGE_PAYLOAD}/sass"
  chmod +x "${STAGE_PAYLOAD}/sass" 2>/dev/null || true
else
  chmod +x "${STAGE_PAYLOAD}/sass" "${STAGE_PAYLOAD}/src/dart" 2>/dev/null || true
fi

# set_bin_paths -- refresh the entry-point paths after INSTALL_DIR changes
set_bin_paths() {
  if [ "${OS_NAME}" = 'windows' ]; then
    SASS_BIN="${INSTALL_DIR}/sass.bat"
    SMOKE_BIN="${INSTALL_DIR}/sass"
  else
    SASS_BIN="${INSTALL_DIR}/sass"
    SMOKE_BIN="${INSTALL_DIR}/sass"
  fi
}

# same_content A B -- true when both regular files exist and have identical
# contents. cmp is used when available; a size comparison still catches a
# privileged command that reported success but copied nothing, or only part of
# a file, on systems without cmp.
same_content() {
  [ -f "$1" ] && [ -f "$2" ] || return 1
  if command -v cmp >/dev/null 2>&1; then
    cmp -s "$1" "$2"
    return
  fi
  if command -v wc >/dev/null 2>&1; then
    ds_sc_left="$(wc -c < "$1" 2>/dev/null || printf '?')"
    ds_sc_right="$(wc -c < "$2" 2>/dev/null || printf '?')"
    [ "${ds_sc_left}" != '?' ] && [ "${ds_sc_left}" = "${ds_sc_right}" ] \
      || return 1
  fi
  return 0
}

# payload_matches_stage -- true when the installed payload and entry points
# match the staged tree. This runs after every write, so a tool that exits 0
# without writing cannot make the script report a successful install.
payload_matches_stage() {
  if [ "${OS_NAME}" = 'windows' ]; then
    [ -f "${INSTALL_DIR}/sass" ] \
      && [ -f "${INSTALL_DIR}/sass.bat" ] \
      && [ -f "${INSTALL_DIR}/src/dart.exe" ] \
      && same_content "${STAGE_PAYLOAD}/sass" "${INSTALL_DIR}/sass" \
      && same_content "${STAGE_PAYLOAD}/sass.bat" "${INSTALL_DIR}/sass.bat" \
      && same_content "${STAGE_PAYLOAD}/src/sass.snapshot" \
        "${INSTALL_DIR}/src/sass.snapshot"
    return
  fi
  [ -x "${INSTALL_DIR}/.dart-sass/sass" ] \
    && [ -x "${INSTALL_DIR}/.dart-sass/src/dart" ] \
    && [ -L "${INSTALL_DIR}/sass" ] && [ -e "${INSTALL_DIR}/sass" ] \
    && [ -L "${INSTALL_DIR}/dart-sass" ] && [ -e "${INSTALL_DIR}/dart-sass" ] \
    && same_content "${STAGE_PAYLOAD}/sass" \
      "${INSTALL_DIR}/.dart-sass/sass" \
    && same_content "${STAGE_PAYLOAD}/src/sass.snapshot" \
      "${INSTALL_DIR}/.dart-sass/src/sass.snapshot"
}

# install_payload -- write the staged tree into INSTALL_DIR, trying a direct
# write only when the directory is writable and one privileged write second.
# The result is verified against the staged tree before success is reported.
install_payload() {
  if [ "${OS_NAME}" = 'windows' ]; then
    ds_sync_script='
      set -e
      umask 022
      dest=$1
      stage=$2
      mkdir -p "$dest"
      if [ -f "$dest/src/sass.snapshot" ]; then
        rm -rf "$dest/src"
      fi
      cp -R "$stage/." "$dest/"
      chmod +x "$dest/sass.bat" "$dest/src/dart.exe" 2>/dev/null || true
      chmod +x "$dest/sass" 2>/dev/null || true
    '
  else
    ds_sync_script='
      set -e
      umask 022
      dest=$1
      stage=$2
      # Remove the files left by older layouts. The src/dart + src/sass.snapshot
      # pair is specific to Dart Sass; LICENSE is removed only when it matches
      # this archive, so unrelated files in a shared directory are left alone.
      if [ -f "$dest/src/sass.snapshot" ] && \
         { [ -f "$dest/src/dart" ] || [ -f "$dest/src/dart.exe" ]; }; then
        rm -rf "$dest/src"
        if [ -f "$dest/LICENSE" ] && cmp -s "$dest/LICENSE" "$stage/src/LICENSE"; then
          rm -f "$dest/LICENSE"
        fi
      fi
      if [ -d "$dest/dart-sass" ] && \
         { [ -f "$dest/dart-sass/sass" ] || [ -f "$dest/dart-sass/sass.bat" ]; } && \
         [ -f "$dest/dart-sass/src/sass.snapshot" ]; then
        rm -rf "$dest/dart-sass"
      fi
      prefix=$(dirname "$dest")
      if [ -f "$prefix/share/dart-sass/sass" ] && [ -f "$prefix/share/dart-sass/src/sass.snapshot" ]; then
        rm -rf "$prefix/share/dart-sass"
      fi
      old_license="$prefix/share/licenses/dart-sass/LICENSE"
      if [ -f "$old_license" ] && cmp -s "$old_license" "$stage/src/LICENSE"; then
        rm -rf "$prefix/share/licenses/dart-sass"
      fi
      # Replace the payload and relink the entry points. The links are relative
      # so they stay valid regardless of where the payload lives.
      mkdir -p "$dest"
      rm -rf "$dest/.dart-sass"
      cp -R "$stage" "$dest/.dart-sass"
      rm -f "$dest/sass" "$dest/dart-sass"
      ln -s .dart-sass/sass "$dest/sass"
      ln -s .dart-sass/sass "$dest/dart-sass"
      chmod +x "$dest/.dart-sass/sass" "$dest/.dart-sass/src/dart" 2>/dev/null || true
    '
  fi

  # A known-unwritable directory would only produce an alarming permission
  # error and can partially delete an old payload before failing, so go
  # straight to the planned elevation when one exists.
  if can_install_to "${INSTALL_DIR}"; then
    if sh -c "${ds_sync_script}" sh "${INSTALL_DIR}" "${STAGE_PAYLOAD}" \
      && payload_matches_stage; then
      return 0
    fi
  fi
  if [ -z "${ELEVATE_CMD}" ]; then
    return 1
  fi
  if run_privileged "${ds_sync_script}" "${INSTALL_DIR}" "${STAGE_PAYLOAD}"; then
    if payload_matches_stage; then
      return 0
    fi
    warn "the privileged write to ${INSTALL_DIR} reported success but did not produce a usable Dart Sass payload."
  fi
  return 1
}

if ! can_install_to "${INSTALL_DIR}" && [ -n "${ELEVATE_CMD}" ]; then
  note "${INSTALL_DIR} is not writable; installing with ${ELEVATE_NAME} (you may be asked for a password once)."
fi

if ! install_payload; then
  if [ "${INSTALL_DIR_EXPLICIT}" -eq 1 ] || [ "${ELEVATE_MODE}" = 'always' ]; then
    die "cannot write to ${INSTALL_DIR}; choose a writable directory, run as root, or allow $(elevation_tool_list)."
  fi
  [ -n "${HOME:-}" ] || die "cannot write to ${INSTALL_DIR} and HOME is not set."
  ds_user_dir="${HOME}/.local/bin"
  if [ "${INSTALL_DIR}" = "${ds_user_dir}" ]; then
    die "cannot write to ${INSTALL_DIR}."
  fi
  warn "could not install into ${INSTALL_DIR}${ELEVATE_NAME:+ with ${ELEVATE_NAME}}; falling back to ${ds_user_dir}."
  INSTALL_DIR="${ds_user_dir}"
  ELEVATE_NAME=''
  ELEVATE_CMD=''
  ELEVATE_NONINTERACTIVE=0
  set_bin_paths
  install_payload || die "cannot write to ${INSTALL_DIR}."
fi

if [ "${OS_NAME}" = 'windows' ]; then
  PAYLOAD_DIR="${INSTALL_DIR}"
else
  PAYLOAD_DIR="${INSTALL_DIR}/.dart-sass"
fi
rm -rf "${EXTRACT_DIR}"
note "Dart Sass payload installed in ${PAYLOAD_DIR}."

# ---------------------------------------------------------------------------
# Smoke test
# ---------------------------------------------------------------------------

INSTALLED_VERSION=''
SMOKE_OUTPUT=''
SMOKE_RC=0
SMOKE_OUTPUT="$("${SMOKE_BIN}" --version 2>&1)" || SMOKE_RC=$?

if [ "${SMOKE_RC}" -eq 0 ]; then
  INSTALLED_VERSION="$(printf '%s\n' "${SMOKE_OUTPUT}" \
    | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' \
    | head -n 1)"
fi

if [ -n "${INSTALLED_VERSION}" ] && [ "${INSTALLED_VERSION}" = "${RESOLVED_VERSION}" ]; then
  note "smoke test passed: Dart Sass ${INSTALLED_VERSION}"
elif [ "${CROSS_ARCH}" -eq 1 ]; then
  warn "the installed ${ARCH_NAME} build could not be executed on this machine (expected when a cross-architecture fallback is involved): 'sass --version' exited with code ${SMOKE_RC}."
  warn "install emulation support (Rosetta 2 or Windows on ARM x64 emulation) or use a matching architecture."
  INSTALLED_VERSION="${RESOLVED_VERSION}"
elif [ "${SMOKE_RC}" -ne 0 ]; then
  die "the installed Dart Sass binary failed to execute ('sass --version' exited with code ${SMOKE_RC})."
elif [ -z "${INSTALLED_VERSION}" ]; then
  die "could not read the installed Dart Sass version from: ${SMOKE_OUTPUT}"
else
  die "installed version ${INSTALLED_VERSION} does not match the requested ${RESOLVED_VERSION}."
fi

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------

finish
