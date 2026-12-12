#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }

log "Настройка BR-SRV..."

# 1. Имя хоста
hostnamectl set-hostname "br-srv.au-team.irpo"

# 2. Настройка сети (ALT Linux - etcnet)
IFACE="enp0s3" # при необходимости замените на ваш интерфейс

mkdir -p "/etc/net/ifaces/$IFACE"
cat > "/etc/net/ifaces/$IFACE/options" <<EOF
BOOTPROTO=static
TYPE=eth
ONBOOT=yes
EOF

echo "192.168.3.2/28" > "/etc/net/ifaces/$IFACE/ipv4address"
echo "default via 192.168.3.1" > "/etc/net/ifaces/$IFACE/ipv4route"

systemctl restart network
ifup "$IFACE" 2>/dev/null || true

# 3. Создание пользователя sshuser
if ! id sshuser &>/dev/null; then
    useradd sshuser -u 2027 -m
    echo "sshuser:P@ssw0rd" | chpasswd
    usermod -aG wheel sshuser
fi
sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers

# 4. Настройка SSH (порт 2027)
CONF="/etc/openssh/sshd_config"
[ -f "$CONF" ] || CONF="/etc/ssh/sshd_config"
sed -i -E '/^\s*(Port|MaxAuthTries|AllowUsers|PermitRootLogin|Banner)\b/d' "$CONF"
echo 'Authorized access only' > /root/banner
cat >> "$CONF" <<EOF

# === exam setup ===
Port 2027
MaxAuthTries 2
AllowUsers sshuser
PermitRootLogin no
Banner /root/banner
EOF

systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true

log "BR-SRV настроен: IP 192.168.3.2, шлюз 192.168.3.1 (BR-FW), SSH на 2027"