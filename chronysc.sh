#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
HOSTNAME=$(hostname -s)

# Определяем сервер
if [[ "$HOSTNAME" == "hq-srv" || "$HOSTNAME" == "hq-cli" ]]; then
    NTP_SERVER="172.16.1.1"
elif [ "$HOSTNAME" == "br-srv" ]; then
    NTP_SERVER="172.16.2.1"
else
    NTP_SERVER="172.16.1.1"
fi

log "Настройка chrony на $HOSTNAME (сервер: $NTP_SERVER)..."

apt-get update -y
apt-get install -y chrony || true

# В ALT Linux конфиг лежит в /etc/chrony.conf
if [ -f /etc/chrony.conf ]; then
    cat > /etc/chrony.conf <<EOF
server $NTP_SERVER iburst
driftfile /var/lib/chrony/drift
#pool 2.debian.pool.ntp.org iburst
#rtcsync
EOF
else
    # В Astra
    cat > /etc/chrony/chrony.conf <<EOF
server $NTP_SERVER iburst
driftfile /var/lib/chrony/chrony.drift
#pool 2.debian.pool.ntp.org iburst
#rtcsync
EOF
fi

systemctl restart chronyd || systemctl restart chrony
systemctl enable chronyd || systemctl enable chrony

log "Готово. Проверка: chronyc sources"