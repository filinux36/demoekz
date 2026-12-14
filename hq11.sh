#!/bin/bash
# HQ-RTR: hostname, IP+VLAN, GRE, net_admin, NAT, DHCP, OSPF + маршрут в cron

WAN_IFACE=eth0
LAN_IFACE_DHCP=eth1.200
DHCP_SUBNET=192.168.2.0
DHCP_NETMASK=255.255.255.240
DHCP_RANGE_START=192.168.2.2
DHCP_RANGE_END=192.168.2.14
DHCP_ROUTER=192.168.2.1
DHCP_DNS=192.168.1.2
DHCP_DOMAIN=au-team.irpo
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

ensure_dhcp() {
    command -v dhcpd >/dev/null 2>&1 || { apt-get update -y >/dev/null 2>&1; apt-get install -y isc-dhcp-server >/dev/null; }
    local conf="/etc/dhcp/dhcpd.conf"
    backup_file "$conf"
    if ! grep -qF "subnet ${DHCP_SUBNET}" "$conf"; then
        cat >> "$conf" <<EOF

subnet ${DHCP_SUBNET} netmask ${DHCP_NETMASK} {
    range ${DHCP_RANGE_START} ${DHCP_RANGE_END};
    option domain-name-servers ${DHCP_DNS};
    option domain-search "${DHCP_DOMAIN}";
    option routers ${DHCP_ROUTER};
}
EOF
    fi
    local def="/etc/default/isc-dhcp-server"
    backup_file "$def"
    sed -i -E "s|^INTERFACESv4=.*|INTERFACESv4=\"${LAN_IFACE_DHCP}\"|" "$def"
    systemctl enable isc-dhcp-server 2>/dev/null; systemctl restart isc-dhcp-server 2>/dev/null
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
network 192.168.1.0/27 area 0
network 192.168.2.0/28 area 0
network 192.168.99.0/29 area 0
exit
int gre1
ip ospf authentication message-digest
ip ospf message-digest-key 1 md5 P@ssw0rd
exit
do wr mem
quit
EOF
    mv /etc/apt/sources.list.bak /etc/apt/sources.list
    apt update >/dev/null 2>&1
    log "OSPF настроен"
}

# --- Основная логика ---
hostnamectl set-hostname "hq-rtr.au-team.irpo"
grep -q "hq-rtr.au-team.irpo" /etc/hosts || echo "127.0.1.1 hq-rtr.au-team.irpo" >> /etc/hosts

add_interfaces_block "iface eth0" "auto eth0
iface eth0 inet static
    address 172.16.1.2/28
    gateway 172.16.1.1"
add_interfaces_block "iface eth1.100" "auto eth1.100
iface eth1.100 inet static
    address 192.168.1.1/27
    vlan_raw_device eth1"
add_interfaces_block "iface eth1.200" "auto eth1.200
iface eth1.200 inet static
    address 192.168.2.1/28
    vlan_raw_device eth1"
add_interfaces_block "iface eth1.999" "auto eth1.999
iface eth1.999 inet static
    address 192.168.99.1/29
    vlan_raw_device eth1"

add_gre "gre1" "172.16.1.2" "172.16.2.2" "10.0.0.1" "255.255.255.252"

if ! id net_admin &>/dev/null; then useradd net_admin -m; echo "net_admin:P@ssw0rd" | chpasswd; fi
ensure_sudoers_line "net_admin ALL=(ALL:ALL) NOPASSWD: ALL"

ensure_sysctl_forward
ensure_iptables_nat
ensure_dhcp
ensure_cron_line '@reboot /bin/systemctl restart network'

# Запускаем OSPF
ensure_ospf

# --- Добавление статического маршрута в cron ---
log "Добавление маршрута в cron (hq-rtr)..."
ensure_cron_line "@reboot ip route add 192.168.3.0/28 via 10.0.0.2"

# Применяем маршрут сразу
ip route add 192.168.3.0/28 via 10.0.0.2 2>/dev/null || true

systemctl restart networking 2>/dev/null || systemctl restart network 2>/dev/null || true
log "HQ-RTR готов (маршрут в cron добавлен)"