# Istio Multi-Primary Federation on Different Networks POC

This repository contains a fully automated Proof of Concept (POC) demonstrating **Istio Multi-Primary Federation across Different Networks** using local Kind clusters. 

It provisions two independent clusters (`istio-east` in region `us-east-1` and `istio-west` in region `eu-west-1`) on isolated subnets, establishes shared Root CA trust, installs independent control planes, exchanges remote secrets for bidirectional service discovery, and configures secure cross-network gateway routing.

![Istio Federation Topology](docs/images/topology.png)

## Quick Path

To deploy and verify the entire federated mesh, run the orchestrator scripts in order:

1. **Setup Certificates**: Generate the shared Root CA and intermediate CA certificate chains.
   ```bash
   ./scripts/00-setup-certs.sh
   ```
2. **Create Clusters**: Spin up `istio-east` and `istio-west` Kind clusters and inject Intermediate CA secrets.
   ```bash
   ./scripts/01-create-clusters.sh
   ```
3. **Install Istio**: Install control planes, configure `LoadBalancer` East-West gateways, and exchange remote API secrets.
   ```bash
   ./scripts/02-install-istio.sh
   ```
4. **Install Gateway API**: Deploy the Gateway API CRDs in standard v1.1.0 standard configuration.
   ```bash
   ./scripts/03-install-gateway-api.sh
   ```
5. **Deploy Application**: Build the FastAPI backend and Nginx frontend Docker images, load them into clusters, and deploy.
   ```bash
   ./scripts/04-build-and-deploy-app.sh
   ```
6. **Run HA Verification**: Execute the E2E verification test suite to check DNS, connectivity, and failover capabilities.
   ```bash
   ./scripts/05-test-ha.sh
   ```

---

## Architecture Details

| Component | Technical Choice | Details / Reason |
|-----------|------------------|------------------|
| **Clusters** | Kind | Deployed as two local Docker containers on non-overlapping IP networks. |
| **Topology** | Multi-Primary on Different Networks | Provides independent control plane high availability across regions without relying on flat network routing. |
| **Trust Chain** | Shared Root CA | Intermediate certificates generated for each cluster are signed by a common root CA (`cacerts` secret) to allow transparent mTLS between clusters. |
| **Cross-Cluster Routing** | East-West Gateway | Exposes services to peer clusters. Traffic is routed via `istio-eastwestgateway` over port `15443` using TLS `AUTO_PASSTHROUGH` (mTLS). |
| **Ingress Control** | Kubernetes Gateway API | Standard `Gateway` and `HTTPRoute` resources define external entry points and traffic routing rules. |

---

## Critical Recommendations & Notes

> [!IMPORTANT]
> **Gateway Port Mapping**: The `istio-eastwestgateway` Service **must** listen on port `15443`. If the Service TLS port is mapped to a custom port like `32443` without `15443` being declared, Istio's service registry will fail to recognize the service as a network gateway, warning that the service `does not listen neither on port 15443 nor on port 15008`. This leads to direct remote pod IP leakage and connection timeouts (503).

> [!NOTE]
> **Subresource Patching**: On Kind setups, external LoadBalancers are absent. The gateway Service type must be `LoadBalancer` and its status patched with the container IP. You must patch this via the `status` subresource using:
> `kubectl patch svc istio-eastwestgateway -n istio-system --subresource=status -p '{"status":{"loadBalancer":{"ingress":[{"ip":"NODE_IP"}]}}}'`
> Patching without the `--subresource=status` flag is rejected or ignored by the API server.

> [!TIP]
> **Network Namespaces**: All application namespaces must be labeled with their corresponding network name so the sidecar injector sets the metadata correctly:
> - `topology.istio.io/network=network-east` in `istio-east`
> - `topology.istio.io/network=network-west` in `istio-west`

---

## Verification Checklist

- [x] Clusters running and nodes are `Ready`
- [x] Pods injected with `istio-proxy` sidecars
- [x] Cross-cluster DNS resolution passes (`backend-istio-west` resolved in East)
- [x] Cross-cluster `/cluster` requests succeed without `503 Service Unavailable`
- [x] HA Failover test redirects traffic from `istio-east` gateway to `istio-west` backend upon replica scale-down

## Teardown

To delete all created Kind clusters and cleanup local Docker network resources:
```bash
./scripts/teardown.sh
```

---

## Relevant Files
- [kind/east-cluster.yaml](file:///home/zero/projects/istio-federation/kind/east-cluster.yaml) — East cluster configuration
- [kind/west-cluster.yaml](file:///home/zero/projects/istio-federation/kind/west-cluster.yaml) — West cluster configuration
- [istio/istio-east.yaml](file:///home/zero/projects/istio-federation/istio/istio-east.yaml) — Control plane options for East
- [istio/istio-west.yaml](file:///home/zero/projects/istio-federation/istio/istio-west.yaml) — Control plane options for West
- [istio/eastwest-gateway-east.yaml](file:///home/zero/projects/istio-federation/istio/eastwest-gateway-east.yaml) — Gateway manifest for East
- [istio/expose-services.yaml](file:///home/zero/projects/istio-federation/istio/expose-services.yaml) — Cross-cluster ServiceEntries
- [scripts/02-install-istio.sh](file:///home/zero/projects/istio-federation/scripts/02-install-istio.sh) — Setup script for Istio & remote secret exchange
- [scripts/05-test-ha.sh](file:///home/zero/projects/istio-federation/scripts/05-test-ha.sh) — E2E validation script
