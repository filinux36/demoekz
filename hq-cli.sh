#!/bin/bash
# HQ-CLI: hostname, VLAN 200 (DHCP), nameserver
set -euo pipefail

DNS_SERVER=192.168.1.2
BACKUP_DIR="/root/setup_backup_$(date +%Y%m%d_%H%M%S)"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

backup_file() {
    local f="$1"
    [ -f "$f" ] || return 0
    mkdir -p "$BACKUP_DIR"
    cp -a "$f" "$BACKUP_DIR/$(echo "$f" | tr '/' '_')" 2>/dev/null || true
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

hostnamectl set-hostname "hq-cli.au-team.irpo"
grep -q "hq-cli.au-team.irpo" /etc/hosts || echo "127.0.1.1 hq-cli.au-team.irpo" >> /etc/hosts
log "hostname = hq-cli.au-team.irpo"

ALT_DIR="/etc/net/ifaces/enp0s3.200"
if [ ! -d "$ALT_DIR" ]; then
    mkdir -p "$ALT_DIR"
    cat > "$ALT_DIR/options" <<EOF
BOOTPROTO=dhcp
TYPE=vlan
VID=200
HOST=enp0s3
DISABLED=no
CONFIG_IPV4=yes
ONBOOT=yes
EOF
    log "ALT VLAN 200 на HQ-CLI создан (DHCP)"
else
    warn "ALT VLAN 200 уже есть"
fi

ensure_cron_line '@reboot /bin/systemctl restart network'
ensure_nameserver "/etc/resolv.conf" "$DNS_SERVER"

systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true
log "HQ-CLI готов. Проверка: ip -br -c a; ping ya.ru"