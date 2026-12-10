#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# --- 1. RAID 0 ---
log "Настройка RAID 0..."
# Ищем два свободных диска (не смонтированных)
DISKS=$(lsblk -d -n -o NAME,TYPE,MOUNTPOINT | awk '$2=="disk" && $3=="" {print "/dev/"$1}')
COUNT=$(echo "$DISKS" | wc -w)

if [ "$COUNT" -lt 2 ]; then
    warn "Найдено меньше двух свободных дисков. RAID не будет создан."
else
    DISK1=$(echo "$DISKS" | awk '{print $1}')
    DISK2=$(echo "$DISKS" | awk '{print $2}')
    log "Используем диски: $DISK1 и $DISK2"

    # Создаем RAID
    if [ ! -b /dev/md0 ]; then
        mdadm --create /dev/md0 --level=0 --raid-device=2 "$DISK1" "$DISK2" --force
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
    if [ ! -b /dev/md0p1 ]; then
        warn "Раздел /dev/md0p1 не найден, пропускаем форматирование"
    else
        mkfs.ext4 -F /dev/md0p1
        log "Файловая система ext4 создана"
    fi

    # Монтируем
    mkdir -p /raid
    mount /dev/md0p1 /raid || warn "Не удалось смонтировать RAID"

    # Настраиваем systemd-юнит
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
    systemctl enable --now raid.mount
    mount -a
    log "RAID смонтирован в /raid и добавлен в автозагрузку"
fi

# --- 2. NFS Сервер ---
log "Настройка NFS сервера..."
apt-get update -y
apt-get install -y nfs-server

mkdir -p /raid/nfs
chmod 777 /raid/nfs

# Настраиваем /etc/exports
if ! grep -q "^/raid/nfs" /etc/exports; then
    echo "/raid/nfs 192.168.2.0/28(rw,no_subtree_check)" >> /etc/exports
    log "Экспорт NFS добавлен в /etc/exports"
fi

exportfs -a
systemctl enable --now nfs-server
log "NFS сервер запущен и добавлен в автозагрузку"

log "HQ-SRV готов. Проверка: df -h; exportfs -v"