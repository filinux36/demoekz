#!/bin/bash
set -euo pipefail

DOMAIN="au-team.irpo"
WORKGROUP="AU-TEAM"
HOSTNAME="hq-cli"
ADMIN_PASS="123qweR%"
DC_IP="192.168.3.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка пакетов (включая libnss-role и libsss_sudo)
log "Установка пакетов..."
apt-get update -y
apt-get install -y task-auth-ad-sssd admc sudo libsss_sudo libnss-role

# 2. Настройка DNS (чтобы клиент видел DC)
log "Настройка DNS..."
IFACE=$(ip -br a | grep -v "lo" | grep -v "enp0s8" | awk '{print $1}' | head -n 1)
if [ -n "$IFACE" ]; then
    mkdir -p "/etc/net/ifaces/$IFACE"
    cat > "/etc/net/ifaces/$IFACE/resolv.conf" <<EOF
nameserver $DC_IP
search $DOMAIN
EOF
    resolvconf -u 2>/dev/null || true
    log "DNS настроен на $DC_IP (интерфейс $IFACE)"
else
    warn "Не удалось определить интерфейс, DNS может быть не настроен"
fi

# 3. Ввод в домен
log "Ввод машины в домен..."
if system-auth status 2>/dev/null | grep -q "ad $DOMAIN"; then
    warn "Машина уже введена в домен"
else
    system-auth write ad "$DOMAIN" "$HOSTNAME" "$WORKGROUP" administrator "$ADMIN_PASS"
    log "Машина введена в домен"
fi

# 4. Настройка SSSD для sudo
log "Настройка SSSD..."
sed -i 's/^services = .*/services = nss, pam, sudo/' /etc/sssd/sssd.conf
grep -q "sudo_provider" /etc/sssd/sssd.conf || sed -i '/^\[domain\/AU-TEAM.IRPO\]/a sudo_provider = ad' /etc/sssd/sssd.conf

# 5. nsswitch.conf
sed -i 's/^sudoers:.*/sudoers: files sss/' /etc/nsswitch.conf
log "nsswitch.conf настроен"

# 6. Включение модуля libnss-role и привязка группы hq к wheel
log "Настройка libnss-role..."
control libnss-role 2>/dev/null || true
roleadd hq wheel 2>/dev/null || warn "roleadd: возможно, роль уже добавлена"
control libnss-role restart 2>/dev/null || systemctl restart libnss-role 2>/dev/null || true

# 7. Перезапуск SSSD и очистка кэша
log "Перезапуск SSSD..."
sss_cache -E 2>/dev/null || true
systemctl restart sssd

# 8. Проверка
log "Проверка статуса..."
system-auth status || true
systemctl is-active sssd && log "SSSD активен" || warn "SSSD не запущен"

log "HQ-CLI готов! Перезагрузите машину (reboot) и войдите под hquser1."
log "После входа проверьте: id и sudo id"