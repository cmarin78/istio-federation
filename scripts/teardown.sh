#!/usr/bin/env bash
# ============================================================================
# teardown.sh
# ----------------------------------------------------------------------------
# Destroys both Kind clusters (istio-east and istio-west) and optionally
# cleans up local POC Docker images.
# ============================================================================
set -euo pipefail

echo ">>> Tearing down Kind clusters..."
kind delete cluster --name istio-east
kind delete cluster --name istio-west

# Optional Docker images cleanup
if [[ -t 0 ]]; then
    # Interactive mode: ask the user
    read -p "Do you want to remove the Docker images built for the POC? (y/N) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        REMOVE_IMAGES=true
    else
        REMOVE_IMAGES=false
    fi
else
    # Non-interactive mode: check if flag is passed
    if [[ "${1:-}" == "--remove-images" ]]; then
        REMOVE_IMAGES=true
    else
        REMOVE_IMAGES=false
    fi
fi

if [[ "$REMOVE_IMAGES" == "true" ]]; then
    echo ">>> Removing Docker images..."
    docker rmi istio-federation-backend:latest istio-federation-frontend:latest || true
fi

echo "=== Teardown Complete ==="
