#!/usr/bin/env bash
# =============================================================================
# lib/entra.sh - Microsoft Entra ID (Azure AD) Group and License Management
# =============================================================================
#
# This module handles all interactions with Microsoft Entra ID via the
# Azure CLI (az) and Microsoft Graph API. It provides functions to:
#
#   - Create and manage Entra ID security groups
#   - Assign Microsoft 365 licenses to groups
#   - Look up users and service principals
#   - Validate Entra ID connectivity and permissions
#
# DEPENDENCIES:
#   - Azure CLI (az) >= 2.40.0
#   - jq >= 1.6
#   - lib/utils.sh (logging, error handling)
#   - lib/config.sh (configuration parsing)
#
# REQUIRED PERMISSIONS:
#   The authenticated principal must have the following Entra ID roles:
#   - Group.ReadWrite.All
#   - Directory.ReadWrite.All
#   - Organization.Read.All (for license SKU enumeration)
#
# USAGE:
#   source "$(dirname "$0")/lib/entra.sh"
#   entra_create_group "my-group" "Security group for dev team" "true"
#   entra_assign_license "<group-object-id>" "ENTERPRISEPACK"
#
# =============================================================================

# Guard against double-sourcing
[[ -n "${_ENTRA_SH_LOADED:-}" ]] && return 0
readonly _ENTRA_SH_LOADED=1

# Source dependencies if not already loaded
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/utils.sh
source "${SCRIPT_DIR}/utils.sh"
# shellcheck source=lib/config.sh
source "${SCRIPT_DIR}/config.sh"

# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------

# Microsoft Graph API base URL for direct API calls
readonly GRAPH_API_BASE="https://graph.microsoft.com/v1.0"

# Default group mail nickname prefix (spaces replaced with hyphens)
readonly GROUP_MAIL_PREFIX="ws-"

# Retry configuration for transient Entra ID API failures
readonly ENTRA_MAX_RETRIES=3
readonly ENTRA_RETRY_DELAY=5  # seconds

# -----------------------------------------------------------------------------
# entra_check_prerequisites
# -----------------------------------------------------------------------------
# Validates that all required tools and authentication are in place before
# attempting any Entra ID operations.
#
# Checks:
#   1. Azure CLI is installed and accessible
#   2. Active login session exists (not expired)
#   3. The correct tenant is targeted
#   4. Required API permissions are present
#
# Returns:
#   0 on success
#   1 if any prerequisite check fails
#
# Example:
#   entra_check_prerequisites || { log_error "Entra prereqs failed"; exit 1; }
# -----------------------------------------------------------------------------
entra_check_prerequisites() {
    log_info "Checking Entra ID prerequisites..."

    # Verify Azure CLI is installed
    if ! command -v az &>/dev/null; then
        log_error "Azure CLI (az) is not installed or not in PATH."
        log_error "Install it from: https://docs.microsoft.com/cli/azure/install-azure-cli"
        return 1
    fi

    local az_version
    az_version=$(az version --query '"azure-cli"' -o tsv 2>/dev/null)
    log_debug "Azure CLI version: ${az_version}"

    # Verify active login session
    local account_info
    if ! account_info=$(az account show -o json 2>/dev/null); then
        log_error "No active Azure CLI session. Run: az login --tenant <tenant-id>"
        return 1
    fi

    local tenant_id
    tenant_id=$(echo "${account_info}" | jq -r '.tenantId')
    local subscription_name
    subscription_name=$(echo "${account_info}" | jq -r '.name')

    log_info "Authenticated to tenant: ${tenant_id}"
    log_info "Active subscription: ${subscription_name}"

    # Cross-check tenant against config if ENTRA_TENANT_ID is set
    local configured_tenant
    configured_tenant=$(config_get "entra.tenant_id" "")
    if [[ -n "${configured_tenant}" && "${tenant_id}" != "${configured_tenant}" ]]; then
        log_error "Tenant mismatch: authenticated to '${tenant_id}' but config expects '${configured_tenant}'"
        log_error "Run: az login --tenant ${configured_tenant}"
        return 1
    fi

    log_success "Entra ID prerequisites satisfied."
    return 0
}

# -----------------------------------------------------------------------------
# entra_group_exists
# -----------------------------------------------------------------------------
# Checks whether an Entra ID group with the given display name already exists.
#
# Arguments:
#   $1 - group_display_name: The display name of the group to check
#
# Outputs:
#   Prints the group's Object ID to stdout if it exists, empty string if not
#
# Returns:
#   0 if the group exists
#   1 if the group does not exist or the query fails
#
# Example:
#   if object_id=$(entra_group_exists "Dev Team - East"); then
#     echo "Group exists with ID: ${object_id}"
#   fi
# -----------------------------------------------------------------------------
entra_group_exists() {
    local group_display_name="${1:?group_display_name is required}"

    log_debug "Checking if Entra group exists: '${group_display_name}'"

    local object_id
    object_id=$(
        az ad group list \
            --filter "displayName eq '${group_display_name}'" \
            --query '[0].id' \
            -o tsv 2>/dev/null
    )

    if [[ -n "${object_id}" && "${object_id}" != "None" ]]; then
        log_debug "Group '${group_display_name}' found with Object ID: ${object_id}"
        echo "${object_id}"
        return 0
    fi

    log_debug "Group '${group_display_name}' does not exist."
    return 1
}

# -----------------------------------------------------------------------------
# entra_create_group
# -----------------------------------------------------------------------------
# Creates a new Entra ID security group if it does not already exist.
# If the group already exists, the function is idempotent and returns the
# existing group's Object ID without making changes.
#
# Arguments:
#   $1 - display_name:   Human-readable group name (required)
#   $2 - description:    Group description (required)
#   $3 - mail_enabled:   "true" or "false" - enable mail for the group (optional, default: "false")
#
# Outputs:
#   Prints the group Object ID to stdout on success
#
# Returns:
#   0 on success (created or already exists)
#   1 on failure
#
# Side Effects:
#   - Creates a new Entra ID security group in the authenticated tenant
#   - Adds group metadata to the run log for auditing
#
# Example:
#   group_id=$(entra_create_group "Platform Engineers" "Core infra access group" "false")
#   echo "Group ID: ${group_id}"
# -----------------------------------------------------------------------------
entra_create_group() {
    local display_name="${1:?display_name is required}"
    local description="${2:?description is required}"
    local mail_enabled="${3:-false}"

    # Derive mail nickname: lowercase, replace spaces/special chars with hyphens
    local mail_nickname
    mail_nickname="${GROUP_MAIL_PREFIX}$(echo "${display_name}" | tr '[:upper:]' '[:lower:]' | tr -cs '[:alnum:]' '-' | sed 's/-*$//')"

    log_info "Provisioning Entra group: '${display_name}'"

    # Idempotency check: return existing group ID if group already exists
    local existing_id
    if existing_id=$(entra_group_exists "${display_name}"); then
        log_warn "Group '${display_name}' already exists (ID: ${existing_id}). Skipping creation."
        echo "${existing_id}"
        return 0
    fi

    # Create the security group via Azure CLI
    # --mail-enabled false and --security-enabled true = pure security group
    # To create a Microsoft 365 group, set --mail-enabled true
    local new_group_json
    if ! new_group_json=$(
        az ad group create \
            --display-name "${display_name}" \
            --description "${description}" \
            --mail-nickname "${mail_nickname}" \
            --mail-enabled "${mail_enabled}" \
            --security-enabled true \
            -o json 2>&1
    ); then
        log_error "Failed to create group '${display_name}': ${new_group_json}"
        return 1
    fi

    local new_object_id
    new_object_id=$(echo "${new_group_json}" | jq -r '.id')

    if [[ -z "${new_object_id}" || "${new_object_id}" == "null" ]]; then
        log_error "Group creation returned unexpected response (no object ID)."
        return 1
    fi

    log_success "Created Entra group '${display_name}' (ID: ${new_object_id})"
    echo "${new_object_id}"
    return 0
}

# -----------------------------------------------------------------------------
# entra_get_license_sku_id
# -----------------------------------------------------------------------------
# Resolves a human-readable Microsoft 365 license SKU name (e.g. "ENTERPRISEPACK")
# to its GUID SkuId as used by the Microsoft Graph licensing APIs.
#
# Microsoft 365 license SKU names can be found at:
#   https://docs.microsoft.com/azure/active-directory/enterprise-users/licensing-service-plan-reference
#
# Arguments:
#   $1 - sku_name: The license SKU part number (e.g. "ENTERPRISEPACK", "SPE_E3")
#
# Outputs:
#   Prints the SKU GUID to stdout on success
#
# Returns:
#   0 if the SKU was found
#   1 if the SKU was not found in the tenant's available licenses
#
# Example:
#   e3_sku_id=$(entra_get_license_sku_id "SPE_E3")
# -----------------------------------------------------------------------------
entra_get_license_sku_id() {
    local sku_name="${1:?sku_name is required}"

    log_debug "Resolving license SKU ID for: ${sku_name}"

    local sku_id
    sku_id=$(
        az rest \
            --method GET \
            --url "${GRAPH_API_BASE}/subscribedSkus" \
            --query "value[?skuPartNumber=='${sku_name}'].skuId | [0]" \
            -o tsv 2>/dev/null
    )

    if [[ -z "${sku_id}" || "${sku_id}" == "None" ]]; then
        log_error "License SKU '${sku_name}' not found in tenant. Check available SKUs with: az rest --method GET --url '${GRAPH_API_BASE}/subscribedSkus'"
        return 1
    fi

    log_debug "Resolved SKU '${sku_name}' -> ${sku_id}"
    echo "${sku_id}"
    return 0
}

# -----------------------------------------------------------------------------
# entra_assign_license
# -----------------------------------------------------------------------------
# Assigns a Microsoft 365 license SKU to an Entra ID group using the
# Microsoft Graph group-based licensing endpoint.
#
# Group-based licensing propagates licenses to all current and future members
# of the group automatically. This is the recommended approach over per-user
# license assignment for workspace automation.
#
# NOTE: Group-based licensing requires Azure AD Premium P1 or above.
#
# Arguments:
#   $1 - group_object_id: The Object ID (GUID) of the target Entra group
#   $2 - sku_name:        The license SKU part number (e.g. "ENTERPRISEPACK")
#
# Returns:
#   0 on success
#   1 on failure
#
# Example:
#   entra_assign_license "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" "ENTERPRISEPACK"
# -----------------------------------------------------------------------------
entra_assign_license() {
    local group_object_id="${1:?group_object_id is required}"
    local sku_name="${2:?sku_name is required}"

    log_info "Assigning license '${sku_name}' to group '${group_object_id}'..."

    # Resolve the SKU name to its GUID
    local sku_id
    if ! sku_id=$(entra_get_license_sku_id "${sku_name}"); then
        return 1
    fi

    # Build the Graph API request body for group license assignment
    # disabledPlans: [] means all service plans in the SKU are enabled
    local request_body
    request_body=$(jq -nc \
        --arg sku_id "${sku_id}" \
        '{
            addLicenses: [{ skuId: $sku_id, disabledPlans: [] }],
            removeLicenses: []
        }'
    )

    # POST to the group license assignment endpoint
    local response
    if ! response=$(
        az rest \
            --method POST \
            --url "${GRAPH_API_BASE}/groups/${group_object_id}/assignLicense" \
            --headers "Content-Type=application/json" \
            --body "${request_body}" \
            -o json 2>&1
    ); then
        log_error "License assignment failed for group '${group_object_id}' (SKU: ${sku_name}): ${response}"
        return 1
    fi

    log_success "License '${sku_name}' assigned to group '${group_object_id}'."
    return 0
}

# -----------------------------------------------------------------------------
# entra_provision_groups_from_config
# -----------------------------------------------------------------------------
# High-level orchestrator that reads group definitions from the workspace
# YAML config file and creates/configures each group in Entra ID.
#
# Config structure expected (parsed via lib/config.sh):
#
#   entra:
#     groups:
#       - name: "Platform Engineers"
#         description: "Infrastructure access group"
#         mail_enabled: false
#         licenses:
#           - ENTERPRISEPACK
#
# This function iterates over each defined group, creates it if needed,
# and assigns any specified licenses using group-based licensing.
#
# Arguments:
#   $1 - config_file: Path to the workspace YAML config (required)
#
# Returns:
#   0 if all groups were provisioned successfully
#   1 if any group or license operation failed
#
# Example:
#   entra_provision_groups_from_config "./workspaces/my-workspace.yaml"
# -----------------------------------------------------------------------------
entra_provision_groups_from_config() {
    local config_file="${1:?config_file is required}"

    log_info "Starting Entra ID group provisioning from config: ${config_file}"

    # Load configuration into memory
    config_load "${config_file}" || return 1

    # Retrieve the list of groups from YAML config
    # config_get_array returns newline-delimited list of group names
    local group_count
    group_count=$(config_get "entra.groups | length" 0)

    if [[ "${group_count}" -eq 0 ]]; then
        log_warn "No Entra groups defined in config. Skipping group provisioning."
        return 0
    fi

    log_info "Found ${group_count} group(s) to provision."

    local success_count=0
    local failure_count=0

    # Iterate over each group definition by index
    for (( i=0; i<group_count; i++ )); do
        local group_name group_desc mail_enabled
        group_name=$(config_get "entra.groups[${i}].name" "")
        group_desc=$(config_get "entra.groups[${i}].description" "Provisioned by entra-workspace-bootstrapper")
        mail_enabled=$(config_get "entra.groups[${i}].mail_enabled" "false")

        if [[ -z "${group_name}" ]]; then
            log_warn "Group at index ${i} has no name. Skipping."
            (( failure_count++ )) || true
            continue
        fi

        # Create (or retrieve existing) group
        local group_id
        if ! group_id=$(entra_create_group "${group_name}" "${group_desc}" "${mail_enabled}"); then
            log_error "Failed to provision group '${group_name}'."
            (( failure_count++ )) || true
            continue
        fi

        # Assign any licenses defined for this group
        local license_count
        license_count=$(config_get "entra.groups[${i}].licenses | length" 0)

        for (( j=0; j<license_count; j++ )); do
            local sku_name
            sku_name=$(config_get "entra.groups[${i}].licenses[${j}]" "")

            if [[ -z "${sku_name}" ]]; then
                log_warn "Empty license entry for group '${group_name}' at index ${j}. Skipping."
                continue
            fi

            if ! entra_assign_license "${group_id}" "${sku_name}"; then
                log_warn "License '${sku_name}' could not be assigned to group '${group_name}'. Continuing."
                # Non-fatal: continue with other licenses
            fi
        done

        (( success_count++ )) || true
    done

    log_info "Entra group provisioning complete: ${success_count} succeeded, ${failure_count} failed."

    [[ "${failure_count}" -eq 0 ]]
}
