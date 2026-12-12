#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }

log "Настройка BR-FW..."
hostnamectl set-hostname "br-fw.au-team.irpo"
grep -q "br-fw.au-team.irpo" /etc/hosts || echo "127.0.1.1 br-fw.au-team.irpo" >> /etc/hosts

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

sysctl -w net.ipv4.ip_forward=1
grep -q '^net.ipv4.ip_forward=1' /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf

iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
iptables -A FORWARD -m conntrack --ctstate INVALID -j DROP
iptables -A FORWARD -i eth1 -o eth0 -j ACCEPT
iptables -A FORWARD -i eth0 -o eth1 -j ACCEPT
iptables -A FORWARD -p gre -j ACCEPT
iptables -A INPUT -p gre -j ACCEPT

iptables-save > /root/iptables_rules
(crontab -l 2>/dev/null; echo "@reboot /sbin/iptables-restore < /root/iptables_rules") | crontab -

log "BR-FW настроен (внутренний 192.168.3.1, внешний 10.10.10.2)"