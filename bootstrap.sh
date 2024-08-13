#!/usr/bin/env bash
# bootstrap.sh - entra-workspace-bootstrapper
# Provisions Entra ID groups, Terraform backends, and Docker environments
# from a declarative YAML config file.
#
# Usage: ./bootstrap.sh --config <path> [--dry-run] [--only <entra|terraform|docker>] [--destroy]

set -euo pipefail
IFS=$'\n\t'

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${SCRIPT_DIR}/lib"
TF_DIR="${SCRIPT_DIR}/terraform"
DOCKER_DIR="${SCRIPT_DIR}/docker"
OUTPUT_DIR="${SCRIPT_DIR}/.workspace"
PY_HELPER="${SCRIPT_DIR}/src/config_parser.py"

# Colour helpers
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Colour

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
log_info()  { echo -e "${BLUE}[INFO]${NC}  $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }
die()       { log_error "$*"; exit 1; }

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
CONFIG_FILE=""
DRY_RUN=false
ONLY=""
DESTROY=false

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
usage() {
    grep '^# Usage' "${BASH_SOURCE[0]}" | sed 's/^# //'
    exit 0
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --config)   CONFIG_FILE="$2"; shift 2 ;;
            --dry-run)  DRY_RUN=true;    shift     ;;
            --only)     ONLY="$2";       shift 2   ;;
            --destroy)  DESTROY=true;    shift     ;;
            -h|--help)  usage                      ;;
            *) die "Unknown argument: $1"           ;;
        esac
    done
    [[ -z "${CONFIG_FILE}" ]] && die "--config is required. Run with --help for usage."
    [[ ! -f "${CONFIG_FILE}" ]] && die "Config file not found: ${CONFIG_FILE}"
}

# ---------------------------------------------------------------------------
# Dependency checks
# ---------------------------------------------------------------------------
check_dependencies() {
    log_info "Checking dependencies..."
    local deps=(az terraform docker python3)
    local missing=()
    for dep in "${deps[@]}"; do
        if ! command -v "${dep}" &>/dev/null; then
            missing+=("${dep}")
        fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        die "Missing required tools: ${missing[*]}. Please install them and retry."
    fi
    log_ok "All dependencies satisfied."
}

# ---------------------------------------------------------------------------
# Config parsing (delegates to Python helper for YAML)
# ---------------------------------------------------------------------------
parse_config() {
    log_info "Parsing config: ${CONFIG_FILE}"
    # Export config values as shell variables via the Python helper
    # The helper prints KEY=VALUE lines that are safe to eval.
    local parsed
    parsed=$(python3 "${PY_HELPER}" --config "${CONFIG_FILE}" --output shell) \
        || die "Failed to parse config file."
    eval "${parsed}"
    log_ok "Config loaded for workspace: ${WS_NAME:-<unnamed>}"
}

# ---------------------------------------------------------------------------
# Entra ID: create security groups and assign M365 licenses
# ---------------------------------------------------------------------------
provision_entra() {
    log_info "[Entra ID] Provisioning security groups for workspace: ${WS_NAME}"

    # Read group definitions exported by parse_config
    # WS_GROUPS is expected as a colon-separated list: "GroupName:Description:LicenseSKU"
    IFS=';' read -ra GROUPS <<< "${WS_GROUPS:-}"

    for group_def in "${GROUPS[@]}"; do
        IFS=':' read -r g_name g_desc g_sku <<< "${group_def}"
        [[ -z "${g_name}" ]] && continue

        log_info "  Creating group: ${g_name}"
        if [[ "${DRY_RUN}" == true ]]; then
            log_warn "  [DRY-RUN] Would create group '${g_name}' with SKU '${g_sku}'"
            continue
        fi

        # Idempotent: check if group already exists
        local existing
        existing=$(az ad group list \
            --filter "displayName eq '${g_name}'" \
            --query "[0].id" -o tsv 2>/dev/null || true)

        local group_id
        if [[ -n "${existing}" ]]; then
            log_warn "  Group '${g_name}' already exists (${existing}), skipping creation."
            group_id="${existing}"
        else
            group_id=$(az ad group create \
                --display-name "${g_name}" \
                --mail-nickname "$(echo "${g_name}" | tr ' ' '-' | tr '[:upper:]' '[:lower:]')" \
                --description "${g_desc}" \
                --query id -o tsv)
            log_ok "  Created group '${g_name}' (${group_id})"
        fi

        # Assign Microsoft 365 license if SKU provided
        if [[ -n "${g_sku}" ]]; then
            log_info "  Assigning license SKU '${g_sku}' to group '${g_name}'"
            az rest \
                --method POST \
                --uri "https://graph.microsoft.com/v1.0/groups/${group_id}/assignLicense" \
                --body "{\"addLicenses\":[{\"skuId\":\"${g_sku}\"}],\"removeLicenses\":[]}" \
                --headers "Content-Type=application/json" &>/dev/null \
                && log_ok "  License assigned." \
                || log_warn "  License assignment failed (may require Graph API consent)."
        fi
    done
    log_ok "[Entra ID] Provisioning complete."
}

# ---------------------------------------------------------------------------
# Terraform: generate modules and apply remote state backend
# ---------------------------------------------------------------------------
provision_terraform() {
    log_info "[Terraform] Generating backend modules for workspace: ${WS_NAME}"

    local tf_workspace="${OUTPUT_DIR}/terraform/${WS_NAME}"
    mkdir -p "${tf_workspace}"

    # Generate main.tf from template by substituting placeholders
    sed \
        -e "s|__WS_NAME__|${WS_NAME}|g" \
        -e "s|__LOCATION__|${WS_LOCATION:-eastus}|g" \
        -e "s|__SUBSCRIPTION_ID__|${WS_SUBSCRIPTION_ID:-}|g" \
        -e "s|__STORAGE_SKU__|${WS_STORAGE_SKU:-Standard_LRS}|g" \
        "${TF_DIR}/templates/main.tf.tpl" \
        > "${tf_workspace}/main.tf"

    log_info "  Generated: ${tf_workspace}/main.tf"

    if [[ "${DRY_RUN}" == true ]]; then
        log_warn "[DRY-RUN] Would run: terraform -chdir=${tf_workspace} init && plan"
        return 0
    fi

    log_info "  Running terraform init..."
    terraform -chdir="${tf_workspace}" init -input=false -reconfigure \
        || die "terraform init failed."

    if [[ "${DESTROY}" == true ]]; then
        log_warn "  Running terraform destroy..."
        terraform -chdir="${tf_workspace}" destroy -auto-approve -input=false
        log_ok "[Terraform] Resources destroyed."
        return 0
    fi

    log_info "  Running terraform apply..."
    terraform -chdir="${tf_workspace}" apply -auto-approve -input=false \
        || die "terraform apply failed."

    # Export key outputs for downstream steps
    TF_STORAGE_ACCOUNT=$(terraform -chdir="${tf_workspace}" output -raw storage_account_name 2>/dev/null || true)
    TF_KEY_VAULT=$(terraform -chdir="${tf_workspace}" output -raw key_vault_name 2>/dev/null || true)
    TF_RESOURCE_GROUP=$(terraform -chdir="${tf_workspace}" output -raw resource_group_name 2>/dev/null || true)

    log_ok "[Terraform] Backend provisioned."
    log_ok "  Resource Group : ${TF_RESOURCE_GROUP}"
    log_ok "  Storage Account: ${TF_STORAGE_ACCOUNT}"
    log_ok "  Key Vault      : ${TF_KEY_VAULT}"
}

# ---------------------------------------------------------------------------
# Docker: scaffold cross-platform Docker Compose environment
# ---------------------------------------------------------------------------
provision_docker() {
    log_info "[Docker] Scaffolding Docker Compose environment for workspace: ${WS_NAME}"

    local docker_workspace="${OUTPUT_DIR}/docker/${WS_NAME}"
    mkdir -p "${docker_workspace}"

    # Substitute placeholders in the Docker Compose template
    sed \
        -e "s|__WS_NAME__|${WS_NAME}|g" \
        -e "s|__STORAGE_ACCOUNT__|${TF_STORAGE_ACCOUNT:-changeme}|g" \
        -e "s|__KEY_VAULT__|${TF_KEY_VAULT:-changeme}|g" \
        -e "s|__RESOURCE_GROUP__|${TF_RESOURCE_GROUP:-changeme}|g" \
        -e "s|__LOCATION__|${WS_LOCATION:-eastus}|g" \
        "${DOCKER_DIR}/templates/docker-compose.yml.tpl" \
        > "${docker_workspace}/docker-compose.yml"

    # Copy supporting Dockerfiles
    cp -r "${DOCKER_DIR}/linux"   "${docker_workspace}/linux"
    cp -r "${DOCKER_DIR}/windows" "${docker_workspace}/windows"

    log_info "  Generated: ${docker_workspace}/docker-compose.yml"

    if [[ "${DRY_RUN}" == true ]]; then
        log_warn "[DRY-RUN] Would run: docker compose up -d in ${docker_workspace}"
        return 0
    fi

    log_info "  Pulling base images and starting containers..."
    docker compose -f "${docker_workspace}/docker-compose.yml" pull --quiet
    docker compose -f "${docker_workspace}/docker-compose.yml" up -d \
        || die "docker compose up failed."

    log_ok "[Docker] Containers started."
    docker compose -f "${docker_workspace}/docker-compose.yml" ps
}

# ---------------------------------------------------------------------------
# Main entrypoint
# ---------------------------------------------------------------------------
main() {
    parse_args "$@"
    check_dependencies
    parse_config

    mkdir -p "${OUTPUT_DIR}"

    if [[ -n "${ONLY}" ]]; then
        case "${ONLY}" in
            entra)     provision_entra     ;;
            terraform) provision_terraform ;;
            docker)    provision_docker    ;;
            *) die "Unknown --only value '${ONLY}'. Must be: entra, terraform, docker" ;;
        esac
    else
        provision_entra
        provision_terraform
        provision_docker
    fi

    log_ok "Bootstrap complete for workspace: ${WS_NAME}"
}

main "$@"
