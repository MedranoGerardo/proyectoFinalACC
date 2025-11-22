#!/usr/bin/env bash
set -euo pipefail

HA_MASTER="srv1"
HA_BACKUP="srv2"
VIP_IP="172.30.1.100"
VIP_CIDR="${VIP_IP}/24"
MASTER_HAS=0
BACKUP_HAS=0

log_msg() {
  echo "[$(date '+%H:%M:%S')] $*"
}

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

container_exists() {
  docker ps --format '{{.Names}}' | grep -q "^${1}$"
}

require_containers() {
  for node in "$HA_MASTER" "$HA_BACKUP"; do
    if ! container_exists "$node"; then
      echo "❌ Contenedor $node no está en ejecución" >&2
      exit 1
    fi
  done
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

stop_keepalived() {
  local node="$1"
  local iface
  iface=$(find_iface "$node")
  docker exec "$node" bash -c "
    pkill -9 keepalived 2>/dev/null || true
    ip addr del ${VIP_CIDR} dev ${iface} 2>/dev/null || true
  " >/dev/null 2>&1 || true
}

start_keepalived() {
  local node="$1"
  local iface
  iface=$(find_iface "$node")
  docker exec "$node" bash -c "
    mkdir -p /var/log/keepalived
    ip link set dev ${iface} multicast on 2>/dev/null || true
    ip link set dev ${iface} up 2>/dev/null || true
    keepalived -f /etc/keepalived_real/keepalived.conf --log-detail --vrrp -D >> /var/log/keepalived/keepalived.log 2>&1
  " >/dev/null 2>&1
}

has_vip() {
  local node="$1"
  local iface
  iface=$(find_iface "$node")
  docker exec "$node" ip addr show "$iface" 2>/dev/null | grep -q "$VIP_IP"
}

remove_vip() {
  local node="$1"
  local iface
  iface=$(find_iface "$node")
  docker exec "$node" ip addr del ${VIP_CIDR} dev "$iface" 2>/dev/null || true
}

force_vip() {
  local node="$1"
  local iface
  iface=$(find_iface "$node")
  docker exec "$node" ip addr add ${VIP_CIDR} dev "$iface" 2>/dev/null || true
}

update_state() {
  MASTER_HAS=0
  BACKUP_HAS=0
  if has_vip "$HA_MASTER"; then
    MASTER_HAS=1
  fi
  if has_vip "$HA_BACKUP"; then
    BACKUP_HAS=1
  fi
}

state_summary() {
  update_state
  if [ $MASTER_HAS -eq 1 ] && [ $BACKUP_HAS -eq 0 ]; then
    echo "${HA_MASTER} MASTER / ${HA_BACKUP} BACKUP"
  elif [ $MASTER_HAS -eq 1 ] && [ $BACKUP_HAS -eq 1 ]; then
    echo "Split-brain (ambos tienen ${VIP_IP})"
  elif [ $MASTER_HAS -eq 0 ] && [ $BACKUP_HAS -eq 1 ]; then
    echo "${HA_BACKUP} retiene la VIP"
  else
    echo "Ningún servidor tiene la VIP"
  fi
}

wait_for_state() {
  local attempts=${1:-10}
  local delay=${2:-3}
  local i=0
  while [ $i -lt $attempts ]; do
    update_state
    if [ $MASTER_HAS -eq 1 ] && [ $BACKUP_HAS -eq 0 ]; then
      return 0
    fi
    sleep "$delay"
    i=$((i + 1))
  done
  return 1
}

restart_sequence() {
  require_containers
  log_msg "Reiniciando Keepalived: ${HA_MASTER} -> ${HA_BACKUP}"
  ensure_keepalived_conf "$HA_MASTER"
  ensure_keepalived_conf "$HA_BACKUP"
  stop_keepalived "$HA_MASTER"
  stop_keepalived "$HA_BACKUP"
  start_keepalived "$HA_MASTER"
  sleep 8
  start_keepalived "$HA_BACKUP"
  sleep 5
  if ! wait_for_state 6 3; then
    log_msg "Keepalived no estabilizó automáticamente tras el reinicio, forzando VIP en ${HA_MASTER}"
    force_vip "$HA_MASTER"
    remove_vip "$HA_BACKUP"
  fi
}

heal() {
  require_containers
  update_state
  
  if [ $MASTER_HAS -eq 1 ] && [ $BACKUP_HAS -eq 1 ]; then
    log_msg "Split-brain detectado: limpiando VIP en ${HA_BACKUP}"
    remove_vip "$HA_BACKUP"
    sleep 3
    if wait_for_state 6 2; then
      log_msg "Estado corregido sin reinicios: ${HA_MASTER} MASTER, ${HA_BACKUP} BACKUP"
      return 0
    fi
  fi
  if wait_for_state 6 3; then
    log_msg "Estado correcto: $(state_summary)"
    return 0
  fi

  local attempt=1
  local max_attempts=3
  while [ $attempt -le $max_attempts ]; do
    log_msg "$(state_summary) (intento $attempt/$max_attempts)"
    if [ $MASTER_HAS -eq 0 ] && [ $BACKUP_HAS -eq 1 ]; then
      remove_vip "$HA_BACKUP"
    fi
    restart_sequence
    if wait_for_state 6 3; then
      log_msg "Estado corregido: ${HA_MASTER} MASTER, ${HA_BACKUP} BACKUP"
      return 0
    fi
    attempt=$((attempt + 1))
  done

  log_msg "Último intento: forzando VIP manualmente en ${HA_MASTER}"
  force_vip "$HA_MASTER"
  remove_vip "$HA_BACKUP"
  sleep 3
  if wait_for_state 5 2; then
    log_msg "Estado corregido manualmente: ${HA_MASTER} MASTER, ${HA_BACKUP} BACKUP"
    return 0
  fi

  echo "❌ No se pudo estabilizar Keepalived automáticamente" >&2
  exit 1
}

print_status() {
  require_containers
  local master_state="⏸️  ${HA_MASTER} NO tiene la VIP"
  local backup_state="✅ ${HA_BACKUP} está en modo BACKUP"
  if has_vip "$HA_MASTER"; then
    master_state="✅ ${HA_MASTER} tiene la VIP (${VIP_IP})"
  fi
  if has_vip "$HA_BACKUP"; then
    backup_state="⚠️  ${HA_BACKUP} también tiene la VIP"
  fi
  echo "$master_state"
  echo "$backup_state"
}

case "${1:-status}" in
  status)
    print_status
    ;;
  heal|repair)
    heal
    ;;
  restart-sequence)
    restart_sequence
    ;;
  *)
    echo "Uso: $0 {status|heal|repair|restart-sequence}"
    exit 1
    ;;
esac
