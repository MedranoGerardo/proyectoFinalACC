#!/bin/bash
set -euo pipefail

LOG_FILE="/var/log/webserver.log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] Iniciando Webserver Laravel SIDESI"
echo "[$(date)] =========================================="

# Iniciar PHP-FPM en background
echo "[$(date)] Iniciando PHP-FPM..."
php-fpm -D

# Esperar a que MySQL esté disponible
echo "[$(date)] Esperando MySQL local en 127.0.0.1:3306..."
MAX_TRIES=30
COUNTER=0
until mysqladmin ping -h 127.0.0.1 -u sidesi_user -psidesi_pass 2>/dev/null; do
  COUNTER=$((COUNTER + 1))
  if [ $COUNTER -ge $MAX_TRIES ]; then
    echo "[$(date)] ERROR: MySQL no disponible después de ${MAX_TRIES} intentos"
    exit 1
  fi
  echo "[$(date)] Intento $COUNTER/$MAX_TRIES - MySQL no disponible, esperando 2s..."
  sleep 2
done
echo "[$(date)] ✓ MySQL disponible!"

# Verificar si Laravel ya está instalado
if [ ! -f "/var/www/html/artisan" ]; then
    echo "[$(date)] Clonando repositorio SIDESI..."
    cd /var/www/html
    git clone https://github.com/cristianpined4/SIDESI.git temp_sidesi
    
    # Mover archivos al directorio raíz
    shopt -s dotglob
    mv temp_sidesi/* . 2>/dev/null || true
    rm -rf temp_sidesi
    
    echo "[$(date)] Instalando dependencias de Composer..."
    COMPOSER_ALLOW_SUPERUSER=1 composer install --no-interaction --optimize-autoloader --no-dev --no-progress
    
    echo "[$(date)] Instalando dependencias de NPM..."
    npm install --silent
    
    echo "[$(date)] Configurando entorno..."
    cp .env.example .env
    
    # Configurar base de datos en .env
    sed -i 's/DB_CONNECTION=.*/DB_CONNECTION=mysql/' .env
    sed -i 's/DB_HOST=.*/DB_HOST=127.0.0.1/' .env
    sed -i 's/DB_PORT=.*/DB_PORT=3306/' .env
    sed -i 's/DB_DATABASE=.*/DB_DATABASE=sidesi/' .env
    sed -i 's/DB_USERNAME=.*/DB_USERNAME=sidesi_user/' .env
    sed -i 's/DB_PASSWORD=.*/DB_PASSWORD=sidesi_pass/' .env
    
    # Configurar aplicación
    sed -i 's|APP_NAME=.*|APP_NAME="SIDESI"|' .env
    sed -i 's|APP_ENV=.*|APP_ENV=production|' .env
    sed -i 's|APP_DEBUG=.*|APP_DEBUG=false|' .env
    sed -i 's|APP_URL=.*|APP_URL=http://sidesi.test|' .env
    
    # Configurar cache y sesión
    sed -i 's|CACHE_DRIVER=.*|CACHE_DRIVER=file|' .env
    sed -i 's|SESSION_DRIVER=.*|SESSION_DRIVER=file|' .env
    sed -i 's|QUEUE_CONNECTION=.*|QUEUE_CONNECTION=sync|' .env
    
    echo "[$(date)] Generando clave de aplicación..."
    php artisan key:generate --force
    
    echo "[$(date)] Creando enlace simbólico de storage..."
    php artisan storage:link --force 2>/dev/null || echo "[$(date)] Storage link ya existe"
    
    echo "[$(date)] Ejecutando migraciones..."
    php artisan migrate --seed --force
    
    echo "[$(date)] Compilando assets..."
    npm run build
    
    # Permisos
    chown -R www-data:www-data /var/www/html
    chmod -R 755 /var/www/html/storage
    chmod -R 755 /var/www/html/bootstrap/cache
    
    echo "[$(date)] ✓ Instalación de Laravel completada"
else
    echo "[$(date)] Laravel ya instalado"
    
    echo "[$(date)] Creando enlace simbólico de storage..."
    php artisan storage:link --force 2>/dev/null || echo "[$(date)] Storage link ya existe"
    
    # Verificar migraciones pendientes
    php artisan migrate --force 2>/dev/null || echo "[$(date)] Sin migraciones pendientes"
fi

# Optimizar Laravel
echo "[$(date)] Optimizando Laravel..."
php artisan config:cache
php artisan route:cache
php artisan view:cache

echo "[$(date)] Iniciando NGINX..."
echo "[$(date)] =========================================="
echo "[$(date)] Webserver listo - Escuchando en puerto 80"
echo "[$(date)] =========================================="

nginx -g 'daemon off;'
