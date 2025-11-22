#!/bin/bash
echo "================================================"
echo "  📡 ESTADO DEL SERVIDOR DHCP"
echo "================================================"

echo
echo "🔍 Estado del proceso DHCP:"
if docker exec srv-dhcp1 pgrep dnsmasq >/dev/null 2>&1; then
    echo "✅ Servidor DHCP1: ONLINE"
else
    echo "❌ Servidor DHCP1: OFFLINE"
fi

if docker exec srv-dhcp2 pgrep dnsmasq >/dev/null 2>&1; then
    echo "✅ Servidor DHCP2: ONLINE"
else
    echo "❌ Servidor DHCP2: OFFLINE"
fi

echo
echo "📋 Leases activos (Red de Clientes 172.30.4.0/24):"
echo "================================================"
if docker exec srv-dhcp1 test -f /var/lib/misc/dnsmasq-dhcp1.leases 2>/dev/null; then
    echo "DHCP1 leases:"
    docker exec srv-dhcp1 cat /var/lib/misc/dnsmasq-dhcp1.leases | while read line; do
        TIMESTAMP=$(echo "$line" | awk '{print $1}')
        MAC=$(echo "$line" | awk '{print $2}')
        IP=$(echo "$line" | awk '{print $3}')
        HOSTNAME=$(echo "$line" | awk '{print $4}')
        
        # Convertir timestamp a fecha legible
        if [[ "$OSTYPE" == "darwin"* ]]; then
            DATE=$(date -r "$TIMESTAMP" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "$TIMESTAMP")
        else
            DATE=$(date -d "@$TIMESTAMP" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "$TIMESTAMP")
        fi
        
        echo "  IP: $IP"
        echo "  Hostname: $HOSTNAME"
        echo "  MAC: $MAC"
        echo "  Expira: $DATE"
        echo "  ---"
    done
fi

if docker exec srv-dhcp2 test -f /var/lib/misc/dnsmasq-dhcp2.leases 2>/dev/null; then
    echo "DHCP2 leases:"
    docker exec srv-dhcp2 cat /var/lib/misc/dnsmasq-dhcp2.leases | while read line; do
        TIMESTAMP=$(echo "$line" | awk '{print $1}')
        MAC=$(echo "$line" | awk '{print $2}')
        IP=$(echo "$line" | awk '{print $3}')
        HOSTNAME=$(echo "$line" | awk '{print $4}')
        
        # Convertir timestamp a fecha legible
        if [[ "$OSTYPE" == "darwin"* ]]; then
            DATE=$(date -r "$TIMESTAMP" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "$TIMESTAMP")
        else
            DATE=$(date -d "@$TIMESTAMP" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "$TIMESTAMP")
        fi
        
        echo "  IP: $IP"
        echo "  Hostname: $HOSTNAME"
        echo "  MAC: $MAC"
        echo "  Expira: $DATE"
        echo "  ---"
    done
fi

TOTAL1=$(docker exec srv-dhcp1 cat /var/lib/misc/dnsmasq-dhcp1.leases 2>/dev/null | wc -l)
TOTAL2=$(docker exec srv-dhcp2 cat /var/lib/misc/dnsmasq-dhcp2.leases 2>/dev/null | wc -l)
TOTAL=$((TOTAL1 + TOTAL2))
echo
echo "Total de leases activos: $TOTAL (DHCP1: $TOTAL1, DHCP2: $TOTAL2)"
if [ "$TOTAL" -eq 0 ]; then
    echo "  No hay leases activos"
fi

echo
echo "📊 IPs asignadas a contenedores:"
echo "================================================"
for container in webtop_xfce webtop_kde; do
    if docker ps --format '{{.Names}}' | grep -q "^${container}$"; then
        IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$container" 2>/dev/null)
        if [[ -n "$IP" ]]; then
            echo "  $container: $IP"
        else
            echo "  $container: Sin IP asignada"
        fi
    fi
done

echo
echo "📝 Últimas 20 líneas del log DHCP:"
echo "================================================"
echo "DHCP1:"
docker exec srv-dhcp1 tail -n 20 /var/log/datacenter/dnsmasq-dhcp1.log 2>/dev/null || echo "Log no disponible"
echo
echo "DHCP2:"
docker exec srv-dhcp2 tail -n 20 /var/log/datacenter/dnsmasq-dhcp2.log 2>/dev/null || echo "Log no disponible"

echo
echo "🔧 Comandos útiles:"
echo "  Ver logs en tiempo real:"
echo "    docker exec srv-dhcp1 tail -f /var/log/datacenter/dnsmasq-dhcp1.log"
echo "    docker exec srv-dhcp2 tail -f /var/log/datacenter/dnsmasq-dhcp2.log"
echo
echo "  Reiniciar DHCP:"
echo "    docker exec srv-dhcp1 pkill dnsmasq && docker exec -d srv-dhcp1 /opt/datacenter/start_services.sh"
echo "    docker exec srv-dhcp2 pkill dnsmasq && docker exec -d srv-dhcp2 /opt/datacenter/start_services.sh"
echo
echo "================================================"
