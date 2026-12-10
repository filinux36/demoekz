#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
HOSTNAME=$(hostname -s)

# Определяем, на какой сервер смотреть
if [ "$HOSTNAME" == "hq-rtr" ]; then
    NTP_SERVER="172.16.1.1"
elif [ "$HOSTNAME" == "br-rtr" ]; then
    NTP_SERVER="172.16.2.1"
else
    log "Неизвестный хост $HOSTNAME. Использую 172.16.1.1 по умолчанию."
    NTP_SERVER="172.16.1.1"
fi

log "Настройка chrony на $HOSTNAME (сервер: $NTP_SERVER)..."

# Убедимся, что chrony установлен
apt-get update -y
apt-get install -y chrony || true

# Настройка конфига (Astra)
cat > /etc/chrony/chrony.conf <<EOF
server $NTP_SERVER iburst
driftfile /var/lib/chrony/chrony.drift
#pool 2.debian.pool.ntp.org iburst
#rtcsync
EOF

systemctl restart chronyd || systemctl restart chrony
systemctl enable chronyd || systemctl enable chrony

log "Готово. Проверка: chronyc sources"