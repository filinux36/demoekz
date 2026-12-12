#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

log "Настройка BR-FW..."

# 1. Имя хоста
hostnamectl set-hostname "br-fw.au-team.irpo"
grep -q "br-fw.au-team.irpo" /etc/hosts || echo "127.0.1.1 br-fw.au-team.irpo" >> /etc/hosts

# 2. Сетевые интерфейсы
cat > /etc/network/interfaces <<EOF
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet static
    address 10.10.10.2/30
    gateway 10.10.10.1

auto eth1
iface eth1 inet static
    address 192.168.3.1/28
EOF

systemctl restart networking

# 3. Форвардинг и NAT (используем state вместо conntrack)
sysctl -w net.ipv4.ip_forward=1
grep -q '^net.ipv4.ip_forward=1' /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf

iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
# Здесь заменили ctstate на state
iptables -A FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
iptables -A FORWARD -m state --state INVALID -j DROP
iptables -A FORWARD -i eth1 -o eth0 -j ACCEPT
iptables -A FORWARD -i eth0 -o eth1 -j ACCEPT
iptables -A FORWARD -p gre -j ACCEPT
iptables -A INPUT -p gre -j ACCEPT

iptables-save > /root/iptables_rules
(crontab -l 2>/dev/null; echo "@reboot /sbin/iptables-restore < /root/iptables_rules") | crontab -

# 4. Установка FRR (OSPF)
log "Установка FRR..."
echo "nameserver 8.8.8.8" > /etc/resolv.conf
cp /etc/apt/sources.list /etc/apt/sources.list.bak
sed -i 's/^deb /#deb /g' /etc/apt/sources.list
echo "deb [trusted=yes] https://archive.debian.org/debian buster main" >> /etc/apt/sources.list

apt update >/dev/null 2>&1
apt install frr -y >/dev/null 2>&1

# 5. Включаем OSPF демон
sed -i 's/^ospfd=no/ospfd=yes/' /etc/frr/daemons
systemctl restart frr

# 6. Настройка OSPF (только eth0, сеть 10.10.10.0/30)
log "Настройка OSPF (только 10.10.10.0/30)..."
vtysh <<EOF
conf t
router ospf
network 10.10.10.0/30 area 0
exit
int eth0
ip ospf authentication message-digest
ip ospf message-digest-key 1 md5 P@ssw0rd
exit
do wr mem
quit
EOF

# 7. Возвращаем репозиторий
mv /etc/apt/sources.list.bak /etc/apt/sources.list
apt update >/dev/null 2>&1

log "BR-FW готов: сеть, NAT, OSPF только на eth0 (10.10.10.0/30)"