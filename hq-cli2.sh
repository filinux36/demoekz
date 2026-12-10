#!/bin/bash
set -euo pipefail

DOMAIN="au-team.irpo"
WORKGROUP="AU-TEAM"
HOSTNAME="hq-cli"
ADMIN_PASS="123qweR%"
DC_IP="192.168.3.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка пакетов
apt-get update -y
apt-get install -y task-auth-ad-sssd admc sudo libsss_sudo

# 2. Настройка DNS
IFACE=$(ip -br a | grep -v "lo" | grep -v "enp0s8" | awk '{print $1}' | head -n 1)
mkdir -p "/etc/net/ifaces/$IFACE"
cat > "/etc/net/ifaces/$IFACE/resolv.conf" <<EOF
nameserver $DC_IP
search $DOMAIN
EOF
resolvconf -u 2>/dev/null || true

# 3. Ввод в домен
if ! system-auth status 2>/dev/null | grep -q "ad $DOMAIN"; then
    system-auth write ad "$DOMAIN" "$HOSTNAME" "$WORKGROUP" administrator "$ADMIN_PASS"
    log "Машина введена в домен"
fi

# 4. Настройка SSSD
sed -i 's/^services = .*/services = nss, pam, sudo/' /etc/sssd/sssd.conf
grep -q "sudo_provider" /etc/sssd/sssd.conf || sed -i '/^\[domain\/AU-TEAM.IRPO\]/a sudo_provider = ad' /etc/sssd/sssd.conf

# 5. nsswitch.conf (то, о чем вы просили)
sed -i 's/^sudoers:.*/sudoers: files sss/' /etc/nsswitch.conf
log "nsswitch.conf настроен для sss"

# 6. Перезапуск
sss_cache -E 2>/dev/null || true
systemctl restart sssd

log "HQ-CLI готов! Перезагрузите машину и зайдите под hquser1."