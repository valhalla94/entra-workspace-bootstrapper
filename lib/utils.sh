#!/usr/bin/env bash
# lib/utils.sh - Shared utility functions for entra-workspace-bootstrapper

set -euo pipefail

# ---------------------------------------------------------------------------
# Colour codes (safe fallback when not in a terminal)
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
    readonly CLR_RESET="\033[0m"
    readonly CLR_RED="\033[0;31m"
    readonly CLR_YELLOW="\033[0;33m"
    readonly CLR_GREEN="\033[0;32m"
    readonly CLR_CYAN="\033[0;36m"
    readonly CLR_GREY="\033[0;90m"
else
    readonly CLR_RESET=""
    readonly CLR_RED=""
    readonly CLR_YELLOW=""
    readonly CLR_GREEN=""
    readonly CLR_CYAN=""
    readonly CLR_GREY=""
fi

# ---------------------------------------------------------------------------
# LOG_LEVEL controls verbosity: DEBUG=0  INFO=1  WARN=2  ERROR=3
# ---------------------------------------------------------------------------
LOG_LEVEL="${LOG_LEVEL:-1}"

log_debug() {
    [[ "$LOG_LEVEL" -le 0 ]] || return 0
    echo -e "${CLR_GREY}[DEBUG] $*${CLR_RESET}" >&2
}

log_info() {
    [[ "$LOG_LEVEL" -le 1 ]] || return 0
    echo -e "${CLR_CYAN}[INFO]  $*${CLR_RESET}"
}

log_warn() {
    [[ "$LOG_LEVEL" -le 2 ]] || return 0
    echo -e "${CLR_YELLOW}[WARN]  $*${CLR_RESET}" >&2
}

log_error() {
    echo -e "${CLR_RED}[ERROR] $*${CLR_RESET}" >&2
}

log_success() {
    echo -e "${CLR_GREEN}[OK]    $*${CLR_RESET}"
}

# ---------------------------------------------------------------------------
# die  - Print an error message and exit with a non-zero status
#   Usage: die <message> [exit_code]
# ---------------------------------------------------------------------------
die() {
    local msg="${1:-An unexpected error occurred}"
    local code="${2:-1}"
    log_error "$msg"
    exit "$code"
}

# ---------------------------------------------------------------------------
# require_cmd  - Assert that one or more CLI tools are available in PATH
#   Usage: require_cmd az terraform docker
# ---------------------------------------------------------------------------
require_cmd() {
    local missing=()
    for cmd in "$@"; do
        if ! command -v "$cmd" &>/dev/null; then
            missing+=("$cmd")
        fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        die "Required command(s) not found in PATH: ${missing[*]}"
    fi
}

# ---------------------------------------------------------------------------
# confirm  - Prompt the user for a yes/no answer
#   Usage: confirm "Proceed?" && do_something
# ---------------------------------------------------------------------------
confirm() {
    local prompt="${1:-Are you sure?} [y/N] "
    local reply
    read -r -p "$prompt" reply
    case "$reply" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        *) return 1 ;;
    esac
}

# ---------------------------------------------------------------------------
# retry  - Re-run a command up to N times with an optional delay between
#          attempts.  Useful for flaky network calls (az, terraform init).
#
#   Usage: retry <attempts> <delay_seconds> <command> [args...]
# ---------------------------------------------------------------------------
retry() {
    local max_attempts="${1:-3}"
    local delay="${2:-5}"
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
    return 0
}

# ---------------------------------------------------------------------------
# slugify  - Convert a string to a lowercase, hyphen-separated slug suitable
#            for use in Azure resource names.
#
#   Usage: slugified="$(slugify "My Cool Workspace")"
# ---------------------------------------------------------------------------
slugify() {
    local input="${1:-}"
    echo "$input" \
        | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9]/-/g' \
              -e 's/--\+/-/g'      \
              -e 's/^-//'          \
              -e 's/-$//'
}

# ---------------------------------------------------------------------------
# ensure_dir  - Create a directory (and parents) if it doesn't already exist.
#
#   Usage: ensure_dir /path/to/dir
# ---------------------------------------------------------------------------
ensure_dir() {
    local dir="${1:-}"
    [[ -z "$dir" ]] && die "ensure_dir: no directory specified"
    if [[ ! -d "$dir" ]]; then
        mkdir -p "$dir"
        log_debug "Created directory: $dir"
    fi
}

# ---------------------------------------------------------------------------
# timestamp  - Emit an ISO-8601-ish UTC timestamp string
# ---------------------------------------------------------------------------
timestamp() {
    date -u '+%Y-%m-%dT%H:%M:%SZ'
}
