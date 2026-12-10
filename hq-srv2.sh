#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# --- 1. RAID 0 (жестко sdb и sdc) ---
log "Настройка RAID 0..."

if [ ! -b /dev/sdb ] || [ ! -b /dev/sdc ]; then
    warn "Диски /dev/sdb или /dev/sdc не найдены! RAID не будет создан."
else
    if [ ! -b /dev/md0 ]; then
        mdadm --create /dev/md0 --level=0 --raid-device=2 /dev/sdb /dev/sdc --force
        log "RAID /dev/md0 создан"
    else
        warn "RAID /dev/md0 уже существует"
    fi

    # Сохраняем конфигурацию
    mdadm --detail --scan > /etc/mdadm.conf

    # Создаем раздел
    if ! lsblk /dev/md0 | grep -q "md0p1"; then
        (echo n; echo p; echo; echo; echo; echo w) | fdisk /dev/md0
        log "Раздел /dev/md0p1 создан"
    fi

    # Форматируем
    if [ -b /dev/md0p1 ]; then
        mkfs.ext4 -F /dev/md0p1 || warn "Файловая система уже создана"
        log "Файловая система ext4 создана"
    fi

    # Монтируем
    mkdir -p /raid
    mount /dev/md0p1 /raid || warn "Уже смонтировано"
    log "RAID смонтирован в /raid"
fi

# --- 2. Настройка systemd-юнита для RAID ---
log "Настройка автозагрузки RAID..."
cat > /etc/systemd/system/raid.mount <<EOF
[Unit]
Description=Mount RAID
[Mount]
What=/dev/md0p1
Where=/raid
Type=ext4
Options=defaults
[Install]
WantedBy=multi-user.target
EOF
systemctl enable --now raid.mount || true
mount -a
log "RAID добавлен в автозагрузку"

# --- 3. NFS Сервер ---
log "Установка NFS сервера..."
apt-get update -y
apt-get install -y nfs-server

mkdir -p /raid/nfs
chmod 777 /raid/nfs

# Настраиваем /etc/exports
if ! grep -q "^/raid/nfs" /etc/exports; then
    echo "/raid/nfs 192.168.2.0/28(rw,no_subtree_check)" >> /etc/exports
    log "Экспорт NFS добавлен в /etc/exports"
else
    warn "Экспорт NFS уже настроен"
fi

exportfs -a
systemctl enable --now nfs-server
log "NFS сервер запущен"

# --- 4. Проверка ---
log "Проверка RAID:"
df -h | grep /raid || warn "RAID не смонтирован"

log "Проверка NFS:"
exportfs -v | grep /raid || warn "Экспорт не найден"

log "HQ-SRV готов!"