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
    log "Хост $HOSTNAME — это сервер. Пропуск."
    exit 0
fi

log "Начинаю настройку для $HOSTNAME..."

# ==========================================
# 1. НАСТРОЙКА CHRONY
# ==========================================
log "Настройка chrony..."
apt-get update -y
apt-get install -y chrony || true

# Определяем сервер времени
if [ "$HOSTNAME" == "hq-rtr" ]; then
    NTP_SERVER="172.16.1.1"
elif [ "$HOSTNAME" == "br-rtr" ]; then
    NTP_SERVER="172.16.2.1"
elif [ "$HOSTNAME" == "br-fw" ]; then
    NTP_SERVER="172.16.2.1" # BR-FW синхронизируется с ISP
elif [ "$HOSTNAME" == "hq-cli" ]; then
    NTP_SERVER="172.16.1.1"
else
    NTP_SERVER="172.16.1.1"
fi

if [ -f /etc/chrony/chrony.conf ]; then
    CHRONY_CONF="/etc/chrony/chrony.conf"
else
    CHRONY_CONF="/etc/chrony.conf"
fi

cat > "$CHRONY_CONF" <<EOF
server $NTP_SERVER iburst
driftfile /var/lib/chrony/chrony.drift
#pool 2.debian.pool.ntp.org iburst
#rtcsync
EOF

systemctl restart chronyd 2>/dev/null || systemctl restart chrony 2>/dev/null || true
systemctl enable chronyd 2>/dev/null || systemctl enable chrony 2>/dev/null || true
log "Chrony настроен на сервер $NTP_SERVER"

# ==========================================
# 2. СОЗДАНИЕ ПОЛЬЗОВАТЕЛЯ (для роутеров и BR-FW)
# ==========================================
if [[ "$HOSTNAME" == "hq-rtr" || "$HOSTNAME" == "br-rtr" || "$HOSTNAME" == "br-fw" ]]; then
    log "Создание пользователя net_admin..."
    if ! id net_admin &>/dev/null; then
        useradd net_admin -m
        echo "net_admin:P@ssw0rd" | chpasswd
        usermod -aG wheel net_admin
        # Даем sudo без пароля через отдельный файл (безопаснее)
        echo "net_admin ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/net_admin
        chmod 440 /etc/sudoers.d/net_admin
        log "Пользователь net_admin создан (sudo без пароля)"
    else
        warn "Пользователь net_admin уже существует"
    fi
fi

# ==========================================
# 3. НАСТРОЙКА SSH
# ==========================================
log "Настройка SSH..."
if ! rpm -q openssh-server &>/dev/null; then
    apt-get install -y openssh-server
fi

CONF="/etc/ssh/sshd_config"
[ -f "$CONF" ] || CONF="/etc/openssh/sshd_config"

echo "$BANNER_TEXT" > "$BANNER_PATH"
chmod 644 "$BANNER_PATH"

# Определяем разрешенных пользователей
if [[ "$HOSTNAME" == "hq-rtr" || "$HOSTNAME" == "br-rtr" || "$HOSTNAME" == "br-fw" ]]; then
    ALLOW_USERS="net_admin"
elif [ "$HOSTNAME" == "hq-cli" ]; then
    ALLOW_USERS="sshuser"
    # Для клиента создаем sshuser
    if ! id sshuser &>/dev/null; then
        useradd sshuser -u 2026 -m
        echo "sshuser:P@ssw0rd" | chpasswd
        usermod -aG wheel sshuser
    fi
    if grep -q "^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL" /etc/sudoers; then
        sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
    fi
fi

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
# 4. ПРОВЕРКА
# ==========================================
log "Проверка Chrony:"
chronyc sources 2>/dev/null | grep "$NTP_SERVER" || warn "NTP-сервер пока не отвечает, подождите 1-2 минуты"

log "Проверка SSH (порт $PORT):"
ss -tlnp | grep ":$PORT" || warn "Порт $PORT не слушается!"

if [[ "$HOSTNAME" == "hq-rtr" || "$HOSTNAME" == "br-rtr" || "$HOSTNAME" == "br-fw" ]]; then
    log "Проверка пользователя net_admin:"
    id net_admin 2>/dev/null || warn "Пользователь net_admin не найден"
fi

log "Готово для $HOSTNAME!"