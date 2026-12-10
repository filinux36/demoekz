#!/bin/bash
set -euo pipefail

DOMAIN_PASS="123qweR%"
REALM="AU-TEAM.IRPO"
DOMAIN="AU-TEAM"
DNS_FORWARDER="192.168.1.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка пакетов
if ! rpm -q task-samba-dc &>/dev/null; then
    apt-get update -y
    apt-get install -y task-samba-dc curl
fi

# 2. Очистка старых данных (если были)
systemctl stop samba 2>/dev/null || true
rm -f /etc/samba/smb.conf
rm -rf /var/lib/samba/private
rm -rf /var/lib/samba/sysvol
rm -rf /var/lib/samba/*.tdb

# 3. Развертывание домена
log "Развертывание домена..."
samba-tool domain provision \
    --realm="$REALM" --domain="$DOMAIN" \
    --adminpass="$DOMAIN_PASS" --server-role=dc \
    --dns-backend=SAMBA_INTERNAL \
    --option="dns forwarder = $DNS_FORWARDER"

# 4. Настройка Kerberos и Samba
cp -f /var/lib/samba/private/krb5.conf /etc/krb5.conf
sed -i '/\[global\]/a \    interfaces = lo enp0s3\n    bind interfaces only = yes' /etc/samba/smb.conf
systemctl enable --now samba
systemctl restart samba

# 5. Создание пользователей и группы
log "Создание пользователей..."
for i in 1 2 3 4 5; do
    samba-tool user create "hquser$i" "$DOMAIN_PASS" 2>/dev/null || true
done
samba-tool group add hq 2>/dev/null || true
samba-tool group addmembers hq hquser1,hquser2,hquser3,hquser4,hquser5 2>/dev/null || true

# 6. Скачивание схемы sudo
log "Расширение схемы sudo..."
curl -o /tmp/schema.ActiveDirectory https://raw.githubusercontent.com/sudo-project/sudo/main/docs/schema.ActiveDirectory
sed -i 's/\r$//' /tmp/schema.ActiveDirectory
sed -i 's/DC=X/DC=au-team,DC=irpo/g' /tmp/schema.ActiveDirectory

# 7. Разделение на атрибуты и классы
head -$(grep -B1 -n '^dn:$' /tmp/schema.ActiveDirectory | head -1 | grep -oP '\d+') /tmp/schema.ActiveDirectory > /tmp/attrs.ldif
tail +$(grep -B1 -n '^dn:$' /tmp/schema.ActiveDirectory | head -1 | grep -oP '\d+') /tmp/schema.ActiveDirectory | sed '/^-/d' > /tmp/classes.ldif

# 8. Применение схемы (с остановкой Samba)
systemctl stop samba
ldbadd -H /var/lib/samba/private/sam.ldb /tmp/attrs.ldif --option="dsdb:schema update allowed"=true
ldbmodify -H /var/lib/samba/private/sam.ldb /tmp/classes.ldif --option="dsdb:schema update allowed"=true

# 9. Создание правила hq_rules
log "Создание правила hq_rules..."
samba-tool ou add 'ou=sudoers' 2>/dev/null || true
cat > /tmp/hq_rules.ldif <<EOF
dn: CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo
changetype: add
objectClass: top
objectClass: sudoRole
cn: hq_rules
sudoUser: %hq
sudoHost: ALL
sudoCommand: /usr/bin/id
sudoCommand: /bin/grep
sudoCommand: /bin/cat
EOF

ldbdel -H /var/lib/samba/private/sam.ldb "CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo" 2>/dev/null || true
ldbadd -H /var/lib/samba/private/sam.ldb /tmp/hq_rules.ldif

# 10. Запуск и проверка
systemctl start samba
log "Проверка правила:"
ldbsearch -H /var/lib/samba/private/sam.ldb "CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo" sudoCommand | grep sudoCommand || warn "Правило не найдено"

log "BR-SRV готов!"