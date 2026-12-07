#!/bin/bash
# ISP: hostname, интерфейсы, форвардинг, NAT, cron

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

backup_file() {
    local f="$1"
    [ -f "$f" ] || return 0
    mkdir -p "/root/setup_backup_$(date +%Y%m%d)"
    cp -a "$f" "/root/setup_backup_$(date +%Y%m%d)/$(echo "$f" | tr '/' '_')" 2>/dev/null || true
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

ensure_sysctl_forward() {
    sysctl -w net.ipv4.ip_forward=1 >/dev/null
    if grep -q '^net.ipv4.ip_forward=1' /etc/sysctl.conf; then
        warn "ip_forward уже в sysctl.conf"
    elif grep -q '^#\s*net.ipv4.ip_forward=1' /etc/sysctl.conf; then
        backup_file /etc/sysctl.conf
        sed -i -E 's/^#\s*(net\.ipv4\.ip_forward=1)/\1/' /etc/sysctl.conf
        log "ip_forward раскомментирован"
    else
        echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
        log "ip_forward добавлен"
    fi
}

ensure_iptables_nat() {
    # Проверяем и добавляем правила, если их нет
    iptables -C FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null \
        || { iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; log "FORWARD ESTABLISHED"; }
    
    iptables -C FORWARD -m conntrack --ctstate INVALID -j DROP 2>/dev/null \
        || { iptables -A FORWARD -m conntrack --ctstate INVALID -j DROP; log "FORWARD INVALID DROP"; }
    
    iptables -t nat -C POSTROUTING -o eth0 -j MASQUERADE 2>/dev/null \
        || { iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE; log "NAT MASQUERADE на eth0"; }
    
    # Сохраняем правила
    iptables-save > /root/iptables_rules
    log "iptables-save -> /root/iptables_rules"
    
    # Добавляем в cron восстановление
    ensure_cron_line "@reboot /sbin/iptables-restore < /root/iptables_rules"
}

# ---------- Основная логика ----------

# 1. Hostname
hostnamectl set-hostname "isp.au-team.irpo"
grep -q "isp.au-team.irpo" /etc/hosts || echo "127.0.1.1 isp.au-team.irpo" >> /etc/hosts
log "hostname = isp.au-team.irpo"

# 2. Интерфейсы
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

# 3. Форвардинг и NAT
ensure_sysctl_forward
ensure_iptables_nat

# 4. Автозапуск сети (на всякий случай)
ensure_cron_line '@reboot /bin/systemctl restart network'

# 5. Перезапуск сети
systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true

log "ISP готов. Проверки:"
log " - sysctl net.ipv4.ip_forward (должно быть 1)"
log " - iptables -t nat -L POSTROUTING -n -v"