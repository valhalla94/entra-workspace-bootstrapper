# entra-workspace-bootstrapper

A bash-driven automation tool that provisions fully configured Microsoft 365 workspaces with Entra ID groups, Terraform state backends, and Docker-ready Linux/Windows dev environments.

## Overview

Eliminates repetitive manual setup of new project environments by combining Entra ID group creation, Azure resource provisioning via Terraform, and Docker container scaffolding into a single idempotent bash script.

## Prerequisites

- Azure CLI (`az`) >= 2.50.0 authenticated with sufficient permissions
- Terraform >= 1.5.0
- Docker and Docker Compose >= 2.0
- Python >= 3.10 (for YAML config parsing helper)
- `yq` >= 4.0 or `python3-yaml`

## Installation

```bash
git clone https://github.com/your-org/entra-workspace-bootstrapper.git
cd entra-workspace-bootstrapper
pip install -r requirements.txt
chmod +x bootstrap.sh
```

## Configuration

Copy and edit the example config:

```bash
cp configs/workspace.example.yaml configs/my-project.yaml
# Edit configs/my-project.yaml with your project details
```

## Usage

```bash
# Provision a full workspace from a YAML config
./bootstrap.sh --config configs/my-project.yaml

# Dry-run to preview all changes without applying
./bootstrap.sh --config configs/my-project.yaml --dry-run

# Only create Entra ID groups and assign licenses
./bootstrap.sh --config configs/my-project.yaml --only entra

# Only scaffold Terraform backend resources
./bootstrap.sh --config configs/my-project.yaml --only terraform

# Only generate Docker Compose environment
./bootstrap.sh --config configs/my-project.yaml --only docker

# Teardown all provisioned resources
./bootstrap.sh --config configs/my-project.yaml --destroy
```

## Features

- **Entra ID**: Auto-creates security groups and assigns Microsoft 365 licenses
- **Terraform**: Generates and applies modules for resource groups, storage accounts, and key vaults as remote state backends
- **Docker**: Scaffolds cross-platform Docker Compose environments with pre-configured Linux and Windows containers
