#!/usr/bin/env bash
# lib/entra.sh - Entra ID group provisioning and license assignment functions

set -euo pipefail

# Ensure required utilities are loaded
if [[ -z "${UTILS_LOADED:-}" ]]; then
  source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"
fi

if [[ -z "${CONFIG_LOADED:-}" ]]; then
  source "$(dirname "${BASH_SOURCE[0]}")/config.sh"
fi

ENTRA_LOADED=true

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

# _az_group_exists <display_name>
# Returns 0 if a group with the given display name already exists, 1 otherwise.
_az_group_exists() {
  local display_name="$1"
  local count
  count=$(az ad group list \
    --filter "displayName eq '${display_name}'" \
    --query "length(@)" \
    --output tsv 2>/dev/null || echo 0)
  [[ "${count}" -gt 0 ]]
}

# _get_group_object_id <display_name>
# Prints the objectId of an existing Entra ID group.
_get_group_object_id() {
  local display_name="$1"
  az ad group list \
    --filter "displayName eq '${display_name}'" \
    --query "[0].id" \
    --output tsv 2>/dev/null
}

# _get_sku_id <sku_part_number>
# Resolves a license SKU part number (e.g. "ENTERPRISEPREMIUM") to its GUID.
_get_sku_id() {
  local sku_part="$1"
  az rest \
    --method GET \
    --uri "https://graph.microsoft.com/v1.0/subscribedSkus" \
    --query "value[?skuPartNumber=='${sku_part}'].skuId | [0]" \
    --output tsv 2>/dev/null
}

# ---------------------------------------------------------------------------
# Public functions
# ---------------------------------------------------------------------------

# entra_create_group <display_name> <mail_nickname> <description>
# Idempotently creates an Entra ID security group and prints its objectId.
entra_create_group() {
  local display_name="$1"
  local mail_nickname="$2"
  local description="${3:-Managed by entra-workspace-bootstrapper}"

  log_info "Provisioning Entra ID group: ${display_name}"

  if _az_group_exists "${display_name}"; then
    log_warn "Group '${display_name}' already exists — skipping creation."
    _get_group_object_id "${display_name}"
    return 0
  fi

  local object_id
  object_id=$(az ad group create \
    --display-name "${display_name}" \
    --mail-nickname "${mail_nickname}" \
    --description "${description}" \
    --security-enabled true \
    --mail-enabled false \
    --query "id" \
    --output tsv)

  if [[ -z "${object_id}" ]]; then
    log_error "Failed to create Entra ID group '${display_name}'."
    return 1
  fi

  log_success "Created group '${display_name}' (objectId: ${object_id})"
  echo "${object_id}"
}

# entra_assign_license <group_object_id> <sku_part_number>
# Assigns a Microsoft 365 license SKU to a group via the Graph API.
entra_assign_license() {
  local group_id="$1"
  local sku_part="$2"

  log_info "Resolving SKU for license: ${sku_part}"

  local sku_id
  sku_id=$(_get_sku_id "${sku_part}")

  if [[ -z "${sku_id}" ]]; then
    log_error "SKU '${sku_part}' not found in subscribed SKUs. Verify your tenant licenses."
    return 1
  fi

  log_info "Assigning license '${sku_part}' (${sku_id}) to group ${group_id}"

  az rest \
    --method POST \
    --uri "https://graph.microsoft.com/v1.0/groups/${group_id}/assignLicense" \
    --headers "Content-Type=application/json" \
    --body "{
      \"addLicenses\": [{\"skuId\": \"${sku_id}\"}],
      \"removeLicenses\": []
    }" \
    --output none

  log_success "License '${sku_part}' assigned to group ${group_id}."
}

# entra_add_member <group_object_id> <user_principal_name>
# Adds a user to an Entra ID group if not already a member.
entra_add_member() {
  local group_id="$1"
  local upn="$2"

  log_info "Adding member '${upn}' to group ${group_id}"

  local user_id
  user_id=$(az ad user show \
    --id "${upn}" \
    --query "id" \
    --output tsv 2>/dev/null || true)

  if [[ -z "${user_id}" ]]; then
    log_warn "User '${upn}' not found in directory — skipping."
    return 0
  fi

  # Check existing membership
  local is_member
  is_member=$(az ad group member check \
    --group "${group_id}" \
    --member-id "${user_id}" \
    --query "value" \
    --output tsv 2>/dev/null || echo false)

  if [[ "${is_member}" == "true" ]]; then
    log_warn "User '${upn}' is already a member — skipping."
    return 0
  fi

  az ad group member add \
    --group "${group_id}" \
    --member-id "${user_id}" \
    --output none

  log_success "Added '${upn}' to group ${group_id}."
}

# entra_provision_groups_from_config
# Reads the loaded YAML config and provisions all declared groups with licenses.
entra_provision_groups_from_config() {
  log_info "Starting Entra ID group provisioning from config..."

  local groups_raw
  groups_raw=$(config_get "groups")

  if [[ -z "${groups_raw}" || "${groups_raw}" == "null" ]]; then
    log_warn "No groups defined in config — nothing to provision."
    return 0
  fi

  local group_count
  group_count=$(config_get_array_length "groups")

  local i
  for (( i=0; i<group_count; i++ )); do
    local name mail_nickname description license members_raw
    name=$(config_get "groups[${i}].name")
    mail_nickname=$(config_get "groups[${i}].mail_nickname")
    description=$(config_get "groups[${i}].description" || echo "")
    license=$(config_get "groups[${i}].license" || echo "")
    members_raw=$(config_get "groups[${i}].members" || echo "")

    if [[ -z "${name}" || -z "${mail_nickname}" ]]; then
      log_warn "Group at index ${i} is missing 'name' or 'mail_nickname' — skipping."
      continue
    fi

    local object_id
    object_id=$(entra_create_group "${name}" "${mail_nickname}" "${description}")

    if [[ -n "${license}" && "${license}" != "null" ]]; then
      entra_assign_license "${object_id}" "${license}"
    fi

    # Provision members if any are declared
    local member_count
    member_count=$(config_get_array_length "groups[${i}].members" || echo 0)
    local j
    for (( j=0; j<member_count; j++ )); do
      local upn
      upn=$(config_get "groups[${i}].members[${j}]")
      if [[ -n "${upn}" && "${upn}" != "null" ]]; then
        entra_add_member "${object_id}" "${upn}"
      fi
    done
  done

  log_success "Entra ID group provisioning complete."
}
