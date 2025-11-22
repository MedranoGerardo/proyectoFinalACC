#!/bin/bash
CONTAINER=$1

if [ -z "$CONTAINER" ]; then
    echo "Uso: $0 <contenedor>"
    echo
    echo "Contenedores disponibles:"
    docker ps --format "  - {{.Names}}"
    exit 1
fi

docker exec -it "$CONTAINER" bash
