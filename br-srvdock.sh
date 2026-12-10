#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка Docker
log "Установка Docker..."
apt-get update -y
apt-get install -y docker-engine docker-compose

# 2. Монтирование ISO
log "Монтирование образа Additional.iso..."
mkdir -p /mnt/add_cd

# Проверяем, смонтирован ли уже образ
if ! mountpoint -q /mnt/add_cd; then
    mount /dev/sr0 /mnt/add_cd || mount /dev/cdrom /mnt/add_cd || warn "Не удалось смонтировать образ. Проверьте, подключен ли Additional.iso"
else
    log "Образ уже смонтирован в /mnt/add_cd"
fi

# Копируем папку docker
if [ -d /mnt/add_cd/docker ]; then
    cp -r /mnt/add_cd/docker /root/
    log "Папка docker скопирована в /root/"
else
    warn "Папка /mnt/add_cd/docker не найдена. Проверьте образ."
fi

# 3. Импорт образов
log "Импорт образов..."
if [ -f /root/docker/site_latest.tar ]; then
    docker image load -i /root/docker/site_latest.tar
else
    warn "Файл site_latest.tar не найден"
fi

if [ -f /root/docker/mariadb_latest.tar ]; then
    docker image load -i /root/docker/mariadb_latest.tar
else
    warn "Файл mariadb_latest.tar не найден"
fi

# 4. Создание docker-compose.yaml
log "Создание docker-compose.yaml..."
mkdir -p /root/testapp
cd /root/testapp

cat > docker-compose.yaml <<EOF
services:
  testapp:
    image: site:latest
    container_name: testapp
    restart: always
    depends_on:
      - db
    ports:
      - "8080:8000"
    environment:
      DB_TYPE: maria
      DB_HOST: db
      DB_NAME: testdb
      DB_PORT: 3306
      DB_USER: test
      DB_PASS: P@sswOrd
  db:
    image: mariadb:10.11
    container_name: db
    restart: always
    environment:
      MARIADB_NAME: testdb
      MARIADB_USER: test
      MARIADB_PASS: P@sswOrd
      MARIADB_ROOT_PASSWORD: 123qweR%
    volumes:
      - /root/testapp/db_data:/var/lib/mysql
volumes:
  db_data:
EOF

# 5. Запуск
log "Запуск контейнеров..."
docker compose up -d

log "Проверка:"
docker ps
log "Docker готов! Проверьте в браузере: http://192.168.3.2:8080"