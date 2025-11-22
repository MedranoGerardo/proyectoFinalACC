#!/bin/bash
# Script para verificar servicios críticos

ERRORS=0

# Verificar MySQL
if ! systemctl is-active --quiet mysql && ! pgrep mysqld >/dev/null 2>&1; then
    ERRORS=$((ERRORS + 1))
fi

# Verificar NGINX
if ! pgrep nginx >/dev/null 2>&1; then
    ERRORS=$((ERRORS + 1))
fi

# Verificar PHP-FPM
if ! pgrep php-fpm >/dev/null 2>&1; then
    ERRORS=$((ERRORS + 1))
fi

# Si hay 2 o más errores, fallar
if [ $ERRORS -ge 2 ]; then
    exit 1
fi

exit 0
