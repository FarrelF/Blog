#!/bin/sh
# Shared POSIX test helpers for the installer suites.
#
# This file is sourced by scripts/tests/*.test.sh. It must be safe to source
# more than once and must not run tests or exit; it only defines functions
# and initializes the counters they rely on.
#
# The line-oriented assertions intentionally avoid BSD/Solaris grep extensions
# (-E/-F/-x). Regex matching uses awk's ERE engine, which is present on every
# supported test host and treats +, (, |, and ? as operators.

: "${TOTAL:=0}"
: "${PASS:=0}"
: "${FAIL:=0}"

# t DESCRIPTION COMMAND... -- run one assertion, print PASS/FAIL, and count it.
t() {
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

# line_matches REGEX FILE -- true when any line matches REGEX. A literal
# containment hit wins first (many patterns are plain text, and NetBSD's
# awk may not treat a dynamic ENVIRON string as a regex the same way);
# otherwise fall back to awk ERE matching. CR is stripped first: files
# captured under a pseudo-terminal (BSD script(1)) carry CR line endings,
# which would otherwise defeat end-anchored patterns.
line_matches() {
  [ -f "$2" ] || return 1
  line_contains "$1" "$2" && return 0
  LM_PAT=$1 export LM_PAT
  tr -d '\r' < "$2" \
    | awk '$0 ~ ENVIRON["LM_PAT"] { found=1 } END { exit(found ? 0 : 1) }'
}

# line_contains NEEDLE FILE -- true when any line contains NEEDLE literally.
line_contains() {
  [ -f "$2" ] || return 1
  while IFS= read -r _lc_line || [ -n "${_lc_line}" ]; do
    _lc_line=${_lc_line%"$(printf '\r')"}
    case "${_lc_line}" in
      *"$1"*) return 0 ;;
    esac
  done < "$2"
  return 1
}

# line_equals TEXT FILE -- true when any line equals TEXT exactly.
line_equals() {
  [ -f "$2" ] || return 1
  while IFS= read -r _le_line || [ -n "${_le_line}" ]; do
    _le_line=${_le_line%"$(printf '\r')"}
    [ "${_le_line}" = "$1" ] && return 0
  done < "$2"
  return 1
}

# line_count_is REGEX FILE N -- true when exactly N lines match REGEX.
# Literal containment counts first when the pattern has no regex operators;
# otherwise awk ERE counting is used. Exported explicitly: a leading
# VAR=val on the first pipeline stage would land on tr(1), not on awk.
line_count_is() {
  [ -f "$2" ] || return 1
  case "$1" in
    *[!A-Za-z0-9_./:=-]*)
      LM_PAT=$1 LM_N=$3 export LM_PAT LM_N
      tr -d '\r' < "$2" \
        | awk '$0 ~ ENVIRON["LM_PAT"] { n++ } END { exit((n+0) == ENVIRON["LM_N"] ? 0 : 1) }'
      return $?
      ;;
  esac
  _lci_n=0
  while IFS= read -r _lci_line || [ -n "${_lci_line}" ]; do
    _lci_line=${_lci_line%"$(printf '\r')"}
    case "${_lci_line}" in
      *"$1"*) _lci_n=$((_lci_n + 1)) ;;
    esac
  done < "$2"
  [ "$_lci_n" -eq "$3" ]
}

# Case-insensitive literal containment, used for the shell-completion content
# checks whose casing varies by generator.
contains_text_i() {
  _cti_file=$1
  _cti_needle=$2
  [ -f "$_cti_file" ] || return 1
  _cti_pat=$(printf '%s' "$_cti_needle" | tr '[:upper:]' '[:lower:]')
  while IFS= read -r _cti_line || [ -n "${_cti_line}" ]; do
    _cti_low=$(printf '%s' "${_cti_line}" | tr '[:upper:]' '[:lower:]')
    case "${_cti_low}" in
      *"$_cti_pat"*) return 0 ;;
    esac
  done < "$_cti_file"
  return 1
}

has_text() { line_matches "$1" "$2"; }
lacks_text() { ! line_matches "$1" "$2"; }
has_line() { line_equals "$1" "$2"; }
contains_text() { line_contains "$1" "$2"; }
grep_count_is() { line_count_is "$1" "$2" "$3"; }

# count_files DIR PATTERN -- count regular files directly in DIR matching
# PATTERN (a shell glob). Pure shell: illumos/BSD find(1) lacks -maxdepth.
count_files() {
  cf_n=0
  for cf_f in "$1"/$2; do
    [ -f "$cf_f" ] && cf_n=$((cf_n + 1))
  done
  printf '%s' "$cf_n"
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

contains_stdin_i() {
  _csi_pat=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  while IFS= read -r _csi_line || [ -n "${_csi_line}" ]; do
    _csi_low=$(printf '%s' "${_csi_line}" | tr '[:upper:]' '[:lower:]')
    case "${_csi_low}" in
      *"$_csi_pat"*) return 0 ;;
    esac
  done
  return 1
}

# version_has BINARY NEEDLE -- BINARY's --version (or `version`) output,
# captured on stdout+stderr, contains NEEDLE literally.
# Callers that historically used TOOL_version_has keep their wrapper name by
# aliasing this function in the suite file after sourcing.
version_output_has() {
  vo_bin=$1
  vo_needle=$2
  vo_out=$("$vo_bin" version 2>&1) || return 1
  printf '%s' "$vo_out" | version_output_has_stdin "$vo_needle"
}

version_output_has_stdin() {
  while IFS= read -r _vo_line || [ -n "${_vo_line}" ]; do
    case "${_vo_line}" in
      *"$1"*) return 0 ;;
    esac
  done
  return 1
}

# hash_of FILE -- SHA-256 hex digest via whichever tool the host ships.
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

# pty_supported -- util-linux style script(1) with -qec is required here.
# BSD/macOS script(1) syntax differs, so those hosts probe here and the PTY
# cases skip when this returns false.
pty_supported() {
  command -v script >/dev/null 2>&1 || return 1
  [ "$(script -qec 'printf probe-ok' /dev/null 2>/dev/null)" = 'probe-ok' ]
}

# pty_link SCRIPT WORKDIR -- symlink the installer into WORKDIR so the
# command string handed to script(1) never contains spaces from the
# checkout path. Prints the link path.
pty_link() {
  pl_script=$1
  pl_workdir=$2
  pl_link="$pl_workdir/pty-installer"
  ln -sf "$pl_script" "$pl_link" 2>/dev/null || cp "$pl_script" "$pl_link" || return 1
  printf '%s' "$pl_link"
}

# run_with_timeout SECONDS CMD... -- run CMD and fail if it overruns. Uses
# timeout(1) or gtimeout(1) when present; NetBSD ships neither in its default
# package set, so fall back to a monitored background job killed with kill(1).
# BSD script(1) can lose the race between PTY setup and typed input, so a
# hung prompt read must fail its case instead of stalling the suite.
run_with_timeout() {
  rwt_secs=$1
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$rwt_secs" "$@"
    return $?
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$rwt_secs" "$@"
    return $?
  fi
  "$@" &
  rwt_pid=$!
  rwt_elapsed=0
  while kill -0 "$rwt_pid" 2>/dev/null; do
    if [ "$rwt_elapsed" -ge "$rwt_secs" ]; then
      kill "$rwt_pid" 2>/dev/null || true
      sleep 1
      kill -9 "$rwt_pid" 2>/dev/null || true
      wait "$rwt_pid" 2>/dev/null
      return 124
    fi
    sleep 1
    rwt_elapsed=$((rwt_elapsed + 1))
  done
  wait "$rwt_pid"
}
