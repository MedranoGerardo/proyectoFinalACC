#!/usr/bin/env bash
# No usar set -e para que no falle todo el script si un servicio no inicia
set -u

HOSTNAME=$(hostname)
LOG_DIR="/var/log/datacenter"
mkdir -p "$LOG_DIR"

# Redirigir salida a log sin tee para evitar errores
exec >> "$LOG_DIR/services.log" 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] Iniciando servicios en $HOSTNAME"
echo "[$(date)] =========================================="

# Iniciar SSH para sincronización
echo "[$(date)] Iniciando SSH..."
service ssh start || /usr/sbin/sshd
echo "[$(date)] ✓ SSH iniciado"

# Configurar SSH sin contraseña entre servidores
if [ ! -f /root/.ssh/id_rsa ]; then
    ssh-keygen -t rsa -N "" -f /root/.ssh/id_rsa
fi

# Configurar known_hosts
ssh-keyscan -H 172.30.1.20 >> /root/.ssh/known_hosts 2>/dev/null || true
ssh-keyscan -H 172.30.1.21 >> /root/.ssh/known_hosts 2>/dev/null || true

# Crear directorios necesarios
mkdir -p /srv/samba/shared
chmod 777 /srv/samba/shared 2>/dev/null || true

# LDAP - En ambos servidores
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  if [ -f /opt/datacenter/ldap-base.ldif ]; then
    echo "[$(date)] Configurando LDAP..."
    slapadd -n 0 -F /etc/ldap/slapd.d -l /opt/datacenter/ldap-base.ldif 2>/dev/null || true
    slapd -h "ldap://0.0.0.0:389/" -u openldap -g openldap & 2>/dev/null || true
    echo "[$(date)] ✓ LDAP iniciado"
  fi
fi

# SAMBA - En ambos servidores
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  echo "[$(date)] Iniciando Samba..."
  smbd -D -s /etc/samba/smb.conf 2>/dev/null || true
  echo "[$(date)] ✓ Samba iniciado"
fi

# DNSMASQ - Solo en servidores DNS independientes (srv-dns1 y srv-dns2)
if [ -f /etc/dnsmasq.conf ] && ([ "$HOSTNAME" = "srv-dns1" ] || [ "$HOSTNAME" = "srv-dns2" ] || [ "$HOSTNAME" = "dns1" ] || [ "$HOSTNAME" = "dns2" ]); then
  echo "[$(date)] Iniciando DNSmasq (Servidor DNS independiente en $HOSTNAME)..."
  # Eliminar cualquier instancia previa
  pkill -9 dnsmasq 2>/dev/null || true
  sleep 1
  
  # Verificar que la configuración existe
  if [ ! -f /etc/dnsmasq.conf ]; then
    echo "[$(date)] ⚠ Archivo /etc/dnsmasq.conf no encontrado"
  else
    # Iniciar DNSmasq
    dnsmasq --conf-file=/etc/dnsmasq.conf --log-facility=$LOG_DIR/dnsmasq.log 2>&1 &
    sleep 3
    
    if pgrep dnsmasq >/dev/null 2>&1; then
      echo "[$(date)] ✓ DNSmasq iniciado correctamente (Resolución interna + Caching externo)"
      # Verificar que está escuchando en puerto 53
      if netstat -tuln | grep -q ":53 "; then
        echo "[$(date)] ✓ DNSmasq escuchando en puerto 53"
      else
        echo "[$(date)] ⚠ DNSmasq no está escuchando en puerto 53"
      fi
    else
      echo "[$(date)] ✗ ERROR: DNSmasq no pudo iniciar"
      echo "[$(date)] Intentando con configuración mínima..."
      dnsmasq --no-daemon --no-hosts --server=8.8.8.8 --server=8.8.4.4 --log-facility=$LOG_DIR/dnsmasq.log &
      sleep 2
      if pgrep dnsmasq >/dev/null 2>&1; then
        echo "[$(date)] ✓ DNSmasq iniciado con configuración mínima"
      fi
    fi
  fi
fi

# DNSMASQ DHCP - Solo en servidores DHCP (srv-dhcp1 y srv-dhcp2)
if [ -f /etc/dnsmasq.conf ] && ([ "$HOSTNAME" = "srv-dhcp1" ] || [ "$HOSTNAME" = "srv-dhcp2" ]); then
  echo "[$(date)] Iniciando DNSmasq (Servidor DHCP)..."
  # Eliminar cualquier instancia previa
  pkill dnsmasq 2>/dev/null || true
  sleep 1
  dnsmasq --conf-file=/etc/dnsmasq.conf --log-facility=$LOG_DIR/dnsmasq-dhcp.log
  sleep 2
  if pgrep dnsmasq >/dev/null; then
    echo "[$(date)] ✓ DNSmasq DHCP iniciado correctamente"
    # Verificar que está escuchando DHCP
    if netstat -uln | grep -q ":67 "; then
      echo "[$(date)] ✓ DHCP Server escuchando en puerto 67"
    else
      echo "[$(date)] ⚠ DHCP Server no está escuchando en puerto 67"
    fi
  else
    echo "[$(date)] ✗ ERROR: DNSmasq DHCP no pudo iniciar"
  fi
fi

# KEEPALIVED - Alta disponibilidad con VIP
if [ -f /etc/keepalived/keepalived.conf ]; then
  echo "[$(date)] Iniciando Keepalived para alta disponibilidad..."
  
  # CRÍTICO: Keepalived requiere que el archivo NO sea ejecutable
  # En WSL, los archivos montados desde Windows tienen permisos 777
  # Solución: copiar el archivo a una ubicación temporal con permisos correctos
  echo "[$(date)] Corrigiendo permisos de configuración Keepalived..."
  cp /etc/keepalived/keepalived.conf /tmp/keepalived.conf.tmp
  chmod 644 /tmp/keepalived.conf.tmp
  chown root:root /tmp/keepalived.conf.tmp
  
  # Crear directorio si no existe
  mkdir -p /etc/keepalived_real
  mv /tmp/keepalived.conf.tmp /etc/keepalived_real/keepalived.conf
  
  # Usar la configuración corregida
  KEEPALIVED_CONF="/etc/keepalived_real/keepalived.conf"
  
  # Verificar permisos
  ls -la $KEEPALIVED_CONF | sed 's/^/   /'
  
  # Esperar a que la red esté completamente lista
  echo "[$(date)] Esperando inicialización de red..."
  sleep 3
  
  # Mostrar interfaces disponibles para diagnóstico
  echo "[$(date)] 🔍 Interfaces de red disponibles:"
  ip addr show | grep "^[0-9]" | awk '{print "   - " $2}' | tr -d ':'
  
  # Detectar la interfaz correcta para la red 172.30.1.0/24 (vlan_services)
  VLAN_INTERFACE=$(ip addr show | grep -B2 "inet 172.30.1" | grep "^[0-9]" | awk '{print $2}' | tr -d ':' | head -1)
  
  if [ -z "$VLAN_INTERFACE" ]; then
    echo "[$(date)] ⚠ No se encontró interfaz para 172.30.1.0/24"
    echo "[$(date)] Interfaces actuales:"
    ip -br addr show
    echo "[$(date)] Buscando interfaz alternativa..."
    # Buscar primera interfaz eth*
    VLAN_INTERFACE=$(ip addr show | grep "^[0-9].*eth" | head -1 | awk '{print $2}' | tr -d ':')
    if [ -z "$VLAN_INTERFACE" ]; then
      VLAN_INTERFACE="eth0"
    fi
    echo "[$(date)] Usando $VLAN_INTERFACE por defecto"
  else
    echo "[$(date)] ✓ Interfaz detectada: $VLAN_INTERFACE (172.30.1.0/24)"
    MY_IP=$(ip addr show $VLAN_INTERFACE | grep 'inet ' | awk '{print $2}' | cut -d'/' -f1)
    echo "[$(date)] IP actual: $MY_IP"
  fi
  
  # Actualizar la configuración con la interfaz correcta
  sed -i "s/interface eth[0-9]*/interface $VLAN_INTERFACE/g" $KEEPALIVED_CONF 2>/dev/null || true
  sed -i "s/dev eth[0-9]*/dev $VLAN_INTERFACE/g" $KEEPALIVED_CONF 2>/dev/null || true
  
  # Asegurar que no hay instancias previas
  pkill -9 keepalived 2>/dev/null || true
  sleep 2
  
  # Crear directorio de logs
  mkdir -p /var/log/keepalived
  
  # Iniciar syslog para Keepalived
  rsyslogd 2>/dev/null || service rsyslog start 2>/dev/null || true
  sleep 1
  
  # Habilitar IP forwarding y otras configuraciones de red necesarias
  echo "[$(date)] Configurando parámetros de red para VRRP..."
  echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null || true
  echo 0 > /proc/sys/net/ipv4/conf/all/rp_filter 2>/dev/null || true
  echo 0 > /proc/sys/net/ipv4/conf/$VLAN_INTERFACE/rp_filter 2>/dev/null || true
  
  # Habilitar multicast para VRRP (crítico)
  echo "[$(date)] Habilitando multicast en $VLAN_INTERFACE..."
  ip link set dev $VLAN_INTERFACE multicast on 2>/dev/null || true
  ip link set dev $VLAN_INTERFACE up 2>/dev/null || true
  
  # Verificar estado de la interfaz
  echo "[$(date)] Estado de $VLAN_INTERFACE:"
  ip link show $VLAN_INTERFACE | grep -E "(UP|MULTICAST|BROADCAST)" | sed 's/^/   /'
  
  # Mostrar configuración que se va a usar
  echo "[$(date)] Configuración Keepalived:"
  cat $KEEPALIVED_CONF | grep -v "^#" | grep -v "^$" | sed 's/^/   /'
  
  # Iniciar Keepalived con opciones completas de debug
  echo "[$(date)] Iniciando proceso Keepalived..."
  keepalived -f $KEEPALIVED_CONF --dont-fork --log-console --log-detail --vrrp -D 2>&1 | tee -a /var/log/keepalived/keepalived.log &
  KEEPALIVED_PID=$!
  sleep 5
  
  # Verificar que se inició
  if pgrep keepalived >/dev/null 2>&1; then
    echo "[$(date)] ✅ Keepalived iniciado correctamente (PID: $KEEPALIVED_PID)"
    
    # Verificar estado VRRP después de esperar un poco
    sleep 3
    if grep -q "Entering MASTER STATE" /var/log/keepalived/keepalived.log 2>/dev/null; then
      echo "[$(date)] ✅ Keepalived en estado MASTER"
    elif grep -q "Entering BACKUP STATE" /var/log/keepalived/keepalived.log 2>/dev/null; then
      echo "[$(date)] ℹ️  Keepalived en estado BACKUP (esperando promoción)"
    else
      echo "[$(date)] ⏳ Keepalived en proceso de negociación VRRP..."
    fi
    
    # Verificar VIP
    sleep 2
    if ip addr show | grep -q "172.30.1.100/24"; then
      echo "[$(date)] ✅ VIP 172.30.1.100 asignada correctamente"
      ip addr show | grep "172.30.1.100" | sed 's/^/   /'
    else
      echo "[$(date)] ⏳ VIP 172.30.1.100 no asignada aún (normal en servidor BACKUP)"
      echo "[$(date)] Estado actual de $VLAN_INTERFACE:"
      ip addr show $VLAN_INTERFACE | grep inet | sed 's/^/   /'
    fi
    
    # Mostrar estadísticas VRRP
    echo "[$(date)] Estado VRRP:"
    ip addr show $VLAN_INTERFACE | grep "inet " | sed 's/^/   /'
  else
    echo "[$(date)] ❌ Keepalived no se pudo iniciar"
    echo "[$(date)] Últimas líneas del log:"
    tail -30 /var/log/keepalived/keepalived.log 2>/dev/null || echo "No hay logs disponibles"
    echo "[$(date)] Diagnóstico:"
    echo "   - Verificar que el contenedor tiene CAP_NET_ADMIN"
    echo "   - Verificar que multicast está habilitado"
    echo "   - Verificar conectividad de red entre srv1 y srv2"
  fi
fi

# NTP/CHRONY - En ambos servidores
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  if [ -f /etc/chrony/chrony.conf ]; then
    echo "[$(date)] Iniciando Chrony (NTP)..."
    chronyd -d -f /etc/chrony/chrony.conf & 2>/dev/null || true
    echo "[$(date)] ✓ Chrony iniciado"
  fi

  # RADIUS (FreeRADIUS)
  if [ -f /etc/freeradius/3.0/clients.conf ]; then
    echo "[$(date)] Iniciando FreeRADIUS..."
    freeradius -X & 2>/dev/null || true
    echo "[$(date)] ✓ FreeRADIUS iniciado"
  fi

  # CUPS (Impresión)
  if [ -f /etc/cups/cupsd.conf ]; then
    echo "[$(date)] Iniciando CUPS..."
    cupsd -f & 2>/dev/null || true
    echo "[$(date)] ✓ CUPS iniciado"
  fi

  # NFS Server
  if [ -f /etc/exports ]; then
    echo "[$(date)] Configurando NFS..."
    exportfs -ra 2>/dev/null || true
    rpcbind 2>/dev/null || true
    rpc.statd 2>/dev/null || true
    rpc.nfsd 2>/dev/null || true
    rpc.mountd 2>/dev/null || true
    echo "[$(date)] ✓ NFS iniciado"
  fi
fi

# PROMETHEUS NODE EXPORTER - En servidores principales
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  echo "[$(date)] Iniciando Prometheus Node Exporter..."
  prometheus-node-exporter & 2>/dev/null || true
  echo "[$(date)] ✓ Prometheus Node Exporter iniciado"
fi

# PROMETHEUS Y GRAFANA - En servidor de monitoreo
if [ "$HOSTNAME" = "srv-monitor" ]; then
  echo "[$(date)] =========================================="
  echo "[$(date)] INICIANDO SERVICIOS DE MONITOREO"
  echo "[$(date)] =========================================="
  
  # Node Exporter local
  echo "[$(date)] Iniciando Prometheus Node Exporter local..."
  prometheus-node-exporter --web.listen-address=":9100" >/dev/null 2>&1 &
  sleep 2
  echo "[$(date)] ✓ Node Exporter iniciado en puerto 9100"
  
  # Prometheus
  echo "[$(date)] Iniciando Prometheus Server..."
  if [ -f /etc/prometheus/prometheus.yml ]; then
    mkdir -p /var/lib/prometheus
    chown -R prometheus:prometheus /var/lib/prometheus 2>/dev/null || true
    
    # Iniciar Prometheus
    prometheus \
      --config.file=/etc/prometheus/prometheus.yml \
      --storage.tsdb.path=/var/lib/prometheus \
      --web.console.templates=/etc/prometheus/consoles \
      --web.console.libraries=/etc/prometheus/console_libraries \
      --web.listen-address=0.0.0.0:9090 \
      --web.enable-lifecycle \
      --log.level=info 2>&1 | tee -a /var/log/datacenter/prometheus.log &
    
    sleep 5
    
    if pgrep prometheus >/dev/null 2>&1; then
      echo "[$(date)] ✅ Prometheus Server iniciado en puerto 9090"
      echo "[$(date)]    Acceso: http://172.30.2.20:9090"
    else
      echo "[$(date)] ❌ Prometheus no se pudo iniciar"
      echo "[$(date)] Verificando configuración..."
      promtool check config /etc/prometheus/prometheus.yml 2>&1 | tail -10
    fi
  else
    echo "[$(date)] ⚠ Archivo prometheus.yml no encontrado"
  fi
  
  # Grafana
  echo "[$(date)] Iniciando Grafana..."
  mkdir -p /var/lib/grafana /var/log/grafana
  chown -R grafana:grafana /var/lib/grafana /var/log/grafana 2>/dev/null || true
  
  # Configurar Grafana
  cat > /etc/grafana/grafana.ini <<'GRAFANA_INI'
[server]
http_addr = 0.0.0.0
http_port = 3000
domain = 172.30.2.20
root_url = http://172.30.2.20:3000

[database]
type = sqlite3
path = /var/lib/grafana/grafana.db

[security]
admin_user = admin
admin_password = datacenter2024

[users]
allow_sign_up = false

[auth.anonymous]
enabled = false

[log]
mode = console file
level = info

[paths]
data = /var/lib/grafana
logs = /var/log/grafana
plugins = /var/lib/grafana/plugins
GRAFANA_INI

  # Iniciar Grafana
  grafana-server \
    --config=/etc/grafana/grafana.ini \
    --homepath=/usr/share/grafana \
    2>&1 | tee -a /var/log/grafana/grafana.log &
  
  sleep 5
  
  if pgrep grafana-server >/dev/null 2>&1; then
    echo "[$(date)] ✅ Grafana iniciado en puerto 3000"
    echo "[$(date)]    Acceso: http://172.30.2.20:3000"
    echo "[$(date)]    Usuario: admin / Password: datacenter2024"
  else
    echo "[$(date)] ⚠ Grafana no se pudo iniciar (puede estar instalándose)"
  fi
  
  echo "[$(date)] =========================================="
  echo "[$(date)] ✓ Servicios de monitoreo configurados"
  echo "[$(date)] =========================================="
fi

# SERVICIOS DE BACKUP Y MONITOREO AVANZADO - En srv-backup
if [ "$HOSTNAME" = "srv-backup" ]; then
  echo "[$(date)] =========================================="
  echo "[$(date)] INICIANDO SERVICIOS DE BACKUP Y MONITOREO"
  echo "[$(date)] =========================================="
  
  # Node Exporter local
  echo "[$(date)] Iniciando Prometheus Node Exporter local..."
  prometheus-node-exporter --web.listen-address=":9100" >/dev/null 2>&1 &
  sleep 2
  echo "[$(date)] ✓ Node Exporter iniciado"
  
  # Configurar cron para backups automáticos
  echo "[$(date)] Configurando backups automáticos..."
  
  # Backup diario a las 2 AM
  (crontab -l 2>/dev/null || true; echo "0 2 * * * /usr/local/bin/backup.sh >> /var/log/datacenter/backup.log 2>&1") | crontab -
  
  # Test de conectividad cada hora
  (crontab -l 2>/dev/null || true; echo "0 * * * * /usr/local/bin/test_connectivity.sh >> /var/log/datacenter/connectivity.log 2>&1") | crontab -
  
  # Iniciar cron
  cron 2>/dev/null || service cron start 2>/dev/null || true
  
  echo "[$(date)] ✓ Tareas automatizadas configuradas:"
  echo "[$(date)]    - Backup diario: 02:00 AM"
  echo "[$(date)]    - Test conectividad: Cada hora"
  
  # Monitoreo continuo de servicios
  echo "[$(date)] Iniciando monitoreo continuo de servicios..."
  
  cat > /usr/local/bin/monitor_services.sh <<'MONITOR_SERVICES'
#!/bin/bash
# Monitoreo continuo de servicios críticos

LOG_FILE="/var/log/datacenter/monitor.log"

while true; do
    TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
    
    # Verificar servicios críticos
    ISSUES=0
    
    # MySQL srv1
    if ! nc -zv -w 3 172.30.1.20 3306 >/dev/null 2>&1; then
        echo "[$TIMESTAMP] ⚠️ ALERTA: MySQL srv1 no responde" | tee -a "$LOG_FILE"
        ISSUES=$((ISSUES + 1))
    fi
    
    # MySQL srv2
    if ! nc -zv -w 3 172.30.1.21 3306 >/dev/null 2>&1; then
        echo "[$TIMESTAMP] ⚠️ ALERTA: MySQL srv2 no responde" | tee -a "$LOG_FILE"
        ISSUES=$((ISSUES + 1))
    fi
    
    # HTTP srv1
    if ! nc -zv -w 3 172.30.1.20 80 >/dev/null 2>&1; then
        echo "[$TIMESTAMP] ⚠️ ALERTA: HTTP srv1 no responde" | tee -a "$LOG_FILE"
        ISSUES=$((ISSUES + 1))
    fi
    
    # HTTP srv2
    if ! nc -zv -w 3 172.30.1.21 80 >/dev/null 2>&1; then
        echo "[$TIMESTAMP] ⚠️ ALERTA: HTTP srv2 no responde" | tee -a "$LOG_FILE"
        ISSUES=$((ISSUES + 1))
    fi
    
    # DNS
    if ! nc -zv -w 3 172.30.4.14 53 >/dev/null 2>&1 && ! nc -zv -w 3 172.30.4.15 53 >/dev/null 2>&1; then
        echo "[$TIMESTAMP] ⚠️ ALERTA: Ambos servidores DNS no responden" | tee -a "$LOG_FILE"
        ISSUES=$((ISSUES + 1))
    fi
    
    # Log estado OK si no hay problemas
    if [ $ISSUES -eq 0 ]; then
        echo "[$TIMESTAMP] ✅ Todos los servicios operativos" >> "$LOG_FILE"
    else
        echo "[$TIMESTAMP] ❌ $ISSUES servicios con problemas" | tee -a "$LOG_FILE"
    fi
    
    # Esperar 5 minutos antes del siguiente chequeo
    sleep 300
done
MONITOR_SERVICES
  
  chmod +x /usr/local/bin/monitor_services.sh
  
  # Iniciar monitoreo en background
  /usr/local/bin/monitor_services.sh &
  
  echo "[$(date)] ✓ Monitoreo continuo iniciado"
  echo "[$(date)] =========================================="
  echo "[$(date)] ✓ Servicios de backup configurados"
  echo "[$(date)] =========================================="
fi

# MYSQL - En ambos servidores (srv1 y srv2)
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  echo "[$(date)] Iniciando MySQL..."
  service mysql start 2>/dev/null || systemctl start mysql 2>/dev/null || true
  sleep 3
  echo "[$(date)] ✓ MySQL iniciado"
fi

# MYSQL Y LARAVEL - Configuración según rol (MASTER/BACKUP)
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  # Verificar si este servidor tiene la VIP (es MASTER)
  HAS_VIP=$(ip addr show eth0 2>/dev/null | grep -q "172.30.1.100" && echo "yes" || echo "no")
  
  if [ "$HOSTNAME" = "srv1" ]; then
    # SRV1 siempre inicia como MASTER
    echo "[$(date)] Configurando SRV1 como MASTER..."
    if [ -f /opt/datacenter/install_laravel_srv1.sh ]; then
      bash /opt/datacenter/install_laravel_srv1.sh
    fi
  elif [ "$HOSTNAME" = "srv2" ]; then
    # SRV2 inicia como BACKUP pero puede promoverse
    echo "[$(date)] Configurando SRV2 como BACKUP (preparado para failover)..."
    if [ -f /opt/datacenter/install_mysql_srv2.sh ]; then
      bash /opt/datacenter/install_mysql_srv2.sh
    fi
    # También instalar Laravel en SRV2 para failover rápido
    if [ -f /opt/datacenter/install_laravel_srv2.sh ]; then
      bash /opt/datacenter/install_laravel_srv2.sh
    fi
  fi
fi

# NGINX y PHP-FPM - DESPUÉS de instalar Laravel
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  echo "[$(date)] Iniciando PHP-FPM..."
  service php8.2-fpm start 2>/dev/null || /usr/sbin/php-fpm8.2 2>/dev/null || true
  sleep 2
  
  echo "[$(date)] Iniciando NGINX..."
  service nginx start 2>/dev/null || /usr/sbin/nginx 2>/dev/null || true
  sleep 1
  echo "[$(date)] ✓ NGINX y PHP-FPM iniciados"
fi

# Iniciar sincronización bidireccional de archivos
if [ "$HOSTNAME" = "srv1" ] || [ "$HOSTNAME" = "srv2" ]; then
  echo "[$(date)] Configurando sincronización continua de archivos..."
  
  # Intercambiar claves SSH entre servidores
  if [ ! -f /root/.ssh/authorized_keys ]; then
    touch /root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys
  fi
  
  # Esperar un momento para que el otro servidor esté listo
  sleep 5
  
  # Iniciar sincronización
  if [ -f /opt/datacenter/sync_files.sh ]; then
    bash /opt/datacenter/sync_files.sh > /var/log/datacenter/sync.log 2>&1 &
    echo "[$(date)] ✓ Sincronización de archivos iniciada"
  fi
fi

echo "[$(date)] =========================================="
echo "[$(date)] Todos los servicios iniciados en $HOSTNAME"
echo "[$(date)] =========================================="

tail -f /dev/null
