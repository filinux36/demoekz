#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка LAMP
log "Установка Apache, MariaDB, PHP..."
apt-get update -y
apt-get install -y apache2 mariadb php8.2 apache2-mod_php8.2 php8.2-mysqli

# 2. Включение служб
systemctl enable --now httpd2
systemctl enable --now mariadb

# 3. Монтирование ISO и копирование web
log "Монтирование ISO и копирование web..."
mkdir -p /mnt/add_cd

# Проверяем, смонтирован ли уже образ
if ! mountpoint -q /mnt/add_cd; then
    mount /dev/sr0 /mnt/add_cd || mount /dev/cdrom /mnt/add_cd || warn "Не удалось смонтировать образ. Проверьте, подключен ли Additional.iso"
else
    log "Образ уже смонтирован в /mnt/add_cd"
fi

if [ -d /mnt/add_cd/web ]; then
    cp -r /mnt/add_cd/web /root/
    log "Папка web скопирована в /root/"
else
    warn "Папка /mnt/add_cd/web не найдена. Проверьте образ."
fi

# 4. Настройка MariaDB
log "Настройка MariaDB..."
mysql -e "CREATE DATABASE IF NOT EXISTS webdb;"
mysql -e "CREATE USER IF NOT EXISTS 'web'@'%' IDENTIFIED BY 'P@ssw0rd';"
mysql -e "GRANT ALL PRIVILEGES ON webdb.* TO 'web'@'%';"
mysql -e "FLUSH PRIVILEGES;"

# Импорт схемы
if [ -f /root/web/dump.sql ]; then
    mysql webdb < /root/web/dump.sql
    log "Схема данных импортирована"
else
    warn "Файл dump.sql не найден в /root/web/"
fi

# 5. Настройка index.php
log "Настройка index.php..."
if [ -f /root/web/index.php ]; then
    sed -i 's/\$username = ".*";/\$username = "web";/' /root/web/index.php
    sed -i 's/\$password = ".*";/\$password = "P@ssw0rd";/' /root/web/index.php
    sed -i 's/\$dbname = ".*";/\$dbname = "webdb";/' /root/web/index.php
    
    cp /root/web/index.php /var/www/html/
    cp /root/web/logo.png /var/www/html/ 2>/dev/null || true
    rm -f /var/www/html/index.html
fi

# 6. Включение PHP и перезапуск
log "Включение mod_php..."
a2enmod mod_php8.2 || true
systemctl restart httpd2

log "LAMP готов! Проверьте в браузере: http://192.168.1.2"