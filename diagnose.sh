#!/bin/bash
echo "================================================"
echo "  🔧 DIAGNÓSTICO DEL DATACENTER"
echo "================================================"

echo
echo "📋 Logs de servicios:"
echo
echo "=== DNS Server (SRV1) ==="
docker exec srv1 tail -n 30 /var/log/datacenter/services.log 2>/dev/null || echo "No disponible"

echo
echo "=== Webserver Laravel ==="
docker exec srv1 tail -f /var/log/nginx/access.log

echo
echo "=== MySQL ==="
docker exec srv1 tail -f /var/log/mysql/error.log

echo
echo "=== Webtop XFCE ==="
docker logs --tail 20 webtop_xfce

echo
echo "📡 Pruebas de conectividad desde Webtop XFCE:"
echo
echo "--- Ping a DNS local vlan_clients (172.30.4.14) ---"
docker exec webtop_xfce ping -c 3 172.30.4.14 2>&1 || echo "FALLO"
echo
echo "--- Ping a DNS vlan_services (172.30.1.14) ---"
docker exec webtop_xfce ping -c 3 172.30.1.14 2>&1 || echo "FALLO"
echo
echo "--- Ping a DNS2 (172.30.1.15) ---"
docker exec webtop_xfce ping -c 3 172.30.1.15 2>&1 || echo "FALLO"

echo
echo "--- Ping a Webserver (172.30.1.20) ---"
docker exec webtop_xfce ping -c 3 172.30.1.20 2>&1 || echo "FALLO"

echo
echo "--- Resolución DNS de sidesi.test ---"
docker exec webtop_xfce nslookup sidesi.test 2>&1

echo
echo "--- Tabla de rutas en Webtop XFCE ---"
docker exec webtop_xfce ip route 2>&1

echo
echo "--- Configuración DNS en Webtop XFCE ---"
docker exec webtop_xfce cat /etc/resolv.conf 2>&1

echo
echo "--- Prueba HTTP a sidesi.test ---"
docker exec webtop_xfce curl -v http://sidesi.test 2>&1 | head -n 30

echo
echo "================================================"
