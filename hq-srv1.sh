#!/bin/bash
# HQ-SRV: hostname, sshuser, VLAN 100 (ALT), SSH 2027, dnsmasq (с BR-FW)
set -euo pipefail

SSH_PORT=2027
SSH_USER=sshuser
SSH_PASS='P@ssw0rd'
SSH_UID=2027
BANNER_TEXT='Authorized access only'
BANNER_PATH='/root/banner'
BACKUP_DIR="/root/setup_backup_$(date +%Y%m%d_%H%M%S)"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }
err()  { echo -e "\e[31m[ERR]\e[0m $*" >&2; }

backup_file() {
    local f="$1"
    [ -f "$f" ] || return 0
    mkdir -p "$BACKUP_DIR"
    cp -a "$f" "$BACKUP_DIR/$(echo "$f" | tr '/' '_')" 2>/dev/null || true
}

add_alt_vlan() {
    local phys="$1" vid="$2" cidr="$3" gw="${4:-}"
    local dir="/etc/net/ifaces/${phys}.${vid}"
    if [ -d "$dir" ] && [ -f "$dir/options" ]; then
        warn "ALT VLAN $dir уже есть — пропуск."
        return 0
    fi
    mkdir -p "$dir"
    cat > "$dir/options" <<EOF
BOOTPROTO=static
TYPE=vlan
VID=${vid}
HOST=${phys}
DISABLED=no
CONFIG_IPV4=yes
ONBOOT=yes
EOF
    echo "$cidr" > "$dir/ipv4address"
    [ -n "$gw" ] && echo "default via $gw" > "$dir/ipv4route"
    log "ALT VLAN: $dir ($cidr${gw:+, gw $gw})"
}

ensure_cron_line() {
    local line="$1"
    if crontab -l 2>/dev/null | grep -qxF "$line"; then
        warn "cron уже есть: $line"
        return 0
    fi
    ( crontab -l 2>/dev/null; echo "$line" ) | crontab -
    log "cron: $line"
}

ensure_nameserver() {
    local file="$1" ns="$2"
    mkdir -p "$(dirname "$file")"
    touch "$file"
    grep -qxF "nameserver ${ns}" "$file" && { warn "nameserver ${ns} уже есть"; return 0; }
    echo "nameserver ${ns}" >> "$file"
    log "nameserver ${ns} -> $file"
}

hostnamectl set-hostname "hq-srv.au-team.irpo"
grep -q "hq-srv.au-team.irpo" /etc/hosts || echo "127.0.1.1 hq-srv.au-team.irpo" >> /etc/hosts
log "hostname = hq-srv.au-team.irpo"

# п.3а
if ! id "$SSH_USER" &>/dev/null; then
    useradd "$SSH_USER" -u "$SSH_UID" -m
    echo "${SSH_USER}:${SSH_PASS}" | chpasswd
    usermod -aG wheel "$SSH_USER"
    log "$SSH_USER создан (UID $SSH_UID)"
fi
backup_file /etc/sudoers
sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
visudo -cf /etc/sudoers >/dev/null && log "wheel NOPASSWD разрешён"

# п.4а
add_alt_vlan "enp0s3" 100 "192.168.1.2/27" "192.168.1.1"
ensure_cron_line '@reboot /bin/systemctl restart network'

# п.5
CONF="/etc/openssh/sshd_config"
[ -f "$CONF" ] || CONF="/etc/ssh/sshd_config"
if [ -f "$CONF" ]; then
    backup_file "$CONF"
    sed -i -E '/^\s*(Port|MaxAuthTries|AllowUsers|PermitRootLogin|Banner)\b/d' "$CONF"
    cat >> "$CONF" <<EOF

# === exam setup ===
Port ${SSH_PORT}
MaxAuthTries 2
AllowUsers ${SSH_USER}
PermitRootLogin no
Banner ${BANNER_PATH}
EOF
    echo "$BANNER_TEXT" > "$BANNER_PATH"
    chmod 644 "$BANNER_PATH"
    systemctl enable --now sshd 2>/dev/null || systemctl enable --now ssh 2>/dev/null || true
    systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
    log "sshd: порт $SSH_PORT, AllowUsers=$SSH_USER, MaxAuthTries=2, Banner"
else
    err "sshd_config не найден"
fi

# п.10: dnsmasq
command -v dnsmasq >/dev/null 2>&1 || { apt-get update -y >/dev/null 2>&1 || true; apt-get install -y dnsmasq >/dev/null; log "dnsmasq установлен"; }

DNSCONF="/etc/dnsmasq.conf"
backup_file "$DNSCONF"
MARKER="# === exam DNS ==="

# Если блока нет - создаем его целиком
if ! grep -qF "$MARKER" "$DNSCONF" 2>/dev/null; then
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
address=/br-rtr.au-team.irpo/192.168.3.1
ptr-record=1.3.168.192.in-addr.arpa,br-rtr.au-team.irpo
address=/br-fw.au-team.irpo/192.168.3.1
ptr-record=1.3.168.192.in-addr.arpa,br-fw.au-team.irpo
address=/hq-srv.au-team.irpo/192.168.1.2
ptr-record=2.1.168.192.in-addr.arpa,hq-srv.au-team.irpo
address=/hq-cli.au-team.irpo/192.168.2.2
ptr-record=2.2.168.192.in-addr.arpa,hq-cli.au-team.irpo
address=/br-srv.au-team.irpo/192.168.3.2
ptr-record=2.3.168.192.in-addr.arpa,br-srv.au-team.irpo
address=/docker.au-team.irpo/172.16.1.1
address=/web.au-team.irpo/172.16.2.1
EOF
    log "Блок exam DNS добавлен в $DNSCONF"
else
    warn "Блок exam DNS уже есть, проверяю наличие br-fw..."
    # Если блок есть, но записи br-fw нет - добавляем её
    if ! grep -q "br-fw.au-team.irpo" "$DNSCONF"; then
        echo "address=/br-fw.au-team.irpo/192.168.3.1" >> "$DNSCONF"
        echo "ptr-record=1.3.168.192.in-addr.arpa,br-fw.au-team.irpo" >> "$DNSCONF"
        log "Записи для br-fw.au-team.irpo добавлены"
    fi
fi

ensure_nameserver "/etc/net/ifaces/enp0s3.100/resolv.conf" "127.0.0.1"
systemctl enable dnsmasq 2>/dev/null || true
systemctl restart dnsmasq 2>/dev/null || true
systemctl is-active --quiet dnsmasq && log "dnsmasq активен" || warn "dnsmasq не запустился"

systemctl restart network 2>/dev/null || systemctl restart networking 2>/dev/null || true
log "HQ-SRV готов. Проверка: ping ya.ru; ping br-fw.au-team.irpo"