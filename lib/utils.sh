#!/usr/bin/env bash
# lib/utils.sh - Utility functions for entra-workspace-bootstrapper

set -euo pipefail

# ---------------------------------------------------------------------------
# Color definitions
# ---------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
DIM='\033[2m'
RESET='\033[0m'

# Detect whether we are writing to a real terminal; if not, strip colors
if [[ ! -t 1 ]]; then
  RED='' GREEN='' YELLOW='' BLUE='' CYAN='' MAGENTA=''
  BOLD='' DIM='' RESET=''
fi

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------

# Internal: emit a timestamped log line
_log() {
  local level="$1"
  local color="$2"
  shift 2
  local msg="$*"
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  printf "%b[%s] [%s]%b %s\n" "${color}" "${ts}" "${level}" "${RESET}" "${msg}" >&2
}

log_info()    { _log "INFO " "${BLUE}"    "$@"; }
log_success() { _log "OK   " "${GREEN}"   "$@"; }
log_warn()    { _log "WARN " "${YELLOW}"  "$@"; }
log_error()   { _log "ERROR" "${RED}"     "$@"; }
log_debug()   {
  [[ "${BOOTSTRAP_DEBUG:-0}" == "1" ]] || return 0
  _log "DEBUG" "${DIM}" "$@"
}
log_step()    {
  local msg="$*"
  printf "\n%b==> %s%b\n" "${BOLD}${CYAN}" "${msg}" "${RESET}" >&2
}
log_section() {
  local msg="$*"
  local line
  line="$(printf '%0.s-' {1..60})"
  printf "\n%b%s\n  %s\n%s%b\n" "${BOLD}${MAGENTA}" "${line}" "${msg}" "${line}" "${RESET}" >&2
}

# Print a key=value pair in a consistent format (useful for summaries)
log_kv() {
  local key="$1"
  local val="$2"
  printf "  %b%-30s%b %s\n" "${CYAN}" "${key}:" "${RESET}" "${val}" >&2
}

# ---------------------------------------------------------------------------
# Error handling
# ---------------------------------------------------------------------------

# Call this to register a global ERR trap for the caller script
enable_err_trap() {
  trap '_on_error ${LINENO} ${BASH_SOURCE[0]:-unknown}' ERR
}

_on_error() {
  local lineno="${1:-?}"
  local source="${2:-unknown}"
  log_error "Unexpected error in ${source} at line ${lineno}. Aborting."
  exit 1
}

# die <message> [exit_code]
die() {
  local msg="$1"
  local code="${2:-1}"
  log_error "${msg}"
  exit "${code}"
}

# ---------------------------------------------------------------------------
# Prerequisite checks
# ---------------------------------------------------------------------------

# require_cmd <cmd> [install_hint]
require_cmd() {
  local cmd="$1"
  local hint="${2:-}"
  if ! command -v "${cmd}" &>/dev/null; then
    log_error "Required command not found: ${cmd}"
    [[ -n "${hint}" ]] && log_error "Install hint: ${hint}"
    return 1
  fi
  log_debug "Found prerequisite: ${cmd} -> $(command -v "${cmd}")"
}

# check_all_prerequisites <cmd1> <cmd2> ...
check_all_prerequisites() {
  local failed=0
  for cmd in "$@"; do
    require_cmd "${cmd}" || failed=1
  done
  if [[ "${failed}" -ne 0 ]]; then
    die "One or more prerequisites are missing. Please install them and retry."
  fi
  log_success "All prerequisites satisfied."
}

# ---------------------------------------------------------------------------
# String helpers
# ---------------------------------------------------------------------------

# slugify <string>  -> lowercase, alphanumeric + hyphens
slugify() {
  echo "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g' | sed 's/-\{2,\}/-/g' | sed 's/^-//;s/-$//'
}

# trim whitespace from both ends
trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"  
  echo "${s}"
}

# confirm <prompt>  -> returns 0 for yes, 1 for no
confirm() {
  local prompt="${1:-Continue?}"
  local answer
  printf "%b%s [y/N]: %b" "${YELLOW}" "${prompt}" "${RESET}" >&2
  read -r answer
  case "$(echo "${answer}" | tr '[:upper:]' '[:lower:]')" in
    y|yes) return 0 ;;
    *)     return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# File / directory helpers
# ---------------------------------------------------------------------------

# ensure_dir <path>
ensure_dir() {
  local dir="$1"
  if [[ ! -d "${dir}" ]]; then
    mkdir -p "${dir}"
    log_debug "Created directory: ${dir}"
  fi
}

# safe_write <file> <content>  - write only if content changed
safe_write() {
  local file="$1"
  local content="$2"
  ensure_dir "$(dirname "${file}")"
  if [[ -f "${file}" ]]; then
    local existing
    existing="$(cat "${file}")"
    if [[ "${existing}" == "${content}" ]]; then
      log_debug "No change detected, skipping write: ${file}"
      return 0
    fi
  fi
  printf '%s' "${content}" > "${file}"
  log_debug "Wrote file: ${file}"
}

# ---------------------------------------------------------------------------
# Retry helper
# ---------------------------------------------------------------------------

# retry <max_attempts> <delay_seconds> <command...>
retry() {
  local max="$1"
  local delay="$2"
  shift 2
  local attempt=1
  while true; do
    if "$@"; then
      return 0
    fi
    if (( attempt >= max )); then
      log_error "Command failed after ${max} attempt(s): $*"
      return 1
    fi
    log_warn "Attempt ${attempt}/${max} failed. Retrying in ${delay}s..."
    sleep "${delay}"
    (( attempt++ ))
  done
}
