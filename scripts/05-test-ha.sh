#!/usr/bin/env bash
# ============================================================================
# 05-test-ha.sh
# ----------------------------------------------------------------------------
# Automated verification of multi-cluster mesh status, DNS, routing,
# and high-availability (failover) capabilities.
# ============================================================================
set -euo pipefail

# Helper to print section headers
echo_header() {
    echo -e "\n========================================================================"
    echo ">>> $1"
    echo "========================================================================"
}

# Helper to print status
echo_status() {
    echo "  [+] $1"
}

# Helper to print warnings/errors
echo_error() {
    echo "  [!] ERROR: $1" >&2
}

# Helper to wait for 0 pods
wait_for_zero_pods() {
    local ctx=$1
    echo_status "Waiting for backend pods in $ctx to terminate..."
    for i in {1..30}; do
        local count=$(kubectl --context "$ctx" -n demo get pods -l app=backend --no-headers 2>/dev/null | wc -l || true)
        if [[ "$count" -eq 0 ]]; then
            echo_status "All backend pods terminated."
            return 0
        fi
        sleep 2
    done
    echo_error "Timeout waiting for backend pods to terminate."
    exit 1
}

# Ensure kind is running and contexts exist
echo_header "Checking cluster status & node health"

if ! kind get clusters | grep -q "istio-east" || ! kind get clusters | grep -q "istio-west"; then
    echo_error "Kind clusters 'istio-east' and/or 'istio-west' not found."
    exit 1
fi
echo_status "Both 'istio-east' and 'istio-west' Kind clusters are present."

for ctx in kind-istio-east kind-istio-west; do
    echo_status "Checking nodes in context '$ctx'..."
    if ! kubectl --context "$ctx" get nodes | grep -q "Ready"; then
        echo_error "Nodes in context '$ctx' are not Ready."
        exit 1
    fi
    echo_status "All nodes in '$ctx' are Ready."
done

# Pod Health Verification
echo_header "Verifying Pod health in 'demo' namespace"
for ctx in kind-istio-east kind-istio-west; do
    echo_status "Verifying pods in context '$ctx'..."
    kubectl --context "$ctx" -n demo get pods
    
    NON_RUNNING=$(kubectl --context "$ctx" -n demo get pods --no-headers | grep -v -E "Running|Completed" | wc -l || true)
    if [[ "$NON_RUNNING" -ne 0 ]]; then
        echo_error "Some pods in '$ctx' demo namespace are not healthy."
        exit 1
    fi
    echo_status "All demo pods in '$ctx' are healthy."
done

# Istio Proxy Sidecar Injection Detection
echo_header "Verifying Istio proxy injection ('istio-proxy' sidecar)"
for ctx in kind-istio-east kind-istio-west; do
    echo_status "Checking sidecar injection in context '$ctx'..."
    
    # Check backend pods
    backend_sidecar=$(kubectl --context "$ctx" -n demo get pods -l app=backend -o jsonpath='{.items[*].spec.initContainers[*].name} {.items[*].spec.containers[*].name}' | grep -o "istio-proxy" | uniq)
    if [[ "$backend_sidecar" != "istio-proxy" ]]; then
        echo_error "istio-proxy sidecar not found in backend pods of cluster '$ctx'."
        exit 1
    fi
    echo_status "istio-proxy sidecar verified in backend pods of cluster '$ctx'."
    
    # Check frontend pods
    frontend_sidecar=$(kubectl --context "$ctx" -n demo get pods -l app=frontend -o jsonpath='{.items[*].spec.initContainers[*].name} {.items[*].spec.containers[*].name}' | grep -o "istio-proxy" | uniq)
    if [[ "$frontend_sidecar" != "istio-proxy" ]]; then
        echo_error "istio-proxy sidecar not found in frontend pods of cluster '$ctx'."
        exit 1
    fi
    echo_status "istio-proxy sidecar verified in frontend pods of cluster '$ctx'."
done

# Gateway API Resource Presence
echo_header "Verifying Gateway API resources (Gateway, HTTPRoute)"
for ctx in kind-istio-east kind-istio-west; do
    echo_status "Checking Gateway API resources in context '$ctx'..."
    
    if ! kubectl --context "$ctx" -n demo get gateway gateway >/dev/null 2>&1; then
        echo_error "Gateway resource 'gateway' not found in namespace 'demo' in cluster '$ctx'."
        exit 1
    fi
    echo_status "Gateway resource 'gateway' found in '$ctx'."
    
    if ! kubectl --context "$ctx" -n demo get httproute route >/dev/null 2>&1; then
        echo_error "HTTPRoute resource 'route' not found in namespace 'demo' in cluster '$ctx'."
        exit 1
    fi
    echo_status "HTTPRoute resource 'route' found in '$ctx'."
done

# Cross-Cluster DNS Resolution Verification
echo_header "Verifying cross-cluster DNS resolution"

echo_status "Resolving 'backend-istio-west' from 'istio-east'..."
dns_east_to_west=$(kubectl --context kind-istio-east -n demo exec deploy/backend -c app -- python3 -c "import socket; print(socket.gethostbyname('backend-istio-west'))" 2>/dev/null || true)
if [[ -z "$dns_east_to_west" ]]; then
    echo_error "Failed to resolve 'backend-istio-west' from 'istio-east'."
    exit 1
fi
echo_status "'backend-istio-west' resolved from 'istio-east' to: $dns_east_to_west"

echo_status "Resolving 'backend-istio-east' from 'istio-west'..."
dns_west_to_east=$(kubectl --context kind-istio-west -n demo exec deploy/backend -c app -- python3 -c "import socket; print(socket.gethostbyname('backend-istio-east'))" 2>/dev/null || true)
if [[ -z "$dns_west_to_east" ]]; then
    echo_error "Failed to resolve 'backend-istio-east' from 'istio-west'."
    exit 1
fi
echo_status "'backend-istio-east' resolved from 'istio-west' to: $dns_west_to_east"

# Backend Endpoint Checks
echo_header "Verifying backend endpoints (/health and /cluster)"

# Local health checks
echo_status "Checking local /health in 'istio-east'..."
health_east=$(kubectl --context kind-istio-east -n demo exec deploy/backend -c app -- python3 -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/health').read().decode('utf-8').strip())")
echo_status "istio-east backend /health response: $health_east"

echo_status "Checking local /health in 'istio-west'..."
health_west=$(kubectl --context kind-istio-west -n demo exec deploy/backend -c app -- python3 -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8080/health').read().decode('utf-8').strip())")
echo_status "istio-west backend /health response: $health_west"

# Cross-cluster endpoint checks
echo_status "Checking cross-cluster /cluster: 'istio-east' -> 'istio-west'..."
cluster_west_resp=$(kubectl --context kind-istio-east -n demo exec deploy/backend -c app -- python3 -c "import urllib.request; print(urllib.request.urlopen('http://backend-istio-west:8080/cluster').read().decode('utf-8').strip())")
echo_status "Response: $cluster_west_resp"
if [[ "$cluster_west_resp" != *"istio-west"* ]]; then
    echo_error "Response does not contain 'istio-west'."
    exit 1
fi
echo_status "Cross-cluster connectivity from 'istio-east' to 'istio-west' verified successfully."

echo_status "Checking cross-cluster /cluster: 'istio-west' -> 'istio-east'..."
cluster_east_resp=$(kubectl --context kind-istio-west -n demo exec deploy/backend -c app -- python3 -c "import urllib.request; print(urllib.request.urlopen('http://backend-istio-east:8080/cluster').read().decode('utf-8').strip())")
echo_status "Response: $cluster_east_resp"
if [[ "$cluster_east_resp" != *"istio-east"* ]]; then
    echo_error "Response does not contain 'istio-east'."
    exit 1
fi
echo_status "Cross-cluster connectivity from 'istio-west' to 'istio-east' verified successfully."

# HA Failover Simulation
echo_header "Simulating HA Failover"

echo_status "Step 1: Verify local backend serves traffic initially..."
initial_responses=""
for i in {1..5}; do
    resp=$(docker exec istio-east-control-plane curl -s http://localhost:30080/api/cluster)
    initial_responses="${initial_responses}${resp}\n"
done
echo -e "Initial gateway responses:\n$initial_responses"

if [[ "$initial_responses" != *"istio-east"* ]]; then
    echo_error "No traffic routed to local 'istio-east' backend."
    exit 1
fi

echo_status "Step 2: Scaling down local backend in 'istio-east' to 0 replicas..."
kubectl --context kind-istio-east -n demo scale deployment/backend --replicas=0
wait_for_zero_pods "kind-istio-east"

echo_status "Adjusting HTTPRoute weights to redirect 100% traffic to remote backend..."
kubectl --context kind-istio-east -n demo patch httproute route --type json -p '[{"op":"replace","path":"/spec/rules/0/backendRefs/0/weight","value":0},{"op":"replace","path":"/spec/rules/0/backendRefs/1/weight","value":100}]'

# Give Envoy a moment to propagate routing config
echo_status "Sleeping 5 seconds for Envoy configuration propagation..."
sleep 5

echo_status "Step 3: Verifying all traffic redirects to remote cluster ('istio-west')..."
failover_responses=""
for i in {1..5}; do
    resp=$(docker exec istio-east-control-plane curl -s http://localhost:30080/api/cluster)
    failover_responses="${failover_responses}${resp}\n"
done
echo -e "Gateway responses during failover:\n$failover_responses"

if [[ "$failover_responses" == *"istio-east"* ]]; then
    echo_error "Traffic was still routed to local 'istio-east' backend which is scaled down."
    exit 1
fi
if [[ "$failover_responses" != *"istio-west"* ]]; then
    echo_error "Traffic was not successfully redirected to remote 'istio-west' backend."
    exit 1
fi
echo_status "Failover verification SUCCESS: 100% of traffic correctly routed to remote 'istio-west' backend."

echo_status "Step 4: Restoring local backend in 'istio-east' back to 2 replicas..."
kubectl --context kind-istio-east -n demo scale deployment/backend --replicas=2
echo_status "Waiting for local backend rollout..."
kubectl --context kind-istio-east -n demo rollout status deployment/backend -n demo --timeout=60s

echo_status "Restoring HTTPRoute weights to default (80% local / 20% remote)..."
kubectl --context kind-istio-east -n demo patch httproute route --type json -p '[{"op":"replace","path":"/spec/rules/0/backendRefs/0/weight","value":80},{"op":"replace","path":"/spec/rules/0/backendRefs/1/weight","value":20}]'

echo_status "HA Failover Simulation completed successfully!"

echo_header "ALL TESTS PASSED SUCCESSFULLY!"
