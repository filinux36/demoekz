#!/bin/bash
# ISP: hostname, 3 интерфейса (DHCP + 2 статики)
set -euo pipefail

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

ensure_cron_line() {
    local line="$1"
    if crontab -l 2>/dev/null | grep -qxF "$line"; then
        warn "cron уже есть: $line"
        return 0
    fi
    ( crontab -l 2>/dev/null; echo "$line" ) | crontab -
    log "cron: $line"
}

hostnamectl set-hostname "isp.au-team.irpo"
grep -q "isp.au-team.irpo" /etc/hosts || echo "127.0.1.1 isp.au-team.irpo" >> /etc/hosts
log "hostname = isp.au-team.irpo"

add_interfaces_block "iface eth0" "auto eth0
iface eth0 inet dhcp"

add_interfaces_block "iface eth1" "auto eth1
iface eth1 inet static
    address 172.16.1.1
    netmask 255.255.255.240"

add_interfaces_block "iface eth2" "auto eth2
iface eth2 inet static
    address 172.16.2.1
    netmask 255.255.255.240"

ensure_cron_line '@reboot /bin/systemctl restart network'
systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true
log "ISP готов. Проверка: ip -br -c a"