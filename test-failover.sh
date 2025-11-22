#!/bin/bash
HA_TOOL="$(dirname "$0")/ha-tool.sh"
VIP_IP="172.30.1.100"
VIP_CIDR="${VIP_IP}/24"

find_iface() {
  local node="$1"
  local iface
  iface=$(docker exec "$node" ip -o -4 addr show 2>/dev/null | awk '/172\.30\.1\./ {print $2; exit}')
  if [ -z "$iface" ]; then
    iface=$(docker exec "$node" ip -o -4 addr show 2>/dev/null | awk 'NR==1 {print $2; exit}')
  fi
  if [ -z "$iface" ]; then
    iface="eth0"
  fi
  echo "$iface"
}

ensure_keepalived_conf() {
  local node="$1"
  docker exec "$node" bash -c '
    mkdir -p /etc/keepalived_real
    if [ ! -f /etc/keepalived_real/keepalived.conf ]; then
      cp /etc/keepalived/keepalived.conf /etc/keepalived_real/keepalived.conf 2>/dev/null || true
      chmod 644 /etc/keepalived_real/keepalived.conf 2>/dev/null || true
      chown root:root /etc/keepalived_real/keepalived.conf 2>/dev/null || true
    fi
  ' >/dev/null 2>&1
}

cleanup_keepalived_pid() {
  local node="$1"
  docker exec "$node" bash -c 'rm -f /run/keepalived.pid /var/run/keepalived.pid' >/dev/null 2>&1 || true
}

stop_keepalived() {
  local node="$1"
  local iface="$(find_iface "$node")"
  docker exec "$node" bash -c "
    pkill -9 keepalived 2>/dev/null || true
    rm -f /run/keepalived.pid /var/run/keepalived.pid 2>/dev/null || true
    ip addr del ${VIP_CIDR} dev ${iface} 2>/dev/null || true
  " >/dev/null 2>&1 || true
}

start_keepalived() {
  local node="$1"
  local iface="${2:-$(find_iface "$node" )}"
  ensure_keepalived_conf "$node"
  docker exec "$node" bash -c "
    mkdir -p /var/log/keepalived
    pkill -9 keepalived 2>/dev/null || true
    rm -f /run/keepalived.pid /var/run/keepalived.pid 2>/dev/null || true
    ip link set dev ${iface} multicast on 2>/dev/null || true
    ip link set dev ${iface} up 2>/dev/null || true
    keepalived -f /etc/keepalived_real/keepalived.conf --log-console --log-detail --vrrp -D >> /var/log/keepalived/keepalived.log 2>&1
  " >/dev/null 2>&1
}

wait_for_vip() {
  local node="$1"
  local iface="${2:-$(find_iface "$node" )}"
  local attempts="${3:-8}"
  local delay="${4:-2}"
  local i=0
  while [ $i -lt $attempts ]; do
    if docker exec "$node" ip addr show "$iface" 2>/dev/null | grep -q "$VIP_IP"; then
      return 0
    fi
    sleep "$delay"
    i=$((i + 1))
  done
  return 1
}

run_ha_tool() {
  if [ -x "$HA_TOOL" ]; then
    "$HA_TOOL" "$@"
    return $?
  fi
  return 1
}

echo "================================================"
echo "  🔄 PRUEBA DE FAILOVER AUTOMÁTICO"
echo "================================================"

echo
echo "Estado actual de Keepalived:"
echo "----------------------------"
echo "SRV1:"
SRV1_HAS_VIP=$(docker exec srv1 ip addr show eth0 2>/dev/null | grep -c "172.30.1.100")
if [ "$SRV1_HAS_VIP" -gt 0 ]; then
    echo "  ✅ SRV1 tiene la VIP (MASTER)"
else
    echo "  ⏸️  SRV1 no tiene la VIP (BACKUP)"
fi

echo
echo "SRV2:"
SRV2_HAS_VIP=$(docker exec srv2 ip addr show eth0 2>/dev/null | grep -c "172.30.1.100")
if [ "$SRV2_HAS_VIP" -gt 0 ]; then
    echo "  ✅ SRV2 tiene la VIP (MASTER)"
else
    echo "  ⏸️  SRV2 no tiene la VIP (BACKUP)"
fi

# Detectar split-brain
if [ "$SRV1_HAS_VIP" -gt 0 ] && [ "$SRV2_HAS_VIP" -gt 0 ]; then
    echo
    echo "⚠️  ¡ADVERTENCIA! SPLIT-BRAIN DETECTADO: Ambos servidores tienen la VIP"
    echo "   Esto puede causar problemas de conectividad y sincronización."
    echo
fi

echo
echo "================================================"
echo "  OPCIONES DE PRUEBA:"
echo "================================================"
echo "1. Detener servicios en SRV1 (forzar failover a SRV2)"
echo "2. Reiniciar servicios en SRV1 (recuperar MASTER)"
echo "3. Detener MySQL en servidor activo"
echo "4. Ver logs de failover en ambos servidores"
echo "5. Verificar estado de MySQL"
echo "6. Verificar sincronización de archivos Laravel"
echo "7. Reparar split-brain (forzar solo un MASTER)"
echo "8. Salir"
echo

read -p "Selecciona una opción (1-8): " option

case $option in
    1)
        echo
        echo "🔄 Deteniendo servicios en SRV1..."
        docker exec srv1 service php8.2-fpm stop 2>/dev/null || docker exec srv1 pkill php-fpm 2>/dev/null || true
        docker exec srv1 service nginx stop 2>/dev/null || docker exec srv1 pkill nginx 2>/dev/null || true
        docker exec srv1 service mysql stop
        SRV1_IFACE=$(find_iface srv1)
        SRV2_IFACE=$(find_iface srv2)
        if docker exec srv1 ip addr show "$SRV1_IFACE" 2>/dev/null | grep -q "$VIP_IP"; then
          echo "🔌 Deteniendo Keepalived en SRV1 para liberar la VIP (${SRV1_IFACE})..."
          stop_keepalived srv1
        else
          echo "ℹ️  SRV1 ya no tenía la VIP; solo se detuvieron servicios para simular la caída."
        fi
        echo
        echo "🚀 Promoviendo SRV2 a MASTER (iface ${SRV2_IFACE})..."
        stop_keepalived srv2
        start_keepalived srv2 "$SRV2_IFACE"
        echo "⏳ Esperando failover (hasta 15 segundos)..."
        SUCCESS=0
        if wait_for_vip srv2 "$SRV2_IFACE" 6 3; then
          SUCCESS=1
        else
          echo "  ⚠️  El VIP no llegó automáticamente; aplicando correctivo..."
          stop_keepalived srv2
          start_keepalived srv2 "$SRV2_IFACE"
          if wait_for_vip srv2 "$SRV2_IFACE" 4 3; then
            SUCCESS=1
          fi
        fi
        echo
        echo "Estado después del failover:"
        if [ "$SUCCESS" -eq 1 ]; then
          echo "  ✅ SRV2 ahora es MASTER"
        else
          echo "  ❌ Failover falló"
          echo "     Ejecuta la opción 7 o usa ./dc_compose/ha-tool.sh heal para verificar el estado de HA"
          echo "  ⚙️  Intentando asignación manual de la VIP en SRV2..."
          MANUAL_SUCCESS=0
          stop_keepalived srv2
          if docker exec srv2 ip addr add ${VIP_CIDR} dev "$SRV2_IFACE" 2>/dev/null && docker exec srv2 ip addr show "$SRV2_IFACE" 2>/dev/null | grep -q "$VIP_IP"; then
            MANUAL_SUCCESS=1
          fi
          if [ "$MANUAL_SUCCESS" -eq 1 ]; then
            echo "  ✅ VIP asignada manualmente; reiniciando Keepalived para mantener el servicio"
            start_keepalived srv2 "$SRV2_IFACE"
            if wait_for_vip srv2 "$SRV2_IFACE" 6 2; then
              SUCCESS=1
              echo "  ✅ SRV2 sostiene la VIP tras corrección manual"
            else
              echo "  ⚠️  Keepalived no confirmó la VIP; monitorea con opción 7"
            fi
          else
            echo "  ⚠️  Asignación manual falló, revisa keepalived"
          fi
          echo
          echo "📋 Últimos logs de Keepalived en SRV2:"
          docker exec srv2 tail -n 10 /var/log/keepalived/keepalived.log 2>/dev/null || echo "Sin logs"
        fi
        echo
        echo "ℹ️  Para restaurar SRV1 como MASTER ejecuta la opción 2 cuando finalices la prueba."
        ;;
    2)
        echo
        echo "🔄 Reiniciando servicios en SRV1..."
        docker exec srv1 service php8.2-fpm start
        docker exec srv1 service nginx start
        docker exec srv1 service mysql start
        echo "🔄 Reiniciando Keepalived en ambos servidores (resolver split-brain)..."
        SRV1_IFACE=$(find_iface srv1)
        SRV2_IFACE=$(find_iface srv2)
        stop_keepalived srv1
        stop_keepalived srv2
        echo "🚀 Iniciando SRV1 como MASTER (${SRV1_IFACE})..."
        start_keepalived srv1 "$SRV1_IFACE"
        if wait_for_vip srv1 "$SRV1_IFACE" 6 3; then
          echo "   ✅ SRV1 tomó la VIP"
        else
          echo "   ⚠️  SRV1 no recibió la VIP automáticamente, asignando manualmente..."
          if docker exec srv1 ip addr add ${VIP_CIDR} dev "$SRV1_IFACE" 2>/dev/null && docker exec srv1 ip addr show "$SRV1_IFACE" 2>/dev/null | grep -q "$VIP_IP"; then
            echo "   ✅ VIP asignada manualmente a SRV1"
          else
            echo "   ❌ No se pudo asignar la VIP a SRV1; revisa keepalived"
          fi
        fi
        echo "🔁 Iniciando SRV2 como BACKUP (${SRV2_IFACE})..."
        start_keepalived srv2 "$SRV2_IFACE"
        sleep 5
        if docker exec srv2 ip addr show "$SRV2_IFACE" 2>/dev/null | grep -q "$VIP_IP"; then
          echo "   ⚠️  SRV2 tomó la VIP, limpiando..."
          docker exec srv2 ip addr del ${VIP_CIDR} dev "$SRV2_IFACE" 2>/dev/null || true
        fi
        echo
        echo "Estado después de recuperación:"
        docker exec srv1 ip addr show "$SRV1_IFACE" 2>/dev/null | grep -q "$VIP_IP" && echo "  ✅ SRV1 recuperó MASTER" || echo "  ❌ SRV1 sigue sin VIP"
        docker exec srv2 ip addr show "$SRV2_IFACE" 2>/dev/null | grep -q "$VIP_IP" && echo "  ⚠️  SRV2 retiene la VIP (ver opción 7)" || echo "  ✅ SRV2 quedó como BACKUP"
        ;;
    3)
        echo
        echo "🔄 Deteniendo MySQL en servidor activo..."
        MASTER=$(docker exec srv1 ip addr show eth0 | grep "172.30.1.100" && echo "srv1" || echo "srv2")
        docker exec "$MASTER" service mysql stop
        echo "⏳ Esperando failover (10 segundos)..."
        sleep 10
        ;;
    4)
        echo
        echo "📋 Logs de failover SRV1:"
        echo "========================="
        docker exec srv1 tail -n 20 /var/log/datacenter/failover.log 2>/dev/null || echo "Sin logs"
        echo
        echo "📋 Logs de failover SRV2:"
        echo "========================="
        docker exec srv2 tail -n 20 /var/log/datacenter/failover.log 2>/dev/null || echo "Sin logs"
        ;;
    5)
        echo
        echo "🔍 Verificando estado de MySQL..."
        echo
        echo "SRV1:"
        docker exec srv1 mysql -u root -e "SHOW MASTER STATUS\\G" 2>/dev/null || echo "MySQL no disponible"
        echo
        echo "SRV2:"
        docker exec srv2 mysql -u root -e "SHOW MASTER STATUS\\G" 2>/dev/null || echo "MySQL no disponible"
        echo
        echo "Bases de datos:"
        docker exec srv1 mysql -u root -e "SHOW DATABASES;" 2>/dev/null || echo "No se puede conectar"
        ;;
    6)
        echo
        echo "📁 Verificando sincronización de archivos..."
        echo
        echo "Hash de archivos Laravel en SRV1:"
        docker exec srv1 find /var/www/html -type f -name "*.php" | head -5 | while read f; do
            docker exec srv1 md5sum "$f" 2>/dev/null || true
        done
        echo
        echo "Hash de archivos Laravel en SRV2:"
        docker exec srv2 find /var/www/html -type f -name "*.php" | head -5 | while read f; do
            docker exec srv2 md5sum "$f" 2>/dev/null || true
        done
        ;;
    7)
        echo
        echo "🔧 Reparando split-brain (forzar configuración correcta)..."
      if run_ha_tool heal; then
        echo
        echo "✅ Reparación completada mediante ha-tool.sh"
      else
        echo
        echo "⚠️  ha-tool.sh no disponible o falló, ejecutando procedimiento manual..."
        echo
        echo "🔄 Deteniendo Keepalived en ambos servidores..."
        docker exec srv1 pkill -9 keepalived 2>/dev/null || true
        docker exec srv2 pkill -9 keepalived 2>/dev/null || true
        sleep 2
            
        echo "🧹 Limpiando VIPs duplicadas y procesos residuales..."
        docker exec srv1 ip addr del 172.30.1.100/24 dev eth0 2>/dev/null || true
        docker exec srv2 ip addr del 172.30.1.100/24 dev eth0 2>/dev/null || true
        docker exec srv1 pkill -9 keepalived 2>/dev/null || true
        docker exec srv2 pkill -9 keepalived 2>/dev/null || true
        sleep 2
            
        echo "🔍 Verificando archivos de configuración..."
        docker exec srv1 bash -c '
          if [ ! -f /etc/keepalived_real/keepalived.conf ]; then
            echo "   ⚠️  Archivo de config faltante en SRV1, restaurando..."
            mkdir -p /etc/keepalived_real
            cp /etc/keepalived/keepalived.conf /etc/keepalived_real/keepalived.conf 2>/dev/null || true
          fi
        '
        docker exec srv2 bash -c '
          if [ ! -f /etc/keepalived_real/keepalived.conf ]; then
            echo "   ⚠️  Archivo de config faltante en SRV2, restaurando..."
            mkdir -p /etc/keepalived_real
            cp /etc/keepalived/keepalived.conf /etc/keepalived_real/keepalived.conf 2>/dev/null || true
          fi
        '
            
        echo "🚀 Reiniciando Keepalived en orden correcto..."
        echo "   [1/3] Iniciando SRV1 como MASTER..."
        docker exec srv1 bash -c '
          mkdir -p /var/log/keepalived
          ip link set dev eth0 multicast on 2>/dev/null || true
          keepalived -f /etc/keepalived_real/keepalived.conf --log-console --log-detail --vrrp -D >> /var/log/keepalived/keepalived.log 2>&1
        '
        sleep 8
            
        echo "   [2/3] Verificando que SRV1 tenga la VIP..."
        RETRY=0
        while [ $RETRY -lt 3 ]; do
          if docker exec srv1 ip addr show eth0 | grep -q "172.30.1.100"; then
            echo "   ✅ SRV1 tiene la VIP"
            break
          else
            echo "   ⏳ Esperando... (intento $((RETRY+1))/3)"
            sleep 3
            RETRY=$((RETRY+1))
          fi
        done
            
        echo "   [3/3] Iniciando SRV2 como BACKUP..."
        docker exec srv2 bash -c '
          mkdir -p /var/log/keepalived
          ip link set dev eth0 multicast on 2>/dev/null || true
          keepalived -f /etc/keepalived_real/keepalived.conf --log-console --log-detail --vrrp -D >> /var/log/keepalived/keepalived.log 2>&1
        '
        sleep 5
      fi

      echo
      echo "✅ Reparación completada. Verificando estado final..."
      echo
      echo "SRV1:"
      if docker exec srv1 ip addr show eth0 | grep -q "172.30.1.100"; then
        echo "  ✅ SRV1 tiene la VIP (MASTER) - Correcto"
      else
        echo "  ❌ SRV1 no tiene la VIP - Puede necesitar reinicio manual"
        echo "     Intenta: docker exec srv1 bash -c 'ip addr add 172.30.1.100/24 dev eth0'"
      fi
        
      echo
      echo "SRV2:"
      if docker exec srv2 ip addr show eth0 | grep -q "172.30.1.100"; then
        echo "  ❌ SRV2 tiene la VIP - Split-brain persiste!"
        echo "     Ejecutando limpieza adicional..."
        docker exec srv2 ip addr del 172.30.1.100/24 dev eth0 2>/dev/null || true
      else
        echo "  ✅ SRV2 no tiene la VIP (BACKUP) - Correcto"
      fi
        
      echo
      echo "📋 Logs recientes de Keepalived (SRV1):"
      docker exec srv1 tail -n 5 /var/log/keepalived/keepalived.log 2>/dev/null || echo "Sin logs"
        ;;
    8)
        echo "Saliendo..."
        exit 0
        ;;
    *)
        echo "❌ Opción inválida"
        ;;
esac

echo
echo "================================================"
