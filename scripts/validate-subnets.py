#!/usr/bin/env python3
# ============================================================================
# validate-subnets.py
# ----------------------------------------------------------------------------
# Validates that kind cluster configurations do not have overlapping pod
# and service subnets.
# ============================================================================
import sys
import re
import ipaddress
import os

def extract_subnet(file_path, key):
    if not os.path.exists(file_path):
        print(f"Error: File not found at {file_path}")
        sys.exit(1)
    with open(file_path, 'r') as f:
        content = f.read()
    match = re.search(rf'{key}:\s*["\']?([^"\']+)["\']?', content)
    if not match:
        print(f"Error: {key} not found in {file_path}")
        sys.exit(1)
    return match.group(1)

def main():
    # Paths are relative to project root
    east_config = "kind/east-cluster.yaml"
    west_config = "kind/west-cluster.yaml"
    
    try:
        east_pod = extract_subnet(east_config, 'podSubnet')
        east_svc = extract_subnet(east_config, 'serviceSubnet')
        west_pod = extract_subnet(west_config, 'podSubnet')
        west_svc = extract_subnet(west_config, 'serviceSubnet')
    except Exception as e:
        print(f"Error reading cluster configurations: {e}")
        sys.exit(1)
        
    subnets = {
        'east-pod': east_pod,
        'east-svc': east_svc,
        'west-pod': west_pod,
        'west-svc': west_svc
    }
    
    print(">>> Extracted subnets:")
    for name, cidr in subnets.items():
        print(f"  {name}: {cidr}")
        
    # Parse networks and check for overlaps
    nets = {}
    for name, cidr in subnets.items():
        try:
            nets[name] = ipaddress.ip_network(cidr)
        except ValueError as e:
            print(f"Error: Invalid CIDR format for {name} ({cidr}): {e}")
            sys.exit(1)
            
    overlap_found = False
    keys = list(nets.keys())
    for i in range(len(keys)):
        for j in range(i + 1, len(keys)):
            k1, k2 = keys[i], keys[j]
            n1, n2 = nets[k1], nets[k2]
            if n1.overlaps(n2):
                print(f"CRITICAL ERROR: Overlapping subnets detected between {k1} ({n1}) and {k2} ({n2})!")
                overlap_found = True
                
    if overlap_found:
        print(">>> Subnet validation failed. Aborting cluster creation.")
        sys.exit(1)
    
    print(">>> Subnet validation passed: no overlaps detected.")
    sys.exit(0)

if __name__ == '__main__':
    main()
