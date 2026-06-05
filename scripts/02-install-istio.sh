#!/usr/bin/env bash
# ============================================================================
# 02-install-istio.sh
# ----------------------------------------------------------------------------
# Installs Istio control planes, configures East-West gateways with NodePort,
# exposes istiod and mesh services, and exchanges remote API secrets.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"

cd "${PROJECT_DIR}"

echo ">>> Verifying prerequisites..."

# Check if istioctl is installed
if ! command -v istioctl &> /dev/null; then
    echo "Error: istioctl command not found. Please install it." >&2
    exit 1
fi

# Check contexts
for context in kind-istio-east kind-istio-west; do
    if ! kubectl config get-contexts "${context}" &> /dev/null; then
        echo "Error: Kubeconfig context '${context}' not found. Did you run 01-create-clusters.sh?" >&2
        exit 1
    fi
done

# Step 1: Label namespaces with topology networks
echo ">>> Labeling namespaces with network identifiers..."
kubectl --context kind-istio-east label namespace istio-system topology.istio.io/network=network-east --overwrite 2>/dev/null || true
kubectl --context kind-istio-west label namespace istio-system topology.istio.io/network=network-west --overwrite 2>/dev/null || true

# Step 2: Install Istio control plane on both clusters
echo ">>> Installing Istio control plane on cluster 'istio-east'..."
istioctl install -y -f istio/istio-east.yaml --context kind-istio-east

echo ">>> Installing Istio control plane on cluster 'istio-west'..."
istioctl install -y -f istio/istio-west.yaml --context kind-istio-west

# Step 3: Install East-West gateways on both clusters
# Since the manifest files contain multiple documents (both IstioOperator and Gateway/VirtualService),
# we extract only the IstioOperator configuration for the 'istioctl install' command.
echo ">>> Installing East-West gateway on cluster 'istio-east'..."
sed '/^---/q' istio/eastwest-gateway-east.yaml | istioctl install -y --context kind-istio-east -f -

echo ">>> Installing East-West gateway on cluster 'istio-west'..."
sed '/^---/q' istio/eastwest-gateway-west.yaml | istioctl install -y --context kind-istio-west -f -

# Step 4: Expose services and istiod via East-West gateways
echo ">>> Exposing services and istiod in 'istio-east'..."
sed -n '/^---/,$p' istio/eastwest-gateway-east.yaml | kubectl --context kind-istio-east apply -f -

echo ">>> Exposing services and istiod in 'istio-west'..."
sed -n '/^---/,$p' istio/eastwest-gateway-west.yaml | kubectl --context kind-istio-west apply -f -

# Step 5: Wait for deployments to be ready
check_eastwest_rollout() {
    local context="$1"
    local cluster="$2"
    echo ">>> Waiting for deployment/istio-eastwestgateway to be ready in cluster '${cluster}'..."
    if ! kubectl --context "${context}" rollout status deployment/istio-eastwestgateway -n istio-system --timeout=90s; then
        echo "ERROR: Rollout of deployment/istio-eastwestgateway failed in cluster '${cluster}'." >&2
        echo ">>> Pod status in istio-system namespace:" >&2
        kubectl --context "${context}" get pods -n istio-system -l app=istio-eastwestgateway -o wide >&2
        echo ">>> Pod events in istio-system namespace:" >&2
        kubectl --context "${context}" get events -n istio-system --sort-by='.metadata.creationTimestamp' | tail -n 50 >&2
        echo ">>> Pod logs (last 100 lines):" >&2
        kubectl --context "${context}" logs -n istio-system -l app=istio-eastwestgateway --all-containers=true --tail=100 >&2
        exit 1
    fi
}

echo ">>> Waiting for deployments to be ready in cluster 'istio-east'..."
kubectl --context kind-istio-east rollout status deployment/istiod -n istio-system --timeout=180s
check_eastwest_rollout kind-istio-east istio-east

echo ">>> Waiting for deployments to be ready in cluster 'istio-west'..."
kubectl --context kind-istio-west rollout status deployment/istiod -n istio-system --timeout=180s
check_eastwest_rollout kind-istio-west istio-west

# Step 6: Configure Gateway IPs for NodePort routing on Kind
# In a Kind setup without MetalLB, the gateway service does not obtain an external IP.
# We retrieve the Kind node Docker container IP address and patch the Service status
# so that other clusters can resolve and connect to this gateway.
echo ">>> Retrieving Kind node container IPs..."
EAST_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' istio-east-control-plane)
WEST_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' istio-west-control-plane)

if [[ -z "${EAST_IP:-}" || -z "${WEST_IP:-}" ]]; then
    echo "Error: Could not retrieve IP addresses for kind control-plane containers." >&2
    exit 1
fi

echo "  istio-east node IP: ${EAST_IP}"
echo "  istio-west node IP: ${WEST_IP}"

echo ">>> Patching East-West gateway Service status with node IPs..."
kubectl --context kind-istio-east patch svc istio-eastwestgateway -n istio-system --subresource=status -p \
  "{\"status\":{\"loadBalancer\":{\"ingress\":[{\"ip\":\"${EAST_IP}\"}]}}}"

kubectl --context kind-istio-west patch svc istio-eastwestgateway -n istio-system --subresource=status -p \
  "{\"status\":{\"loadBalancer\":{\"ingress\":[{\"ip\":\"${WEST_IP}\"}]}}}"

# Step 7: Exchange remote secrets for bidirectional API discovery
echo ">>> Creating remote secret for 'istio-west' and applying to 'istio-east'..."
istioctl create-remote-secret \
  --context="kind-istio-west" \
  --name="istio-west" \
  --server="https://${WEST_IP}:6443" | \
  kubectl apply -f - --context="kind-istio-east"

echo ">>> Creating remote secret for 'istio-east' and applying to 'istio-west'..."
istioctl create-remote-secret \
  --context="kind-istio-east" \
  --name="istio-east" \
  --server="https://${EAST_IP}:6443" | \
  kubectl apply -f - --context="kind-istio-west"

echo "=== Istio Multi-Primary Installation and Configuration Complete ==="
