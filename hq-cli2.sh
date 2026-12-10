#!/bin/bash
set -euo pipefail

DOMAIN="au-team.irpo"
WORKGROUP="AU-TEAM"
HOSTNAME="hq-cli"
ADMIN_PASS="123qweR%"
DC_IP="192.168.3.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Обход конфликта пакетов alterator (частая проблема в ALT Linux)
log "Обход конфликта пакетов alterator..."
apt-get download alterator-datetime-functions 2>/dev/null || true
if ls alterator-datetime-functions*.rpm >/dev/null 2>&1; then
    rpm -Uvh --replacefiles --replacepkgs alterator-datetime-functions*.rpm 2>/dev/null || true
    rm -f alterator-datetime-functions*.rpm
fi

# 2. Установка пакетов
log "Установка пакетов (это может занять время)..."
apt-get update -y
apt-get install -y task-auth-ad-sssd admc sudo libsss_sudo libnss-role || apt-get install -f -y

# 3. Настройка DNS (перенаправляем на BR-SRV)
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

# 4. Ввод в домен (без GUI)
log "Ввод машины в домен..."
if system-auth status 2>/dev/null | grep -q "ad $DOMAIN"; then
    warn "Машина уже введена в домен"
else
    system-auth write ad "$DOMAIN" "$HOSTNAME" "$WORKGROUP" administrator "$ADMIN_PASS"
    log "Машина введена в домен"
fi

# 5. Настройка SSSD
log "Настройка SSSD..."
# Добавляем user = root (частая причина Offline в ALT Linux)
grep -q "^user = root" /etc/sssd/sssd.conf || sed -i '/^\[sssd\]/a user = root' /etc/sssd/sssd.conf
# Настраиваем сервисы
sed -i 's/^services = .*/services = nss, pam, sudo/' /etc/sssd/sssd.conf
grep -q "sudo_provider" /etc/sssd/sssd.conf || sed -i '/^\[domain\/AU-TEAM.IRPO\]/a sudo_provider = ad' /etc/sssd/sssd.conf
# Добавляем create_homedir для автосоздания папок
grep -q "create_homedir" /etc/sssd/sssd.conf || sed -i '/^\[domain\/AU-TEAM.IRPO\]/a create_homedir = true' /etc/sssd/sssd.conf

# 6. nsswitch.conf
sed -i 's/^sudoers:.*/sudoers: files sss/' /etc/nsswitch.conf

# 7. Включение модуля libnss-role и привязка группы hq к wheel
log "Настройка libnss-role..."
control libnss-role 2>/dev/null || true
roleadd hq wheel 2>/dev/null || warn "roleadd: возможно, роль уже добавлена"

# 8. Настройка SSSD Sudo (без конфликта сокета)
log "Настройка SSSD Sudo..."
# Отключаем сокет, чтобы он не конфликтовал с services = sudo
systemctl disable --now sssd-sudo.socket 2>/dev/null || true
systemctl mask sssd-sudo.socket 2>/dev/null || true

# 9. Запуск SSSD
log "Запуск SSSD..."
systemctl restart sssd
sleep 3

# 10. Создаем домашнюю директорию для hquser1 (если SSSD не успел)
UID_VAL=$(id -u hquser1 2>/dev/null || echo "")
GID_VAL=$(id -g hquser1 2>/dev/null || echo "")
if [ -n "$UID_VAL" ] && [ -n "$GID_VAL" ]; then
    mkdir -p "/home/AU-TEAM.IRPO/hquser1"
    chown "$UID_VAL:$GID_VAL" "/home/AU-TEAM.IRPO/hquser1"
    log "Домашняя директория для hquser1 создана."
fi

# 11. Проверка
log "Проверка пользователя hquser1:"
if getent passwd hquser1 >/dev/null; then
    log "Пользователь hquser1 найден в домене!"
else
    warn "Пользователь пока не виден. Подождите 10-15 секунд и проверьте: getent passwd hquser1"
fi

log "HQ-CLI готов! Перезагрузите машину (reboot) и войдите под hquser1 (пароль 123qweR%)."