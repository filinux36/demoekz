#!/bin/bash
# BR-SRV: hostname, sshuser, IP (ALT Linux style), SSH 2027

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
# Разрешаем wheel без пароля
sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
echo "[OK] sudo для wheel разрешён"

# --- 3. Сетевые настройки (ALT Linux: /etc/net/ifaces/) ---
# Определяем имя интерфейса (ищем первый проводной)
IFACE=$(ip -br a | grep -v "lo" | grep -v "gre" | awk '{print $1}' | head -n 1)

if [ -n "$IFACE" ]; then
    echo "[INFO] Настраиваю интерфейс: $IFACE"
    mkdir -p "/etc/net/ifaces/$IFACE"
    
    # Настраиваем IP
    echo "192.168.3.2/28" > "/etc/net/ifaces/$IFACE/ipv4address"
    echo "default via 192.168.3.1" > "/etc/net/ifaces/$IFACE/ipv4route"
    
    # Включаем интерфейс
    cat > "/etc/net/ifaces/$IFACE/options" <<EOF
BOOTPROTO=static
ONBOOT=yes
EOF
    echo "[OK] IP-адрес 192.168.3.2/28 назначен на $IFACE"
else
    echo "[ERROR] Не удалось найти сетевой интерфейс!"
fi

# --- 4. Настройка SSH ---
# В ALT Linux конфиг лежит в /etc/openssh/sshd_config
SSHD_CONF="/etc/openssh/sshd_config"
if [ ! -f "$SSHD_CONF" ]; then
    SSHD_CONF="/etc/ssh/sshd_config"
fi

if [ -f "$SSHD_CONF" ]; then
    # Бэкап конфига
    cp "$SSHD_CONF" "${SSHD_CONF}.bak"
    
    # Создаем баннер
    echo 'Authorized access only' > /root/banner

    # Удаляем старые настройки (если были) и пишем новые
    sed -i -E '/^\s*(Port|MaxAuthTries|AllowUsers|PermitRootLogin|Banner)\b/d' "$SSHD_CONF"
    cat >> "$SSHD_CONF" <<EOF

# === Настройки для экзамена ===
Port 2027
MaxAuthTries 2
AllowUsers sshuser
PermitRootLogin no
Banner /root/banner
EOF
    echo "[OK] Настройки SSH обновлены (Порт 2027, Баннер, AllowUsers)"
else
    echo "[ERROR] Файл sshd_config не найден!"
fi

# --- 5. Перезапуск служб ---
systemctl restart network
systemctl restart sshd

echo "================================"
echo "BR-SRV настроен. Проверьте:"
echo "1. ip -br -c a (должен быть IP 192.168.3.2)"
echo "2. ss -tlnp | grep 2027 (SSH должен слушать 2027)"