#!/bin/bash
# BR-SRV: hostname, sshuser, IP (ALT Linux), SSH 2027

# --- 1. Имя хоста ---
hostnamectl set-hostname "br-srv.au-team.irpo"
grep -q "br-srv.au-team.irpo" /etc/hosts || echo "127.0.1.1 br-srv.au-team.irpo" >> /etc/hosts
echo "[OK] hostname = br-srv.au-team.irpo"

# --- 2. Пользователь sshuser ---
if ! id sshuser &>/dev/null; then
    useradd sshuser -u 2027 -m
    echo "sshuser:P@ssw0rd" | chpasswd
    usermod -aG wheel sshuser
    echo "[OK] sshuser создан (UID 2027)"
fi
sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
echo "[OK] sudo для wheel разрешён"

# --- 3. Сетевые настройки (ALT Linux) ---
IFACE=$(ip -br a | grep -v "lo" | grep -v "gre" | grep -v "enp0s8" | awk '{print $1}' | head -n 1)

if [ -n "$IFACE" ]; then
    echo "[INFO] Настраиваю интерфейс: $IFACE"
    rm -rf "/etc/net/ifaces/$IFACE"
    mkdir -p "/etc/net/ifaces/$IFACE"
    
    # Важно: TYPE=eth и BOOTPROTO=static
    cat > "/etc/net/ifaces/$IFACE/options" <<EOF
BOOTPROTO=static
TYPE=eth
ONBOOT=yes
EOF
    
    echo "192.168.3.2/28" > "/etc/net/ifaces/$IFACE/ipv4address"
    echo "default via 192.168.3.1" > "/etc/net/ifaces/$IFACE/ipv4route"
    echo "[OK] IP-адрес 192.168.3.2/28 назначен на $IFACE"
    
    # Применяем настройки
    ifup "$IFACE"
else
    echo "[ERROR] Не удалось найти сетевой интерфейс!"
fi

# --- 4. Настройка SSH ---
SSHD_CONF="/etc/openssh/sshd_config"
[ ! -f "$SSHD_CONF" ] && SSHD_CONF="/etc/ssh/sshd_config"

if [ -f "$SSHD_CONF" ]; then
    cp "$SSHD_CONF" "${SSHD_CONF}.bak"
    echo 'Authorized access only' > /root/banner
    sed -i -E '/^\s*(Port|MaxAuthTries|AllowUsers|PermitRootLogin|Banner)\b/d' "$SSHD_CONF"
    cat >> "$SSHD_CONF" <<EOF

# === exam setup ===
Port 2027
MaxAuthTries 2
AllowUsers sshuser
PermitRootLogin no
Banner /root/banner
EOF
    echo "[OK] Настройки SSH обновлены (Порт 2027, Баннер)"
    systemctl restart sshd
else
    echo "[ERROR] Файл sshd_config не найден!"
fi

echo "================================"
echo "BR-SRV настроен. Проверьте:"
echo "ip -br -c a"
echo "ss -tlnp | grep 2027"