#!/usr/bin/env bash
# lib/utils.sh - Shared utility functions for entra-workspace-bootstrapper

set -euo pipefail

# ---------------------------------------------------------------------------
# Colour codes
# ---------------------------------------------------------------------------
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------

log_info() {
    echo -e "${CYAN}[INFO]${RESET}  $(date -u '+%Y-%m-%dT%H:%M:%SZ') $*"
}

log_success() {
    echo -e "${GREEN}[OK]${RESET}    $(date -u '+%Y-%m-%dT%H:%M:%SZ') $*"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${RESET}  $(date -u '+%Y-%m-%dT%H:%M:%SZ') $*" >&2
}

log_error() {
    echo -e "${RED}[ERROR]${RESET} $(date -u '+%Y-%m-%dT%H:%M:%SZ') $*" >&2
}

log_section() {
    local title="$1"
    local width=60
    local line
    line=$(printf '%*s' "$width" '' | tr ' ' '-')
    echo -e "\n${BOLD}${line}${RESET}"
    echo -e "${BOLD}  ${title}${RESET}"
    echo -e "${BOLD}${line}${RESET}\n"
}

# ---------------------------------------------------------------------------
# Prerequisite / dependency checks
# ---------------------------------------------------------------------------

# check_command <cmd> [install-hint]
# Exits with error if <cmd> is not found on PATH.
check_command() {
    local cmd="$1"
    local hint="${2:-Install '${cmd}' and ensure it is on your PATH.}"

    if ! command -v "$cmd" &>/dev/null; then
        log_error "Required command not found: ${BOLD}${cmd}${RESET}"
        log_error "Hint: ${hint}"
        return 1
    fi
    log_info "Found dependency: ${cmd} ($(command -v "$cmd"))"
}

# check_all_commands <cmd1> <cmd2> ...
# Validates every listed command; accumulates failures before exiting.
check_all_commands() {
    local failed=0
    for cmd in "$@"; do
        check_command "$cmd" || (( failed++ )) || true
    done
    if (( failed > 0 )); then
        log_error "${failed} missing prerequisite(s). Aborting."
        return 1
    fi
}

# ---------------------------------------------------------------------------
# YAML / config validation helpers
# ---------------------------------------------------------------------------

# require_file <path>
# Asserts that a file exists and is readable.
require_file() {
    local path="$1"
    if [[ ! -f "$path" ]]; then
        log_error "Required file not found: ${path}"
        return 1
    fi
    if [[ ! -r "$path" ]]; then
        log_error "File is not readable: ${path}"
        return 1
    fi
}

# require_dir <path>
# Asserts that a directory exists.
require_dir() {
    local path="$1"
    if [[ ! -d "$path" ]]; then
        log_error "Required directory not found: ${path}"
        return 1
    fi
}

# ensure_dir <path>
# Creates a directory (and parents) if it does not already exist.
ensure_dir() {
    local path="$1"
    if [[ ! -d "$path" ]]; then
        mkdir -p "$path"
        log_info "Created directory: ${path}"
    fi
}

# ---------------------------------------------------------------------------
# Azure / environment variable guards
# ---------------------------------------------------------------------------

# require_env <VAR_NAME> ...
# Exits if any listed environment variable is unset or empty.
require_env() {
    local failed=0
    for var in "$@"; do
        if [[ -z "${!var:-}" ]]; then
            log_error "Environment variable not set or empty: ${BOLD}${var}${RESET}"
            (( failed++ )) || true
        fi
    done
    if (( failed > 0 )); then
        log_error "Set the missing variable(s) before running this script."
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Retry helper
# ---------------------------------------------------------------------------

# retry <max_attempts> <delay_seconds> <command> [args...]
# Retries a command up to max_attempts times with a fixed delay between tries.
retry() {
    local max_attempts="$1"
    local delay="$2"
    shift 2
    local attempt=1

    until "$@"; do
        if (( attempt >= max_attempts )); then
            log_error "Command failed after ${max_attempts} attempt(s): $*"
            return 1
        fi
        log_warn "Attempt ${attempt}/${max_attempts} failed. Retrying in ${delay}s..."
        sleep "$delay"
        (( attempt++ ))
    done
    log_success "Command succeeded on attempt ${attempt}: $*"
}

# ---------------------------------------------------------------------------
# String / naming helpers
# ---------------------------------------------------------------------------

# slugify <string>
# Converts a string to lowercase, replacing spaces and underscores with hyphens.
# Non-alphanumeric characters (except hyphens) are removed.
slugify() {
    echo "$1" \
        | tr '[:upper:]' '[:lower:]' \
        | sed -E 's/[[:space:]_]+/-/g' \
        | sed -E 's/[^a-z0-9-]//g' \
        | sed -E 's/-{2,}/-/g' \
        | sed -E 's/^-|-$//g'
}

# sanitize_storage_name <string>
# Azure storage account names: lowercase alphanumeric, 3-24 chars.
sanitize_storage_name() {
    local raw
    raw=$(echo "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]//g')
    echo "${raw:0:24}"
}
