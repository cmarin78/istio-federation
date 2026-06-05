document.addEventListener("DOMContentLoaded", () => {
    fetchClusterInfo();
    fetchFederationStatus();
    
    document.getElementById("btn-refresh").addEventListener("click", () => {
        fetchClusterInfo();
        fetchFederationStatus();
    });
});

async function fetchClusterInfo() {
    const el = document.getElementById("cluster-info");
    el.innerHTML = `<span class="loading">Loading cluster info...</span>`;
    try {
        const res = await fetch("/api/cluster");
        if (!res.ok) throw new Error(`HTTP error! Status: ${res.status}`);
        const data = await res.json();
        el.innerHTML = `
            <div class="info-card">
                <p><strong>Cluster:</strong> <span class="badge badge-cluster">${data.cluster}</span></p>
                <p><strong>Region:</strong> <span class="badge badge-region">${data.region}</span></p>
                <p><strong>Pod IP:</strong> <code>${data.pod_ip}</code></p>
                <p><strong>Hostname:</strong> <code>${data.hostname}</code></p>
            </div>
        `;
    } catch (err) {
        el.innerHTML = `<div class="error">Failed to load cluster info: ${err.message}</div>`;
    }
}

async function fetchFederationStatus() {
    const el = document.getElementById("federation-status");
    el.innerHTML = `<span class="loading">Probing cross-cluster reachability...</span>`;
    try {
        const res = await fetch("/api/federation");
        if (!res.ok) throw new Error(`HTTP error! Status: ${res.status}`);
        const data = await res.json();
        
        let html = `
            <table>
                <thead>
                    <tr>
                        <th>Target Service</th>
                        <th>DNS Hostname</th>
                        <th>DNS Resolution</th>
                        <th>TCP Connection (Port)</th>
                        <th>Resolved IP</th>
                    </tr>
                </thead>
                <tbody>
        `;
        
        data.targets.forEach(t => {
            const dnsClass = t.dns_resolved ? "status-ok" : "status-fail";
            const dnsText = t.dns_resolved ? "RESOLVED" : "FAILED";
            const tcpClass = t.tcp_connected ? "status-ok" : "status-fail";
            const tcpText = t.tcp_connected ? "CONNECTED" : "DISCONNECTED";
            
            html += `
                <tr>
                    <td><strong>${t.name}</strong></td>
                    <td><code>${t.host}</code></td>
                    <td><span class="status-badge ${dnsClass}">${dnsText}</span></td>
                    <td><span class="status-badge ${tcpClass}">${tcpText} (${t.port})</span></td>
                    <td><code>${t.ip || "N/A"}</code></td>
                </tr>
            `;
        });
        
        html += `
                </tbody>
            </table>
        `;
        el.innerHTML = html;
    } catch (err) {
        el.innerHTML = `<div class="error">Failed to probe federation: ${err.message}</div>`;
    }
}
