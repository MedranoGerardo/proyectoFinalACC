#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="/var/log/datacenter/mysql-install.log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] Instalando MySQL en SRV2 (Réplica)"
echo "[$(date)] =========================================="

# Iniciar MySQL si no está corriendo
if ! systemctl is-active --quiet mysql; then
    echo "[$(date)] Iniciando MySQL..."
    systemctl start mysql || service mysql start || true
    sleep 3
fi

# Crear base de datos y usuario si no existen (para replicación)
echo "[$(date)] Configurando MySQL para replicación..."
mysql -u root -e "CREATE DATABASE IF NOT EXISTS sidesi CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" 2>/dev/null || true
mysql -u root -e "CREATE USER IF NOT EXISTS 'sidesi_user'@'%' IDENTIFIED BY 'sidesi_pass';" 2>/dev/null || true
mysql -u root -e "GRANT ALL PRIVILEGES ON sidesi.* TO 'sidesi_user'@'%';" 2>/dev/null || true
mysql -u root -e "FLUSH PRIVILEGES;" 2>/dev/null || true

# Configurar MySQL para escuchar en todas las interfaces
sed -i 's/bind-address.*/bind-address = 0.0.0.0/' /etc/mysql/mysql.conf.d/mysqld.cnf 2>/dev/null || true
systemctl restart mysql 2>/dev/null || service mysql restart 2>/dev/null || true

echo "[$(date)] ✓ MySQL configurado en SRV2"
