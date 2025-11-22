#!/bin/bash
set -euo pipefail

HOSTNAME=$(hostname)
LOG_FILE="/var/log/datacenter/sync.log"
OTHER_SERVER=""

if [ "$HOSTNAME" = "srv1" ]; then
    OTHER_SERVER="172.30.1.21"
else
    OTHER_SERVER="172.30.1.20"
fi

# Directorios a sincronizar
SYNC_DIRS=(
    "/var/www/html"
    "/etc/nginx/sites-available"
    "/etc/samba"
    "/srv/samba"
    "/srv/nas"
    "/srv/nfs"
    "/opt/datacenter"
)

# Función para determinar qué servidor es el master (tiene la VIP)
get_master_server() {
    # Verificar si este servidor tiene la VIP
    if ip addr show eth0 2>/dev/null | grep -q "172.30.1.100"; then
        echo "$HOSTNAME"
    else
        # Verificar si el otro servidor tiene la VIP
        if ssh -o StrictHostKeyChecking=no -o ConnectTimeout=3 root@"$OTHER_SERVER" \
            "ip addr show eth0 2>/dev/null | grep -q '172.30.1.100'" 2>/dev/null; then
            echo "$OTHER_SERVER"
        else
            # Por defecto, SRV1 es master
            if [ "$HOSTNAME" = "srv1" ]; then
                echo "srv1"
            else
                echo "$OTHER_SERVER"
            fi
        fi
    fi
}

# Función de sincronización
sync_directories() {
    local dir=$1
    local master=$(get_master_server)
    
    # Verificar que el directorio existe localmente
    if [ ! -d "$dir" ]; then
        mkdir -p "$dir"
    fi
    
    # Si este servidor es el master, no sincronizar
    if [ "$master" = "$HOSTNAME" ]; then
        return 0
    fi
    
    # Sincronizar desde el master
    if [ "$master" = "srv1" ]; then
        MASTER_IP="172.30.1.20"
    else
        MASTER_IP="172.30.1.21"
    fi
    
    if ping -c 1 -W 2 "$MASTER_IP" >/dev/null 2>&1; then
        if ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 root@"$MASTER_IP" "test -d $dir" 2>/dev/null; then
            rsync -avz --delete --exclude='*.log' --exclude='*.tmp' --exclude='node_modules' \
                root@"$MASTER_IP:$dir/" "$dir/" 2>/dev/null || true
        fi
    fi
}

# Loop de sincronización continua
echo "[$(date)] Iniciando sincronización continua desde servidor master..."
while true; do
    MASTER=$(get_master_server)
    if [ "$MASTER" != "$HOSTNAME" ]; then
        for dir in "${SYNC_DIRS[@]}"; do
            sync_directories "$dir"
        done
    fi
    sleep 30  # Sincronizar cada 30 segundos
done
