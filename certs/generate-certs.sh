#!/usr/bin/env bash
# ============================================================================
# generate-certs.sh
# ----------------------------------------------------------------------------
# Generates a shared Root CA and unique Intermediate CAs for both
# istio-east and istio-west clusters to establish mutual trust.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

echo ">>> Cleaning up previous certificates..."
rm -rf root-key.pem root-cert.pem root-cert.srl istio-east istio-west *.conf *.csr

# Create configuration files for openssl
echo ">>> Creating openssl config files..."

cat > root-ca.conf <<EOF
[ req ]
encrypt_key = no
prompt = no
utf8 = yes
default_md = sha256
distinguished_name = dn

[ dn ]
C = US
O = Istio Federation POC
CN = Root CA

[ root_ca_ext ]
basicConstraints = critical, CA:true
keyUsage = critical, digitalSignature, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
EOF

cat > intermediate-ca.conf <<EOF
[ ca_ext ]
basicConstraints = critical, CA:true, pathlen:0
keyUsage = critical, digitalSignature, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
EOF

# 1. Generate Root CA
echo ">>> Generating Root CA key and certificate..."
openssl req -new -x509 -config root-ca.conf -extensions root_ca_ext -keyout root-key.pem -out root-cert.pem -days 3650

# 2. Function to generate Intermediate CA for a cluster
generate_intermediate() {
    local cluster=$1
    local common_name=$2
    
    echo ">>> Generating Intermediate CA for cluster ${cluster}..."
    mkdir -p "${cluster}"
    
    # Generate private key
    openssl genrsa -out "${cluster}/ca-key.pem" 2048
    
    # Create cluster CSR config
    cat > "${cluster}-ca.conf" <<EOF
[ req ]
encrypt_key = no
prompt = no
utf8 = yes
default_md = sha256
distinguished_name = dn

[ dn ]
C = US
O = Istio Federation POC
CN = ${common_name}
EOF
    
    # Generate CSR
    openssl req -new -config "${cluster}-ca.conf" -key "${cluster}/ca-key.pem" -out "${cluster}/ca.csr"
    
    # Sign CSR with Root CA
    openssl x509 -req -days 730 \
        -CA root-cert.pem -CAkey root-key.pem -CAcreateserial \
        -in "${cluster}/ca.csr" \
        -out "${cluster}/ca-cert.pem" \
        -extfile intermediate-ca.conf -extensions ca_ext
        
    # Copy root cert to cluster dir
    cp root-cert.pem "${cluster}/root-cert.pem"
    
    # Generate cert chain (intermediate + root)
    cat "${cluster}/ca-cert.pem" root-cert.pem > "${cluster}/cert-chain.pem"
    
    # Verify the trust chain
    echo ">>> Verifying intermediate CA for ${cluster}..."
    openssl verify -CAfile root-cert.pem "${cluster}/ca-cert.pem"
}

# Generate intermediate CAs for both clusters
generate_intermediate "istio-east" "istio-east Intermediate CA"
generate_intermediate "istio-west" "istio-west Intermediate CA"

# Clean up temp configuration and CSR files
echo ">>> Cleaning up temporary files..."
rm -f *.conf *.csr

echo "=== Certificate Generation Complete ==="
echo "  Shared Root CA: root-cert.pem"
echo "  Cluster-specific assets generated under certs/istio-east/ and certs/istio-west/"
