#!/bin/bash
# Populate the NFS file share with test data simulating SAP directory structure
# Run inside a Linux VM with NFS mounted at /mnt/nfs/nfsshare01

set -euo pipefail

MOUNT="/mnt/nfs/nfsshare01"

if ! mountpoint -q "$MOUNT"; then
    echo "ERROR: $MOUNT is not mounted. Mount NFS first."
    exit 1
fi

echo "=== Creating SAP test directory structure ==="

# SAP directory structure
for dir in ASCS00 ERS01 sapmnt/S4H/profile sapmnt/S4H/global; do
    mkdir -p "$MOUNT/$dir"
done

# SAP profile files
cat > "$MOUNT/sapmnt/S4H/profile/DEFAULT.PFL" <<'EOF'
SAPSYSTEMNAME = S4H
SAPGLOBALHOST = sapnfs01
rdisp/mshost = sapapp01
login/system_client = 100
EOF

cat > "$MOUNT/sapmnt/S4H/profile/S4H_ASCS00_sapascs" <<'EOF'
SAPSYSTEMNAME = S4H
INSTANCE_NAME = ASCS00
SAPLOCALHOST = sapascs
Restart_Program_01 = local $(_EN) pf=$(_PF)
Start_Program_01 = local $(_EN) pf=$(_PF)
EOF

# Simulated logs
for i in $(seq 1 5); do
    echo "[$(date -Iseconds)] INFO: Transaction batch $i completed successfully" \
        >> "$MOUNT/ASCS00/work_log.txt"
    echo "[$(date -Iseconds)] INFO: Enqueue replication sync $i OK" \
        >> "$MOUNT/ERS01/ers_log.txt"
done

# Global config
cat > "$MOUNT/sapmnt/S4H/global/cluster.cfg" <<'EOF'
[cluster]
mode = active-passive
node1 = sapascs
node2 = sapers
heartbeat_interval = 5
EOF

# Binary test file (10 MB)
dd if=/dev/urandom of="$MOUNT/sapmnt/S4H/global/testdata.bin" bs=1M count=10 2>/dev/null

echo "=== Content created ==="
du -sh "$MOUNT"/*
echo "Total:"
du -sh "$MOUNT"
