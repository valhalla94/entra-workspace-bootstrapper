#!/usr/bin/env bash
# lib/utils.sh — Shared utility functions for entra-workspace-bootstrapper

set -euo pipefail

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------

LOG_LEVEL="${LOG_LEVEL:-INFO}"

_log() {
    local level="$1"
    local message="$2"
    local timestamp
    timestamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
    printf "[%s] [%-5s] %s\n" "$timestamp" "$level" "$message" >&2
}

log_info()  { _log "INFO"  "$*"; }
log_warn()  { _log "WARN"  "$*"; }
log_error() { _log "ERROR" "$*"; }
log_debug() {
    [[ "$LOG_LEVEL" == "DEBUG" ]] && _log "DEBUG" "$*" || true
}

# ---------------------------------------------------------------------------
# Dependency checking
# ---------------------------------------------------------------------------

# check_deps <cmd1> <cmd2> ...
# Exits non-zero if any required command is not found in PATH.
check_deps() {
    local missing=()
    for cmd in "$@"; do
        if ! command -v "$cmd" &>/dev/null; then
            missing+=("$cmd")
        fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "Missing required dependencies: ${missing[*]}"
        log_error "Please install them and re-run the bootstrapper."
        return 1
    fi
    log_debug "All required dependencies found: $*"
}

# ---------------------------------------------------------------------------
# YAML / config helpers (requires 'yq' v4+)
# ---------------------------------------------------------------------------

# yaml_get <file> <expression>
# Thin wrapper around yq to read a single value from a YAML file.
yaml_get() {
    local file="$1"
    local expr="$2"
    yq eval "$expr" "$file"
}

# yaml_keys <file> <expression>
# Returns a newline-separated list of keys/items from a YAML array or map.
yaml_keys() {
    local file="$1"
    local expr="$2"
    yq eval "${expr} | keys | .[]" "$file"
}

# ---------------------------------------------------------------------------
# Filesystem helpers
# ---------------------------------------------------------------------------

# ensure_dir <path>
# Creates directory (and parents) if it does not already exist.
ensure_dir() {
    local dir="$1"
    if [[ ! -d "$dir" ]]; then
        mkdir -p "$dir"
        log_debug "Created directory: $dir"
    fi
}

# write_file <path> <content>
# Writes content to a file, creating parent directories as needed.
# Overwrites any existing file at that path.
write_file() {
    local path="$1"
    local content="$2"
    ensure_dir "$(dirname "$path")"
    printf '%s' "$content" > "$path"
    log_debug "Wrote file: $path"
}

# ---------------------------------------------------------------------------
# String helpers
# ---------------------------------------------------------------------------

# slugify <string>
# Converts a string to lowercase with hyphens, suitable for Azure/Entra names.
slugify() {
    echo "$*" \
        | tr '[:upper:]' '[:lower:]' \
        | sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//'
}

# require_var <var_name>
# Asserts that an environment variable is non-empty.
require_var() {
    local var_name="$1"
    local value="${!var_name:-}"
    if [[ -z "$value" ]]; then
        log_error "Required environment variable '$var_name' is not set or empty."
        return 1
    fi
}
