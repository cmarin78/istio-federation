#!/usr/bin/env bash
# ============================================================================
# 04-build-and-deploy-app.sh
# ----------------------------------------------------------------------------
# Builds app containers, loads them into kind clusters, deploys Kustomize
# base/overlays, patches ServiceEntries with East-West gateway IPs,
# and verifies deployment rollouts.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "${SCRIPT_DIR}")"
cd "${PROJECT_DIR}"

echo ">>> Checking prerequisites..."
for cmd in docker kind kubectl; do
    if ! command -v "${cmd}" &> /dev/null; then
        echo "Error: '${cmd}' command not found. Please install it." >&2
        exit 1
    fi
done

# Step 1: Build Docker images
echo ">>> Building backend docker image..."
docker build -t istio-federation-backend:latest app/backend

echo ">>> Building frontend docker image..."
docker build -t istio-federation-frontend:latest app/frontend

# Step 2: Load images into Kind clusters
echo ">>> Loading images into kind cluster 'istio-east'..."
kind load docker-image istio-federation-backend:latest --name istio-east
kind load docker-image istio-federation-frontend:latest --name istio-east

echo ">>> Loading images into kind cluster 'istio-west'..."
kind load docker-image istio-federation-backend:latest --name istio-west
kind load docker-image istio-federation-frontend:latest --name istio-west

# Step 3: Deploy applications via Kustomize overlays
echo ">>> Labeling demo namespace for Istio sidecar injection..."
kubectl --context kind-istio-east label namespace demo istio-injection=enabled --overwrite
kubectl --context kind-istio-west label namespace demo istio-injection=enabled --overwrite

echo ">>> Deploying app overlays to cluster 'istio-east'..."
kubectl --context kind-istio-east apply -k k8s/overlays/east/

echo ">>> Deploying app overlays to cluster 'istio-west'..."
kubectl --context kind-istio-west apply -k k8s/overlays/west/

# Step 4: Resolve East-West Gateway IPs and deploy ServiceEntries
echo ">>> Resolving control plane container Docker IPs..."
EAST_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' istio-east-control-plane)
WEST_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' istio-west-control-plane)

if [[ -z "${EAST_IP:-}" || -z "${WEST_IP:-}" ]]; then
    echo "Error: Could not retrieve IP addresses for kind control-plane containers." >&2
    exit 1
fi

echo "  istio-east node IP (East EW Gateway): ${EAST_IP}"
echo "  istio-west node IP (West EW Gateway): ${WEST_IP}"

echo ">>> Applying ServiceEntries with resolved gateway IPs..."
# Substitute placeholders and apply ServiceEntries to both clusters
sed -e "s/EAST_GW_IP/${EAST_IP}/g" -e "s/WEST_GW_IP/${WEST_IP}/g" istio/expose-services.yaml \
  | kubectl --context kind-istio-east apply -f -

sed -e "s/EAST_GW_IP/${EAST_IP}/g" -e "s/WEST_GW_IP/${WEST_IP}/g" istio/expose-services.yaml \
  | kubectl --context kind-istio-west apply -f -

# Step 5: Wait for application rollout
echo ">>> Waiting for backend rollout in cluster 'istio-east'..."
kubectl --context kind-istio-east rollout status deployment/backend -n demo --timeout=120s

echo ">>> Waiting for frontend rollout in cluster 'istio-east'..."
kubectl --context kind-istio-east rollout status deployment/frontend -n demo --timeout=120s

echo ">>> Waiting for backend rollout in cluster 'istio-west'..."
kubectl --context kind-istio-west rollout status deployment/backend -n demo --timeout=120s

echo ">>> Waiting for frontend rollout in cluster 'istio-west'..."
kubectl --context kind-istio-west rollout status deployment/frontend -n demo --timeout=120s

echo "=== Workloads & Service Routing Deployment Complete ==="
