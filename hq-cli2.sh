#!/bin/bash
set -euo pipefail

DOMAIN="au-team.irpo"
WORKGROUP="AU-TEAM"
HOSTNAME="hq-cli"
ADMIN_PASS="123qweR%"
DC_IP="192.168.3.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Обход конфликта пакетов alterator
log "Обход конфликта пакетов alterator..."
apt-get download alterator-datetime-functions 2>/dev/null || true
if ls alterator-datetime-functions*.rpm >/dev/null 2>&1; then
    rpm -Uvh --replacefiles --replacepkgs alterator-datetime-functions*.rpm 2>/dev/null || true
    rm -f alterator-datetime-functions*.rpm
fi

# 2. Установка пакетов (включая новые sssd-pac и sssd-ad)
log "Установка пакетов..."
apt-get update -y
apt-get install -y task-auth-ad-sssd admc sudo libsss_sudo libnss-role
apt-get install -y libsss_sudo sssd-pac sssd-ad
apt-get install -f -y || true

# 3. Настройка DNS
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
fi

# 4. Ввод в домен
log "Ввод машины в домен..."
if system-auth status 2>/dev/null | grep -q "ad $DOMAIN"; then
    warn "Машина уже введена в домен"
else
    system-auth write ad "$DOMAIN" "$HOSTNAME" "$WORKGROUP" administrator "$ADMIN_PASS"
    log "Машина введена в домен"
fi

# 5. Настройка SSSD (ПРАВИМ КОНФИГ)
log "Настройка SSSD..."

# Удаляем старые настройки, чтобы не было дублей
sed -i '/^services = /d' /etc/sssd/sssd.conf
sed -i '/^debug_level = /d' /etc/sssd/sssd.conf
sed -i '/^sudo_provider = /d' /etc/sssd/sssd.conf
sed -i '/^ldap_sudo_search_base = /d' /etc/sssd/sssd.conf
sed -i '/^ldap_sudo_full_refresh_interval = /d' /etc/sssd/sssd.conf

# Добавляем services и [sudo]
# Ищем [sssd] и добавляем после него services
sed -i '/^\[sssd\]/a services = nss, pam, sudo' /etc/sssd/sssd.conf
# Добавляем секцию [sudo], если её нет
grep -q "^\[sudo\]" /etc/sssd/sssd.conf || echo -e "\n[sudo]" >> /etc/sssd/sssd.conf

# Вносим изменения в секцию домена
# Ищем [domain/AU-TEAM.IRPO] и добавляем после него нужные строки
sed -i '/^\[domain\/AU-TEAM.IRPO\]/a \
sudo_provider = ad\n\
ldap_sudo_search_base = OU=sudoers,DC=au-team,DC=irpo\n\
ldap_sudo_full_refresh_interval = 60\n\
debug_level = 6' /etc/sssd/sssd.conf

# 6. Настройка nsswitch.conf
log "Настройка nsswitch.conf..."
# Добавляем sudoers: files sss, если её нет или она неверная
if ! grep -q "^sudoers:.*sss" /etc/nsswitch.conf; then
    sed -i 's/^sudoers:.*/sudoers: files sss/' /etc/nsswitch.conf
    grep -q "^sudoers:" /etc/nsswitch.conf || echo "sudoers: files sss" >> /etc/nsswitch.conf
fi

# 7. Настройка libnss-role
log "Настройка libnss-role..."
control libnss-role 2>/dev/null || true
roleadd hq wheel 2>/dev/null || warn "roleadd: возможно, роль уже добавлена"

# 8. Отключение конфликтующего сокета и запуск SSSD
log "Перезапуск SSSD..."
systemctl disable --now sssd-sudo.socket 2>/dev/null || true
systemctl mask sssd-sudo.socket 2>/dev/null || true
systemctl restart sssd
sleep 3

# 9. Создаем домашнюю директорию (на всякий случай)
UID_VAL=$(id -u hquser1 2>/dev/null || echo "")
GID_VAL=$(id -g hquser1 2>/dev/null || echo "")
if [ -n "$UID_VAL" ] && [ -n "$GID_VAL" ]; then
    mkdir -p "/home/AU-TEAM.IRPO/hquser1"
    chown "$UID_VAL:$GID_VAL" "/home/AU-TEAM.IRPO/hquser1"
    log "Домашняя директория для hquser1 создана."
fi

# 10. Проверка
log "Проверка пользователя hquser1:"
if getent passwd hquser1 >/dev/null; then
    log "Пользователь hquser1 найден в домене!"
else
    warn "Пользователь пока не виден. Подождите 10-15 секунд и проверьте: getent passwd hquser1"
fi

log "HQ-CLI готов! Перезагрузите машину (reboot) и войдите под hquser1 (пароль 123qweR%)."