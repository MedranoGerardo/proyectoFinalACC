FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive

# Config para que apt no falle si la conexión está lenta
RUN echo 'Acquire::http::Timeout "30";' > /etc/apt/apt.conf.d/99timeout && \
    echo 'Acquire::Retries "3";' >> /etc/apt/apt.conf.d/99timeout && \
    echo 'Acquire::http::No-Cache "true";' >> /etc/apt/apt.conf.d/99timeout

# Instalo MySQL desde los repos de Ubuntu (es más fácil así)
RUN apt-get update && apt-get install -y --no-install-recommends \
    wget gnupg lsb-release ca-certificates curl software-properties-common && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Agrego el PPA de Ondrej para PHP 8.2 (el que viene por defecto es viejo)
RUN add-apt-repository ppa:ondrej/php -y && apt-get update

# Paquetes basicos de red y utilidades
RUN apt-get install -y --no-install-recommends \
    iproute2 iputils-ping iptables bridge-utils net-tools \
    procps wget dnsutils vim sudo git tcpdump telnet \
    netcat-openbsd unzip && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Servicios de red (DNS, DHCP, etc)
RUN apt-get update && apt-get install -y --no-install-recommends \
    dnsmasq bind9 bind9utils bind9-doc \
    keepalived openssh-server && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# LDAP y RADIUS para autenticación (AAA)
RUN apt-get update && apt-get install -y --no-install-recommends \
    slapd ldap-utils freeradius freeradius-utils && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Samba y NFS para compartir archivos
RUN apt-get update && apt-get install -y --no-install-recommends \
    samba samba-common-bin smbclient cifs-utils \
    nfs-kernel-server rsync lsyncd && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Backup y sincronización de tiempo
RUN apt-get update && apt-get install -y --no-install-recommends \
    restic borgbackup chrony && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# PHP 8.2 y NGINX (lo principal para Laravel)
RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx php8.2-fpm php8.2-mysql php8.2-cli \
    php8.2-mbstring php8.2-xml php8.2-curl \
    php8.2-zip php8.2-gd php8.2-bcmath php8.2-intl \
    php8.2-soap php8.2-redis php8.2-ldap php8.2-pgsql && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Nota: opcache y xsl ya vienen con PHP 8.2, no hay que instalarlos

# MySQL 8.0 (separado para optimizar caché de Docker)
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
    mysql-server mysql-client && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Herramientas adicionales de gestión y monitoreo
RUN apt-get update && apt-get install -y --no-install-recommends \
    cups cups-client cups-pdf \
    prometheus-node-exporter \
    lvm2 parted gdisk && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Composer (necesario para instalar Laravel)
RUN curl -sS https://getcomposer.org/installer | php -- \
    --install-dir=/usr/local/bin --filename=composer --version=2.7.1

# Node.js 22.x (por si se necesita npm)
RUN curl --connect-timeout 30 --max-time 120 -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y nodejs && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

# Configurar SSH
RUN mkdir -p /root/.ssh && \
    chmod 700 /root/.ssh && \
    ssh-keygen -A

# Configurar directorios
RUN mkdir -p \
    /opt/datacenter \
    /var/log/datacenter \
    /etc/datacenter \
    /var/www/html \
    /var/log/lsyncd \
    /srv/nas \
    /srv/samba/shared \
    /srv/samba/private \
    /srv/nfs/shared \
    /var/spool/cups \
    /etc/cups \
    /var/log/chrony

WORKDIR /opt/datacenter

COPY entrypoint.sh /opt/datacenter/entrypoint.sh
RUN chmod +x /opt/datacenter/entrypoint.sh

CMD ["/opt/datacenter/entrypoint.sh"]
