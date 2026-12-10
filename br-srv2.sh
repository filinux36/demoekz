#!/bin/bash
set -euo pipefail

DOMAIN_PASS="123qweR%"
REALM="AU-TEAM.IRPO"
DOMAIN="AU-TEAM"
DNS_FORWARDER="192.168.1.2"

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

# 1. Установка
if ! rpm -q task-samba-dc &>/dev/null; then
    apt-get update -y
    apt-get install -y task-samba-dc curl
fi

# 2. Развертывание домена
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

cp -f /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl enable --now samba
systemctl restart samba

# 3. Пользователи и группа
for i in 1 2 3 4 5; do
    samba-tool user create "hquser$i" "$DOMAIN_PASS" 2>/dev/null || true
done
samba-tool group add hq 2>/dev/null || true
samba-tool group addmembers hq hquser1,hquser2,hquser3,hquser4,hquser5 2>/dev/null || true
log "Пользователи и группа готовы"

# 4. Расширение схемы
log "Расширение схемы sudo..."
curl -o /tmp/schema.ActiveDirectory https://raw.githubusercontent.com/sudo-project/sudo/main/docs/schema.ActiveDirectory
sed -i 's/\r$//' /tmp/schema.ActiveDirectory
sed -i 's/DC=X/DC=au-team,DC=irpo/g' /tmp/schema.ActiveDirectory

head -$(grep -B1 -n '^dn:$' /tmp/schema.ActiveDirectory | head -1 | grep -oP '\d+') /tmp/schema.ActiveDirectory > /tmp/attrs.ldif
tail +$(grep -B1 -n '^dn:$' /tmp/schema.ActiveDirectory | head -1 | grep -oP '\d+') /tmp/schema.ActiveDirectory | sed '/^-/d' > /tmp/classes.ldif

ldbadd -H /var/lib/samba/private/sam.ldb /tmp/attrs.ldif --option="dsdb:schema update allowed"=true 2>/dev/null || true
ldbmodify -H /var/lib/samba/private/sam.ldb /tmp/classes.ldif --option="dsdb:schema update allowed"=true 2>/dev/null || true

# 5. Создание правила
log "Создание правила hq_rules..."
systemctl stop samba
samba-tool ou add 'ou=sudoers' 2>/dev/null || true
ldbdel -H /var/lib/samba/private/sam.ldb "CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo" 2>/dev/null || true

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

ldbadd -H /var/lib/samba/private/sam.ldb /tmp/hq_rules.ldif
systemctl start samba

log "Проверка:"
ldbsearch -H /var/lib/samba/private/sam.ldb "CN=hq_rules,OU=sudoers,DC=au-team,DC=irpo" | grep sudoCommand || warn "Правило не найдено"

log "BR-SRV готов!"