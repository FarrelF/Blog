#!/bin/sh
#
# Report whether this site needs Dart Sass on PATH.
#
# Exit 0: custom SCSS is used, Dart Sass is required.
# Exit 1: no custom SCSS found, Dart Sass is not required.
#
# The theme itself is plain CSS (bundled with Hugo's css.Build), so Dart
# Sass is only needed for site-provided SCSS:
#   - *.scss files under assets/ or content/ (including page bundles)
#   - an indented "scss:" key in front matter (custom.scss page parameter)
#   - remote ".scss" URLs referenced from data/, config/, or layouts/
#
# Usage: sh scripts/needs-dart-sass.sh [project-root]
# The project root defaults to "." and can be given explicitly so build
# scripts can probe without changing directory first.

set -u

ROOT="${1:-.}"

found=''
if [ -z "$found" ]; then
    found=$(find "$ROOT/assets" "$ROOT/content" -name '*.scss' -type f 2>/dev/null | head -n 1)
    [ -n "$found" ] && printf 'custom SCSS file: %s\n' "$found" >&2
fi
if [ -z "$found" ] && [ -d "$ROOT/content" ]; then
    if grep -rqE '^[[:space:]]+scss:[[:space:]]*$' "$ROOT/content" 2>/dev/null; then
        found='front matter scss: parameter'
        printf 'custom SCSS detected: %s\n' "$found" >&2
    fi
fi
for dir in data config layouts; do
    if [ -z "$found" ] && [ -d "$ROOT/$dir" ]; then
        if grep -rq '\.scss' "$ROOT/$dir" 2>/dev/null; then
            found="remote .scss reference under $dir/"
            printf 'custom SCSS detected: %s\n' "$found" >&2
        fi
    fi
done

if [ -n "$found" ]; then
    exit 0
fi
exit 1
