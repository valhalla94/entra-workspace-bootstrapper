#!/usr/bin/env bash
set -euo pipefail

echo "=== Running entra-workspace-bootstrapper Test Suite ==="

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "Checking script syntax..."
for f in bootstrap.sh lib/*.sh; do
  if [ -f "$f" ]; then
    echo "Validating syntax of $f..."
    bash -n "$f"
  fi
done

echo "Testing library loads..."
bash -c 'source lib/utils.sh && source lib/config.sh && echo "Libraries loaded successfully."'

echo "✅ All entra-workspace-bootstrapper tests passed!"
