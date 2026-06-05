# Istio Federation Architecture Design

This document details the architectural choices, network configuration, and security trust chain established for this Multi-Primary on Different Networks Istio Federation POC.

## Network Topology & Subnets

The POC simulates two logically isolated regional networks using local Kind clusters. Non-overlapping subnets are assigned to pod and service CIDRs to ensure there are no collisions, and custom DNS search domains are configured for each cluster.

```
                  +-----------------------------------+
                  |           Docker Bridge           |
                  |          172.20.0.0/16            |
                  +-----------------+-----------------+
                                    |
            +-----------------------+-----------------------+
            |                                               |
  +---------+---------+                           +---------+---------+
  |    istio-east     |                           |    istio-west     |
  |  172.20.0.3 (GW)  |                           |  172.20.0.5 (GW)  |
  +---------+---------+                           +---------+---------+
  | Pods: 10.244.0.0  |                           | Pods: 10.245.0.0  |
  | Svcs: 10.96.0.0   |                           | Svcs: 10.97.0.0   |
  | Domain: east.local|                           | Domain: west.local|
  +-------------------+                           +-------------------+
```

- **Docker Host Network**: The Kind node container IP addresses are routable between each other on the Docker bridge network.
- **No Flat Pod Routing**: Pods in `istio-east` (subnet `10.244.0.0/16`) cannot direct-dial pods in `istio-west` (subnet `10.245.0.0/16`). All cross-network traffic must traverse the East-West gateways.

---

## Shared Trust Chain (Root CA & Intermediate CAs)

To establish secure mutual TLS (mTLS) communication across clusters without exposing the private root CA keys on the clusters, we implement a structured Intermediate Certificate Authority (CA) trust chain:

1. A **Root CA** key and certificate are generated on a secure local workstation (simulated in the workspace root).
2. For each cluster, a unique **Intermediate CA** is generated and signed by the Root CA:
   - `certs/istio-east/` contains CA certificates signed for the `istio-east` control plane.
   - `certs/istio-west/` contains CA certificates signed for the `istio-west` control plane.
3. These intermediate CA certificates are loaded into each cluster's `istio-system` namespace as a Kubernetes secret named `cacerts`.
4. When `istiod` boots up, it detects the `cacerts` secret and uses it to sign the workload certificates it issues. Because both clusters' intermediate certificates inherit from the same Root CA, workloads in different clusters can verify each other's certificates and complete the mTLS handshake successfully.

---

## Bidirectional Service Discovery

To establish bidirectional API discovery and cluster-to-cluster connectivity, we exchange Kubernetes API secrets between the control planes:

1. `istioctl create-remote-secret` is executed against the API server of each cluster to generate a kubeconfig credential secret.
2. The secret is applied to the peer cluster's `istio-system` namespace.
3. This allows `istiod` in `istio-east` to query the remote Kubernetes API server of `istio-west` (and vice-versa).
4. `istiod` automatically discovers the services and endpoints running in the peer cluster.

---

## East-West Gateway & Cross-Network Translation

Because the clusters run on isolated networks, Envoy sidecars cannot connect directly to remote Pod IPs. Instead, the traffic is directed through the East-West Gateways:

### Gateway Configuration
- The gateway deployment runs in `istio-system` and is exposed via the `istio-eastwestgateway` Service.
- The gateway Service is configured as a `LoadBalancer` service.
- The service status is patched with the Kind node container IP (`172.20.0.3` / `172.20.0.5`) on the TLS port `15443`.
- An Istio `Gateway` resource named `cross-network-gateway` is configured on port `15443` with TLS mode `AUTO_PASSTHROUGH`.

### Endpoint Translation Flow
1. When `istiod` on `istio-east` syncs endpoints for a service on `network-west` (e.g. `backend-istio-west`), it checks if there is a gateway configured for `network-west`.
2. It detects the `istio-eastwestgateway` Service in `istio-west` with external IP `172.20.0.5` and TLS port `15443`.
3. `istiod` translates the endpoint list sent to local Envoy proxies: instead of the remote Pod IPs (`10.245.1.x`), it inserts the gateway IP and port `172.20.0.5:15443`.
4. When a local workload calls `backend-istio-west.demo.svc.cluster.local`, Envoy intercepts the TCP request, starts an mTLS handshake, sets the SNI header to the target service host (`backend-istio-west.demo.svc.cluster.local`), and routes the connection to `172.20.0.5:15443`.
5. The `istio-eastwestgateway` on `istio-west` receives the TLS connection, reads the SNI header, passes the raw TLS stream through without terminating it (`AUTO_PASSTHROUGH`), and routes it to the local backend Pod in `istio-west`.

---

## Ingress Control via Gateway API

Kubernetes Gateway API resources are used to manage ingress routing on both clusters:

1. A `GatewayClass` named `istio` is configured, which triggers the automatic deployment of ingress controller pods.
2. A `Gateway` named `gateway` binds to port `80` (mapped to host port `30080` via NodePorts).
3. An `HTTPRoute` named `route` is configured in the `demo` namespace.
4. The route captures requests with prefix `/api` and applies a `URLRewrite` filter to strip `/api` (rewriting it to `/`).
5. The route defines a split backend target:
   - 80% weight to `backend-istio-east` (local)
   - 20% weight to `backend-istio-west` (remote ServiceEntry mapped to the gateway)

---

## Relevant Files
- [istio/istio-east.yaml](file:///home/zero/projects/istio-federation/istio/istio-east.yaml) — IstioOperator for East
- [istio/istio-west.yaml](file:///home/zero/projects/istio-federation/istio/istio-west.yaml) — IstioOperator for West
- [istio/expose-services.yaml](file:///home/zero/projects/istio-federation/istio/expose-services.yaml) — Cross-cluster ServiceEntries
- [gateway-api/gateway.yaml](file:///home/zero/projects/istio-federation/gateway-api/gateway.yaml) — Gateway API Gateway configuration
- [gateway-api/httproute.yaml](file:///home/zero/projects/istio-federation/gateway-api/httproute.yaml) — Gateway API Ingress routing rules
