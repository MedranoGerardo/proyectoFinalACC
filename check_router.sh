#!/bin/bash
# Script para verificar que el router está funcionando

# Verificar que el forwarding está activo
if [ "$(cat /proc/sys/net/ipv4/ip_forward)" != "1" ]; then
    exit 1
fi

# Verificar conectividad básica
if ! ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1; then
    exit 1
fi

exit 0
