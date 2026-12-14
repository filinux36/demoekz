#!/bin/bash
# BR-RTR: hostname, IP (с BR-FW), GRE, net_admin, NAT, OSPF + маршруты в cron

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
    if grep -qF "$marker" "$file" 2>/dev/null; then warn "Блок '$marker' уже есть"; return 0; fi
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
    if crontab -l 2>/dev/null | grep -qxF "$line"; then warn "cron уже есть: $line"; return 0; fi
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
    grep -q '^net.ipv4.ip_forward=1' /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
}

ensure_iptables_nat() {
    iptables -C FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    iptables -C FORWARD -m conntrack --ctstate INVALID -j DROP 2>/dev/null || iptables -A FORWARD -m conntrack --ctstate INVALID -j DROP
    iptables -t nat -C POSTROUTING -o "$WAN_IFACE" -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -o "$WAN_IFACE" -j MASQUERADE
    iptables-save > /root/iptables_rules
    ensure_cron_line "@reboot /sbin/iptables-restore < /root/iptables_rules"
}

ensure_nameserver() {
    local file="$1" ns="$2"
    mkdir -p "$(dirname "$file")"
    touch "$file"
    grep -qxF "nameserver ${ns}" "$file" || echo "nameserver ${ns}" >> "$file"
}

# --- OSPF (FRR) ---
ensure_ospf() {
    log "Настройка OSPF..."
    echo "nameserver 8.8.8.8" > /etc/resolv.conf
    cp /etc/apt/sources.list /etc/apt/sources.list.bak
    sed -i 's/^deb /#deb /g' /etc/apt/sources.list
    echo "deb [trusted=yes] https://archive.debian.org/debian buster main" >> /etc/apt/sources.list
    apt update >/dev/null 2>&1
    apt install frr -y >/dev/null 2>&1
    
    sed -i 's/^ospfd=no/ospfd=yes/' /etc/frr/daemons
    systemctl restart frr
    
    vtysh <<EOF
conf t
router ospf
network 10.0.0.0/30 area 0
network 10.10.10.0/30 area 0
exit
int gre1
ip ospf authentication message-digest
ip ospf message-digest-key 1 md5 P@ssw0rd
exit
int eth1
ip ospf authentication message-digest
ip ospf message-digest-key 1 md5 P@ssw0rd
exit
do wr mem
quit
EOF
    mv /etc/apt/sources.list.bak /etc/apt/sources.list
    apt update >/dev/null 2>&1
    log "OSPF настроен (только gre1 и eth1)"
}

# --- Основная логика ---
hostnamectl set-hostname "br-rtr.au-team.irpo"
grep -q "br-rtr.au-team.irpo" /etc/hosts || echo "127.0.1.1 br-rtr.au-team.irpo" >> /etc/hosts

# Внешний интерфейс (ISP)
add_interfaces_block "iface eth0" "auto eth0
iface eth0 inet static
    address 172.16.2.2/28
    gateway 172.16.2.1"

# Внутренний интерфейс (BR-FW)
add_interfaces_block "iface eth1" "auto eth1
iface eth1 inet static
    address 10.10.10.1/30"

# GRE-туннель
add_gre "gre1" "172.16.2.2" "172.16.1.2" "10.0.0.2" "255.255.255.252"

# Пользователь net_admin
if ! id net_admin &>/dev/null; then useradd net_admin -m; echo "net_admin:P@ssw0rd" | chpasswd; fi
ensure_sudoers_line "net_admin ALL=(ALL:ALL) NOPASSWD: ALL"

# Системные настройки
ensure_sysctl_forward
ensure_iptables_nat
ensure_nameserver "/etc/resolv.conf" "$DNS_SERVER"
ensure_cron_line '@reboot /bin/systemctl restart network'

# Запускаем OSPF
ensure_ospf

# --- Добавление статических маршрутов в cron ---
log "Добавление маршрутов в cron (br-rtr)..."
ensure_cron_line "@reboot ip route add 192.168.1.0/27 via 10.0.0.1"
ensure_cron_line "@reboot ip route add 192.168.2.0/28 via 10.0.0.1"
ensure_cron_line "@reboot ip route add 192.168.3.0/28 via 10.10.10.2"

# Применяем маршруты сразу
ip route add 192.168.1.0/27 via 10.0.0.1 2>/dev/null || true
ip route add 192.168.2.0/28 via 10.0.0.1 2>/dev/null || true
ip route add 192.168.3.0/28 via 10.10.10.2 2>/dev/null || true

systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true
log "BR-RTR готов (10.10.10.1, GRE 10.0.0.2, OSPF на gre1 и eth1, маршруты в cron)"