#!/usr/bin/env bash
# ============================================================================
# 01-create-clusters.sh
# ----------------------------------------------------------------------------
# Provisions two local kind clusters (istio-east and istio-west) simulating
# multi-region deployment. Performs subnet validation and installs the CA
# cert secrets before starting cluster configurations.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"

cd "${PROJECT_DIR}"

echo ">>> Validating subnet configurations..."
if [[ -f "./scripts/validate-subnets.py" ]]; then
    ./scripts/validate-subnets.py
else
    echo "Error: Subnet validation script not found at ./scripts/validate-subnets.py" >&2
    exit 1
fi

echo ">>> Checking intermediate CA certificates..."
if [[ ! -f "./certs/istio-east/ca-cert.pem" || ! -f "./certs/istio-west/ca-cert.pem" ]]; then
    echo ">>> Certificates missing. Generating certificates now..."
    if [[ -f "./scripts/00-setup-certs.sh" ]]; then
        ./scripts/00-setup-certs.sh
    else
        echo "Error: Certificate setup script not found at ./scripts/00-setup-certs.sh" >&2
        exit 1
    fi
fi

# 1. Create istio-east cluster
echo ">>> Provisioning cluster 'istio-east' (us-east-1)..."
kind create cluster --config "${PROJECT_DIR}/kind/east-cluster.yaml" --wait 120s

# 2. Create istio-west cluster
echo ">>> Provisioning cluster 'istio-west' (eu-west-1)..."
kind create cluster --config "${PROJECT_DIR}/kind/west-cluster.yaml" --wait 120s

# Verify clusters
echo ">>> Verifying cluster creation..."
kind get clusters

# 3. Create namespaces and secrets
setup_cluster_certs() {
    local cluster=$1
    local context="kind-${cluster}"
    
    echo ">>> Configuring secret 'cacerts' on cluster '${cluster}'..."
    
    # Create namespace
    kubectl --context "${context}" create namespace istio-system
    
    # Create cacerts secret
    kubectl --context "${context}" create secret generic cacerts -n istio-system \
        --from-file="certs/${cluster}/ca-cert.pem" \
        --from-file="certs/${cluster}/ca-key.pem" \
        --from-file="certs/${cluster}/root-cert.pem" \
        --from-file="certs/${cluster}/cert-chain.pem"
        
    echo ">>> Secret 'cacerts' successfully created on cluster '${cluster}'."
}

setup_cluster_certs "istio-east"
setup_cluster_certs "istio-west"

echo "=== Cluster Provisioning and Certificate Injection Complete ==="
echo "  Contexts: kind-istio-east, kind-istio-west"
echo "  To verify certificates in a cluster, run:"
echo "    kubectl --context kind-istio-east -n istio-system get secret cacerts"
