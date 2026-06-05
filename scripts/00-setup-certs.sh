#!/usr/bin/env bash
# ============================================================================
# 00-setup-certs.sh
# ----------------------------------------------------------------------------
# Automates certificate generation by calling the cert generator.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"

echo ">>> Setting up certificates for Istio federation..."

# Check if generator script exists
GENERATOR="${PROJECT_DIR}/certs/generate-certs.sh"
if [[ ! -f "${GENERATOR}" ]]; then
    echo "Error: Certificate generator script not found at ${GENERATOR}" >&2
    exit 1
fi

# Ensure it is executable
chmod +x "${GENERATOR}"

# Run the generator
"${GENERATOR}"

echo ">>> Certificate setup verification..."
if [[ -f "${PROJECT_DIR}/certs/istio-east/ca-cert.pem" && -f "${PROJECT_DIR}/certs/istio-west/ca-cert.pem" ]]; then
    echo "=== Certificates successfully created and verified ==="
else
    echo "Error: Certificate generation failed. Intermediate CA certs not found." >&2
    exit 1
fi
