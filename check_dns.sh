#!/bin/bash
# Script para verificar que DNS está funcionando

# Verificar que dnsmasq está corriendo
if ! pgrep dnsmasq >/dev/null 2>&1; then
    exit 1
fi

# Verificar que está escuchando en el puerto 53
if ! netstat -uln | grep -q ":53 "; then
    exit 1
fi

# Verificar resolución interna
if ! nslookup sidesi.test 127.0.0.1 >/dev/null 2>&1; then
    exit 1
fi

exit 0
