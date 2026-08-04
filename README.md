# entra-workspace-bootstrapper

[![CI Shell Script Checks](https://github.com/valhalla94/entra-workspace-bootstrapper/actions/workflows/ci.yml/badge.svg)](https://github.com/valhalla94/entra-workspace-bootstrapper/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/Bash-5.0+-4EAA25.svg?logo=gnu-bash)](https://www.gnu.org/software/bash/)
[![Terraform](https://img.shields.io/badge/Terraform->=1.0-623CE4.svg?logo=terraform)](https://www.terraform.io/)
[![Azure Entra ID](https://img.shields.io/badge/Entra_ID-0078D4.svg?logo=microsoft)](https://entra.microsoft.com/)



A bash-driven automation tool that provisions fully configured Microsoft 365 workspaces with Entra ID groups, Terraform state backends, and Docker-ready Linux/Windows dev environments.

---

## Table of Contents

- [Overview](#overview)
- [Prerequisites](#prerequisites)
- [Installation](#installation)
- [Configuration](#configuration)
  - [Config Schema](#config-schema)
  - [Example Config](#example-config)
- [Usage](#usage)
  - [Bootstrap Command](#bootstrap-command)
  - [Flags and Options](#flags-and-options)
  - [Step-by-Step Walkthrough](#step-by-step-walkthrough)
- [Module Details](#module-details)
  - [Entra ID Provisioning](#entra-id-provisioning)
  - [Terraform State Backend](#terraform-state-backend)
  - [Docker Compose Scaffolding](#docker-compose-scaffolding)
- [Output Structure](#output-structure)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [License](#license)

---

## Overview

`entra-workspace-bootstrapper` automates the end-to-end setup of a Microsoft 365 development or project workspace. Given a single YAML configuration file, it will:

1. **Create Entra ID (Azure AD) security groups** and assign Microsoft 365 licenses to each group based on your declarative config.
2. **Generate and apply Terraform modules** for Azure resource groups, storage accounts, and key vaults that serve as remote state backends for your infrastructure.
3. **Scaffold Docker Compose environments** with pre-configured Linux and Windows containers linked to provisioned Azure resources, ready for local development.

This tool is designed for platform engineers, DevOps teams, and developers who need repeatable, auditable workspace provisioning without clicking through the Azure portal.

---

## Prerequisites

Before running the bootstrapper, ensure the following tools are installed and available in your `PATH`:

| Tool | Minimum Version | Purpose |
|------|----------------|---------|
| `bash` | 4.4+ | Script runtime |
| `az` (Azure CLI) | 2.50+ | Entra ID and Azure resource management |
| `terraform` | 1.5+ | Infrastructure provisioning |
| `docker` | 24.0+ | Container environment scaffolding |
| `docker compose` | 2.20+ | Multi-container orchestration |
| `yq` | 4.0+ | YAML config parsing |
| `jq` | 1.6+ | JSON response parsing |

You must also be authenticated to Azure with sufficient permissions:

```bash
# Login interactively
az login

# Or use a service principal
az login --service-principal \
  --username "$ARM_CLIENT_ID" \
  --password "$ARM_CLIENT_SECRET" \
  --tenant "$ARM_TENANT_ID"
```

Required Azure RBAC roles:
- `Global Administrator` or `User Administrator` (for Entra ID group creation)
- `Contributor` on the target subscription (for Azure resource provisioning)
- `Storage Blob Data Contributor` (for Terraform state backend setup)

---

## Installation

```bash
# Clone the repository
git clone https://github.com/your-org/entra-workspace-bootstrapper.git
cd entra-workspace-bootstrapper

# Make the main script executable
chmod +x bootstrap.sh

# Optionally, add to PATH
export PATH="$PATH:$(pwd)"
```

No additional package installation is required beyond the prerequisites listed above.

---

## Configuration

All workspace settings are defined in a single YAML configuration file. By default, the bootstrapper looks for `workspace.yaml` in the current directory, but you can specify any path with the `--config` flag.

### Config Schema

```yaml
workspace:
  name: string                  # Unique workspace identifier (used in resource naming)
  environment: string           # Target environment: dev | staging | prod
  location: string              # Azure region (e.g., eastus, westeurope)
  subscription_id: string       # Azure subscription ID
  tenant_id: string             # Entra ID (Azure AD) tenant ID

entra:
  groups:                       # List of Entra ID security groups to create
    - name: string              # Display name for the group
      description: string       # Group description
      mail_nickname: string     # Mail alias (no spaces, used for group email)
      licenses:                 # List of M365 license SKUs to assign
        - string                # SKU part number (e.g., ENTERPRISEPREMIUM, SPE_E3)
      members:                  # Optional: list of UPNs to add as members
        - string
      owners:                   # Optional: list of UPNs to set as owners
        - string

terraform:
  backend:
    resource_group: string      # Name of the resource group for backend resources
    storage_account: string     # Storage account name (3-24 chars, lowercase alphanumeric)
    container_name: string      # Blob container name for state files
    key_vault: string           # Key Vault name for secrets and access keys
    sku: string                 # Storage account SKU: Standard_LRS | Standard_GRS | Premium_LRS

docker:
  output_dir: string            # Directory where Docker Compose files will be written
  environments:
    linux:
      enabled: boolean          # Whether to scaffold a Linux dev container
      base_image: string        # Docker base image (e.g., ubuntu:22.04)
      ports:                    # Host:container port mappings
        - string
      volumes:                  # Host:container volume mounts
        - string
      environment:              # Additional environment variables
        KEY: value
    windows:
      enabled: boolean          # Whether to scaffold a Windows dev container
      base_image: string        # Windows Docker image (e.g., mcr.microsoft.com/windows/servercore:ltsc2022)
      ports:
        - string
      volumes:
        - string
      environment:
        KEY: value
```

### Example Config

The following example provisions a `dev` workspace for a team called `platform-team`:

```yaml
workspace:
  name: platform-team
  environment: dev
  location: eastus
  subscription_id: 00000000-0000-0000-0000-000000000000
  tenant_id: 11111111-1111-1111-1111-111111111111

entra:
  groups:
    - name: Platform Team - Developers
      description: Developer access group for platform team workspace
      mail_nickname: platform-team-devs
      licenses:
        - ENTERPRISEPREMIUM
        - VISIOCLIENT
      members:
        - alice@contoso.com
        - bob@contoso.com
      owners:
        - alice@contoso.com

    - name: Platform Team - Admins
      description: Admin access group for platform team workspace
      mail_nickname: platform-team-admins
      licenses:
        - SPE_E5
      members:
        - charlie@contoso.com
      owners:
        - charlie@contoso.com

terraform:
  backend:
    resource_group: rg-platform-team-dev-tfstate
    storage_account: stplatformteamdevtf
    container_name: tfstate
    key_vault: kv-platform-team-dev
    sku: Standard_LRS

docker:
  output_dir: ./docker
  environments:
    linux:
      enabled: true
      base_image: ubuntu:22.04
      ports:
        - "8080:80"
        - "8443:443"
      volumes:
        - "./src:/workspace/src"
      environment:
        AZURE_SUBSCRIPTION_ID: 00000000-0000-0000-0000-000000000000
        WORKSPACE_NAME: platform-team
    windows:
      enabled: false
      base_image: mcr.microsoft.com/windows/servercore:ltsc2022
      ports:
        - "3389:3389"
      volumes: []
      environment:
        WORKSPACE_NAME: platform-team
```

Save this as `workspace.yaml` in your project root before running the bootstrapper.

---

## Usage

### Bootstrap Command

```bash
./bootstrap.sh [OPTIONS]
```

### Flags and Options

| Flag | Default | Description |
|------|---------|-------------|
| `--config <path>` | `./workspace.yaml` | Path to the YAML configuration file |
| `--steps <list>` | `all` | Comma-separated list of steps to run: `entra,terraform,docker` |
| `--dry-run` | `false` | Print planned actions without executing them |
| `--skip-confirm` | `false` | Skip interactive confirmation prompts |
| `--output-dir <path>` | Value from config | Override the Docker Compose output directory |
| `--log-level <level>` | `info` | Logging verbosity: `debug`, `info`, `warn`, `error` |
| `--log-file <path>` | `./bootstrap.log` | Path to write log output |
| `--help` | — | Display usage information |
| `--version` | — | Display the current tool version |

### Step-by-Step Walkthrough

#### 1. Prepare your configuration

Copy and edit the example config:

```bash
cp workspace.yaml.example workspace.yaml
# Edit workspace.yaml with your tenant, subscription, and team details
```

#### 2. Validate your config (dry run)

Always start with a dry run to see what will be created:

```bash
./bootstrap.sh --config workspace.yaml --dry-run
```

Expected output:

```
[INFO]  Loading config: workspace.yaml
[INFO]  Workspace: platform-team (dev) in eastus
[DRY-RUN] Would create Entra ID group: Platform Team - Developers
[DRY-RUN]   Assign licenses: ENTERPRISEPREMIUM, VISIOCLIENT
[DRY-RUN]   Add members: alice@contoso.com, bob@contoso.com
[DRY-RUN] Would create Entra ID group: Platform Team - Admins
[DRY-RUN]   Assign licenses: SPE_E5
[DRY-RUN] Would create resource group: rg-platform-team-dev-tfstate
[DRY-RUN] Would create storage account: stplatformteamdevtf
[DRY-RUN] Would create key vault: kv-platform-team-dev
[DRY-RUN] Would scaffold Docker Compose at: ./docker
[INFO]  Dry run complete. No changes were made.
```

#### 3. Run the full bootstrap

```bash
./bootstrap.sh --config workspace.yaml
```

You will be prompted to confirm before each major step. To skip prompts in CI environments:

```bash
./bootstrap.sh --config workspace.yaml --skip-confirm
```

#### 4. Run individual steps

You can run specific steps independently:

```bash
# Only provision Entra ID groups
./bootstrap.sh --config workspace.yaml --steps entra

# Only apply Terraform backend
./bootstrap.sh --config workspace.yaml --steps terraform

# Only scaffold Docker Compose files
./bootstrap.sh --config workspace.yaml --steps docker

# Run Entra and Terraform, but skip Docker
./bootstrap.sh --config workspace.yaml --steps entra,terraform
```

#### 5. Use in CI/CD

For automated pipelines, set credentials via environment variables:

```bash
export ARM_CLIENT_ID="your-service-principal-client-id"
export ARM_CLIENT_SECRET="your-service-principal-secret"
export ARM_TENANT_ID="your-tenant-id"
export ARM_SUBSCRIPTION_ID="your-subscription-id"

./bootstrap.sh --config workspace.yaml --skip-confirm --log-file /var/log/bootstrap.log
```

---

## Module Details

### Entra ID Provisioning

The `lib/entra.sh` module handles all Entra ID operations via the Azure CLI (`az ad` commands):

- **Group creation**: Creates security-enabled groups with the specified display name, description, and mail nickname.
- **License assignment**: Resolves SKU part numbers to subscription IDs and assigns them to the group using the Microsoft Graph API.
- **Member management**: Looks up user object IDs by UPN and adds them as group members.
- **Owner assignment**: Sets specified users as group owners to allow self-service management.
- **Idempotency**: Checks for existing groups by mail nickname before creating. Re-runs will update members and licenses without duplicating resources.

**Supported License SKUs** (non-exhaustive):

| SKU Part Number | Product |
|----------------|---------|
| `ENTERPRISEPREMIUM` | Microsoft 365 E5 |
| `ENTERPRISEPACK` | Microsoft 365 E3 |
| `SPE_E3` | Microsoft 365 E3 (Suite) |
| `SPE_E5` | Microsoft 365 E5 (Suite) |
| `VISIOCLIENT` | Visio Plan 2 |
| `PROJECTPREMIUM` | Project Plan 5 |
| `POWER_BI_PRO` | Power BI Pro |

### Terraform State Backend

The `lib/terraform.sh` module generates and applies a Terraform module that provisions:

- **Azure Resource Group**: Scoped to the configured location with workspace tags.
- **Azure Storage Account**: With versioning, soft delete, and HTTPS-only access enabled for secure state storage.
- **Blob Container**: Named as configured, used as the Terraform remote backend container.
- **Azure Key Vault**: Stores storage account access keys and any workspace secrets with RBAC-based access policies.

Generated Terraform files are written to a `.terraform-backend/` directory within the output directory. After applying, the module outputs the backend configuration block to inject into your workspace Terraform projects:

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-platform-team-dev-tfstate"
    storage_account_name = "stplatformteamdevtf"
    container_name       = "tfstate"
    key                  = "platform-team.dev.tfstate"
  }
}
```

### Docker Compose Scaffolding

The `lib/docker.sh` module generates Docker Compose files with services pre-wired to your Azure workspace:

- **Linux containers**: Based on the configured base image, with Azure CLI, Terraform, and workspace environment variables pre-injected.
- **Windows containers**: Based on Windows Server Core or Nano Server, with WinRM and RDP port bindings configured.
- **Shared network**: All services are placed on a dedicated bridge network named after the workspace.
- **Azure credential injection**: The storage account connection string and key vault URL are automatically added as environment variables from the Terraform outputs.

Generated files:

```
docker/
  docker-compose.yml        # Main Compose file with all enabled services
  docker-compose.override.yml  # Local overrides (gitignored by default)
  .env                      # Environment variable file with Azure resource references
  linux/
    Dockerfile              # Linux dev container Dockerfile
  windows/
    Dockerfile              # Windows dev container Dockerfile (if enabled)
```

---

## Output Structure

After a successful run, the bootstrapper produces the following output:

```
./
  workspace.yaml              # Your input config (unchanged)
  bootstrap.log               # Full execution log
  docker/
    docker-compose.yml
    docker-compose.override.yml
    .env
    linux/
      Dockerfile
    windows/
      Dockerfile
  .terraform-backend/
    main.tf
    variables.tf
    outputs.tf
    terraform.tfvars
    .terraform/               # Terraform plugin cache (gitignore this)
    terraform.tfstate         # Local state for the backend module itself
```

> **Note**: Add `.terraform/` and `terraform.tfstate` to your `.gitignore`. The workspace state files are stored in the Azure Storage Account provisioned by this tool.

---

## Troubleshooting

### `az: command not found`

Install the Azure CLI: https://learn.microsoft.com/en-us/cli/azure/install-azure-cli

### `yq: command not found`

Install `yq` v4+: https://github.com/mikefarah/yq#install

> **Warning**: Do not use the Python-based `yq` wrapper. This tool requires the Go-based `yq` by Mike Farah (v4+).

### `Insufficient privileges to complete the operation`

Ensure your account has the `User Administrator` role in Entra ID. Service principals used in CI must be granted this role explicitly.

### `Storage account name already taken`

Azure storage account names must be globally unique. Try adding a suffix to your `storage_account` value in the config, such as your subscription ID prefix:

```yaml
storage_account: stplatformteamdevtf42a1
```

### Terraform apply fails with `AuthorizationFailed`

Ensure the identity running the bootstrapper has `Contributor` on the target subscription:

```bash
az role assignment create \
  --assignee "$ARM_CLIENT_ID" \
  --role "Contributor" \
  --scope "/subscriptions/$ARM_SUBSCRIPTION_ID"
```

### Docker Compose file not generated

Verify that at least one Docker environment has `enabled: true` in your config. If both `linux.enabled` and `windows.enabled` are `false`, the Docker step is skipped.

### Re-running after partial failure

The bootstrapper is designed to be idempotent. Simply re-run the same command after resolving the error. Existing resources will be detected and skipped; only missing resources will be created.

---

## Contributing

Contributions are welcome! Please follow these guidelines:

1. Fork the repository and create a feature branch: `git checkout -b feat/my-feature`
2. Write or update tests in the `tests/` directory.
3. Ensure all scripts pass `shellcheck`: `shellcheck bootstrap.sh lib/*.sh`
4. Submit a pull request with a clear description of your changes.

### Code Style

- Use `#!/usr/bin/env bash` shebangs.
- Prefer `[[ ]]` over `[ ]` for conditionals.
- Quote all variable expansions: `"$variable"`.
- Use `local` for all function-scoped variables.
- Follow the existing `log_info`, `log_warn`, `log_error` conventions for output.

---

## License

MIT License. See [LICENSE](LICENSE) for details.