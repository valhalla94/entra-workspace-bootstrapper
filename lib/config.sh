#!/usr/bin/env bash
# lib/config.sh - YAML configuration parsing and validation utilities
# Part of entra-workspace-bootstrapper

set -euo pipefail

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
readonly CONFIG_REQUIRED_KEYS=("workspace_name" "tenant_id" "subscription_id" "region")
readonly CONFIG_OPTIONAL_KEYS=("license_sku" "groups" "docker" "terraform")

# ---------------------------------------------------------------------------
# parse_yaml
#   A lightweight YAML-to-bash-variable parser that handles simple key:value
#   pairs and shallow nested blocks (one level deep).  Complex YAML (anchors,
#   multiline scalars, etc.) is NOT supported.
#
#   Usage: parse_yaml <file> [prefix]
#   Exports variables as: <PREFIX>_<KEY>=<value>
# ---------------------------------------------------------------------------
parse_yaml() {
    local yaml_file="${1:-}"
    local prefix="${2:-CFG}"

    if [[ -z "$yaml_file" ]]; then
        log_error "parse_yaml: no YAML file specified"
        return 1
    fi

    if [[ ! -f "$yaml_file" ]]; then
        log_error "parse_yaml: file not found: $yaml_file"
        return 1
    fi

    local parent=""
    local line key value

    while IFS= read -r line || [[ -n "$line" ]]; do
        # Skip blank lines and comments
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ "$line" =~ ^[[:space:]]*$ ]]  && continue

        # Detect top-level block headers (no leading spaces, ends with ':')
        if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*):([[:space:]]*$) ]]; then
            parent="${BASH_REMATCH[1]}"
            continue
        fi

        # Detect indented key: value pairs
        if [[ "$line" =~ ^[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*:[[:space:]]*(.*) ]]; then
            key="${BASH_REMATCH[1]}"
            value="${BASH_REMATCH[2]}"
            # Strip surrounding quotes if present
            value="$(echo "$value" | sed -e 's/^["'\'']//' -e 's/["'\''$]//')"
            if [[ -n "$parent" ]]; then
                local var_name="${prefix}_${parent}_${key}"
            else
                local var_name="${prefix}_${key}"
            fi
            # Export the variable so callers can access it
            export "${var_name}"="${value}"
            continue
        fi

        # Detect top-level key: value pairs
        if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*:[[:space:]]+(.*) ]]; then
            parent=""
            key="${BASH_REMATCH[1]}"
            value="${BASH_REMATCH[2]}"
            value="$(echo "$value" | sed -e 's/^["'\'']//' -e 's/["'\''$]//')"
            export "${prefix}_${key}"="${value}"
            continue
        fi

    done < "$yaml_file"

    log_debug "Parsed YAML config: $yaml_file (prefix=${prefix})"
}

# ---------------------------------------------------------------------------
# parse_yaml_list
#   Extracts a YAML sequence under a given key and populates a bash array.
#   Supports simple dash-prefixed list items.
#
#   Usage: parse_yaml_list <file> <key> <array_name>
#   Example: parse_yaml_list workspace.yaml groups my_groups
# ---------------------------------------------------------------------------
parse_yaml_list() {
    local yaml_file="${1:-}"
    local list_key="${2:-}"
    local array_name="${3:-YAML_LIST}"

    if [[ -z "$yaml_file" || -z "$list_key" ]]; then
        log_error "parse_yaml_list: missing required arguments"
        return 1
    fi

    if [[ ! -f "$yaml_file" ]]; then
        log_error "parse_yaml_list: file not found: $yaml_file"
        return 1
    fi

    local -a items=()
    local in_block=0
    local line

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ "$line" =~ ^[[:space:]]*$ ]]  && continue

        # Detect the target block header
        if [[ "$line" =~ ^${list_key}:[[:space:]]*$ ]]; then
            in_block=1
            continue
        fi

        if [[ $in_block -eq 1 ]]; then
            # A new top-level key signals the end of the block
            if [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*: ]]; then
                in_block=0
                break
            fi
            # Capture list items prefixed with '  -'
            if [[ "$line" =~ ^[[:space:]]+-[[:space:]]+(.*) ]]; then
                local item="${BASH_REMATCH[1]}"
                item="$(echo "$item" | sed -e 's/^["'\'']//' -e 's/["'\''$]//')"
                items+=("$item")
            fi
        fi
    done < "$yaml_file"

    # Dynamically assign the collected items to the caller-supplied array name
    # shellcheck disable=SC2086
    eval "${array_name}=(\"${items[*]//\"/\\\"}\")" 2>/dev/null || {
        # Fallback: assign element by element
        eval "${array_name}=()"
        local idx
        for idx in "${!items[@]}"; do
            eval "${array_name}+=(\"${items[$idx]}\")"
        done
    }

    log_debug "Parsed list '${list_key}' -> ${#items[@]} item(s)"
    return 0
}

# ---------------------------------------------------------------------------
# validate_config
#   Checks that all CONFIG_REQUIRED_KEYS are present after parse_yaml.
#   Expects variables of the form ${prefix}_<key> to be exported.
#
#   Usage: validate_config [prefix]
# ---------------------------------------------------------------------------
validate_config() {
    local prefix="${1:-CFG}"
    local missing=()
    local key var_name

    for key in "${CONFIG_REQUIRED_KEYS[@]}"; do
        var_name="${prefix}_${key}"
        if [[ -z "${!var_name:-}" ]]; then
            missing+=("$key")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "Config validation failed. Missing required keys: ${missing[*]}"
        return 1
    fi

    log_info "Config validation passed for prefix '${prefix}'"
    return 0
}

# ---------------------------------------------------------------------------
# load_config
#   Convenience wrapper: parse + validate a workspace YAML config in one call.
#
#   Usage: load_config <yaml_file> [prefix]
# ---------------------------------------------------------------------------
load_config() {
    local yaml_file="${1:-}"
    local prefix="${2:-CFG}"

    log_info "Loading workspace config: $yaml_file"
    parse_yaml "$yaml_file" "$prefix"
    validate_config "$prefix"
}

# ---------------------------------------------------------------------------
# dump_config
#   Prints all currently exported variables matching <prefix>_* for debugging.
#
#   Usage: dump_config [prefix]
# ---------------------------------------------------------------------------
dump_config() {
    local prefix="${1:-CFG}"
    log_debug "--- Resolved config (prefix=${prefix}) ---"
    while IFS='=' read -r name value; do
        if [[ "$name" == ${prefix}_* ]]; then
            log_debug "  ${name}=${value}"
        fi
    done < <(env | sort)
    log_debug "--- End config ---"
}
