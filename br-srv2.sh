#!/bin/bash
# BR-SRV: Samba DC + sudo schema + hq_rules (Final)

set -euo pipefail

DOMAIN_PASS="123qweR%"
REALM="AU-TEAM.IRPO"
DOMAIN="AU-TEAM"
DNS_FORWARDER="192.168.1.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка task-samba-dc
if ! rpm -q task-samba-dc &>/dev/null; then
    apt-get update -y
    apt-get install -y task-samba-dc curl
    log "task-samba-dc и curl установлены"
fi

# 2. Развертывание домена (если конфиг не создан или неверный)
if [ ! -f /etc/samba/smb.conf ] || ! grep -q "server role = active directory domain controller" /etc/samba/smb.conf; then
    systemctl stop samba 2>/dev/null || true
    rm -f /etc/samba/smb.conf
    rm -rf /var/lib/samba/private
    rm -rf /var/lib/samba/sysvol
    
    samba-tool domain provision \
        --realm="$REALM" --domain="$DOMAIN" \
        --adminpass="$DOMAIN_PASS" --server-role=dc \
        --dns-backend=SAMBA_INTERNAL \
        --option="dns forwarder = $DNS_FORWARDER"
    log "Домен развернут"
fi

# 3. Копирование krb5.conf
cp -f /var/lib/samba/private/krb5.conf /etc/krb5.conf
log "krb5.conf обновлен"

# 4. Настройка интерфейсов в smb.conf
if ! grep -q "bind interfaces only" /etc/samba/smb.conf; then
    sed -i '/\[global\]/a \    interfaces = lo enp0s3\n    bind interfaces only = yes' /etc/samba/smb.conf
fi

# 5. Запуск Samba
systemctl enable --now samba
systemctl restart samba
log "Samba запущена"

# 6. Создание пользователей и группы
log "Создание пользователей..."
for i in 1 2 3 4 5; do
    samba-tool user create "hquser$i" "$DOMAIN_PASS" 2>/dev/null || warn "hquser$i уже есть"
done

if ! samba-tool group list | grep -q "^hq$"; then
    samba-tool group add hq
    log "Группа hq создана"
fi
samba-tool group addmembers hq hquser1,hquser2,hquser3,hquser4,hquser5 2>/dev/null || true

# 7. РУЧНОЕ РАСШИРЕНИЕ СХЕМЫ SUDO (без wget и sudo-schema-apply)
log "Ручное расширение схемы sudo..."
curl -o /tmp/schema.ActiveDirectory https://raw.githubusercontent.com/sudo-project/sudo/main/docs/schema.ActiveDirectory
sed -i 's/\r$//' /tmp/schema.ActiveDirectory
sed -i 's/DC=X/DC=au-team,DC=irpo/g' /tmp/schema.ActiveDirectory

# Разделяем файл на атрибуты и классы
head -$(grep -B1 -n '^dn:$' /tmp/schema.ActiveDirectory | head -1 | grep -oP '\d+') /tmp/schema.ActiveDirectory > /tmp/attrs.ldif
tail +$(grep -B1 -n '^dn:$' /tmp/schema.ActiveDirectory | head -1 | grep -oP '\d+') /tmp/schema.ActiveDirectory | sed '/^-/d' > /tmp/classes.ldif

# Применяем схему
ldbadd -H /var/lib/samba/private/sam.ldb /tmp/attrs.ldif --option="dsdb:schema update allowed"=true || warn "Атрибуты схемы уже добавлены"
ldbmodify -H /var/lib/samba/private/sam.ldb /tmp/classes.ldif --option="dsdb:schema update allowed"=true || warn "Классы схемы уже добавлены"
log "Схема sudo расширена"

# 8. Создание правила hq_rules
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

# Удаляем старое правило, если оно было битым, и создаем заново
ldbdel -H /var/lib/samba/private/sam.ldb "CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo" 2>/dev/null || true
ldbadd -H /var/lib/samba/private/sam.ldb /tmp/hq_rules.ldif

# 9. Проверка
log "Проверка правила:"
ldbsearch -H /var/lib/samba/private/sam.ldb "CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo" sudoCommand || warn "Правило не найдено"

systemctl restart samba
log "BR-SRV готов!"