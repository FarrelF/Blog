#!/usr/bin/env bash
#
# Build entry point for the Cloudflare Pages backup deploy.
#
# The GitHub Actions pipeline gets two things for free that this script has
# to handle:
#
#   1. Dart Sass -- only when the site uses custom SCSS. The theme itself
#      is plain CSS (bundled with Hugo's css.Build), so most builds need no
#      Sass compiler at all. scripts/needs-dart-sass.sh detects custom
#      SCSS (page custom.scss, *.scss assets, remote .scss URLs); when it
#      is present, install the standalone CLI and let
#      scripts/install-dart-sass.sh shadow the Embedded Dart Sass 1.62.1
#      shipped in the Cloudflare image (too old for Hugo).
#
#   2. Hugo. The Cloudflare image defaults to an older Hugo than this site
#      requires. Set HUGO_VERSION in the Cloudflare dashboard (Settings >
#      Environment variables) and Cloudflare installs it for you.
#
# Configure this in the Cloudflare dashboard under Settings > Builds &
# deployments:
#
#   Build command:      bash scripts/build-cloudflare-pages.sh
#   Build output dir:   public
#
# Optional environment variables:
#   HUGO_VERSION        Minimum Hugo this script expects Cloudflare to have
#                       installed. Default: 0.167.0 (see config/_default/module.toml)
#   DART_SASS_VERSION   Dart Sass version to install when custom SCSS is present. Default: latest
#   HUGO_ENVIRONMENT    Hugo environment. Default: production

set -euo pipefail

readonly MIN_HUGO_VERSION="${HUGO_VERSION:-0.167.0}"
readonly HUGO_ENVIRONMENT="${HUGO_ENVIRONMENT:-${HUGO_ENV:-production}}"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${PROJECT_ROOT}"

note() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

version_ge() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

# ---------------------------------------------------------------------------
# Timezone
# ---------------------------------------------------------------------------

# Setting TZ is enough. Go's time package (and therefore Hugo) checks $TZ
# first and only falls back to /etc/localtime when it is unset, so there is
# no need to touch /etc.
#
# The build process mostly needs this. Hugo renders dates with the
# `timeZone` setting in config/_default/hugo.toml, which is already
# Asia/Jakarta.
export TZ="${TZ:-Asia/Jakarta}"
note "timezone: ${TZ}"

# ---------------------------------------------------------------------------
# Dart Sass
# ---------------------------------------------------------------------------

# Cloudflare Pages builds run in a gVisor container. Whether /usr is writable
# there is not documented, so escalation is disabled explicitly: the installer
# uses /usr/local/bin only when it is already writable, and otherwise falls
# back to $HOME/.local/bin without ever trying to prompt for a password. It
# prints the directory it chose, which is then prepended to PATH.
if sh "${SCRIPT_DIR}/needs-dart-sass.sh"; then
    note "installing Dart Sass"
    DART_SASS_BIN_DIR="$(sh "${SCRIPT_DIR}/install-dart-sass.sh" --no-escalate --yes --print-path)"
    [ -n "${DART_SASS_BIN_DIR}" ] || die "install-dart-sass.sh did not print a bin directory"

    # Put our directory first so Hugo uses the Sass we just installed instead of
    # whatever the image had on PATH. The image ships Embedded Dart Sass 1.62.1,
    # below the 1.63.0 minimum Hugo enforces.
    case ":${PATH}:" in
      *":${DART_SASS_BIN_DIR}:"*) ;;
      *) export PATH="${DART_SASS_BIN_DIR}:${PATH}" ;;
    esac

    # Both names Hugo looks for should now resolve to our install.
    command -v dart-sass >/dev/null 2>&1 || die "dart sass installation did not produce a dart-sass binary on PATH"
    command -v sass >/dev/null 2>&1 || die "dart sass installation did not produce a sass binary on PATH"

    # Hugo rejects Dart Sass older than 1.63.0, so verify what actually landed
    # instead of trusting the installer.
    DART_SASS_FOUND="$(dart-sass --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1)"
    version_ge "${DART_SASS_FOUND}" "1.63.0" \
      || die "Dart Sass ${DART_SASS_FOUND} is too old for Hugo, which requires 1.63.0 or later. Set DART_SASS_VERSION in the Cloudflare dashboard and redeploy."

    note "using Dart Sass ${DART_SASS_FOUND} (dart-sass: $(command -v dart-sass))"

    # A GITHUB_TOKEN is not required. When DART_SASS_VERSION is unset,
    # install-dart-sass.sh asks the GitHub API for the latest tag. For releases
    # that publish one (1.89.1+), it also looks up the release asset digest and
    # checks the archive against it. Unauthenticated requests are rate limited to
    # 60 per hour per IP. When the limit is hit, the digest lookup is skipped with
    # a warning instead of failing the build; releases before 1.89.1 skip it
    # without querying the API at all.
    #
    # Cloudflare injects CI, CF_PAGES, CF_PAGES_COMMIT_SHA, CF_PAGES_BRANCH and
    # CF_PAGES_URL, but never a GITHUB_TOKEN. If you need one, add your own as an
    # encrypted environment variable in the dashboard. Pinning the version removes
    # the hard dependency on the API.
else
    note "no custom SCSS found; skipping Dart Sass installation"
fi

# ---------------------------------------------------------------------------
# Hugo
# ---------------------------------------------------------------------------

# Cloudflare does preinstall Hugo (0.147.7 by default), but this site needs a
# newer one, so HUGO_VERSION has to be set in the dashboard.
command -v hugo >/dev/null 2>&1 \
  || die "hugo was not found on PATH. Set HUGO_VERSION in the Cloudflare dashboard so Cloudflare installs it, then redeploy."

HUGO_RAW="$(hugo version)"
HUGO_FOUND="$(printf '%s\n' "${HUGO_RAW}" | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 | tr -d v)"
[ -n "${HUGO_FOUND}" ] || die "could not read the Hugo version from: ${HUGO_RAW}"

version_ge "${HUGO_FOUND}" "${MIN_HUGO_VERSION}" \
  || die "Hugo ${HUGO_FOUND} is too old, this site needs ${MIN_HUGO_VERSION} or newer (hugoVersion in config/_default/module.toml). Set HUGO_VERSION in the Cloudflare dashboard and redeploy."

note "using ${HUGO_RAW}"

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

# Hugo writes processed images and other asset-pipeline output to resourceDir
# ("resources" by default), which sits outside the .cache directory Cloudflare
# saves. Keep it under .cache so later builds can reuse the output.
export HUGO_RESOURCEDIR="${PROJECT_ROOT}/.cache/resources"

note "building with HUGO_ENVIRONMENT=${HUGO_ENVIRONMENT}"
note "caching Hugo output in ${PROJECT_ROOT}/.cache"
hugo --gc --minify --cacheDir="${PROJECT_ROOT}/.cache" --environment "${HUGO_ENVIRONMENT}"

[ -d public ] || die "expected the build output in ${PROJECT_ROOT}/public"
note "build finished, $(find public -type f | wc -l | tr -d ' ') files written to public/"