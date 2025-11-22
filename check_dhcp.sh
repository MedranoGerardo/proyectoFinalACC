#!/bin/bash
# Script para verificar que DHCP está funcionando

# Verificar que dnsmasq está corriendo
if ! pgrep dnsmasq >/dev/null 2>&1; then
    exit 1
fi

# Verificar que está escuchando en el puerto 67
if ! netstat -uln | grep -q ":67 "; then
    exit 1
fi

exit 0
