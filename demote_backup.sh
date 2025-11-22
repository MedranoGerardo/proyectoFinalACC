#!/bin/bash
set -euo pipefail

LOG_FILE="/var/log/datacenter/failover.log"
exec >> "$LOG_FILE" 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] DEMOTION A BACKUP - $(hostname)"
echo "[$(date)] =========================================="

echo "[$(date)] Este servidor es ahora BACKUP"
echo "[$(date)] =========================================="
