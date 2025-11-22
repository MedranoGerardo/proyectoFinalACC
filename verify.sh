#!/bin/bash
set -euo pipefail

echo "================================================"
echo "  🔍 VERIFICACIÓN COMPLETA DEL DATACENTER"
echo "================================================"

# Función para verificar servicio
check_service() {
    local name=$1
    local cmd=$2
    if eval "$cmd" >/dev/null 2>&1; then
        echo "✅ $name: ONLINE"
        return 0
    else
        echo "❌ $name: OFFLINE"
        return 1
    fi
}

dns_lookup() {
  local server="$1"
  docker exec webtop_xfce sh -c "if command -v nslookup >/dev/null 2>&1; then nslookup -type=A sidesi.test. $server; elif command -v busybox >/dev/null 2>&1; then busybox nslookup sidesi.test. $server; elif command -v getent >/dev/null 2>&1; then getent hosts sidesi.test; else echo ''; fi"
}

echo
echo "📦 Estado de contenedores:"
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | grep -E "NAME|webtop|srv|mysql|webserver|router"

echo
echo "🔍 Verificando servicios internos:"
check_service "MySQL (SRV1)" "docker exec srv1 mysqladmin ping -h localhost -u root"
check_service "Webserver (SRV1)" "docker exec srv1 curl -sf http://localhost"
check_service "DNS1 (srv-dns1)" "docker exec srv-dns1 pgrep dnsmasq"
check_service "DNS2 (srv-dns2)" "docker exec srv-dns2 pgrep dnsmasq"
check_service "DHCP1" "docker exec srv-dhcp1 pgrep dnsmasq"
check_service "DHCP2" "docker exec srv-dhcp2 pgrep dnsmasq"
check_service "Samba (SRV1)" "docker exec srv1 pgrep smbd"
check_service "Keepalived (SRV1)" "docker exec srv1 pgrep keepalived"
check_service "Prometheus Exporter (SRV1)" "docker exec srv1 pgrep prometheus"

echo
echo "🔧 Verificando estado de Keepalived (HA):"
SRV1_HAS_VIP=$( { docker exec srv1 ip addr show eth0 2>/dev/null || true; } | grep -c "172.30.1.100" || true )
SRV2_HAS_VIP=$( { docker exec srv2 ip addr show eth0 2>/dev/null || true; } | grep -c "172.30.1.100" || true )

if ! docker exec srv1 ip addr show eth0 >/dev/null 2>&1; then
  echo "⚠️  No se pudo consultar la VIP en SRV1 (contenedor detenido?)"
fi
if ! docker exec srv2 ip addr show eth0 >/dev/null 2>&1; then
  echo "⚠️  No se pudo consultar la VIP en SRV2 (contenedor detenido?)"
fi

if [ "$SRV1_HAS_VIP" -gt 0 ]; then
    echo "✅ SRV1 tiene la VIP 172.30.1.100 (MASTER)"
else
    echo "⏸️  SRV1 no tiene la VIP (BACKUP)"
fi

if [ "$SRV2_HAS_VIP" -gt 0 ]; then
    echo "✅ SRV2 tiene la VIP 172.30.1.100 (MASTER)"
else
    echo "⏸️  SRV2 no tiene la VIP (BACKUP)"
fi

# Detectar split-brain
if [ "$SRV1_HAS_VIP" -gt 0 ] && [ "$SRV2_HAS_VIP" -gt 0 ]; then
    echo
    echo "⚠️  ¡ADVERTENCIA! SPLIT-BRAIN DETECTADO:"
    echo "   Ambos servidores tienen la VIP simultáneamente."
    echo "   Esto puede causar problemas de conectividad."
  echo "   Ejecuta: ./dc_compose/ha-tool.sh heal (o ./dc_compose/test-failover.sh opción 7) para reparar."
    echo
elif [ "$SRV1_HAS_VIP" -eq 0 ] && [ "$SRV2_HAS_VIP" -eq 0 ]; then
    echo
    echo "⚠️  ADVERTENCIA: Ningún servidor tiene la VIP (172.30.1.100)"
    echo "   El servicio de alta disponibilidad no está funcionando correctamente."
  echo "   Ejecuta: ./dc_compose/ha-tool.sh heal (o ./dc_compose/test-failover.sh opción 7) para reparar."
    echo "   O manualmente: docker exec srv1 ip addr add 172.30.1.100/24 dev eth0"
    echo
else
    echo "✅ Configuración de HA correcta (un solo MASTER)"
fi

echo
echo "🌐 Verificando conectividad de red:"
check_service "Webtop XFCE -> SRV1" "docker exec webtop_xfce curl -sf --max-time 5 http://172.30.1.20"
check_service "Webtop XFCE -> SRV-DNS1" "dns_lookup 172.30.1.14 >/dev/null 2>&1"
check_service "Webtop XFCE -> SRV-DNS2" "dns_lookup 172.30.1.15 >/dev/null 2>&1"

echo
echo "🔎 Verificando resolución DNS:"
if dns_lookup 172.30.4.14 | grep -q "172.30.1.100"; then
  echo "✅ Resolución DNS de sidesi.test: OK (resuelve a VIP 172.30.1.100)"
elif dns_lookup 172.30.1.14 | grep -q "172.30.1.100"; then
  echo "✅ Resolución DNS de sidesi.test: OK (usando DNS alternativo 172.30.1.14)"
else
    echo "❌ Resolución DNS de sidesi.test: FALLO"
fi

echo
echo "🌍 Verificando acceso HTTP desde clientes:"
if docker exec webtop_xfce curl -sf http://sidesi.test >/dev/null 2>&1; then
    echo "✅ Acceso HTTP a sidesi.test desde Webtop: OK"
else
    echo "❌ Acceso HTTP a sidesi.test: FALLO"
fi

echo
echo "📊 Logs recientes (últimas 10 líneas):"
echo "--- DNS Server 1 ---"
docker exec srv-dns1 tail -n 10 /var/log/datacenter/dnsmasq.log 2>/dev/null || echo "No disponible"
echo
echo "--- DNS Server 2 ---"
docker exec srv-dns2 tail -n 10 /var/log/datacenter/dnsmasq.log 2>/dev/null || echo "No disponible"

echo
echo "--- DHCP1 (SRV-DHCP1) ---"
docker exec srv-dhcp1 tail -n 10 /var/log/datacenter/dnsmasq-dhcp1.log 2>/dev/null || echo "No disponible"

echo
echo "--- DHCP2 (SRV-DHCP2) ---"
docker exec srv-dhcp2 tail -n 10 /var/log/datacenter/dnsmasq-dhcp2.log 2>/dev/null || echo "No disponible"

echo
echo "--- Webserver ---"
docker exec srv1 tail -n 10 /var/log/nginx/access.log 2>/dev/null || echo "No disponible"

echo
echo "📡 Leases DHCP activos:"
LEASES1=$(docker exec srv-dhcp1 cat /var/lib/misc/dnsmasq-dhcp1.leases 2>/dev/null | wc -l)
LEASES2=$(docker exec srv-dhcp2 cat /var/lib/misc/dnsmasq-dhcp2.leases 2>/dev/null | wc -l)
TOTAL_LEASES=$((LEASES1 + LEASES2))
echo "Total: $TOTAL_LEASES cliente(s) (DHCP1: $LEASES1, DHCP2: $LEASES2)"
if [ "$LEASES1" -gt 0 ]; then
    echo "DHCP1 leases:"
    docker exec srv-dhcp1 cat /var/lib/misc/dnsmasq-dhcp1.leases 2>/dev/null | awk '{print "  " $3 " -> " $4}'
fi
if [ "$LEASES2" -gt 0 ]; then
    echo "DHCP2 leases:"
    docker exec srv-dhcp2 cat /var/lib/misc/dnsmasq-dhcp2.leases 2>/dev/null | awk '{print "  " $3 " -> " $4}'
fi

echo
echo "================================================"
echo "  🔗 URLs de acceso:"
echo "     Webtop XFCE: http://localhost:3001"
echo "     Webtop KDE:  http://localhost:3002"
echo "     Laravel:     http://localhost:8081 (srv1) | http://localhost:8082 (srv2)"
echo "================================================"
