#!/usr/bin/env bash
# ============================================================================
# 03-install-gateway-api.sh
# ----------------------------------------------------------------------------
# Installs standard Gateway API CRDs, provisions local Ingress Gateways,
# and applies routing paths with 80/20 traffic splits in both clusters.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
cd "${PROJECT_DIR}"

echo ">>> Checking Kubernetes contexts..."
for context in kind-istio-east kind-istio-west; do
    if ! kubectl config get-contexts "${context}" &> /dev/null; then
        echo "Error: Kubeconfig context '${context}' not found. Did you run 01-create-clusters.sh?" >&2
        exit 1
    fi
done

echo ">>> Installing Kubernetes Gateway API CRDs (v1.1.0 standard)..."
kubectl --context kind-istio-east apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.1.0/standard-install.yaml
kubectl --context kind-istio-west apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.1.0/standard-install.yaml

echo ">>> Bootstrapping demo namespace..."
kubectl --context kind-istio-east create namespace demo --dry-run=client -o yaml | kubectl --context kind-istio-east apply -f -
kubectl --context kind-istio-east label namespace demo istio-injection=enabled --overwrite
kubectl --context kind-istio-west create namespace demo --dry-run=client -o yaml | kubectl --context kind-istio-west apply -f -
kubectl --context kind-istio-west label namespace demo istio-injection=enabled --overwrite

echo ">>> Deploying Ingress Gateways..."
kubectl --context kind-istio-east apply -f gateway-api/gateway.yaml
kubectl --context kind-istio-west apply -f gateway-api/gateway.yaml

echo ">>> Deploying Ingress HTTPRoutes with 80/20 splitting..."
# In istio-east, route 80% to local backend, 20% to remote backend-istio-west
echo "  Deploying route on istio-east..."
sed "s/backend-remote/backend-istio-west/g" gateway-api/httproute.yaml | kubectl --context kind-istio-east apply -f -

# In istio-west, route 80% to local backend, 20% to remote backend-istio-east
echo "  Deploying route on istio-west..."
sed "s/backend-remote/backend-istio-east/g" gateway-api/httproute.yaml | kubectl --context kind-istio-west apply -f -

echo "=== Gateway API Resources and Routing Setup Complete ==="
