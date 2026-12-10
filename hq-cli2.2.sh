#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
HOSTNAME=$(hostname -s)

log "Установка openssh-server..."
apt-get update -y
apt-get install -y openssh-server

# Создаем sshuser, если его нет
if ! id sshuser &>/dev/null; then
    useradd sshuser -u 2026 -m
    echo "sshuser:P@ssw0rd" | chpasswd
    usermod -aG wheel sshuser
    log "Пользователь sshuser создан"
fi

# Настройка sudoers (для HQ-CLI и серверов)
if grep -q "^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL" /etc/sudoers; then
    sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
    log "sudo для wheel разрешен"
fi

# Настройка SSH
CONF="/etc/ssh/sshd_config"
[ -f "$CONF" ] || CONF="/etc/openssh/sshd_config"

sed -i -E '/^\s*(Port|MaxAuthTries|PermitRootLogin|AllowUsers)\b/d' "$CONF"

cat >> "$CONF" <<EOF

# === exam setup ===
Port 2027
MaxAuthTries 2
PermitRootLogin no
AllowUsers sshuser
EOF

systemctl restart sshd
log "SSH настроен (порт 2027, AllowUsers sshuser)"