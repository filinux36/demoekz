#!/bin/bash
# BR-RTR: hostname, IP, GRE, net_admin, NAT
set -euo pipefail

WAN_IFACE=eth0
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

add_gre() {
    local name="$1" local_ip="$2" endpoint="$3" addr="$4" netmask="$5"
    add_interfaces_block "iface ${name}" "auto ${name}
iface ${name} inet tunnel
    address ${addr}
    netmask ${netmask}
    mode gre
    local ${local_ip}
    endpoint ${endpoint}
    ttl 255"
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

ensure_sudoers_line() {
    local line="$1"
    touch /etc/sudoers.d/local_setup
    chmod 440 /etc/sudoers.d/local_setup
    grep -qxF "$line" /etc/sudoers.d/local_setup || echo "$line" >> /etc/sudoers.d/local_setup
    visudo -cf /etc/sudoers.d/local_setup >/dev/null && log "sudoers: $line"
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
    iptables -C FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null \
        || { iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; log "FORWARD ESTABLISHED"; }
    iptables -C FORWARD -m conntrack --ctstate INVALID -j DROP 2>/dev/null \
        || { iptables -A FORWARD -m conntrack --ctstate INVALID -j DROP; log "FORWARD INVALID DROP"; }
    iptables -t nat -C POSTROUTING -o "$WAN_IFACE" -j MASQUERADE 2>/dev/null \
        || { iptables -t nat -A POSTROUTING -o "$WAN_IFACE" -j MASQUERADE; log "NAT MASQUERADE на $WAN_IFACE"; }
    iptables-save > /root/iptables_rules
    log "iptables-save -> /root/iptables_rules"
    ensure_cron_line "@reboot /sbin/iptables-restore < /root/iptables_rules"
}

ensure_nameserver() {
    local file="$1" ns="$2"
    mkdir -p "$(dirname "$file")"
    touch "$file"
    grep -qxF "nameserver ${ns}" "$file" && { warn "nameserver ${ns} уже есть"; return 0; }
    echo "nameserver ${ns}" >> "$file"
    log "nameserver ${ns} -> $file"
}

hostnamectl set-hostname "br-rtr.au-team.irpo"
grep -q "br-rtr.au-team.irpo" /etc/hosts || echo "127.0.1.1 br-rtr.au-team.irpo" >> /etc/hosts
log "hostname = br-rtr.au-team.irpo"

add_interfaces_block "iface eth0" "auto eth0
iface eth0 inet static
    address 172.16.2.2/28
    gateway 172.16.2.1"

add_interfaces_block "iface eth1" "auto eth1
iface eth1 inet static
    address 192.168.3.1/28"

add_gre "gre1" "172.16.2.2" "172.16.1.2" "10.0.0.2" "255.255.255.252"

if ! id net_admin &>/dev/null; then
    useradd net_admin -m
    echo "net_admin:P@ssw0rd" | chpasswd
    log "net_admin создан"
fi
ensure_sudoers_line "net_admin ALL=(ALL:ALL) NOPASSWD: ALL"

ensure_sysctl_forward
ensure_iptables_nat
ensure_nameserver "/etc/resolv.conf" "$DNS_SERVER"
ensure_cron_line '@reboot /bin/systemctl restart network'

systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true
log "BR-RTR готов. Проверка: ping 10.0.0.1"