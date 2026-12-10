#!/bin/bash
set -euo pipefail

NFS_SERVER_IP="192.168.1.2"
NFS_REMOTE_PATH="/raid/nfs"
LOCAL_MOUNT_PATH="/mnt/nfs"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка клиента
log "Установка NFS клиента..."
apt-get update -y
apt-get install -y nfs-clients

# 2. Создание точки монтирования
mkdir -p "$LOCAL_MOUNT_PATH"

# 3. Настройка systemd-юнита для авто-монтирования
# Имя юнита должно совпадать с путем (слэши заменены на дефисы)
UNIT_NAME=$(echo "$LOCAL_MOUNT_PATH" | sed 's/\//-/g' | sed 's/^-//')
cat > "/etc/systemd/system/${UNIT_NAME}.mount" <<EOF
[Unit]
Description=Mount NFS
[Mount]
What=${NFS_SERVER_IP}:${NFS_REMOTE_PATH}
Where=${LOCAL_MOUNT_PATH}
Type=nfs
Options=_netdev,auto
[Install]
WantedBy=multi-user.target
EOF

log "Создан юнит ${UNIT_NAME}.mount"

# 4. Включение и монтирование
systemctl enable --now "${UNIT_NAME}.mount"
mount -a

# 5. Проверка
log "Проверка монтирования:"
df -h "$LOCAL_MOUNT_PATH"

# 6. Тест (создание файла)
touch "$LOCAL_MOUNT_PATH/nfstest" && log "Файл nfstest успешно создан (NFS работает!)" || warn "Не удалось создать файл (проверьте права)"