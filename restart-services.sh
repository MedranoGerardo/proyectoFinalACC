#!/bin/bash
echo "Reiniciando servicios del datacenter..."

echo "Reiniciando servicios en SRV1..."
docker exec srv1 pkill dnsmasq 2>/dev/null || true
docker exec srv1 pkill keepalived 2>/dev/null || true
docker exec -d srv1 /opt/datacenter/start_services.sh

echo "Reiniciando servicios en SRV2..."
docker exec -d srv2 /opt/datacenter/start_services.sh

echo "Reiniciando webserver..."
docker exec srv1 service nginx restart

sleep 5
echo "✓ Servicios reiniciados"
