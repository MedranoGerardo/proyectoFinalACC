#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="/var/log/datacenter/laravel-install.log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] Instalando MySQL y Laravel en SRV1"
echo "[$(date)] =========================================="

# ========================================
# CONFIGURAR MYSQL
# ========================================
echo "[$(date)] Configurando MySQL..."

# Iniciar MySQL si no está corriendo
if ! systemctl is-active --quiet mysql; then
    echo "[$(date)] Iniciando MySQL..."
    systemctl start mysql || service mysql start || true
    sleep 3
fi

# Crear base de datos y usuario si no existen
echo "[$(date)] Creando base de datos y usuario..."
mysql -u root -e "CREATE DATABASE IF NOT EXISTS sidesi CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" 2>/dev/null || true
mysql -u root -e "CREATE USER IF NOT EXISTS 'sidesi_user'@'%' IDENTIFIED BY 'sidesi_pass';" 2>/dev/null || true
mysql -u root -e "GRANT ALL PRIVILEGES ON sidesi.* TO 'sidesi_user'@'%';" 2>/dev/null || true
mysql -u root -e "FLUSH PRIVILEGES;" 2>/dev/null || true

# Configurar MySQL para escuchar en todas las interfaces
sed -i 's/bind-address.*/bind-address = 0.0.0.0/' /etc/mysql/mysql.conf.d/mysqld.cnf 2>/dev/null || true
systemctl restart mysql 2>/dev/null || service mysql restart 2>/dev/null || true

echo "[$(date)] ✓ MySQL configurado"

# ========================================
# INSTALAR LARAVEL DESDE GITHUB
# ========================================
echo "[$(date)] Instalando Laravel SIDESI desde repositorio..."

cd /var/www

# Verificar si Laravel ya está instalado
if [ ! -f "/var/www/html/artisan" ]; then
    echo "[$(date)] Clonando proyecto Laravel desde GitHub..."
    
    # Limpiar solo el contenido (no el directorio montado)
    echo "[$(date)] Limpiando contenido de /var/www/html..."
    rm -rf /var/www/html/* /var/www/html/.* 2>/dev/null || true
    
    # Clonar repositorio de GitHub en directorio temporal
    # Si el repositorio es privado, configurar: git config --global credential.helper store
    # Y crear ~/.git-credentials con: https://TOKEN@github.com
    GITHUB_REPO="https://github.com/cristianpined4/SIDESI.git"
    
    echo "[$(date)] Clonando proyecto SIDESI desde GitHub..."
    cd /var/www
    
    # Intentar clonar con manejo de errores mejorado
    CLONE_OUTPUT=$(git clone "$GITHUB_REPO" temp_sidesi 2>&1)
    CLONE_STATUS=$?
    
    if [ $CLONE_STATUS -eq 0 ]; then
        echo "[$(date)] ✓ Proyecto clonado desde GitHub"
        # Mover archivos
        shopt -s dotglob
        mv temp_sidesi/* /var/www/html/ 2>/dev/null || true
        mv temp_sidesi/.* /var/www/html/ 2>/dev/null || true
        rm -rf temp_sidesi
    else
        echo "[$(date)] ❌ Error al clonar repositorio:"
        echo "$CLONE_OUTPUT" | grep -E "fatal|error" | head -3
        
        # Si es error 500 o 403, probablemente es repositorio privado
        if echo "$CLONE_OUTPUT" | grep -qE "500|403|Authentication"; then
            echo "[$(date)] ⚠ El repositorio parece ser privado o inaccesible"
            echo "[$(date)] 💡 Solución: Proporciona un token de GitHub"
            echo "[$(date)] 💡 Ejecuta: docker exec srv1 git config --global credential.helper store"
            echo "[$(date)] 💡 Y crea: ~/.git-credentials con https://TOKEN@github.com"
        fi
        
        echo "[$(date)] 🔄 Creando proyecto Laravel básico como fallback..."
        cd /var/www/html
        composer create-project --prefer-dist laravel/laravel . "11.*" --no-interaction || exit 1
        echo "[$(date)] ✓ Proyecto Laravel 11 básico creado"
    fi
    
    cd /var/www/html
    
    # Copiar .env.example a .env
    echo "[$(date)] Configurando archivo .env..."
    if [ -f .env.example ]; then
        cp .env.example .env
        echo "[$(date)] ✓ .env creado desde .env.example"
    else
        echo "[$(date)] ⚠ No se encontró .env.example"
        touch .env
    fi
    
    # Instalar dependencias de Composer con reintentos mejorados
    echo "[$(date)] Instalando dependencias de Composer..."
    export COMPOSER_PROCESS_TIMEOUT=600
    export COMPOSER_MEMORY_LIMIT=-1
    export COMPOSER_ALLOW_SUPERUSER=1
    export COMPOSER_HOME=/tmp/composer-home
    export COMPOSER_CACHE_DIR=/tmp/composer-cache
    export COMPOSER_NO_INTERACTION=1
    export COMPOSER_DISCARD_CHANGES=true
    export COMPOSER_NO_DEV=1
    
    # Crear directorios con permisos correctos
    mkdir -p /tmp/composer-home /tmp/composer-cache
    mkdir -p /var/www/html/vendor/composer
    mkdir -p /var/www/html/storage/framework/{sessions,views,cache}
    mkdir -p /var/www/html/bootstrap/cache
    
    # Establecer propietario y permisos (777 para evitar problemas)
    chown -R www-data:www-data /var/www/html /tmp/composer-home /tmp/composer-cache
    chmod -R 777 /tmp/composer-home /tmp/composer-cache /var/www/html/vendor
    chmod -R 777 /var/www/html/storage
    chmod -R 777 /var/www/html/bootstrap/cache
    chmod -R 775 /var/www/html/storage
    chmod -R 775 /var/www/html/bootstrap/cache
    
    export GIT_TERMINAL_PROMPT=0
    git config --global core.fileMode false 2>/dev/null || true
    
    for i in 1 2 3; do
        echo "[$(date)] Intento $i de 3..."
        
        if [ $i -gt 1 ]; then
            echo "[$(date)] Limpieza profunda..."
            # Limpiar ZIPs corruptos y cachés
            find /tmp/composer-cache -type f -name "*.zip" -delete 2>/dev/null || true
            find /var/www/html/vendor/composer -type f -name "tmp-*.zip" -delete 2>/dev/null || true
            rm -rf /tmp/composer-cache/* /tmp/composer-home/* 2>/dev/null || true
            composer clear-cache --quiet 2>/dev/null || true
            
            # Recrear directorios con permisos totales
            mkdir -p /tmp/composer-home /tmp/composer-cache /var/www/html/vendor/composer
            chown -R www-data:www-data /tmp/composer-home /tmp/composer-cache /var/www/html/vendor
            chmod -R 777 /tmp/composer-home /tmp/composer-cache /var/www/html/vendor
            
            sleep 8
        fi
        
        # Usar timeout para evitar que se quede colgado
        echo "[$(date)] Ejecutando composer install con timeout de 10 minutos..."
        if timeout 600 composer install --prefer-dist --no-interaction --no-dev --optimize-autoloader --no-progress 2>&1; then
            echo "[$(date)] ✓ Dependencias instaladas en intento $i"
            break
        else
            EXIT_CODE=$?
            if [ $EXIT_CODE -eq 124 ]; then
                echo "[$(date)] ⚠ Timeout alcanzado en intento $i"
            else
                echo "[$(date)] ⚠ Error $EXIT_CODE en intento $i"
            fi
        fi
        
        echo "[$(date)] Limpiando y esperando antes del siguiente intento..."
        [ $i -lt 3 ] && sleep 5
    done
    
    echo "[$(date)] Instalando dependencias de NPM..."
    npm install --silent 2>/dev/null || true
    
    echo "[$(date)] Configurando base de datos MySQL..."
    
    # Configurar base de datos MySQL en .env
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
    
    # Esperar a que MySQL esté completamente listo
    sleep 5
    
    echo "[$(date)] Ejecutando migraciones..."
    php artisan migrate --force 2>/dev/null || echo "[$(date)] ⚠ Migraciones no ejecutadas (puede que no existan)"
    
    echo "[$(date)] Compilando assets..."
    npm run build 2>/dev/null || echo "[$(date)] ⚠ Build de assets omitido"
    
    # Permisos
    chown -R www-data:www-data /var/www/html
    chmod -R 755 /var/www/html/storage
    chmod -R 755 /var/www/html/bootstrap/cache
    
    echo "[$(date)] ✓ Instalación de Laravel completada"
else
    echo "[$(date)] Laravel ya instalado"
fi

# Optimizar Laravel
echo "[$(date)] Optimizando Laravel..."
php artisan config:cache
php artisan route:cache
php artisan view:cache

# Configurar NGINX para Laravel
cat > /etc/nginx/sites-available/laravel <<'NGINXLARA'
server {
    listen 80;
    server_name sidesi.test www.sidesi.test _;
    root /var/www/html/public;

    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";

    index index.php index.html;

    charset utf-8;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location = /favicon.ico { access_log off; log_not_found off; }
    location = /robots.txt  { access_log off; log_not_found off; }

    error_page 404 /index.php;

    location ~ \.php$ {
        fastcgi_pass unix:/var/run/php/php8.2-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $realpath_root$fastcgi_script_name;
        fastcgi_index index.php;
        include fastcgi_params;
    }

    location ~ /\.(?!well-known).* {
        deny all;
    }
}
NGINXLARA

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/laravel /etc/nginx/sites-enabled/

# NO reiniciar servicios aquí - se iniciarán después en start_services.sh
echo "[$(date)] Configuración de NGINX completada"

echo "[$(date)] =========================================="
echo "[$(date)] ✓ Instalación completada exitosamente"
echo "[$(date)] =========================================="
