#!/bin/bash
# BR-SRV: hostname, sshuser, IP, SSH 2027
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

backup_file() {
    local f="$1"
    [ -f "$f" ] || return 0
    mkdir -p "$BACKUP_DIR"
    cp -a "$f" "$BACKUP_DIR/$(echo "$f" | tr '/' '_')" 2>/dev/null || true
}

add_interfaces_block() {
    local marker="$1" block="$2" file="/etc/network/interfaces"
    backup_file "$file"
    if grep -qF "$marker" "$file" 2>/dev/null; then
        warn "Блок '$marker' уже есть"
        return 0
    fi
    printf '\n%s\n' "$block" >> "$file"
    log "Добавлен блок '$marker'"
}

hostnamectl set-hostname "br-srv.au-team.irpo"
grep -q "br-srv.au-team.irpo" /etc/hosts || echo "127.0.1.1 br-srv.au-team.irpo" >> /etc/hosts
log "hostname = br-srv.au-team.irpo"

if ! id "$SSH_USER" &>/dev/null; then
    useradd "$SSH_USER" -u "$SSH_UID" -m
    echo "${SSH_USER}:${SSH_PASS}" | chpasswd
    usermod -aG wheel "$SSH_USER"
    log "$SSH_USER создан (UID $SSH_UID)"
fi
backup_file /etc/sudoers
sed -i 's/^# %wheel ALL=(ALL:ALL) NOPASSWD: ALL/%wheel ALL=(ALL:ALL) NOPASSWD: ALL/' /etc/sudoers
visudo -cf /etc/sudoers >/dev/null && log "wheel NOPASSWD разрешён"

add_interfaces_block "iface enp0s3" "auto enp0s3
iface enp0s3 inet static
    address 192.168.3.2/28
    gateway 192.168.3.1"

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
    log "sshd настроен"
fi

systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true
log "BR-SRV готов."