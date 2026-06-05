import os
import socket
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

app = FastAPI(title="FastAPI Federated Backend")

# Enable CORS for frontend dashboard queries
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

CLUSTER_NAME = os.getenv("CLUSTER_NAME", "unknown-cluster")
REGION = os.getenv("REGION", "unknown-region")

# Retrieve container pod IP
try:
    POD_IP = socket.gethostbyname(socket.gethostname())
except Exception:
    POD_IP = "unknown"

@app.get("/health")
def health():
    return {"status": "ok"}

@app.get("/cluster")
def cluster_info():
    return {
        "cluster": CLUSTER_NAME,
        "region": REGION,
        "pod_ip": POD_IP,
        "hostname": socket.gethostname()
    }

@app.get("/federation")
def federation_status():
    targets = [
        {"name": "backend-istio-east", "host": "backend-istio-east.demo.svc.cluster.local", "port": 8080},
        {"name": "backend-istio-west", "host": "backend-istio-west.demo.svc.cluster.local", "port": 8080},
        {"name": "frontend-istio-east", "host": "frontend-istio-east.demo.svc.cluster.local", "port": 80},
        {"name": "frontend-istio-west", "host": "frontend-istio-west.demo.svc.cluster.local", "port": 80},
    ]
    
    results = []
    for target in targets:
        host = target["host"]
        port = target["port"]
        name = target["name"]
        
        # DNS Resolution check
        resolved_ip = None
        dns_ok = False
        try:
            resolved_ip = socket.gethostbyname(host)
            dns_ok = True
        except socket.gaierror:
            pass
            
        # TCP Connection check
        tcp_ok = False
        if dns_ok and resolved_ip:
            try:
                # 1s timeout to check reachability
                s = socket.create_connection((host, port), timeout=1.0)
                s.close()
                tcp_ok = True
            except Exception:
                pass
                
        results.append({
            "name": name,
            "host": host,
            "port": port,
            "dns_resolved": dns_ok,
            "ip": resolved_ip,
            "tcp_connected": tcp_ok,
        })
        
    return {
        "source_cluster": CLUSTER_NAME,
        "source_region": REGION,
        "targets": results
    }
