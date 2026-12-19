#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

log "Настройка HQ-SRV..."

# 1. Имя хоста
hostnamectl set-hostname "hq-srv.au-team.irpo"
grep -q "hq-srv.au-team.irpo" /etc/hosts || echo "127.0.1.1 hq-srv.au-team.irpo" >> /etc/hosts

# 2. Пользователь sshuser
if ! id sshuser &>/dev/null; then
    useradd sshuser -u 2027 -m
    echo "sshuser:P@ssw0rd" | chpasswd
    usermod -aG wheel sshuser
fi
sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers

# 3. SSH (порт 2027)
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

# 4. Настройка dnsmasq (с очисткой старого блока и PTR)
log "Настройка dnsmasq..."
DNSCONF="/etc/dnsmasq.conf"
MARKER="# === exam DNS ==="

# Удаляем старый блок (если есть)
if grep -qF "$MARKER" "$DNSCONF"; then
    log "Удаляю старый блок exam DNS..."
    sed -i "/${MARKER}/,\$d" "$DNSCONF"
fi

# Добавляем новый блок
cat >> "$DNSCONF" <<EOF

${MARKER}
interface=enp0s3.100
listen-address=192.168.1.2
bind-interfaces
server=77.88.8.7
domain=au-team.irpo
no-resolv
no-hosts
address=/hq-rtr.au-team.irpo/192.168.1.1
ptr-record=1.1.168.192.in-addr.arpa,hq-rtr.au-team.irpo
address=/br-rtr.au-team.irpo/10.10.10.1
ptr-record=1.10.10.10.in-addr.arpa,br-rtr.au-team.irpo
address=/br-fw.au-team.irpo/10.0.0.2
ptr-record=2.0.0.10.in-addr.arpa,br-fw.au-team.irpo
address=/hq-srv.au-team.irpo/192.168.1.2
ptr-record=1.2.168.192.in-addr.arpa,hq-srv.au-team.irpo
address=/hq-cli.au-team.irpo/192.168.2.2
ptr-record=2.2.168.192.in-addr.arpa,hq-cli.au-team.irpo
address=/br-srv.au-team.irpo/192.168.3.2
ptr-record=2.3.168.192.in-addr.arpa,br-srv.au-team.irpo
address=/docker.au-team.irpo/172.16.1.1
address=/web.au-team.irpo/172.16.2.1
EOF
log "Блок exam DNS добавлен (с PTR для hq-srv и br-srv)"

systemctl restart dnsmasq || true

# 5. Разрешаем ICMP (чтобы пинг работал)
iptables -I INPUT -p icmp -j ACCEPT 2>/dev/null || true
iptables -I FORWARD -p icmp -j ACCEPT 2>/dev/null || true

# 6. Проверка маршрутов
log "Проверка маршрутов:"
ip route

log "HQ-SRV готов. Проверка: ping br-fw.au-team.irpo; ping br-srv.au-team.irpo"