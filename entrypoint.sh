#!/bin/sh
set -e

echo "[INFO] Configurando contenedor de red...]"

###########################################################
# 1) BORRAR CONFIGURACIÓN PREVIA (PARA EVITAR CONFLICTOS)
###########################################################

ip link set eth0 up

# Eliminar VLANs previas si existen
for id in 10 20 30 40 50; do
    ip link del eth0.$id 2>/dev/null || true
done

###########################################################
# 2) CREAR VLANs 802.1Q SOBRE ETH0
###########################################################

echo "[INFO] Creando VLANs..."

ip link add link eth0 name eth0.10 type vlan id 10
ip link add link eth0 name eth0.20 type vlan id 20
ip link add link eth0 name eth0.30 type vlan id 30
ip link add link eth0 name eth0.40 type vlan id 40
ip link add link eth0 name eth0.50 type vlan id 50

ip link set eth0.10 up
ip link set eth0.20 up
ip link set eth0.30 up
ip link set eth0.40 up
ip link set eth0.50 up

###########################################################
# 3) ASIGNAR IP SEGÚN EL HOSTNAME
###########################################################

HOSTNAME=$(hostname)
echo "[INFO] Configurando IP para $HOSTNAME ..."

case "$HOSTNAME" in

  router1)
    ip addr add 172.30.0.10/24 dev eth0.10
    ip addr add 172.30.1.10/24 dev eth0.20
    ip addr add 172.30.2.10/24 dev eth0.30
    ip addr add 172.30.3.10/24 dev eth0.40
    ip addr add 172.30.4.10/24 dev eth0.50

    echo "[INFO] Activando NAT automático para clientes → VLANs..."
    iptables -t nat -A POSTROUTING -o eth0.10 -j MASQUERADE
    iptables -t nat -A POSTROUTING -o eth0.20 -j MASQUERADE
    iptables -t nat -A POSTROUTING -o eth0.30 -j MASQUERADE
    iptables -t nat -A POSTROUTING -o eth0.40 -j MASQUERADE
    iptables -t nat -A POSTROUTING -o eth0.50 -j MASQUERADE
    ;;

  router2)
    ip addr add 172.30.0.11/24 dev eth0.10
    ip addr add 172.30.1.11/24 dev eth0.20
    ip addr add 172.30.2.11/24 dev eth0.30
    ip addr add 172.30.3.11/24 dev eth0.40
    ip addr add 172.30.4.11/24 dev eth0.50
    ;;

  switch_mgmt)
    ip addr add 172.30.0.250/24 dev eth0.10
    ;;

  switch_services)
    ip addr add 172.30.1.250/24 dev eth0.20
    ;;

  switch_monitor)
    ip addr add 172.30.2.250/24 dev eth0.30
    ;;

  switch_backup)
    ip addr add 172.30.3.250/24 dev eth0.40
    ;;

  switch_clients)
    ip addr add 172.30.4.250/24 dev eth0.50
    ;;

  srv1)
    ip addr add 172.30.1.20/24 dev eth0.20
    ;;

  srv2)
    ip addr add 172.30.1.21/24 dev eth0.20
    ;;


esac

###########################################################
# 4) RUTA HACIA RED DOCKER INTERNA (172.18.0.0/16)
###########################################################

GATEWAY=$(ip route | grep default | awk '{print $3}')

echo "[INFO] Gateway detectado: $GATEWAY"
echo "[INFO] Añadiendo ruta a red 172.18.0.0/16..."

ip route add 172.18.0.0/16 via $GATEWAY 2>/dev/null || true

###########################################################
# 5) MOSTRAR CONFIGURACIÓN FINAL
###########################################################

echo "[INFO] Configuración final:"
ip -c a
ip route
echo "[INFO] Listo."

# Mantener contenedor vivo
tail -f /dev/null
