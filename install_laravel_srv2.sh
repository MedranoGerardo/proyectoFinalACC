#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="/var/log/datacenter/laravel-srv2-install.log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "[$(date)] =========================================="
echo "[$(date)] Instalando Laravel en SRV2 (Backup)"
echo "[$(date)] =========================================="

cd /var/www/html

# Sincronizar Laravel desde SRV1 si está disponible
if ping -c 1 -W 2 172.30.1.20 >/dev/null 2>&1; then
    echo "[$(date)] Sincronizando Laravel desde SRV1..."
    if ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 root@172.30.1.20 "test -f /var/www/html/artisan" 2>/dev/null; then
        rsync -avz --delete --exclude='*.log' --exclude='*.tmp' \
            root@172.30.1.20:/var/www/html/ /var/www/html/ 2>/dev/null || true
        echo "[$(date)] ✓ Laravel sincronizado desde SRV1"
    fi
fi

# Si Laravel no está instalado, instalarlo desde GitHub
if [ ! -f "/var/www/html/artisan" ]; then
    echo "[$(date)] Laravel no encontrado, instalando desde GitHub..."
    
    # Limpiar solo el contenido (no el directorio montado)
    echo "[$(date)] Limpiando contenido de /var/www/html..."
    rm -rf /var/www/html/* /var/www/html/.* 2>/dev/null || true
    
    # Clonar repositorio de GitHub en directorio temporal
    GITHUB_REPO="https://github.com/cristianpined4/SIDESI.git"
    
    echo "[$(date)] Clonando proyecto SIDESI desde GitHub..."
    cd /var/www
    if git clone "$GITHUB_REPO" temp_sidesi 2>/dev/null; then
        echo "[$(date)] ✓ Proyecto clonado desde GitHub"
        # Mover archivos
        shopt -s dotglob
        mv temp_sidesi/* /var/www/html/ 2>/dev/null || true
        mv temp_sidesi/.* /var/www/html/ 2>/dev/null || true
        rm -rf temp_sidesi
    else
        echo "[$(date)] ❌ Error: No se pudo clonar el repositorio"
        exit 1
    fi
    
    cd /var/www/html
    
    if [ -f "composer.json" ]; then
        # Copiar .env.example a .env
        echo "[$(date)] Configurando archivo .env..."
        if [ -f .env.example ]; then
            cp .env.example .env 2>/dev/null || true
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
        
        # Configurar base de datos MySQL
        sed -i 's/DB_CONNECTION=.*/DB_CONNECTION=mysql/' .env 2>/dev/null || true
        sed -i 's/DB_HOST=.*/DB_HOST=127.0.0.1/' .env 2>/dev/null || true
        sed -i 's/DB_PORT=.*/DB_PORT=3306/' .env 2>/dev/null || true
        sed -i 's/DB_DATABASE=.*/DB_DATABASE=sidesi/' .env 2>/dev/null || true
        sed -i 's/DB_USERNAME=.*/DB_USERNAME=sidesi_user/' .env 2>/dev/null || true
        sed -i 's/DB_PASSWORD=.*/DB_PASSWORD=sidesi_pass/' .env 2>/dev/null || true
        
        # Configurar aplicación
        sed -i 's|APP_NAME=.*|APP_NAME="SIDESI"|' .env 2>/dev/null || true
        sed -i 's|APP_ENV=.*|APP_ENV=production|' .env 2>/dev/null || true
        sed -i 's|APP_DEBUG=.*|APP_DEBUG=false|' .env 2>/dev/null || true
        sed -i 's|APP_URL=.*|APP_URL=http://sidesi.test|' .env 2>/dev/null || true
        
        # Configurar cache y sesión
        sed -i 's|CACHE_DRIVER=.*|CACHE_DRIVER=file|' .env 2>/dev/null || true
        sed -i 's|SESSION_DRIVER=.*|SESSION_DRIVER=file|' .env 2>/dev/null || true
        sed -i 's|QUEUE_CONNECTION=.*|QUEUE_CONNECTION=sync|' .env 2>/dev/null || true
        
        echo "[$(date)] Generando clave de aplicación..."
        php artisan key:generate --force 2>/dev/null || true
        
        echo "[$(date)] Creando enlace simbólico de storage..."
        php artisan storage:link --force 2>/dev/null || echo "[$(date)] Storage link ya existe"
    fi
fi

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
        fastcgi_pass unix:/run/php/php8.2-fpm.sock;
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

# Permisos
chown -R www-data:www-data /var/www/html 2>/dev/null || true
chmod -R 755 /var/www/html/storage 2>/dev/null || true
chmod -R 755 /var/www/html/bootstrap/cache 2>/dev/null || true

echo "[$(date)] ✓ Laravel configurado en SRV2 (listo para failover)"
echo "[$(date)] =========================================="
