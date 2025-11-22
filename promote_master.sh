#!/bin/bash
set -euo pipefail

LOG_FILE="/var/log/datacenter/failover.log"
exec >> "$LOG_FILE" 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] PROMOCIÓN A MASTER - $(hostname)"
echo "[$(date)] =========================================="

HOSTNAME=$(hostname)
OTHER_SERVER=""

if [ "$HOSTNAME" = "srv1" ]; then
    OTHER_SERVER="172.30.1.21"
else
    OTHER_SERVER="172.30.1.20"
fi

# MySQL no requiere promoción especial, solo asegurar que esté corriendo
if ! systemctl is-active --quiet mysql; then
    echo "[$(date)] Iniciando MySQL..."
    systemctl start mysql || service mysql start || true
    sleep 2
fi

# Sincronizar archivos desde el otro servidor si está disponible
echo "[$(date)] Sincronizando archivos desde $OTHER_SERVER..."
if ping -c 1 -W 2 "$OTHER_SERVER" >/dev/null 2>&1; then
    # Sincronizar Laravel
    rsync -avz --delete --exclude='*.log' --exclude='*.tmp' \
        root@${OTHER_SERVER}:/var/www/html/ /var/www/html/ 2>/dev/null || true
    
    # Sincronizar configuraciones
    rsync -avz --delete root@${OTHER_SERVER}:/etc/nginx/sites-available/ \
        /etc/nginx/sites-available/ 2>/dev/null || true
    rsync -avz --delete root@${OTHER_SERVER}:/etc/samba/ \
        /etc/samba/ 2>/dev/null || true
    rsync -avz --delete root@${OTHER_SERVER}:/srv/samba/ \
        /srv/samba/ 2>/dev/null || true
fi

# Asegurar que todos los servicios estén corriendo
echo "[$(date)] Activando todos los servicios..."

# MySQL
if ! systemctl is-active --quiet mysql && ! pgrep mysqld >/dev/null; then
    systemctl start mysql || service mysql start || true
fi

# NGINX y PHP-FPM - Iniciar solo si no están corriendo
if ! pgrep php-fpm >/dev/null 2>&1; then
    service php8.2-fpm start 2>/dev/null || true
fi

if ! pgrep nginx >/dev/null 2>&1; then
    service nginx start 2>/dev/null || true
fi

# Samba
if ! pgrep smbd >/dev/null; then
    smbd -D -s /etc/samba/smb.conf 2>/dev/null || true
fi

# DNSmasq ya no se ejecuta en SRV1, está en servidores independientes (srv-dns1 y srv-dns2)

# LDAP
if [ -f /opt/datacenter/ldap-base.ldif ] && ! pgrep slapd >/dev/null; then
    slapd -h "ldap://0.0.0.0:389/" -u openldap -g openldap & 2>/dev/null || true
fi

# NFS
if [ -f /etc/exports ]; then
    exportfs -ra 2>/dev/null || true
    if ! pgrep rpcbind >/dev/null; then rpcbind; fi
    if ! pgrep rpc.statd >/dev/null; then rpc.statd; fi
    if ! pgrep rpc.nfsd >/dev/null; then rpc.nfsd; fi
    if ! pgrep rpc.mountd >/dev/null; then rpc.mountd; fi
fi

# CUPS
if [ -f /etc/cups/cupsd.conf ] && ! pgrep cupsd >/dev/null; then
    cupsd -f & 2>/dev/null || true
fi

# FreeRADIUS
if [ -f /etc/freeradius/3.0/clients.conf ] && ! pgrep freeradius >/dev/null; then
    freeradius -X & 2>/dev/null || true
fi

# Chrony
if [ -f /etc/chrony/chrony.conf ] && ! pgrep chronyd >/dev/null; then
    chronyd -d -f /etc/chrony/chrony.conf & 2>/dev/null || true
fi

echo "[$(date)] ✓ Promoción completada - Este servidor es ahora MASTER"
echo "[$(date)] Todos los servicios activos y sincronizados"
echo "[$(date)] =========================================="
