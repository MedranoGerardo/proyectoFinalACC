#!/bin/bash
echo "================================================"
echo "  🔄 VERIFICACIÓN DE REDUNDANCIA COMPLETA"
echo "================================================"

echo
echo "🌐 ROUTERS:"
echo "==========="
echo -n "Router1 (172.30.0.10): "
docker exec dc_router1 ip addr show 2>/dev/null | grep -q "inet " && echo "✅ ONLINE" || echo "❌ OFFLINE"

echo -n "Router2 (172.30.0.11): "
docker exec dc_router2 ip addr show 2>/dev/null | grep -q "inet " && echo "✅ ONLINE" || echo "❌ OFFLINE"

echo
echo "VIPs de Routers:"
for vlan in mgmt services monitor backup clients; do
    case $vlan in
      mgmt) subnet="172.30.0" ;;
      services) subnet="172.30.1" ;;
      monitor) subnet="172.30.2" ;;
      backup) subnet="172.30.3" ;;
      clients) subnet="172.30.4" ;;
    esac
    
    MASTER=""
    docker exec dc_router1 ip addr show 2>/dev/null | grep -q "${subnet}.254" && MASTER="Router1"
    docker exec dc_router2 ip addr show 2>/dev/null | grep -q "${subnet}.254" && MASTER="Router2"
    
    if [ -n "$MASTER" ]; then
        echo "  ${subnet}.254 (VLAN $vlan): ✅ $MASTER"
    else
        echo "  ${subnet}.254 (VLAN $vlan): ❌ Sin master"
    fi
done

echo
echo "📡 SERVIDORES DHCP:"
echo "==================="
echo -n "DHCP1 (172.30.4.20): "
docker exec srv-dhcp1 pgrep dnsmasq >/dev/null && echo "✅ ONLINE" || echo "❌ OFFLINE"

echo -n "DHCP2 (172.30.4.21): "
docker exec srv-dhcp2 pgrep dnsmasq >/dev/null && echo "✅ ONLINE" || echo "❌ OFFLINE"

echo
echo "VIP DHCP (172.30.4.253):"
DHCP_MASTER=""
docker exec srv-dhcp1 ip addr show 2>/dev/null | grep -q "172.30.4.253" && DHCP_MASTER="DHCP1"
docker exec srv-dhcp2 ip addr show 2>/dev/null | grep -q "172.30.4.253" && DHCP_MASTER="DHCP2"

if [ -n "$DHCP_MASTER" ]; then
    echo "  ✅ $DHCP_MASTER es MASTER"
else
    echo "  ❌ Sin master activo"
fi

echo
echo "Leases DHCP activos:"
LEASES1=$(docker exec srv-dhcp1 cat /var/lib/misc/dnsmasq-dhcp1.leases 2>/dev/null | wc -l)
LEASES2=$(docker exec srv-dhcp2 cat /var/lib/misc/dnsmasq-dhcp2.leases 2>/dev/null | wc -l)
echo "  DHCP1: $LEASES1 leases"
echo "  DHCP2: $LEASES2 leases"

echo
echo "🖧 SWITCHES:"
echo "============"
for sw in switch_mgmt switch_services switch_monitor switch_backup switch_clients; do
    NAME=$(echo $sw | sed 's/switch_//' | tr '[:lower:]' '[:upper:]')
    docker ps --format '{{.Names}}' | grep -q "^${sw}$" && echo "  $NAME: ✅ ONLINE" || echo "  $NAME: ❌ OFFLINE"
done

echo
echo "💾 SERVIDORES PRINCIPALES:"
echo "=========================="
echo -n "SRV1 (172.30.1.20): "
docker exec srv1 pgrep mysqld >/dev/null && echo -n "✅ MySQL " || echo -n "❌ MySQL "
docker exec srv1 pgrep nginx >/dev/null && echo "✅ NGINX" || echo "❌ NGINX"

echo -n "SRV2 (172.30.1.21): "
docker exec srv2 pgrep mysqld >/dev/null && echo -n "✅ MySQL " || echo -n "❌ MySQL "
docker exec srv2 pgrep nginx >/dev/null && echo "✅ NGINX" || echo "❌ NGINX"

echo
echo "VIP Servicios (172.30.1.100):"
SRV_MASTER=""
docker exec srv1 ip addr show 2>/dev/null | grep -q "172.30.1.100" && SRV_MASTER="SRV1"
docker exec srv2 ip addr show 2>/dev/null | grep -q "172.30.1.100" && SRV_MASTER="SRV2"

if [ -n "$SRV_MASTER" ]; then
    echo "  ✅ $SRV_MASTER es MASTER"
else
    echo "  ❌ Sin master activo"
fi

echo
echo "================================================"
echo "  RESUMEN DE ALTA DISPONIBILIDAD"
echo "================================================"

TOTAL=0
ONLINE=0

# Contar componentes
for component in dc_router1 dc_router2 srv-dhcp1 srv-dhcp2 srv1 srv2; do
    TOTAL=$((TOTAL + 1))
    docker ps --format '{{.Names}}' | grep -q "^${component}$" && ONLINE=$((ONLINE + 1))
done

for sw in switch_mgmt switch_services switch_monitor switch_backup switch_clients; do
    TOTAL=$((TOTAL + 1))
    docker ps --format '{{.Names}}' | grep -q "^${sw}$" && ONLINE=$((ONLINE + 1))
done

PERCENTAGE=$((ONLINE * 100 / TOTAL))

echo
echo "Componentes activos: $ONLINE/$TOTAL ($PERCENTAGE%)"
echo

if [ $PERCENTAGE -ge 90 ]; then
    echo "✅ Sistema con ALTA disponibilidad"
elif [ $PERCENTAGE -ge 70 ]; then
    echo "⚠️  Sistema con disponibilidad MEDIA"
else
    echo "❌ Sistema con disponibilidad BAJA"
fi

echo "================================================"
