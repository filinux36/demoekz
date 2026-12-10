#!/bin/bash
set -euo pipefail

HOSTNAME=$(hostname -s)
PORT=2027
BANNER_TEXT='Authorized access only'
BANNER_PATH='/root/banner'

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# Проверка: если это сервер, ничего не делаем
if [[ "$HOSTNAME" == "hq-srv" || "$HOSTNAME" == "br-srv" ]]; then
    log "Хост $HOSTNAME — это сервер. Настройки SSH и Chrony уже применены в предыдущих модулях. Пропуск."
    exit 0
fi

log "Начинаю настройку для $HOSTNAME..."

# ==========================================
# 1. НАСТРОЙКА CHRONY
# ==========================================
log "Настройка chrony..."
apt-get update -y
apt-get install -y chrony || true

if [ "$HOSTNAME" == "hq-rtr" ]; then
    NTP_SERVER="172.16.1.1"
elif [ "$HOSTNAME" == "br-rtr" ]; then
    NTP_SERVER="172.16.2.1"
elif [ "$HOSTNAME" == "hq-cli" ]; then
    NTP_SERVER="172.16.1.1"
else
    NTP_SERVER="172.16.1.1"
fi

# Проверяем, какой путь к конфигу (Astra или ALT)
if [ -f /etc/chrony/chrony.conf ]; then
    CHRONY_CONF="/etc/chrony/chrony.conf"
else
    CHRONY_CONF="/etc/chrony.conf"
fi

# Перезаписываем конфиг (только нужные строки)
cat > "$CHRONY_CONF" <<EOF
server $NTP_SERVER iburst
driftfile /var/lib/chrony/chrony.drift
#pool 2.debian.pool.ntp.org iburst
#rtcsync
EOF

systemctl restart chronyd || systemctl restart chrony
systemctl enable chronyd || systemctl enable chrony
log "Chrony настроен на сервер $NTP_SERVER"

# ==========================================
# 2. НАСТРОЙКА SSH
# ==========================================
log "Настройка SSH..."
if ! rpm -q openssh-server &>/dev/null; then
    apt-get install -y openssh-server
fi

CONF="/etc/ssh/sshd_config"
[ -f "$CONF" ] || CONF="/etc/openssh/sshd_config"

# Создаем баннер
echo "$BANNER_TEXT" > "$BANNER_PATH"
chmod 644 "$BANNER_PATH"

# Определяем пользователей
if [[ "$HOSTNAME" == "hq-rtr" || "$HOSTNAME" == "br-rtr" ]]; then
    ALLOW_USERS="net_admin"
elif [ "$HOSTNAME" == "hq-cli" ]; then
    ALLOW_USERS="sshuser"
    # Для клиента создаем sshuser и разрешаем sudo
    if ! id sshuser &>/dev/null; then
        useradd sshuser -u 2026 -m
        echo "sshuser:P@ssw0rd" | chpasswd
        usermod -aG wheel sshuser
    fi
    if grep -q "^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL" /etc/sudoers; then
        sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
    fi
fi

# Удаляем старые настройки и пишем новые
sed -i -E '/^\s*(Port|MaxAuthTries|AllowUsers|PermitRootLogin|Banner)\b/d' "$CONF"
cat >> "$CONF" <<EOF

# === exam setup ===
Port $PORT
MaxAuthTries 2
PermitRootLogin no
AllowUsers $ALLOW_USERS
Banner $BANNER_PATH
EOF

systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
log "SSH настроен (порт $PORT, AllowUsers $ALLOW_USERS)"

# ==========================================
# 3. ПРОВЕРКА
# ==========================================
log "Проверка Chrony:"
chronyc sources 2>/dev/null | grep "$NTP_SERVER" || warn "NTP-сервер пока не отвечает, подождите 1-2 минуты"

log "Проверка SSH (порт $PORT):"
ss -tlnp | grep ":$PORT" || warn "Порт $PORT не слушается!"

log "Готово для $HOSTNAME!"