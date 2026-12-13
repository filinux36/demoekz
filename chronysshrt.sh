#!/bin/bash
set -euo pipefail

HOSTNAME=$(hostname -s)
PORT=2027
BANNER_TEXT='Authorized access only'
BANNER_PATH='/root/banner'

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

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

if [ "$HOSTNAME" == "hq-rtr" ]; then
    NTP_SERVER="172.16.1.1"
elif [ "$HOSTNAME" == "br-rtr" ]; then
    NTP_SERVER="172.16.2.1"
elif [ "$HOSTNAME" == "br-fw" ]; then
    NTP_SERVER="172.16.2.1"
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
# 2. СОЗДАНИЕ ПОЛЬЗОВАТЕЛЯ (с проверкой группы)
# ==========================================
if [[ "$HOSTNAME" == "hq-rtr" || "$HOSTNAME" == "br-rtr" || "$HOSTNAME" == "br-fw" ]]; then
    log "Создание пользователя net_admin..."
    if ! id net_admin &>/dev/null; then
        useradd net_admin -m
        echo "net_admin:P@ssw0rd" | chpasswd
        
        # Определяем группу (Astra или ALT)
        if getent group wheel >/dev/null; then
            usermod -aG wheel net_admin || true
        elif getent group astra-admin >/dev/null; then
            usermod -aG astra-admin net_admin || true
        fi
        
        # В любом случае даем sudo через файл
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

if [[ "$HOSTNAME" == "hq-rtr" || "$HOSTNAME" == "br-rtr" || "$HOSTNAME" == "br-fw" ]]; then
    ALLOW_USERS="net_admin"
elif [ "$HOSTNAME" == "hq-cli" ]; then
    ALLOW_USERS="sshuser"
    if ! id sshuser &>/dev/null; then
        useradd sshuser -u 2026 -m
        echo "sshuser:P@ssw0rd" | chpasswd
        if getent group wheel >/dev/null; then usermod -aG wheel sshuser || true; fi
        if getent group astra-admin >/dev/null; then usermod -aG astra-admin sshuser || true; fi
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