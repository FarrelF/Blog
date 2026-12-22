#!/bin/sh

set -eu
trap '[ -p /dev/stdin ] 2>/dev/null && cat >/dev/null 2>&1 || true' EXIT

RCLONE_REPO='rclone/rclone'
RCLONE_REPO_URL="https://github.com/${RCLONE_REPO}"
RELEASE_BASE="${RCLONE_REPO_URL}/releases/download"
DOWNLOADS_BASE='https://downloads.rclone.org'
BETA_BASE='https://beta.rclone.org'

RCLONE_VERSION="${RCLONE_VERSION:-latest}"
RCLONE_INSTALL_DIR="${RCLONE_INSTALL_DIR:-}"
# Canonical elevation env; RCLONE_ESCALATE remains a deprecated alias.
RCLONE_ELEVATE="${RCLONE_ELEVATE:-}"
RCLONE_METHOD="${RCLONE_METHOD:-binary}"
RCLONE_VERIFY="${RCLONE_VERIFY:-1}"
RCLONE_FORCE="${RCLONE_FORCE:-0}"
RCLONE_YES="${RCLONE_YES:-0}"
RCLONE_BETA="${RCLONE_BETA:-0}"
RCLONE_MANDB="${RCLONE_MANDB:-0}"
DOWNLOADER="${DOWNLOADER:-auto}"
DOWNLOADER_ARGS="${DOWNLOADER_ARGS:-}"
RCLONE_MANPAGES="${RCLONE_MANPAGES:-1}"
RCLONE_COMPLETIONS="${RCLONE_COMPLETIONS:-auto}"
RCLONE_SHARE_DIR="${RCLONE_SHARE_DIR:-}"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"
RCLONE_GITHUB_PROXY="${RCLONE_GITHUB_PROXY:-auto}"
RCLONE_GITHUB_API_PROXY="${RCLONE_GITHUB_API_PROXY:-auto}"

GITHUB_PROXY_MODE=''
GITHUB_PROXY_BASES=''
GITHUB_API_PROXY_MODE=''
GITHUB_API_PROXY_BASES=''
GITHUB_ACTIVE_DOWNLOAD_BASE=''

QUIET=0
DRY_RUN=0
PRINT_ENV=0
PRINT_PATH=0
BETA=0
MANDB=0
MANDB_SET=0
MANPAGES=1
MANPAGES_SET=0
COMPLETIONS=''
COMPLETIONS_SET=0
COMPLETIONS_OFF=0
COMPLETIONS_INSTALLED=''
SHARE_DIR=''
EXTRAS_TMP=''
EXTRAS_BIN=''
EXTRAS_MANIFEST=''
EXTRAS_INSTALLED=0
EXTRAS_DONE=0
MANPAGE_SRC=''
MANPAGE_BASENAME=''
POSITIONAL_SET=0
VERSION_EXPLICIT=0
WORK_DIR=''
INSTALL_DIR_EXPLICIT=0
# Deprecated env aliases: RCLONE_ESCALATE / RCLONE_ELEVATION_TOOL still work
# when the canonical RCLONE_ELEVATE / RCLONE_ELEVATION_TOOL are unset.
if [ -z "${RCLONE_ELEVATE}" ] && [ -n "${RCLONE_ESCALATE:-}" ]; then
  RCLONE_ELEVATE="${RCLONE_ESCALATE}"
  warn_deprecated_once=1
fi
RCLONE_ELEVATION_TOOL="${RCLONE_ELEVATION_TOOL:-}"
if [ -z "${RCLONE_ELEVATION_TOOL}" ] && [ -n "${RCLONE_ELEVATION_TOOL:-}" ]; then
  RCLONE_ELEVATION_TOOL="${RCLONE_ELEVATION_TOOL}"
  warn_deprecated_once=1
fi
if [ "${warn_deprecated_once:-0}" -eq 1 ]; then
  printf 'warning: RCLONE_ESCALATE/RCLONE_ELEVATION_TOOL are deprecated; use RCLONE_ELEVATE/RCLONE_ELEVATION_TOOL instead.\n' >&2
fi
RCLONE_ELEVATE="${RCLONE_ELEVATE:-auto}"
RCLONE_ELEVATION_TOOL="${RCLONE_ELEVATION_TOOL:-auto}"
unset warn_deprecated_once
ELEVATE_MODE="${RCLONE_ELEVATE:-auto}"
ELEVATION_TOOL="${RCLONE_ELEVATION_TOOL:-auto}"
ELEVATE_NAME=''
ELEVATE_CMD=''
ELEVATE_NONINTERACTIVE=0
ELEVATE_FAIL_REASON=''
SYSTEM_ONLY=0
USER_ONLY=0
ASSUME_YES=0
UNINSTALL=0
[ -n "${RCLONE_INSTALL_DIR}" ] && INSTALL_DIR_EXPLICIT=1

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

# dry_line TEXT -- print a dry-run detail. When --print-env or --print-path is
# also set, the line goes to stderr so the machine-readable output stays clean.
dry_line() {
  if [ "${PRINT_ENV}" -eq 1 ] || [ "${PRINT_PATH}" -eq 1 ]; then
    printf '%s\n' "$*" >&2
  else
    printf '%s\n' "$*"
  fi
}

usage() {
  cat <<'EOF'
install-rclone.sh installs an official Rclone release on Linux, macOS, the
BSDs, and Solaris/illumos. It runs on plain sh. Windows is not supported
here; use the Windows build instead.

Usage:
  sh install-rclone.sh [options] [version]
  curl -fsSL https://scripts.farrelf.blog/install-rclone.sh | sh -s -- [options] [version]

Options:
  --version VERSION         Rclone version, with or without "v". By default
                            you get the latest release. Env: $RCLONE_VERSION.
  --install-dir DIR         Where rclone goes. By default that is
                            /usr/local/bin when you can write there (or
                            reach it as root, or through sudo, run0, doas,
                            or pfexec); otherwise $HOME/.local/bin. Solaris
                            uses /usr/local/bin or /opt/local/bin when
                            present. A path you name yourself is never
                            swapped for another one just because it cannot
                            be written. Env: $RCLONE_INSTALL_DIR.
  --no-elevate              Never use sudo, run0, doas, or pfexec. Use a
                            writable user directory instead.
  --system                  Install system-wide, and fail rather than fall
                            back if the target is not writable and no
                            elevation tool is available.
  --user                    Install into $HOME/.local/bin and never elevate.
                            Cannot be combined with --system, --install-dir, or
                            --elevate.
  --elevate                 Elevate instead of falling back when a system
                            directory is not writable. Env: $RCLONE_ELEVATE.
                            (RCLONE_ESCALATE is a deprecated alias.)
  --elevation-tool TOOL     Elevate with TOOL only: auto, sudo, run0, doas,
                            or pfexec. With auto, sudo comes first (note:
                            auto prefers sudo), then run0 on systemd hosts
                            with polkit, then doas or pfexec. A tool you
                            name must be installed and usable; it cannot be
                            combined with --no-elevate or --user. Env:
                            $RCLONE_ELEVATION_TOOL.
  --method METHOD           Only "binary" (the official zip) is supported. Env:
                            $RCLONE_METHOD.
  --beta                    Install the rolling beta build from
                            beta.rclone.org instead of a stable release.
                            That channel has no pinned versions and no
                            checksum file, so verification is skipped with
                            a warning. You cannot combine it with a pinned
                            version. Env: $RCLONE_BETA.
  --no-verify               Skip checksum verification.
  --force                   Reinstall even when the version matches.
  --yes, -y                 Replace or remove a version without asking. Env:
                            $RCLONE_YES.
  --uninstall               Remove rclone, its manpage, and its
                            completions, then exit. --install-dir, --user,
                            --system, and --share-dir choose where to look;
                            --dry-run only lists the files.
  --dry-run                 Show the plan a real run would use, without
                            downloading or writing anything.
  --print-env               Print RCLONE_VERSION, RCLONE_BIN, and RCLONE_DIR.
  --print-path              Print only the bin directory, for PATH.
  --man                     Also install the rclone manpage bundled in the
                            release zip. This is on by default; --no-man
                            turns it off. Env: $RCLONE_MANPAGES.
  --no-man                  Do not install the manpage.
  --mandb                   After installing, rebuild only that directory's
                            manpage index (mandb on Linux, makewhatis on
                            BSD). Off by default: a full mandb run would
                            reindex every manpage on your system and take
                            seconds to minutes in CI, just to add rclone.1.
                            Env: $RCLONE_MANDB.
  --completions LIST        Install completions for bash, fish, zsh, or
                            PowerShell, given as a comma-separated list or
                            "all". The default, "auto", installs only the
                            shells you actually have; "none" turns them off.
                            Env: $RCLONE_COMPLETIONS.
  --no-completions          Do not install completions.
  --share-dir DIR           Where the manpage and completions go. By default
                            that is <prefix>/share when it is writable, or
                            when the binary was installed through an elevation
                            tool; otherwise $HOME/.local/share. A path you
                            give is used exactly as given. Env:
                            $RCLONE_SHARE_DIR.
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
                            list, then downloads.rclone.org. A name or URL
                            you give is tried first. Env: $RCLONE_GITHUB_PROXY.
  --github-api-proxy VALUE  Where API calls go: auto (default), off, an
                            API-capable name, or an https:// base URL. We
                            always try the official API first. If you set
                            GITHUB_TOKEN, auto never uses a proxy; a proxy
                            you name yourself is tried after a direct request
                            fails. Env: $RCLONE_GITHUB_API_PROXY.
  -h, --help                Show this help.

GitHub Proxy Note:
  API-capable proxies: gh-proxy, gh-proxy-org, gh-proxy-cc, nxnow, cnxiaobai,
  yylx, jiashu, dpik, and geekertao-file.

  Download-only proxies: ghfast, chjina, monlor, fastgit, ghproxy-net,
  xzhouqd, mlmle, and boringhex.

  Either kind can also be given as an https:// base URL.

Environment:
  RCLONE_ELEVATE (auto|never|always), RCLONE_ELEVATION_TOOL
  (RCLONE_ESCALATE/RCLONE_ESCALATION_TOOL are deprecated aliases)
  (auto|sudo|run0|doas|pfexec), RCLONE_VERSION, RCLONE_INSTALL_DIR,
  RCLONE_METHOD, RCLONE_VERIFY, RCLONE_FORCE, RCLONE_YES, RCLONE_BETA,
  RCLONE_MANDB, RCLONE_MANPAGES, RCLONE_COMPLETIONS, RCLONE_SHARE_DIR,
  GITHUB_TOKEN, RCLONE_GITHUB_PROXY, RCLONE_GITHUB_API_PROXY, DOWNLOADER,
  DOWNLOADER_ARGS.

Notes:
  Downloads come from GitHub first (directly, then through the proxy you
  configured), and from downloads.rclone.org last, which mirrors every
  release.

  SHA256SUMS has been published since v1.40; older releases install with
  a verification warning, and so does the beta channel, which publishes
  no checksum file at all.

  The manpage in the release zip is installed as it ships (gzipped when
  gzip is around); nothing is generated from the binary, and no full
  mandb rebuild runs unless you ask for --mandb.

  Termux/Android, DragonFly BSD, AIX, Plan 9, and Windows are not
  supported here; the error message tells you where to go instead.

  When elevation is needed we try sudo first, then run0 on systemd with
  polkit, then doas or pfexec. CI runs only ever get passwordless
  elevation; an interactive terminal may be asked once. The default
  directory falls back to $HOME/.local/bin when it has to; a path you
  name yourself does not.

  One quirk worth knowing: RCLONE_VERSION is also read by rclone itself
  as its --version flag, so this installer unsets it whenever it runs
  rclone for its own version and completion checks. A value like 1.76.1
  or latest would otherwise make rclone refuse to start.

Exit status: 0 on success, 1 on error.
EOF
}

# is_true VALUE -- true for the usual truthy spellings
is_true() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    1 | true | yes | on) return 0 ;;
    *) return 1 ;;
  esac
}

# normalize_completions LIST -- deduplicate and validate completion shells
normalize_completions() {
  rclone_norm_list=''
  for rclone_norm_item in $(printf '%s' "$1" | tr ',' ' '); do
    case "${rclone_norm_item}" in
      all)
        rclone_norm_list="${rclone_norm_list} bash fish zsh powershell"
        ;;
      bash | fish | zsh | powershell)
        rclone_norm_list="${rclone_norm_list} ${rclone_norm_item}"
        ;;
      *)
        printf "unknown completion shell: '%s' (supported: bash, fish, zsh, powershell)\n" \
          "${rclone_norm_item}" >&2
        return 1
        ;;
    esac
  done
  # Deduplicate in pure shell: illumos/BSD awk implementations mishandle the
  # seen[$0]++ idiom, which silently emptied the completion list there.
  rclone_norm_result=''
  for rclone_norm_item in ${rclone_norm_list}; do
    case " ${rclone_norm_result} " in
      *" ${rclone_norm_item} "*) continue ;;
    esac
    rclone_norm_result="${rclone_norm_result} ${rclone_norm_item}"
  done
  printf '%s\n' "${rclone_norm_result# }"
}

# shells_file_contains SHELL -- true when /etc/shells lists a path whose
# basename is SHELL. Pure shell: BSD/Solaris grep(1) has no -E.
shells_file_contains() {
  while IFS= read -r _sfc_line || [ -n "${_sfc_line}" ]; do
    _sfc_trim=$(printf '%s' "${_sfc_line}" | tr -d ' \t')
    case "${_sfc_trim}" in
      \#*) continue ;;
      */"$1") return 0 ;;
    esac
  done < /etc/shells
  return 1
}

# completion_shell_available SHELL -- true when SHELL is installed. command -v
# covers the normal case. /etc/shells also catches login shells that are not on
# PATH, and PowerShell answers to "powershell", "powershell.exe", or "pwsh".
completion_shell_available() {
  case "$1" in
    powershell)
      command -v powershell >/dev/null 2>&1 \
        || command -v powershell.exe >/dev/null 2>&1 \
        || command -v pwsh >/dev/null 2>&1
      ;;
    bash | fish | zsh)
      command -v "$1" >/dev/null 2>&1 && return 0
      [ -r /etc/shells ] \
        && shells_file_contains "$1"
      ;;
    *)
      return 1
      ;;
  esac
}

# detect_completion_shells -- the supported shells installed on this system
detect_completion_shells() {
  rclone_detected=''
  for rclone_detect_shell in bash fish zsh powershell; do
    if completion_shell_available "${rclone_detect_shell}"; then
      rclone_detected="${rclone_detected} ${rclone_detect_shell}"
    fi
  done
  printf '%s' "${rclone_detected# }"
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
  rclone_url="$1"
  if [ "${GITHUB_PROXY_MODE}" = 'explicit' ]; then
    for rclone_base in ${GITHUB_PROXY_BASES}; do
      printf '%s/%s\n' "${rclone_base}" "${rclone_url}"
    done
    printf '%s\n' "${rclone_url}"
  elif [ "${GITHUB_PROXY_MODE}" = 'auto' ] && github_url_is_github "${rclone_url}"; then
    printf '%s\n' "${rclone_url}"
    for rclone_base in ${GITHUB_PROXY_BASES}; do
      printf '%s/%s\n' "${rclone_base}" "${rclone_url}"
    done
  else
    printf '%s\n' "${rclone_url}"
  fi
  # Final fallback for rclone release assets: downloads.rclone.org mirrors
  # every GitHub release at /<tag>/<asset>. It is a different host, so no
  # GitHub proxy ever wraps it.
  case "${rclone_url}" in
    "${RELEASE_BASE}/"*)
      rclone_tail="${rclone_url#${RELEASE_BASE}/}"
      printf '%s/%s\n' "${DOWNLOADS_BASE}" "${rclone_tail}"
      ;;
  esac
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
  rclone_one_url="$1"
  rclone_one_token="${2:-}"
  rclone_one_direct="$3"
  if command -v curl >/dev/null 2>&1; then
    if [ "${rclone_one_token}" = 'token' ] && [ "${rclone_one_direct}" -eq 1 ] && [ -n "${GITHUB_TOKEN}" ]; then
      curl -fsSL --retry 2 --connect-timeout 15 \
        -H "Authorization: Bearer ${GITHUB_TOKEN}" "${rclone_one_url}"
    else
      curl -fsSL --retry 2 --connect-timeout 15 "${rclone_one_url}"
    fi
    return
  fi
  if command -v wget >/dev/null 2>&1; then
    if [ "${rclone_one_token}" = 'token' ] && [ "${rclone_one_direct}" -eq 1 ] && [ -n "${GITHUB_TOKEN}" ]; then
      wget -q -t 2 -T 15 --header="Authorization: Bearer ${GITHUB_TOKEN}" \
        -O - "${rclone_one_url}"
    else
      wget -q -t 2 -T 15 -O - "${rclone_one_url}"
    fi
    return
  fi
  return 1
}

# http_get URL [token] -- print the response body; token only goes direct
http_get() {
  rclone_http_url="$1"
  rclone_http_token="${2:-}"
  rclone_http_candidates="$(github_api_candidates "${rclone_http_url}")"
  rclone_http_count="$(printf '%s\n' "${rclone_http_candidates}" | wc -l | tr -d ' ')"
  rclone_http_warned=0
  while IFS= read -r rclone_http_candidate; do
    [ -n "${rclone_http_candidate}" ] || continue
    rclone_http_direct=0
    [ "${rclone_http_candidate}" = "${rclone_http_url}" ] && rclone_http_direct=1
    if http_get_one "${rclone_http_candidate}" "${rclone_http_token}" "${rclone_http_direct}"; then
      return 0
    fi
    if [ "${rclone_http_direct}" -eq 1 ] && [ "${rclone_http_count}" -gt 1 ] && [ "${rclone_http_warned}" -eq 0 ]; then
      warn "the GitHub API request failed; trying the configured proxy."
      rclone_http_warned=1
    fi
  done <<EOF
${rclone_http_candidates}
EOF
  return 1
}

# resolve_latest REPO -- print the latest release tag (for example v0.170.1)
resolve_latest() {
  rclone_repo="$1"
  if command -v curl >/dev/null 2>&1; then
    rclone_redirect="https://github.com/${rclone_repo}/releases/latest"
    rclone_candidates="$(github_download_candidates "${rclone_redirect}")"
    while IFS= read -r rclone_candidate; do
      [ -n "${rclone_candidate}" ] || continue
      rclone_tag="$(curl -sIL -o /dev/null -w '%{url_effective}' \
        "${rclone_candidate}" 2>/dev/null \
        | sed -n 's#.*/tag/##p')"
      if [ -n "${rclone_tag}" ]; then
        github_download_active_set "${rclone_redirect}" "${rclone_candidate}"
        printf '%s\n' "${rclone_tag}"
        return 0
      fi
    done <<EOF
${rclone_candidates}
EOF
  fi
  warn "could not resolve 'latest' through the releases redirect; falling back to the GitHub API"
  rclone_json="$(http_get "https://api.github.com/repos/${rclone_repo}/releases/latest" token)" || return 1
  printf '%s\n' "${rclone_json}" | grep '"tag_name"' | head -n 1 | cut -d'"' -f4
}

# probe_url_once URL -- one probe; sets rclone_probe_status (curl only).
# It does not call rclone_probe_url, because probe_url keeps the original URL in
# that variable. A callee must not overwrite its caller's state.
probe_url_once() {
  rclone_probe_once_url="$1"
  rclone_probe_status=''
  if command -v curl >/dev/null 2>&1; then
    rclone_probe_attempt=1
    while [ "${rclone_probe_attempt}" -le 3 ]; do
      rclone_code="$(curl -sIL --retry 2 --retry-connrefused --connect-timeout 10 \
        -o /dev/null -w '%{http_code}' "${rclone_probe_once_url}" 2>/dev/null || true)"
      rclone_probe_status="${rclone_code}"
      case "${rclone_code}" in
        2?? | 3??) return 0 ;;
        404 | 410) return 1 ;;
      esac
      if [ "${rclone_probe_attempt}" -lt 3 ]; then
        sleep 2
      fi
      rclone_probe_attempt=$((rclone_probe_attempt + 1))
    done
    return 1
  fi
  if command -v wget >/dev/null 2>&1; then
    wget --spider -q --tries=2 --timeout=15 "${rclone_probe_once_url}" 2>/dev/null \
      && return 0
    return 1
  fi
  die "either curl or wget is required to probe Rclone release assets."
}

# probe_url URL -- succeeds when a candidate exists (final status 2xx/3xx).
# rclone_probe_status keeps the HTTP status of the last probe (curl only).
# A 404 or 410 on the direct URL means the asset is absent. A proxy 404 may
# only mean the proxy does not serve that path, so keep trying.
probe_url() {
  rclone_probe_target="$1"
  rclone_probe_status=''
  rclone_probe_list="$(github_download_candidates "${rclone_probe_target}")"
  while IFS= read -r rclone_probe_candidate; do
    [ -n "${rclone_probe_candidate}" ] || continue
    if probe_url_once "${rclone_probe_candidate}"; then
      github_download_active_set "${rclone_probe_target}" "${rclone_probe_candidate}"
      return 0
    fi
    if [ "${rclone_probe_candidate}" = "${rclone_probe_target}" ]; then
      case "${rclone_probe_status}" in
        404 | 410) return 1 ;;
      esac
    fi
  done <<EOF
${rclone_probe_list}
EOF
  return 1
}

# ---------------------------------------------------------------------------
# SHA-256 helpers
# ---------------------------------------------------------------------------

# --- BEGIN SHA-256 helpers (also extracted by the digest harness) ---

# sha256_of FILE -- the file's SHA-256 digest (bare lowercase hex)
sha256_of() {
  rclone_hash=''
  if command -v sha256sum >/dev/null 2>&1; then
    rclone_hash="$(sha256sum "$1" 2>/dev/null | awk '{print $1}')"
  elif command -v sha256 >/dev/null 2>&1; then
    # FreeBSD and OpenBSD ship "sha256 -q"; NetBSD's sha256 is cksum(1)-based
    # and prints "SHA256 (file) = <hex>" instead.
    rclone_hash="$(sha256 -q "$1" 2>/dev/null || true)"
    if [ -z "${rclone_hash}" ]; then
      rclone_hash="$(sha256 "$1" 2>/dev/null | awk 'END {print $NF}')"
    fi
  elif command -v shasum >/dev/null 2>&1; then
    rclone_hash="$(shasum -a 256 "$1" 2>/dev/null | awk '{print $1}')"
  elif command -v digest >/dev/null 2>&1 && digest -a sha256 "$1" >/dev/null 2>&1; then
    # Solaris/illumos ships digest(1); the hex digest is the last field.
    rclone_hash="$(digest -a sha256 "$1" 2>/dev/null | awk 'END {print $NF}')"
  elif command -v openssl >/dev/null 2>&1; then
    rclone_hash="$(openssl dgst -sha256 "$1" 2>/dev/null | sed 's/^.*= //')"
  else
    die "no SHA-256 tool found (sha256sum, sha256, shasum, digest, or openssl)."
  fi
  [ -n "${rclone_hash}" ] || die "could not compute the SHA-256 digest of $1."
  printf '%s\n' "${rclone_hash}"
}

# verify_sha256 EXPECTED FILE -- prints both digests, fails on mismatch
verify_sha256() {
  rclone_expected="$1"
  rclone_file="$2"
  rclone_actual="$(sha256_of "${rclone_file}")"
  printf 'Expected SHA256: %s\n' "${rclone_expected}" >&2
  printf 'Actual SHA256:   %s\n' "${rclone_actual}" >&2
  [ "${rclone_expected}" = "${rclone_actual}" ]
}

# release_asset_sha256 REPO TAG ASSET -- the SHA-256 digest that GitHub
# publishes for a release asset. Exit status: 0 = digest printed on stdout,
# 1 = no digest published for that release/asset, 2 = the API could not be
# queried.
release_asset_sha256() {
  rclone_repo="$1"
  rclone_tag="$2"
  rclone_asset="$3"
  rclone_url="https://api.github.com/repos/${rclone_repo}/releases/tags/${rclone_tag}"

  rclone_json="$(http_get "${rclone_url}" token 2>/dev/null)" || return 2

  # The API answers with pretty-printed JSON (one field per line), so a small
  # state machine is enough and jq is not needed. Asset objects start with a
  # lone "{" indented by four spaces; within an object the "name" field comes
  # before the "digest" field.
  printf '%s\n' "${rclone_json}" | awk -v want="${rclone_asset}" '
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
  Linux)                    GO_OS='linux' ;;
  Darwin)                   GO_OS='darwin' ;;
  FreeBSD)                  GO_OS='freebsd' ;;
  OpenBSD)                  GO_OS='openbsd' ;;
  NetBSD)                   GO_OS='netbsd' ;;
  DragonFly)
    die "Rclone publishes no DragonFly BSD binary; use the OS package manager (pkg install rclone) or build Rclone from source."
    ;;
  SunOS)                    GO_OS='solaris' ;;
  AIX)
    die "install-rclone.sh does not support AIX yet (rclone publishes aix-ppc64 builds from about v1.74.0). Download the archive manually from https://downloads.rclone.org/ or use the OS package manager."
    ;;
  MINGW* | MSYS* | CYGWIN*)
    die "install-rclone.sh does not support Windows. On Windows use the official Windows zip from https://rclone.org/download/ (see the rclone installation page for PowerShell instructions)."
    ;;
  *)
    die "unsupported operating system: $(uname -s) (supported: Linux, macOS, FreeBSD, OpenBSD, NetBSD, Solaris/illumos)"
    ;;
esac

# GitHub Actions reports the runner's native architecture in RUNNER_ARCH.
# Prefer it when it is set, matching install-hugo.sh.
GO_ARCH=''
case "${RUNNER_ARCH:-}" in
  X64)   GO_ARCH='amd64' ;;
  X86)   GO_ARCH='386' ;;
  ARM64) GO_ARCH='arm64' ;;
  ARM)   GO_ARCH='arm-v7' ;;
esac

if [ -z "${GO_ARCH}" ]; then
  case "$(uname -m)" in
    x86_64 | amd64)   GO_ARCH='amd64' ;;
    aarch64 | arm64)  GO_ARCH='arm64' ;;
    armv7* | armv6* | armv5* | arm*)
      case "$(uname -m)" in
        armv7*) GO_ARCH='arm-v7' ;;
        armv6*) GO_ARCH='arm-v6' ;;
        *)      GO_ARCH='arm' ;;
      esac
      ;;
    i386 | i486 | i586 | i686) GO_ARCH='386' ;;
    mips | mipsel | mips64 | mips64el) GO_ARCH='mips' ;;
    ppc64 | ppc64le | powerpc64) GO_ARCH='ppc64' ;;
    i86pc)            GO_ARCH='amd64' ;; # Solaris/illumos names x86 "i86pc"
    *)
      die "unsupported architecture: $(uname -m)"
      ;;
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
if is_termux; then
  die "Termux/Android is not supported by install-rclone.sh: the Linux binaries are glibc builds, not native Android builds. Install the native package instead: pkg install rclone"
fi

# Solaris/illumos assets are published for amd64 only.
if [ "${GO_OS}" = 'solaris' ] && [ "${GO_ARCH}" != 'amd64' ]; then
  die "Rclone publishes no solaris/${GO_ARCH} binary; only amd64 is available for Solaris/illumos. Use the OS package manager or build Rclone from source."
fi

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
may_prompt() {
  [ "${ELEVATE_MODE}" = 'never' ] && return 1
  [ "${GO_OS}" = 'windows' ] && return 1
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
  for rclone_elv_name in $(elevation_tool_names); do
    if [ -n "$(elevation_tool_path "${rclone_elv_name}" || true)" ]; then
      printf '%s\n' "${rclone_elv_name}"
    fi
  done
}

# elevation_tools_installed_list -- comma-separated form of the list above
elevation_tools_installed_list() {
  rclone_elv_installed=''
  for rclone_elv_name in $(elevation_tools_installed); do
    rclone_elv_installed="${rclone_elv_installed}${rclone_elv_installed:+, }${rclone_elv_name}"
  done
  printf '%s' "${rclone_elv_installed}"
}

# elevation_failure_detail -- explain a failed plan_elevation. A tool that is
# installed but needs authentication in a session that cannot prompt is a
# different problem from a tool that is missing, and the message says which.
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
  if [ "${GO_OS}" = 'windows' ] || [ "${TERMUX}" -eq 1 ]; then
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
  rclone_probe_cmd="$1"
  rclone_probe_name="$2"
  [ -n "${rclone_probe_cmd}" ] && [ -x "${rclone_probe_cmd}" ] || return 1
  case "${rclone_probe_name}" in
    sudo | doas)
      "${rclone_probe_cmd}" -n sh -c '[ "$(id -u)" = 0 ]' >/dev/null 2>&1
      ;;
    run0)
      "${rclone_probe_cmd}" --no-ask-password sh -c '[ "$(id -u)" = 0 ]' >/dev/null 2>&1
      ;;
    pfexec)
      "${rclone_probe_cmd}" sh -c '[ "$(id -u)" = 0 ]' >/dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

# select_passwordless_elevation -- use a tool that already has effective root
select_passwordless_elevation() {
  for rclone_elv_name in $(elevation_tool_names); do
    rclone_elv_cmd="$(elevation_tool_path "${rclone_elv_name}" || true)"
    [ -n "${rclone_elv_cmd}" ] || continue
    if privilege_root_probe "${rclone_elv_cmd}" "${rclone_elv_name}"; then
      ELEVATE_NAME="${rclone_elv_name}"
      ELEVATE_CMD="${rclone_elv_cmd}"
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
  [ "${GO_OS}" = 'windows' ] && return 1
  [ "${TERMUX}" -eq 1 ] && return 1
  if is_root_user; then
    return 1
  fi
  if select_passwordless_elevation; then
    return 0
  fi
  if may_prompt; then
    # The tool decides whether the user is allowed before it asks for a
    # password; the actual write below is the single prompt.
    for rclone_elv_name in $(elevation_tool_names); do
      rclone_elv_cmd="$(elevation_tool_path "${rclone_elv_name}" || true)"
      if [ -n "${rclone_elv_cmd}" ]; then
        ELEVATE_NAME="${rclone_elv_name}"
        ELEVATE_CMD="${rclone_elv_cmd}"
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
  rclone_rp_script="$1"
  shift
  if [ -z "${ELEVATE_CMD}" ]; then
    sh -c "${rclone_rp_script}" sh "$@"
    return
  fi
  case "${ELEVATE_NAME}" in
    sudo | doas)
      if [ "${ELEVATE_NONINTERACTIVE}" -eq 1 ]; then
        "${ELEVATE_CMD}" -n sh -c "${rclone_rp_script}" sh "$@"
      else
        "${ELEVATE_CMD}" sh -c "${rclone_rp_script}" sh "$@"
      fi
      ;;
    run0)
      if [ "${ELEVATE_NONINTERACTIVE}" -eq 1 ]; then
        "${ELEVATE_CMD}" --no-ask-password sh -c "${rclone_rp_script}" sh "$@"
      else
        "${ELEVATE_CMD}" sh -c "${rclone_rp_script}" sh "$@"
      fi
      ;;
    pfexec)
      "${ELEVATE_CMD}" sh -c "${rclone_rp_script}" sh "$@"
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
      RCLONE_VERSION="$2"
      VERSION_EXPLICIT=1
      shift 2
      ;;
    --version=*)
      RCLONE_VERSION="${1#*=}"
      VERSION_EXPLICIT=1
      shift
      ;;
    --install-dir)
      [ $# -ge 2 ] || die '--install-dir requires an argument'
      RCLONE_INSTALL_DIR="$2"
      INSTALL_DIR_EXPLICIT=1
      shift 2
      ;;
    --install-dir=*)
      RCLONE_INSTALL_DIR="${1#*=}"
      INSTALL_DIR_EXPLICIT=1
      shift
      ;;
    --no-elevate)    ELEVATE_MODE='never'; shift ;;
    --elevate)       ELEVATE_MODE='always'; shift ;;
    # Deprecated aliases (kept for compatibility; removed in a future major).
    --no-escalate)   ELEVATE_MODE='never'; shift ;;
    --escalate)      ELEVATE_MODE='always'; shift ;;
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
    --system)         SYSTEM_ONLY=1; shift ;;
    --user)           USER_ONLY=1; shift ;;
    -y | --yes)       ASSUME_YES=1; shift ;;
    --uninstall)      UNINSTALL=1; shift ;;
    --method)
      [ $# -ge 2 ] || die '--method requires an argument'
      RCLONE_METHOD="$2"
      shift 2
      ;;
    --method=*)
      RCLONE_METHOD="${1#*=}"
      shift
      ;;
    --beta)           BETA=1; shift ;;
    --verify)         RCLONE_VERIFY='1'; shift ;;
    --no-verify)      RCLONE_VERIFY='0'; shift ;;
    --force)          RCLONE_FORCE='1'; shift ;;
    --no-force)       RCLONE_FORCE='0'; shift ;;
    --dry-run)        DRY_RUN=1; shift ;;
    --print-env)      PRINT_ENV=1; shift ;;
    --print-path)     PRINT_PATH=1; shift ;;
    --man)            MANPAGES=1; MANPAGES_SET=1; shift ;;
    --no-man)         MANPAGES=0; MANPAGES_SET=1; shift ;;
    --mandb)          MANDB=1; MANDB_SET=1; shift ;;
    --no-mandb)       MANDB=0; MANDB_SET=1; shift ;;
    --completions)
      [ $# -ge 2 ] || die '--completions requires an argument'
      COMPLETIONS="$2"
      COMPLETIONS_SET=1
      COMPLETIONS_OFF=0
      shift 2
      ;;
    --completions=*)
      COMPLETIONS="${1#*=}"
      COMPLETIONS_SET=1
      COMPLETIONS_OFF=0
      shift
      ;;
    --no-completions)
      COMPLETIONS=''
      COMPLETIONS_SET=1
      COMPLETIONS_OFF=1
      shift
      ;;
    --share-dir)
      [ $# -ge 2 ] || die '--share-dir requires an argument'
      RCLONE_SHARE_DIR="$2"
      shift 2
      ;;
    --share-dir=*)
      RCLONE_SHARE_DIR="${1#*=}"
      shift
      ;;
    --quiet)          QUIET=1; shift ;;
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
      RCLONE_GITHUB_PROXY="$2"
      shift 2
      ;;
    --github-proxy=*)
      RCLONE_GITHUB_PROXY="${1#*=}"
      shift
      ;;
    --github-api-proxy)
      [ $# -ge 2 ] || die '--github-api-proxy requires an argument'
      RCLONE_GITHUB_API_PROXY="$2"
      shift 2
      ;;
    --github-api-proxy=*)
      RCLONE_GITHUB_API_PROXY="${1#*=}"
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
        RCLONE_VERSION="$1"
        VERSION_EXPLICIT=1
        POSITIONAL_SET=1
        shift
      done
      ;;
    -*)
      die "unknown option: $1 (try --help)"
      ;;
    *)
      [ "${POSITIONAL_SET}" -eq 1 ] && die "too many arguments: $1"
      RCLONE_VERSION="$1"
      VERSION_EXPLICIT=1
      POSITIONAL_SET=1
      shift
      ;;
  esac
done

resolve_github_download_proxy "${RCLONE_GITHUB_PROXY}"
resolve_github_api_proxy "${RCLONE_GITHUB_API_PROXY}"

case "$(printf '%s' "${ELEVATE_MODE}" | tr '[:upper:]' '[:lower:]')" in
  auto)   ELEVATE_MODE='auto' ;;
  never)  ELEVATE_MODE='never' ;;
  always) ELEVATE_MODE='always' ;;
  *) die "invalid RCLONE_ELEVATE value: '${ELEVATE_MODE}' (use auto, never, or always)" ;;
esac
case "$(printf '%s' "${ELEVATION_TOOL}" | tr '[:upper:]' '[:lower:]')" in
  '' | auto)       ELEVATION_TOOL='' ;;
  run0)            ELEVATION_TOOL='run0' ;;
  sudo)            ELEVATION_TOOL='sudo' ;;
  doas)            ELEVATION_TOOL='doas' ;;
  pfexec)          ELEVATION_TOOL='pfexec' ;;
  *) die "invalid RCLONE_ELEVATION_TOOL value: '${ELEVATION_TOOL}' (use auto, sudo, run0, doas, or pfexec)" ;;
esac
if [ "${SYSTEM_ONLY}" -eq 1 ]; then
  [ "${ELEVATE_MODE}" = 'never' ] \
    && die 'cannot combine --system with --no-elevate (or RCLONE_ELEVATE=never).'
  ELEVATE_MODE='always'
fi
if [ "${USER_ONLY}" -eq 1 ]; then
  [ "${SYSTEM_ONLY}" -eq 1 ] && die 'cannot combine --user with --system.'
  [ "${INSTALL_DIR_EXPLICIT}" -eq 1 ] \
    && die 'cannot combine --user with --install-dir (or RCLONE_INSTALL_DIR).'
  [ "${ELEVATE_MODE}" = 'always' ] \
    && die 'cannot combine --user with --elevate (or RCLONE_ELEVATE=always).'
  ELEVATE_MODE='never'
fi
if [ -n "${ELEVATION_TOOL}" ] && [ "${ELEVATE_MODE}" = 'never' ]; then
  die 'cannot combine --elevation-tool with --no-elevate or --user (or RCLONE_ELEVATE=never).'
fi
validate_elevation_tool

case "$(printf '%s' "${RCLONE_METHOD}" | tr '[:upper:]' '[:lower:]')" in
  '' | auto | binary) RCLONE_METHOD='binary' ;;
  deb | rpm | pkg)
    die "method '${RCLONE_METHOD}' is not supported by install-rclone.sh yet; only the official zip (binary) is installed. Use --method binary."
    ;;
  *) die "invalid method '${RCLONE_METHOD}' (use binary)" ;;
esac

is_true "${RCLONE_BETA}" && BETA=1
if [ "${BETA}" -eq 1 ] && [ "${VERSION_EXPLICIT}" -eq 1 ] \
  && [ -n "${RCLONE_VERSION}" ] && [ "${RCLONE_VERSION}" != 'latest' ]; then
  die 'cannot combine --beta with a pinned version: the beta channel is a rolling latest build with no pinned versions.'
fi

if [ "${UNINSTALL}" -eq 1 ]; then
  [ "${PRINT_ENV}" -eq 1 ] && die 'cannot combine --uninstall with --print-env.'
  [ "${PRINT_PATH}" -eq 1 ] && die 'cannot combine --uninstall with --print-path.'
  [ "${POSITIONAL_SET}" -eq 1 ] \
    && die 'version arguments are not valid with --uninstall.'
fi

if [ "${MANPAGES_SET}" -eq 0 ]; then
  if is_true "${RCLONE_MANPAGES}" \
    || [ "$(printf '%s' "${RCLONE_MANPAGES}" | tr '[:upper:]' '[:lower:]')" = 'auto' ]; then
    MANPAGES=1
  else
    MANPAGES=0
  fi
fi
if [ "${MANDB_SET}" -eq 0 ] && is_true "${RCLONE_MANDB}"; then
  MANDB=1
fi
if [ "${COMPLETIONS_SET}" -eq 0 ]; then
  COMPLETIONS="${RCLONE_COMPLETIONS}"
fi
if [ "${UNINSTALL}" -eq 1 ]; then
  case "$(printf '%s' "${COMPLETIONS}" | tr '[:upper:]' '[:lower:]')" in
    '' | auto) COMPLETIONS='all' ;;
  esac
fi
if [ "${COMPLETIONS_OFF}" -eq 0 ]; then
  case "$(printf '%s' "${COMPLETIONS}" | tr '[:upper:]' '[:lower:]')" in
    '' | auto)
      COMPLETIONS="$(detect_completion_shells)"
      if [ -z "${COMPLETIONS}" ]; then
        note "no supported shells found on this system; skipping completions."
      fi
      ;;
    none | off | false | 0)
      COMPLETIONS=''
      ;;
    *)
      rclone_norm_result="$(normalize_completions "${COMPLETIONS}")" \
        || die "invalid --completions value: '${COMPLETIONS}'"
      COMPLETIONS="${rclone_norm_result}"
      ;;
  esac
fi
if [ -n "${RCLONE_SHARE_DIR}" ]; then
  # shellcheck disable=SC2088 # '~/.local/share' is literal user input
  case "${RCLONE_SHARE_DIR}" in
    '~/.local/share') RCLONE_SHARE_DIR="${HOME:-}/.local/share" ;;
  esac
fi

VERIFY=0
is_true "${RCLONE_VERIFY}" && VERIFY=1
FORCE=0
is_true "${RCLONE_FORCE}" && FORCE=1
if [ "${ASSUME_YES}" -ne 1 ]; then
  is_true "${RCLONE_YES}" && ASSUME_YES=1
fi

# ---------------------------------------------------------------------------
# Asset candidate rules
#
# Rclone has used one naming scheme since the first GitHub release (v0.96):
# rclone-v<tag>-<os>-<arch>.zip on both GitHub and downloads.rclone.org.
# Only the available architectures vary by OS and era, so candidates are a
# short ordered list per (os, arch) that is probed in order.
# --- BEGIN asset candidate rules (also extracted by the probe harness) ---
# ---------------------------------------------------------------------------

# asset_os_name -- the OS token used in rclone asset names
asset_os_name() {
  case "${GO_OS}" in
    darwin) printf '%s' 'osx' ;;
    *)      printf '%s' "${GO_OS}" ;;
  esac
}

# asset_arch_candidates OS ARCH -- arch tokens to try, best first
asset_arch_candidates() {
  case "$1:$2" in
    linux:amd64)   printf '%s\n' amd64 ;;
    linux:386)     printf '%s\n' 386 ;;
    linux:arm64)   printf '%s\n' arm64 ;;
    linux:arm-v7)  printf '%s\n' arm-v7 arm ;;
    linux:arm-v6)  printf '%s\n' arm-v6 arm ;;
    linux:arm)     printf '%s\n' arm ;;
    linux:mips)    printf '%s\n' mipsle mips ;;
    osx:arm64)     printf '%s\n' arm64 amd64 ;;
    osx:amd64)     printf '%s\n' amd64 ;;
    osx:386)       printf '%s\n' 386 ;;
    freebsd:amd64) printf '%s\n' amd64 ;;
    freebsd:386)   printf '%s\n' 386 ;;
    freebsd:arm-v7) printf '%s\n' arm-v7 arm ;;
    freebsd:arm-v6) printf '%s\n' arm-v6 arm ;;
    freebsd:arm)   printf '%s\n' arm ;;
    netbsd:amd64)  printf '%s\n' amd64 ;;
    netbsd:386)    printf '%s\n' 386 ;;
    netbsd:arm-v7) printf '%s\n' arm-v7 arm ;;
    netbsd:arm-v6) printf '%s\n' arm-v6 arm ;;
    netbsd:arm)    printf '%s\n' arm ;;
    openbsd:amd64) printf '%s\n' amd64 ;;
    openbsd:386)   printf '%s\n' 386 ;;
    solaris:amd64) printf '%s\n' amd64 ;;
    *)             return 0 ;;
  esac
}

# asset_names OS ARCH VERSION -- candidate zip names in probe order
asset_names() {
  for rclone_aarch in $(asset_arch_candidates "$1" "$2"); do
    printf '%s\n' "rclone-v$3-$1-${rclone_aarch}.zip"
  done
}

# --- END asset candidate rules ---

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
  rclone_url="$1"
  rclone_name="$2"
  rclone_candidates="$(github_download_candidates_ordered "${rclone_url}")"
  rclone_proxy_warned=0
  rclone_previous_candidate=''
  while IFS= read -r rclone_candidate; do
    [ -n "${rclone_candidate}" ] || continue
    if [ "${rclone_proxy_warned}" -eq 0 ] \
      && [ "${GITHUB_PROXY_MODE}" = 'auto' ] \
      && [ "${rclone_previous_candidate}" = "${rclone_url}" ]; then
      case "${rclone_candidate}" in
        *"/${rclone_url}")
          rclone_proxy_base="${rclone_candidate%/${rclone_url}}"
          warn "direct GitHub download failed; retrying through ${rclone_proxy_base}."
          rclone_proxy_warned=1
          ;;
      esac
    fi
    rclone_attempt=1
    while [ "${rclone_attempt}" -le 2 ]; do
      # The argument list is intentionally word-split, matching the composite
      # action's downloader-args contract.
      # shellcheck disable=SC2086
      if ${DOWNLOADER_CMD} ${DOWNLOADER_ARGS} "${rclone_candidate}"; then
        if [ -s "${rclone_name}" ]; then
          github_download_active_set "${rclone_url}" "${rclone_candidate}"
          return 0
        fi
      fi
      warn "download attempt ${rclone_attempt} failed for ${rclone_name}."
      rm -f "${rclone_name}" 2>/dev/null || true
      rclone_attempt=$((rclone_attempt + 1))
    done
    rclone_previous_candidate="${rclone_candidate}"
  done <<EOF
${rclone_candidates}
EOF
  return 1
}

# ---------------------------------------------------------------------------
# Filesystem helpers
# ---------------------------------------------------------------------------

# can_install_to DIR -- true when DIR can be created and written to without
# elevated privileges. A successful mkdir proves little: it also succeeds for
# an existing directory that is not writable, so probe with a real file write.
can_install_to() {
  rclone_dir="$1"
  rclone_probe="${rclone_dir}/.install-dir-test.$$"
  mkdir -p "${rclone_dir}" 2>/dev/null || return 1
  if ( : > "${rclone_probe}" ) 2>/dev/null; then
    rm -f "${rclone_probe}" 2>/dev/null || true
    return 0
  fi
  return 1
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

# default_install_dir KIND -- set INSTALL_DIR and the planned elevation tool
default_install_dir() {
  # The KIND argument is kept for symmetry with install-hugo.sh; rclone is
  # zip-only, so it does not change the directory choices.
  ELEVATE_NAME=''
  ELEVATE_CMD=''
  ELEVATE_NONINTERACTIVE=0

  if [ "${USER_ONLY}" -eq 1 ]; then
    [ -n "${HOME:-}" ] || die '--user requires HOME; use --install-dir.'
    INSTALL_DIR="${HOME}/.local/bin"
    return 0
  fi

  if [ -n "${RCLONE_INSTALL_DIR}" ]; then
    # shellcheck disable=SC2088 # '~/.local/bin' is literal user input
    case "${RCLONE_INSTALL_DIR}" in
      '~/.local/bin') INSTALL_DIR="${HOME}/.local/bin" ;;
      *) INSTALL_DIR="${RCLONE_INSTALL_DIR}" ;;
    esac
    if ! can_install_to "${INSTALL_DIR}" && ! plan_elevation; then
      die "cannot write to ${INSTALL_DIR} (explicit --install-dir): $(elevation_failure_detail)."
    fi
    return 0
  fi

  # Solaris/illumos: /usr/local is not part of the distribution, so use it
  # only when it already exists. /opt/local is the conventional prefix.
  if [ "${GO_OS}" = 'solaris' ]; then
    if [ -d '/usr/local' ] && try_system_dir '/usr/local/bin'; then
      return 0
    fi
    if [ -d '/opt/local' ] && try_system_dir '/opt/local/bin'; then
      return 0
    fi
  elif try_system_dir '/usr/local/bin'; then
    return 0
  fi

  if [ "${ELEVATE_MODE}" = 'always' ] || [ -n "${ELEVATION_TOOL}" ]; then
    die "cannot install into a system directory: $(elevation_failure_detail)."
  fi
  [ -n "${HOME:-}" ] || die "HOME is not set; use --install-dir."
  INSTALL_DIR="${HOME}/.local/bin"
}

# detect_kind FILE -- gzip | zip | pkg | raw
read_magic() {
  dd if="$1" bs=1 count=4 2>/dev/null | od -An -tx1 | tr -d ' \t\r\n' | tr '[:upper:]' '[:lower:]'
}
detect_kind() {
  case "$(read_magic "$1")" in
    1f8b*)    printf '%s\n' 'gzip' ;;
    504b*)    printf '%s\n' 'zip' ;;
    78617221) printf '%s\n' 'pkg' ;;
    *)        printf '%s\n' 'raw' ;;
  esac
}

# install_file SRC DEST -- copy the binary, using one privileged write when a
# tool was planned. Failure is returned so a default directory can fall back to
# $HOME/.local/bin.
install_file() {
  rclone_src="$1"
  rclone_dest="$2"
  rclone_dest_dir="$(dirname "${rclone_dest}")"
  if mkdir -p "${rclone_dest_dir}" 2>/dev/null \
    && cp "${rclone_src}" "${rclone_dest}" 2>/dev/null; then
    chmod +x "${rclone_dest}" 2>/dev/null || true
    return 0
  fi
  if [ -z "${ELEVATE_CMD}" ]; then
    return 1
  fi

  # One privileged shell performs the whole write, so the elevation tool
  # prompts at most once. The temporary file sits beside the destination,
  # making mv atomic.
  run_privileged '
    set -e
    umask 022
    dir=$1
    src=$2
    dest=$3
    mkdir -p "$dir"
    tmp="$dest.tmp.$$"
    trap "rm -f \"$tmp\"" EXIT HUP INT TERM
    cp "$src" "$tmp"
    chmod 755 "$tmp"
    mv -f "$tmp" "$dest"
    trap - EXIT HUP INT TERM
  ' "${rclone_dest_dir}" "${rclone_src}" "${rclone_dest}"
}

# install_binary SRC -- install to RCLONE_BIN_PATH, falling back to the user
# directory when a default system directory cannot be written. When the binary
# and the extras both need elevation, one privileged shell writes both: run0
# authorizes every invocation separately, unlike sudo's timestamp cache.
install_binary() {
  rclone_bin_src="$1"
  rclone_bin_prepared=0
  if [ -n "${ELEVATE_CMD}" ] && extras_requested; then
    EXTRAS_BIN="${rclone_bin_src}"
    EXTRAS_DONE=1
    # A raw download may not carry the executable bit; generation only needs
    # to run the staged copy, not replace it.
    [ -x "${rclone_bin_src}" ] || chmod +x "${rclone_bin_src}" 2>/dev/null || true
    if prepare_extras; then
      rclone_bin_prepared=1
    fi
  fi

  rclone_bin_combined=0
  if [ "${rclone_bin_prepared}" -eq 1 ] && [ -n "${ELEVATE_CMD}" ] \
    && ! can_install_to "${INSTALL_DIR}" \
    && ! can_install_to "${SHARE_DIR}"; then
    rclone_bin_combined=1
    note "${SHARE_DIR} is not writable; installing with ${ELEVATE_NAME} (you may be asked for a password once)."
    rclone_bin_rc=0
    commit_binary_and_extras "${rclone_bin_src}" "${EXTRAS_MANIFEST}" || rclone_bin_rc=$?
    case "${rclone_bin_rc}" in
      0)
        EXTRAS_INSTALLED=1
        report_extras
        return 0
        ;;
      3)
        # The binary landed, but at least one extra did not. Only the extras
        # fall back to the user directory; the binary stays where it is.
        commit_extras_prepared 1 || true
        report_extras
        return 0
        ;;
    esac
    # Any other status means the privileged shell did not write the binary.
    # Do not retry the elevation: a second run0 invocation would prompt again.
  fi

  if [ "${rclone_bin_combined}" -eq 0 ] \
    && install_file "${rclone_bin_src}" "${RCLONE_BIN_PATH}"; then
    if [ "${rclone_bin_prepared}" -eq 1 ]; then
      retarget_extras || true
      commit_extras_prepared 0 || true
      report_extras
    fi
    return 0
  fi
  if [ "${INSTALL_DIR_EXPLICIT}" -eq 1 ] || [ "${ELEVATE_MODE}" = 'always' ]; then
    die "cannot write to ${INSTALL_DIR}; choose a writable directory, run as root, or allow $(elevation_tool_list)."
  fi
  [ -n "${HOME:-}" ] || die "cannot write to ${INSTALL_DIR} and HOME is not set."
  rclone_user_dir="${HOME}/.local/bin"
  if [ "${INSTALL_DIR}" = "${rclone_user_dir}" ]; then
    die "cannot write to ${INSTALL_DIR}."
  fi
  warn "could not install into ${INSTALL_DIR}${ELEVATE_NAME:+ with ${ELEVATE_NAME}}; falling back to ${rclone_user_dir}."
  INSTALL_DIR="${rclone_user_dir}"
  RCLONE_BIN_PATH="${INSTALL_DIR}/${BIN_NAME}"
  ELEVATE_NAME=''
  ELEVATE_CMD=''
  ELEVATE_NONINTERACTIVE=0
  install_file "${rclone_bin_src}" "${RCLONE_BIN_PATH}" \
    || die "cannot write to ${RCLONE_BIN_PATH}."
  if [ "${rclone_bin_prepared}" -eq 1 ]; then
    retarget_extras || true
    commit_extras_prepared 0 || true
    report_extras
  fi
}

# ---------------------------------------------------------------------------
# Optional manpages and shell completions
# ---------------------------------------------------------------------------

# resolve_share_dir -- the "share" directory for manpages and completions.
# It follows the binary: when the binary went into a system prefix through
# run0/sudo/doas/pfexec, the prefix's share directory is chosen as well and
# the extras reuse that elevation.
resolve_share_dir() {
  if [ -n "${RCLONE_SHARE_DIR}" ]; then
    printf '%s' "${RCLONE_SHARE_DIR}"
    return 0
  fi
  case "${INSTALL_DIR}" in
    */bin)
      rclone_share_prefix="${INSTALL_DIR%/bin}"
      if [ -n "${rclone_share_prefix}" ]; then
        if [ "${DRY_RUN}" -eq 1 ] \
          || [ -n "${ELEVATE_CMD}" ] \
          || can_install_to "${rclone_share_prefix}/share"; then
          printf '%s' "${rclone_share_prefix}/share"
          return 0
        fi
      fi
      ;;
  esac
  if [ -n "${HOME:-}" ]; then
    printf '%s' "${HOME}/.local/share"
    return 0
  fi
  return 1
}

# install_data_file SRC DEST -- copy a manpage or completion with mode 644
install_data_file() {
  rclone_data_src="$1"
  rclone_data_dest="$2"
  rclone_data_parent="$(dirname "${rclone_data_dest}")"
  if mkdir -p "${rclone_data_parent}" 2>/dev/null \
    && cp "${rclone_data_src}" "${rclone_data_dest}" 2>/dev/null; then
    chmod 644 "${rclone_data_dest}" 2>/dev/null || true
    return 0
  fi
  return 1
}

# generate_manpages -- stage the bundled rclone.1 manpage (gzipped when gzip
# is available) under $EXTRAS_MAN_TMP/pages. Rclone has no gen-man command;
# every release zip ships rclone.1 beside the binary, which the caller
# records in MANPAGE_SRC. Nothing is written outside the temporary directory.
generate_manpages() {
  EXTRAS_MAN_COUNT=0
  MANPAGE_BASENAME=''
  if [ -z "${MANPAGE_SRC:-}" ] || [ ! -f "${MANPAGE_SRC}" ]; then
    warn "no bundled rclone.1 manpage was found in the release archive; skipping the manpage."
    return 1
  fi
  rclone_man_pages="${EXTRAS_MAN_TMP}/pages"
  mkdir -p "${rclone_man_pages}" 2>/dev/null || {
    warn "could not create a temporary directory for the manpage; skipping."
    return 1
  }
  if command -v gzip >/dev/null 2>&1; then
    if ! gzip -9 -c "${MANPAGE_SRC}" >"${rclone_man_pages}/rclone.1.gz"; then
      warn "could not gzip the bundled manpage; skipping the manpage."
      return 1
    fi
    MANPAGE_BASENAME='rclone.1.gz'
  else
    if ! cp "${MANPAGE_SRC}" "${rclone_man_pages}/rclone.1"; then
      warn "could not stage the bundled manpage; skipping the manpage."
      return 1
    fi
    MANPAGE_BASENAME='rclone.1'
  fi
  EXTRAS_MAN_COUNT=1
  return 0
}

# completion_relpath SHELL -- the completion path relative to SHARE_DIR. The
# user-local fish target is absolute because fish reads it from $HOME/.config.
completion_relpath() {
  case "$1" in
    bash)
      printf '%s' 'bash-completion/completions/rclone'
      ;;
    zsh)
      if [ -n "${HOME:-}" ] && [ "${SHARE_DIR}" = "${HOME}/.local/share" ]; then
        printf '%s' 'zsh/completions/_rclone'
      else
        printf '%s' 'zsh/site-functions/_rclone'
      fi
      ;;
    fish)
      if [ -n "${HOME:-}" ] && [ "${SHARE_DIR}" = "${HOME}/.local/share" ]; then
        printf '%s' "${HOME}/.config/fish/completions/rclone.fish"
      else
        printf '%s' 'fish/vendor_completions.d/rclone.fish'
      fi
      ;;
    powershell)
      printf '%s' 'powershell/completions/rclone.ps1'
      ;;
  esac
}

# completion_target SHELL -- the absolute file that receives the completion
completion_target() {
  rclone_ct_rel="$(completion_relpath "$1")"
  case "${rclone_ct_rel}" in
    /*) printf '%s' "${rclone_ct_rel}" ;;
    *) printf '%s' "${SHARE_DIR}/${rclone_ct_rel}" ;;
  esac
}

# Rclone reads RCLONE_VERSION itself as its --version flag and rejects
# values like "1.76.1", so every rclone invocation below unsets it first.
# generate_completions -- write each requested completion under
# $EXTRAS_COMP_TMP and record the shells that produced usable output.
# rclone writes bash/fish/zsh completions to a file argument (or stdout
# with "-"); PowerShell always prints to stdout.
generate_completions() {
  EXTRAS_COMP_SHELLS=''
  rclone_comp_fail=0
  for rclone_comp_shell in ${COMPLETIONS}; do
    rclone_comp_out="${EXTRAS_COMP_TMP}/${rclone_comp_shell}"
    if [ "${rclone_comp_shell}" = 'powershell' ]; then
      if ! (unset RCLONE_VERSION; exec "${EXTRAS_BIN}" completion powershell) >"${rclone_comp_out}" 2>"${rclone_comp_out}.log"; then
        warn "Rclone v${RESOLVED_VERSION} could not generate ${rclone_comp_shell} completions; skipping."
        rclone_comp_fail=1
        continue
      fi
    else
      if ! (unset RCLONE_VERSION; exec "${EXTRAS_BIN}" completion "${rclone_comp_shell}" "${rclone_comp_out}") 2>"${rclone_comp_out}.log"; then
        warn "Rclone v${RESOLVED_VERSION} could not generate ${rclone_comp_shell} completions; skipping."
        rclone_comp_fail=1
        continue
      fi
    fi
    if [ ! -s "${rclone_comp_out}" ]; then
      warn "Rclone produced an empty ${rclone_comp_shell} completion; skipping."
      rclone_comp_fail=1
      continue
    fi
    EXTRAS_COMP_SHELLS="${EXTRAS_COMP_SHELLS} ${rclone_comp_shell}"
  done
  return "${rclone_comp_fail}"
}

# build_extras_manifest FILE -- write alternating destination/source lines for
# every generated extra. Each destination is resolved against SHARE_DIR at the
# time of the call, so a fallback directory produces a fresh manifest.
build_extras_manifest() {
  rclone_bem_file="$1"
  : >"${rclone_bem_file}" || return 1
  if [ "${EXTRAS_MAN_COUNT:-0}" -gt 0 ] && [ -n "${MANPAGE_BASENAME:-}" ]; then
    printf '%s\n%s\n' \
      "${SHARE_DIR}/man/man1/${MANPAGE_BASENAME}" "${EXTRAS_MAN_TMP}/pages/${MANPAGE_BASENAME}" \
      >>"${rclone_bem_file}" || return 1
  fi
  for rclone_bem_shell in ${EXTRAS_COMP_SHELLS:-}; do
    printf '%s\n%s\n' \
      "$(completion_target "${rclone_bem_shell}")" \
      "${EXTRAS_COMP_TMP}/${rclone_bem_shell}" >>"${rclone_bem_file}" || return 1
  done
  return 0
}

# commit_extras_direct MANIFEST -- install each file as the current user
commit_extras_direct() {
  rclone_ced_file="$1"
  rclone_ced_fail=0
  while IFS= read -r rclone_ced_dest && IFS= read -r rclone_ced_src; do
    if ! install_data_file "${rclone_ced_src}" "${rclone_ced_dest}"; then
      warn "could not write ${rclone_ced_dest}."
      rclone_ced_fail=1
    fi
  done <"${rclone_ced_file}"
  return "${rclone_ced_fail}"
}

# commit_extras_privileged MANIFEST -- install every extra in one privileged
# shell so the elevation tool prompts at most once. Destinations are passed as
# positional arguments, never interpolated into the snippet.
commit_extras_privileged() {
  rclone_cep_file="$1"
  set --
  while IFS= read -r rclone_cep_dest && IFS= read -r rclone_cep_src; do
    set -- "$@" "${rclone_cep_dest}" "${rclone_cep_src}"
  done <"${rclone_cep_file}"
  [ "$#" -gt 0 ] || return 0
  run_privileged '
    set -e
    umask 022
    while [ "$#" -ge 2 ]; do
      dest=$1
      src=$2
      shift 2
      mkdir -p "$(dirname "$dest")"
      tmp="$dest.tmp.$$"
      trap "rm -f \"$tmp\"" EXIT HUP INT TERM
      cp "$src" "$tmp"
      chmod 644 "$tmp"
      mv -f "$tmp" "$dest"
      trap - EXIT HUP INT TERM
    done
  ' "$@"
}

# commit_binary_and_extras SRC MANIFEST -- write the binary and every prepared
# extra in one privileged shell. Exits 0 when both succeeded, 3 when the binary
# was written but at least one extra failed, and non-zero otherwise.
commit_binary_and_extras() {
  rclone_cbe_src="$1"
  rclone_cbe_manifest="$2"
  set --
  while IFS= read -r rclone_cbe_dest && IFS= read -r rclone_cbe_pair_src; do
    set -- "$@" "${rclone_cbe_dest}" "${rclone_cbe_pair_src}"
  done <"${rclone_cbe_manifest}"
  run_privileged '
    set -e
    umask 022
    bin_src=$1
    bin_dest=$2
    shift 2
    mkdir -p "$(dirname "$bin_dest")" || exit 2
    tmp="$bin_dest.tmp.$$"
    trap "rm -f \"$tmp\"" EXIT HUP INT TERM
    cp "$bin_src" "$tmp" || exit 2
    chmod 755 "$tmp" || exit 2
    mv -f "$tmp" "$bin_dest" || exit 2
    trap - EXIT HUP INT TERM
    failed=0
    while [ "$#" -ge 2 ]; do
      dest=$1
      src=$2
      shift 2
      tmp="$dest.tmp.$$"
      if mkdir -p "$(dirname "$dest")" 2>/dev/null &&
        cp "$src" "$tmp" 2>/dev/null &&
        chmod 644 "$tmp" 2>/dev/null &&
        mv -f "$tmp" "$dest" 2>/dev/null; then
        :
      else
        rm -f "$tmp" 2>/dev/null || true
        failed=1
      fi
    done
    [ "$failed" -eq 0 ] || exit 3
  ' "${rclone_cbe_src}" "${RCLONE_BIN_PATH}" "$@"
}

# extras_requested -- true when manpages or completions were requested
extras_requested() {
  [ "${MANPAGES}" -eq 1 ] || [ -n "${COMPLETIONS}" ]
}

# prepare_extras -- resolve the share directory, generate the requested extras
# with $EXTRAS_BIN, and build a manifest of destination/source pairs. Returns 0
# when there is something to write; EXTRAS_MANIFEST then names the manifest.
prepare_extras() {
  COMPLETIONS_INSTALLED=''
  EXTRAS_MAN_COUNT=0
  EXTRAS_COMP_SHELLS=''
  EXTRAS_MANIFEST=''
  EXTRAS_INSTALLED=0
  rclone_share_writable=0
  extras_requested || return 1

  EXTRAS_TMP="$(mktemp -d 2>/dev/null || mktemp -d -t rclone-extras.XXXXXX 2>/dev/null || true)"
  if [ -z "${EXTRAS_TMP}" ]; then
    warn "could not create a temporary directory for the extras; skipping manpages and completions."
    return 1
  fi
  EXTRAS_MAN_TMP="${EXTRAS_TMP}/man"
  EXTRAS_COMP_TMP="${EXTRAS_TMP}/completions"
  mkdir -p "${EXTRAS_MAN_TMP}" "${EXTRAS_COMP_TMP}" 2>/dev/null || true

  SHARE_DIR="$(resolve_share_dir)" || {
    warn "could not determine a share directory; skipping manpages and completions."
    rm -rf "${EXTRAS_TMP}"
    EXTRAS_TMP=''
    return 1
  }
  rclone_share_explicit=0
  [ -n "${RCLONE_SHARE_DIR}" ] && rclone_share_explicit=1
  rclone_share_system="${SHARE_DIR}"
  rclone_share_tool="${ELEVATE_NAME}"

  if [ "${MANPAGES}" -eq 1 ]; then
    generate_manpages || true
  fi
  if [ -n "${COMPLETIONS}" ]; then
    generate_completions || true
  fi
  if [ "${EXTRAS_MAN_COUNT}" -eq 0 ] && [ -z "${EXTRAS_COMP_SHELLS}" ]; then
    rm -rf "${EXTRAS_TMP}"
    EXTRAS_TMP=''
    return 1
  fi

  EXTRAS_MANIFEST="${EXTRAS_TMP}/manifest"
  build_extras_manifest "${EXTRAS_MANIFEST}" || {
    rm -rf "${EXTRAS_TMP}"
    EXTRAS_TMP=''
    EXTRAS_MANIFEST=''
    return 1
  }
  return 0
}

# retarget_extras -- recompute SHARE_DIR and rebuild the manifest after the
# binary landed somewhere else (for example, the user-directory fallback).
retarget_extras() {
  [ -n "${EXTRAS_MANIFEST}" ] || return 1
  SHARE_DIR="$(resolve_share_dir)" || return 1
  rclone_share_system="${SHARE_DIR}"
  rclone_share_tool="${ELEVATE_NAME}"
  build_extras_manifest "${EXTRAS_MANIFEST}"
}

# commit_extras_prepared PRIVILEGED_TRIED -- write the prepared manifest,
# elevating when the share directory is not writable. PRIVILEGED_TRIED=1 means
# the caller already tried a privileged write that failed, so only the
# user-directory fallback remains.
commit_extras_prepared() {
  rclone_cep_tried="${1:-0}"
  [ -n "${EXTRAS_MANIFEST}" ] || return 0
  rclone_share_writable=0
  if can_install_to "${SHARE_DIR}"; then
    rclone_share_writable=1
  fi
  if [ "${rclone_share_writable}" -eq 1 ]; then
    if commit_extras_direct "${EXTRAS_MANIFEST}"; then
      EXTRAS_INSTALLED=1
    fi
  elif [ "${rclone_cep_tried}" -eq 0 ] && [ -n "${ELEVATE_CMD}" ]; then
    note "${SHARE_DIR} is not writable; installing with ${ELEVATE_NAME} (you may be asked for a password once)."
    if commit_extras_privileged "${EXTRAS_MANIFEST}"; then
      EXTRAS_INSTALLED=1
    fi
  fi

  # A default share directory follows the binary back to the user when the
  # privileged extras write fails. An explicit --share-dir, --elevate, or
  # --system never falls back.
  if [ "${EXTRAS_INSTALLED}" -eq 0 ] && [ "${rclone_share_explicit:-0}" -eq 0 ] \
    && [ "${ELEVATE_MODE}" != 'always' ] && [ "${SYSTEM_ONLY}" -ne 1 ] \
    && [ -n "${HOME:-}" ]; then
    rclone_share_user="${HOME}/.local/share"
    if [ "${SHARE_DIR}" != "${rclone_share_user}" ] \
      && can_install_to "${rclone_share_user}" \
      && SHARE_DIR="${rclone_share_user}" \
      && build_extras_manifest "${EXTRAS_MANIFEST}" \
      && commit_extras_direct "${EXTRAS_MANIFEST}"; then
      EXTRAS_INSTALLED=1
      warn "could not install extras into ${rclone_share_system}${rclone_share_tool:+ with ${rclone_share_tool}}; using ${rclone_share_user} instead."
    fi
  fi
  if [ "${EXTRAS_INSTALLED}" -eq 0 ] && [ -n "${rclone_share_system:-}" ] \
    && [ "${SHARE_DIR}" != "${rclone_share_system}" ]; then
    SHARE_DIR="${rclone_share_system}"
  fi
  [ "${EXTRAS_INSTALLED}" -eq 1 ]
}

# report_extras -- print the installed extras and remove the temporary
# directory. Failures are reported, never fatal.
report_extras() {
  if [ "${EXTRAS_INSTALLED}" -ne 1 ]; then
    if [ "${rclone_share_writable:-0}" -eq 0 ]; then
      if [ "${MANPAGES}" -eq 1 ] && [ "${EXTRAS_MAN_COUNT:-0}" -gt 0 ]; then
        warn "cannot write to ${SHARE_DIR}; skipping manpages."
      fi
      if [ -n "${EXTRAS_COMP_SHELLS:-}" ]; then
        warn "could not write ${SHARE_DIR}; skipping completions."
      fi
    fi
    if [ -n "${EXTRAS_TMP:-}" ]; then
      rm -rf "${EXTRAS_TMP}"
      EXTRAS_TMP=''
    fi
    return 0
  fi

  if [ "${MANPAGES}" -eq 1 ] && [ "${EXTRAS_MAN_COUNT:-0}" -gt 0 ]; then
    note "installed ${EXTRAS_MAN_COUNT} manpage(s) in ${SHARE_DIR}/man/man1."
    if [ -n "${HOME:-}" ]; then
      case "${SHARE_DIR}" in
        "${HOME}"/*)
          note "to use the manpages, add ${SHARE_DIR}/man to MANPATH, for example:"
          note "  MANPATH=\"\$(manpath -g):${SHARE_DIR}/man\" && export MANPATH"
          ;;
      esac
    fi
  fi

  if [ -n "${EXTRAS_COMP_SHELLS:-}" ]; then
    COMPLETIONS_INSTALLED="${EXTRAS_COMP_SHELLS}"
    for rclone_done_shell in ${EXTRAS_COMP_SHELLS}; do
      note "installed ${rclone_done_shell} completions in $(completion_target "${rclone_done_shell}")."
    done
    case " ${COMPLETIONS_INSTALLED} " in
      *' zsh '*)
        if [ -n "${HOME:-}" ] && [ "${SHARE_DIR}" = "${HOME}/.local/share" ]; then
          note "for zsh, add ${SHARE_DIR}/zsh/completions to fpath in ~/.zshrc:"
          note "  typeset -gaU fpath=(\$fpath ${SHARE_DIR}/zsh/completions)"
        fi
        ;;
    esac
    case " ${COMPLETIONS_INSTALLED} " in
      *' powershell '*)
        note "for PowerShell, add this line to \$PROFILE:"
        note "  . ${SHARE_DIR}/powershell/completions/rclone.ps1"
        ;;
    esac
  fi

  if [ -n "${EXTRAS_TMP:-}" ]; then
    rm -rf "${EXTRAS_TMP}"
    EXTRAS_TMP=''
  fi
  return 0
}

# run_mandb_scoped -- with --mandb, rebuild only the installed share
# directory's whatis index. A bare `mandb` reindexes every manpage on the
# system (seconds to minutes in CI) just to add rclone.1, so it is never run
# unscoped. Best-effort: failures warn and never fail the install.
run_mandb_scoped() {
  [ "${MANDB}" -eq 1 ] || return 0
  [ "${MANPAGES}" -eq 1 ] || return 0
  [ "${EXTRAS_INSTALLED}" -eq 1 ] || return 0
  rclone_mandb_root="${SHARE_DIR}/man"
  case "${GO_OS}" in
    linux)
      command -v mandb >/dev/null 2>&1 || {
        warn "mandb not found; skipping the manpage index rebuild (--mandb)."
        return 0
      }
      note "rebuilding the manpage index for ${rclone_mandb_root} only (scoped mandb)..."
      if [ -n "${ELEVATE_CMD}" ] && ! can_install_to "${SHARE_DIR}"; then
        run_privileged 'exec mandb -c -p "$1"' mandb "${SHARE_DIR}" >/dev/null 2>&1 \
          || warn "the scoped mandb run failed; the manpage is installed without an updated whatis index."
      else
        mandb -c -p "${SHARE_DIR}" >/dev/null 2>&1 \
          || warn "the scoped mandb run failed; the manpage is installed without an updated whatis index."
      fi
      ;;
    freebsd | openbsd | netbsd)
      command -v makewhatis >/dev/null 2>&1 || {
        warn "makewhatis not found; skipping the manpage index rebuild (--mandb)."
        return 0
      }
      note "rebuilding the manpage index for ${rclone_mandb_root} only (scoped makewhatis)..."
      if [ -n "${ELEVATE_CMD}" ] && ! can_install_to "${SHARE_DIR}"; then
        run_privileged 'exec makewhatis "$1"' makewhatis "${rclone_mandb_root}" >/dev/null 2>&1 \
          || warn "the scoped makewhatis run failed; the manpage is installed without an updated whatis index."
      else
        makewhatis "${rclone_mandb_root}" >/dev/null 2>&1 \
          || warn "the scoped makewhatis run failed; the manpage is installed without an updated whatis index."
      fi
      ;;
    *)
      return 0
      ;;
  esac
  return 0
}

# install_extras -- prepare and install the requested manpage and completions.
# Every failure is contained here so a broken extra never fails the install.
install_extras() {
  EXTRAS_DONE=1
  EXTRAS_BIN="${RCLONE_BIN_PATH}"
  prepare_extras || return 0
  commit_extras_prepared 0 || true
  run_mandb_scoped || true
  report_extras
  return 0
}

# dry_extras -- report the manpage and completion targets without writing them
dry_extras() {
  if [ "${MANPAGES}" -ne 1 ] && [ -z "${COMPLETIONS}" ]; then
    return 0
  fi
  SHARE_DIR="$(resolve_share_dir)" || {
    dry_line "extras=skipped (no share directory)"
    return 0
  }
  if [ "${MANPAGES}" -eq 1 ]; then
    dry_line "manpages=${SHARE_DIR}/man/man1"
  fi
  for rclone_dry_shell in ${COMPLETIONS}; do
    [ -n "${rclone_dry_shell}" ] || continue
    dry_line "completion.${rclone_dry_shell}=$(completion_target "${rclone_dry_shell}")"
  done
}

# write_github_output KEY VALUE
write_github_output() {
  [ -n "${GITHUB_OUTPUT:-}" ] || return 0
  printf '%s=%s\n' "$1" "$2" >> "${GITHUB_OUTPUT}"
}

# write_github_path DIR -- append DIR to GITHUB_PATH in the native format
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
  rclone_path_entry="$1"
  if ! path_contains "${1}"; then
    printf '%s\n' "${rclone_path_entry}" >> "${GITHUB_PATH}"
  fi
}

# finish -- print outputs/env and exit successfully
finish() {
  [ "${EXTRAS_DONE}" -eq 1 ] || install_extras || true
  if [ "${PRINT_ENV}" -eq 0 ] && [ "${PRINT_PATH}" -eq 0 ]; then
    if ! path_contains "${INSTALL_DIR}"; then
      note "${INSTALL_DIR} is not on PATH; add it to your shell profile:"
      note "  export PATH=\"${INSTALL_DIR}:\$PATH\""
    fi
  fi
  write_github_output 'rclone-version' "${RESOLVED_VERSION}"
  write_github_output 'rclone-path' "${RCLONE_BIN_PATH}"
  write_github_path "${INSTALL_DIR}"

  if [ "${PRINT_ENV}" -eq 1 ]; then
    printf 'RCLONE_VERSION=%s\n' "${RESOLVED_VERSION}"
    printf 'RCLONE_BIN=%s\n' "${RCLONE_BIN_PATH}"
    printf 'RCLONE_DIR=%s\n' "${INSTALL_DIR}"
  fi
  if [ "${PRINT_PATH}" -eq 1 ]; then
    printf '%s\n' "${INSTALL_DIR}"
  fi

  note "Rclone v${RESOLVED_VERSION} installed at ${RCLONE_BIN_PATH}"
  exit 0
}

# smoke_test BIN -- sets SMOKE_OUTPUT and SMOKE_DETAIL
smoke_test() {
  rclone_bin="$1"
  SMOKE_OUTPUT=''
  SMOKE_DETAIL=''
  rclone_rc=0
  rclone_out="$( (unset RCLONE_VERSION; exec "${rclone_bin}" version) 2>&1)" || rclone_rc=$?
  if [ "${rclone_rc}" -eq 0 ] && printf '%s\n' "${rclone_out}" | grep -q '^rclone v'; then
    SMOKE_OUTPUT="$(printf '%s\n' "${rclone_out}" | head -n 1)"
    return 0
  fi
  SMOKE_DETAIL="'rclone version' exited with code ${rclone_rc}"
  if [ -n "${rclone_out}" ]; then
    SMOKE_DETAIL="${SMOKE_DETAIL} and printed: $(printf '%s\n' "${rclone_out}" | head -n 1)"
  fi
  return 1
}

# cleanup -- remove the temporary directory and drain a piped script.
cleanup() {
  if [ -p /dev/stdin ] 2>/dev/null; then
    cat >/dev/null 2>&1 || true
  fi
  if [ -n "${PROMPT_FD:-}" ]; then
    exec 3<&-
  fi
  if [ -n "${WORK_DIR:-}" ] && [ -d "${WORK_DIR}" ]; then
    # The main flow cd's into WORK_DIR; some rm(1) implementations (Solaris)
    # refuse to remove an ancestor of the current directory.
    cd / >/dev/null 2>&1 || true
    rm -rf "${WORK_DIR}"
  fi
  if [ -n "${EXTRAS_TMP:-}" ] && [ -d "${EXTRAS_TMP}" ]; then
    rm -rf "${EXTRAS_TMP}"
  fi
}
trap cleanup EXIT

# can_prompt_update -- true when an update confirmation can be shown.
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
  printf 'Rclone v%s is installed in %s. Replace it with v%s? [y/N] ' \
    "${cr_current}" "${INSTALL_DIR}" "${cr_requested}" >&2
  cr_answer=''
  IFS= read -r cr_answer <&3 || cr_answer=''
  case "${cr_answer}" in
    y | Y | yes | YES | Yes) return 0 ;;
  esac
  return 1
}

# ---------------------------------------------------------------------------
# Method: zip (binary) only in this version; see --method validation above.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Uninstall
#
# Only the binary and the extras written by install_extras are removed. With
# the default "auto" completion selection every supported shell is checked,
# so a completion stays removable after its shell was uninstalled. An
# explicit --share-dir is required when the extras do not live in the default
# location.
# ---------------------------------------------------------------------------

if [ "${UNINSTALL}" -eq 1 ]; then
  BIN_NAME='rclone'
  default_install_dir 'zip'

  # A default install falls back to $HOME/.local/bin when elevation is not
  # available, so follow the copy that actually exists.
  if [ -z "${RCLONE_INSTALL_DIR}" ] && [ "${USER_ONLY}" -ne 1 ] \
    && [ "${SYSTEM_ONLY}" -ne 1 ] && [ -n "${HOME:-}" ] \
    && [ "${INSTALL_DIR}" != "${HOME}/.local/bin" ] \
    && [ ! -e "${INSTALL_DIR}/${BIN_NAME}" ] \
    && { [ -e "${HOME}/.local/bin/${BIN_NAME}" ] \
      || [ -L "${HOME}/.local/bin/${BIN_NAME}" ]; }; then
    INSTALL_DIR="${HOME}/.local/bin"
    ELEVATE_NAME=''
    ELEVATE_CMD=''
    ELEVATE_NONINTERACTIVE=0
  fi

  SHARE_DIR="$(resolve_share_dir || true)"

  set --
  if [ -e "${INSTALL_DIR}/${BIN_NAME}" ] \
    || [ -L "${INSTALL_DIR}/${BIN_NAME}" ]; then
    set -- "$@" "${INSTALL_DIR}/${BIN_NAME}"
  fi
  if [ -n "${SHARE_DIR}" ] && [ "${MANPAGES}" -eq 1 ] \
    && [ -d "${SHARE_DIR}/man/man1" ]; then
    for rclone_uninstall_man in "${SHARE_DIR}/man/man1"/rclone.1 \
      "${SHARE_DIR}/man/man1"/rclone.1.gz; do
      if [ -f "${rclone_uninstall_man}" ]; then
        set -- "$@" "${rclone_uninstall_man}"
      fi
    done
  fi
  if [ -n "${SHARE_DIR}" ]; then
    for rclone_uninstall_shell in ${COMPLETIONS}; do
      rclone_uninstall_target="$(completion_target "${rclone_uninstall_shell}")"
      if [ -f "${rclone_uninstall_target}" ] \
        || [ -L "${rclone_uninstall_target}" ]; then
        set -- "$@" "${rclone_uninstall_target}"
      fi
    done
  fi

  if [ "${DRY_RUN}" -eq 1 ]; then
    printf 'uninstall=1\n'
    printf 'method=binary\n'
    printf 'install_dir=%s\n' "${INSTALL_DIR}"
    if [ -n "${SHARE_DIR}" ]; then
      printf 'share_dir=%s\n' "${SHARE_DIR}"
    fi
    printf 'elevation=%s\n' "$(elevation_label)"
    for rclone_uninstall_path do
      printf 'remove=%s\n' "${rclone_uninstall_path}"
    done
    exit 0
  fi

  if [ "$#" -eq 0 ]; then
    note "Rclone is not installed by this script in ${INSTALL_DIR}; nothing to remove."
    exit 0
  fi

  if [ "${ASSUME_YES}" -ne 1 ]; then
    if is_ci_env || [ -z "${PROMPT_FD}" ] || ! [ -t 2 ]; then
      die "Rclone is installed in ${INSTALL_DIR}; pass --yes to remove it without confirmation."
    fi
    printf 'Remove Rclone from %s? [y/N] ' "${INSTALL_DIR}" >&2
    rclone_uninstall_answer=''
    IFS= read -r rclone_uninstall_answer <&3 || rclone_uninstall_answer=''
    case "${rclone_uninstall_answer}" in
      y | Y | yes | YES | Yes) ;;
      *)
        note "uninstall cancelled; Rclone remains installed in ${INSTALL_DIR}."
        exit 0
        ;;
    esac
  fi

  note "removing Rclone from ${INSTALL_DIR}."
  for rclone_uninstall_path do
    note "  ${rclone_uninstall_path}"
  done
  rclone_uninstall_script='
    set -e
    for path do
      rm -f "$path"
    done
  '
  if ! run_privileged "${rclone_uninstall_script}" "$@"; then
    if [ -z "${ELEVATE_CMD}" ] && plan_elevation; then
      note "${INSTALL_DIR} is not writable; removing with ${ELEVATE_NAME} (you may be asked for a password once)."
      run_privileged "${rclone_uninstall_script}" "$@" \
        || die "cannot remove Rclone from ${INSTALL_DIR}."
    else
      die "cannot remove Rclone from ${INSTALL_DIR}; choose a writable directory or allow $(elevation_tool_list)."
    fi
  fi

  rclone_uninstall_left=''
  for rclone_uninstall_path do
    if [ -e "${rclone_uninstall_path}" ] || [ -L "${rclone_uninstall_path}" ]; then
      rclone_uninstall_left="${rclone_uninstall_left} ${rclone_uninstall_path}"
    fi
  done
  [ -z "${rclone_uninstall_left}" ] \
    || die "some Rclone files remain:${rclone_uninstall_left}"

  note "Rclone removed from ${INSTALL_DIR}."
  if [ -n "${SHARE_DIR}" ]; then
    note "the manpage and completions under ${SHARE_DIR} were removed when present."
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# Resolve the requested version and release asset
# ---------------------------------------------------------------------------

ASSET_OS="$(asset_os_name)"
RESOLVED_VERSION=''
RESOLVED_ASSET=''
RESOLVED_URL=''
CROSS_ARCH_FALLBACK='false'
IS_BETA=0

if [ "${BETA}" -eq 1 ]; then
  IS_BETA=1
  note "resolving the latest beta build from beta.rclone.org"
  rclone_beta_line="$(http_get "${BETA_BASE}/version.txt")" \
    || die "failed to resolve the latest beta version from ${BETA_BASE}/version.txt."
  RESOLVED_VERSION="$(printf '%s\n' "${rclone_beta_line}" \
    | sed -n 's/^rclone v\([0-9][0-9A-Za-z.-]*\).*/\1/p' | head -n 1)"
  [ -n "${RESOLVED_VERSION}" ] \
    || die "could not parse the beta version from ${BETA_BASE}/version.txt."
  for rclone_barch in $(asset_arch_candidates "${ASSET_OS}" "${GO_ARCH}"); do
    rclone_basset="rclone-beta-latest-${ASSET_OS}-${rclone_barch}.zip"
    if probe_url "${BETA_BASE}/${rclone_basset}"; then
      RESOLVED_ASSET="${rclone_basset}"
      RESOLVED_URL="${BETA_BASE}/${rclone_basset}"
      if [ "${rclone_barch}" != "${GO_ARCH}" ]; then
        CROSS_ARCH_FALLBACK='true'
      fi
      break
    fi
  done
  [ -n "${RESOLVED_ASSET}" ] \
    || die "no beta build found for ${ASSET_OS}/${GO_ARCH} at ${BETA_BASE}."
else
  if [ -z "${RCLONE_VERSION}" ] || [ "${RCLONE_VERSION}" = 'latest' ]; then
    note "resolving the latest Rclone release"
    RCLONE_VERSION="$(resolve_latest "${RCLONE_REPO}")" \
      || die "failed to resolve the latest Rclone version."
  fi

  RCLONE_VERSION="${RCLONE_VERSION#v}"
  case "${RCLONE_VERSION}" in
    '' | *[!0-9.]*) die "invalid Rclone version: '${RCLONE_VERSION}'" ;;
  esac

  # Tags without a patch component exist for old releases (v1.40, v0.96),
  # while newer versions always use three components. Also accept the
  # three-component spelling of an "X.Y.0" release.
  VERSION_CANDIDATES="${RCLONE_VERSION}"
  case "${RCLONE_VERSION}" in
    *.*.*)
      rclone_patch="${RCLONE_VERSION##*.}"
      if [ "${rclone_patch}" = '0' ]; then
        VERSION_CANDIDATES="${VERSION_CANDIDATES} ${RCLONE_VERSION%.*}"
      fi
      ;;
    *.*)
      VERSION_CANDIDATES="${VERSION_CANDIDATES} ${RCLONE_VERSION}.0"
      ;;
  esac

  RESOLVED_TAG=''
  for rclone_vcand in ${VERSION_CANDIDATES}; do
    for rclone_aname in $(asset_names "${ASSET_OS}" "${GO_ARCH}" "${rclone_vcand}"); do
      if probe_url "${RELEASE_BASE}/v${rclone_vcand}/${rclone_aname}"; then
        RESOLVED_VERSION="${rclone_vcand}"
        RESOLVED_TAG="${rclone_vcand}"
        RESOLVED_ASSET="${rclone_aname}"
        RESOLVED_URL="${RELEASE_BASE}/v${rclone_vcand}/${rclone_aname}"
        break 2
      fi
    done
  done

  if [ -z "${RESOLVED_ASSET}" ]; then
    if ! probe_url "${RCLONE_REPO_URL}/releases/tag/v${VERSION_CANDIDATES%% *}"; then
      die "Rclone v${VERSION_CANDIDATES%% *} does not exist. Check the version against ${RCLONE_REPO_URL}/releases."
    fi
    die "no matching Rclone release asset was found for v${VERSION_CANDIDATES%% *} on ${ASSET_OS}/${GO_ARCH}. Rclone publishes no ${ASSET_OS} build for this architecture (tried: $(asset_arch_candidates "${ASSET_OS}" "${GO_ARCH}")). Use a supported architecture or the OS package manager."
  fi

  if [ "${RESOLVED_VERSION}" != "${RCLONE_VERSION}" ]; then
    note "Tag v${RCLONE_VERSION} does not exist; using v${RESOLVED_VERSION} instead."
  fi

  # macOS ARM64 before v1.55.0 has no osx-arm64 build; the probe fell back to
  # osx-amd64, which needs Rosetta 2 on Apple Silicon.
  if [ "${GO_OS}" = 'darwin' ] && [ "${GO_ARCH}" = 'arm64' ] \
    && [ "${RESOLVED_ASSET#*-}" != "${RESOLVED_ASSET}" ]; then
    case "${RESOLVED_ASSET}" in
      *-osx-amd64.zip)
        CROSS_ARCH_FALLBACK='true'
        warn "no ARM64 build of Rclone v${RESOLVED_VERSION} exists for macOS (osx-arm64 starts at v1.55.0); installing the AMD64 build (requires Rosetta 2 on Apple Silicon)."
        ;;
    esac
  fi
fi

note "resolved Rclone v${RESOLVED_VERSION}: ${RESOLVED_ASSET}"
default_install_dir 'zip'
BIN_NAME='rclone'
RCLONE_BIN_PATH="${INSTALL_DIR}/${BIN_NAME}"

# ---------------------------------------------------------------------------
# Dry run
# ---------------------------------------------------------------------------

if [ "${DRY_RUN}" -eq 1 ]; then
  dry_line "version=${RESOLVED_VERSION}"
  dry_line "asset=${RESOLVED_ASSET}"
  dry_line "url=${RESOLVED_URL}"
  dry_line "download_proxy=${GITHUB_PROXY_MODE}"
  dry_line "api_proxy=${GITHUB_API_PROXY_MODE}"
  dry_line "method=binary"
  dry_line "install_dir=${INSTALL_DIR}"
  dry_line "elevation=$(elevation_label)"
  if [ -n "${ELEVATE_NAME}" ] && [ "${ELEVATE_NONINTERACTIVE}" -eq 0 ]; then
    note "${ELEVATE_NAME} will ask for authentication before writing to ${INSTALL_DIR}."
  fi
  dry_line "bin=${RCLONE_BIN_PATH}"
  dry_extras
  if [ "${PRINT_ENV}" -eq 1 ]; then
    printf 'RCLONE_VERSION=%s\n' "${RESOLVED_VERSION}"
    printf 'RCLONE_BIN=%s\n' "${RCLONE_BIN_PATH}"
    printf 'RCLONE_DIR=%s\n' "${INSTALL_DIR}"
  fi
  if [ "${PRINT_PATH}" -eq 1 ]; then
    printf '%s\n' "${INSTALL_DIR}"
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# Skip work when the requested version is already installed
# ---------------------------------------------------------------------------

if [ "${FORCE}" -ne 1 ] && [ -x "${RCLONE_BIN_PATH}" ]; then
  rclone_current="$( (unset RCLONE_VERSION; exec "${RCLONE_BIN_PATH}" version) 2>/dev/null \
    | sed -n 's/^rclone v\([0-9][0-9A-Za-z.-]*\).*/\1/p' | head -n 1 || true)"
  if [ -n "${rclone_current}" ]; then
    if [ "${rclone_current}" = "${RESOLVED_VERSION}" ]; then
      note "Rclone v${rclone_current} is already installed in ${INSTALL_DIR}; nothing to do."
      finish
    fi
    if ! confirm_replace "${rclone_current}" "${RESOLVED_VERSION}"; then
      if ! can_prompt_update; then
        die "Rclone v${rclone_current} is already installed in ${INSTALL_DIR}; pass --yes to replace it with v${RESOLVED_VERSION} without confirmation."
      fi
      note "update cancelled; Rclone v${rclone_current} remains installed in ${INSTALL_DIR}."
      exit 0
    fi
    note "replacing Rclone v${rclone_current} in ${INSTALL_DIR} with v${RESOLVED_VERSION}."
  fi
fi

# ---------------------------------------------------------------------------
# Download
# ---------------------------------------------------------------------------

WORK_DIR="$(mktemp -d 2>/dev/null || mktemp -d -t rclone.XXXXXX 2>/dev/null || true)"
if [ -z "${WORK_DIR}" ]; then
  WORK_DIR="${TMPDIR:-/tmp}/rclone-install.$$"
  mkdir -p "${WORK_DIR}"
fi
cd "${WORK_DIR}"

download "${RESOLVED_URL}" "${RESOLVED_ASSET}" \
  || die "failed to download ${RESOLVED_ASSET}."

# A cheap sanity check that the server returned the zip and not an HTML
# error page.
ACTUAL_KIND="$(detect_kind "${RESOLVED_ASSET}")"
if [ "${ACTUAL_KIND}" != 'zip' ]; then
  warn "the downloaded file does not look like a zip archive (detected ${ACTUAL_KIND}); continuing."
fi

# ---------------------------------------------------------------------------
# Verify the file against SHA256SUMS, then the GitHub asset digest
# ---------------------------------------------------------------------------

if [ "${VERIFY}" -eq 1 ]; then
  if [ "${IS_BETA}" -eq 1 ]; then
    warn "the beta channel publishes no checksum file; skipping verification of ${RESOLVED_ASSET}."
  else
    VERIFIED='false'
    CHECKSUM_WARN=''

    if version_ge "${RESOLVED_VERSION}" '1.40'; then
      HASH_FILE='SHA256SUMS'
      if probe_url "${RELEASE_BASE}/v${RESOLVED_TAG}/${HASH_FILE}" \
        && download "${RELEASE_BASE}/v${RESOLVED_TAG}/${HASH_FILE}" "${HASH_FILE}"; then
        # SHA256SUMS is a PGP clear-signed document; the digest lines are the
        # usual "<hash>  <filename>" pairs interspersed with armor lines.
        EXPECTED_HASH="$(awk -v f="${RESOLVED_ASSET}" '$NF == f && length($1) == 64 { print $1; exit }' "${HASH_FILE}")"
        if [ -n "${EXPECTED_HASH}" ]; then
          verify_sha256 "${EXPECTED_HASH}" "${RESOLVED_ASSET}" \
            || die "checksum mismatch for ${RESOLVED_ASSET}."
          note "checksum verification succeeded (${HASH_FILE})."
          VERIFIED='true'
        else
          CHECKSUM_WARN="no checksum entry for ${RESOLVED_ASSET} in ${HASH_FILE}"
        fi
      else
        CHECKSUM_WARN="could not download ${HASH_FILE} for v${RESOLVED_VERSION}"
      fi
    else
      CHECKSUM_WARN="Rclone v${RESOLVED_VERSION} predates SHA256SUMS (published from v1.40)"
    fi

    if [ "${VERIFIED}" != 'true' ]; then
      warn "${CHECKSUM_WARN}; trying the SHA-256 digest published in the GitHub release."
      DIGEST_RC=0
      DIGEST_HASH="$(release_asset_sha256 "${RCLONE_REPO}" "v${RESOLVED_TAG}" "${RESOLVED_ASSET}")" \
        || DIGEST_RC=$?
      case "${DIGEST_RC}" in
        0)
          verify_sha256 "${DIGEST_HASH}" "${RESOLVED_ASSET}" \
            || die "SHA-256 mismatch for ${RESOLVED_ASSET} (the digest published in the GitHub release does not match the downloaded file)."
          note "SHA-256 verification succeeded (GitHub release asset digest)."
          VERIFIED='true'
          ;;
        1)
          warn "the GitHub release for v${RESOLVED_TAG} publishes no SHA-256 digest for ${RESOLVED_ASSET}; skipping verification."
          ;;
        *)
          warn "the GitHub API could not be queried for the SHA-256 digest of ${RESOLVED_ASSET} (network or rate limiting); skipping verification. Pass --github-token to avoid rate limits."
          ;;
      esac
    fi
  fi
else
  note "file verification is disabled (--no-verify)."
fi

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

if ! can_install_to "${INSTALL_DIR}"; then
  if [ -n "${ELEVATE_CMD}" ]; then
    note "${INSTALL_DIR} is not writable; installing with ${ELEVATE_NAME} (you may be asked for a password once)."
  fi
fi
mkdir -p "${INSTALL_DIR}" 2>/dev/null || true

EXTRACT_DIR="${WORK_DIR}/extract"
mkdir -p "${EXTRACT_DIR}"
if command -v unzip >/dev/null 2>&1; then
  unzip -oq "${RESOLVED_ASSET}" -d "${EXTRACT_DIR}" \
    || die "failed to extract ${RESOLVED_ASSET}."
elif command -v 7z >/dev/null 2>&1; then
  7z x "${RESOLVED_ASSET}" "-o${EXTRACT_DIR}" -y >/dev/null \
    || die "failed to extract ${RESOLVED_ASSET}."
elif command -v busybox >/dev/null 2>&1; then
  busybox unzip "${RESOLVED_ASSET}" -d "${EXTRACT_DIR}" \
    || die "failed to extract ${RESOLVED_ASSET}."
else
  die "a zip extraction tool is required (unzip, 7z, or busybox unzip); none was found."
fi

BIN_SRC="$(find "${EXTRACT_DIR}" -type f -name 'rclone' | head -n 1)"
[ -n "${BIN_SRC}" ] || die "could not locate the rclone binary inside ${RESOLVED_ASSET}."
# The release zip ships rclone.1 beside the binary; extras stage it from here.
MANPAGE_SRC="$(dirname "${BIN_SRC}")/rclone.1"
[ -f "${MANPAGE_SRC}" ] || MANPAGE_SRC=''

install_binary "${BIN_SRC}"

# ---------------------------------------------------------------------------
# Smoke test
# ---------------------------------------------------------------------------

if smoke_test "${RCLONE_BIN_PATH}"; then
  note "smoke test passed: ${SMOKE_OUTPUT}"
elif [ "${CROSS_ARCH_FALLBACK}" = 'true' ]; then
  warn "the installed ${GO_ARCH} build could not be executed on this machine (expected when a cross-architecture fallback is involved): ${SMOKE_DETAIL}"
  warn "install emulation support (Rosetta 2 on Apple Silicon) or use a matching architecture."
else
  die "the installed rclone binary failed to execute (${SMOKE_DETAIL})."
fi

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------

finish
