#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

HOSTNAME=$(hostname -s)

# --- Функции ---
configure_chrony_server() {
    log "Настройка chrony как сервера (ISP)..."
    apt-get update -y
    apt-get install -y chrony

    # Настройка конфига
    cat > /etc/chrony/chrony.conf <<EOF
local stratum 5
allow 172.16.1.0/28
allow 172.16.2.0/28
allow 192.168.1.0/27
allow 192.168.2.0/28
allow 192.168.3.0/28
driftfile /var/lib/chrony/chrony.drift
logdir /var/log/chrony
rtcsync
EOF

    systemctl restart chronyd
    systemctl enable chronyd
    timedatectl set-ntp 0
    log "ISP настроен как NTP-сервер"
}

configure_chrony_client() {
    local ntp_server="$1"
    log "Настройка chrony как клиента (сервер: $ntp_server)..."

    # Проверка, установлен ли chrony
    if ! rpm -q chrony &>/dev/null; then
        apt-get install -y chrony
    fi

    # Настройка конфига
    cat > /etc/chrony.conf <<EOF
server $ntp_server iburst
driftfile /var/lib/chrony/drift
rtcsync
EOF

    systemctl restart chronyd
    systemctl enable chronyd
    log "Клиент настроен на сервер $ntp_server"
}

configure_timesyncd() {
    local ntp_server="$1"
    log "Настройка systemd-timesyncd (сервер: $ntp_server)..."

    # Настройка конфига
    cat > /etc/systemd/timesyncd.conf <<EOF
[Time]
NTP=$ntp_server
EOF

    systemctl restart systemd-timesyncd
    systemctl enable systemd-timesyncd
    log "systemd-timesyncd настроен"
}

# --- Основная логика ---
if [ "$HOSTNAME" == "isp" ]; then
    configure_chrony_server
elif [ "$HOSTNAME" == "hq-rtr" ]; then
    configure_timesyncd "172.16.1.1"
elif [ "$HOSTNAME" == "br-rtr" ]; then
    configure_timesyncd "172.16.2.1"
elif [ "$HOSTNAME" == "hq-srv" ]; then
    configure_chrony_client "172.16.1.1"
elif [ "$HOSTNAME" == "br-srv" ]; then
    configure_chrony_client "172.16.2.1"
elif [ "$HOSTNAME" == "hq-cli" ]; then
    configure_chrony_client "172.16.1.1"
else
    warn "Неизвестный хост: $HOSTNAME. Настройте NTP вручную."
fi

log "Готово. Проверка: chronyc sources (или timedatectl)"