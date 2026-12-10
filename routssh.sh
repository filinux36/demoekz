#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }

log "Установка openssh-server..."
apt-get update -y
apt-get install -y openssh-server

CONF="/etc/ssh/sshd_config"
[ -f "$CONF" ] || CONF="/etc/openssh/sshd_config"

# Удаляем старые настройки, чтобы не было конфликтов
sed -i -E '/^\s*(Port|MaxAuthTries|PermitRootLogin|AllowUsers)\b/d' "$CONF"

# Добавляем новые (порт 2027!)
cat >> "$CONF" <<EOF

# === exam setup ===
Port 2027
MaxAuthTries 2
PermitRootLogin no
AllowUsers net_admin
EOF

systemctl restart sshd
log "SSH на роутере настроен (порт 2027, AllowUsers net_admin)"