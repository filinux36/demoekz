#!/bin/bash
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
    apt-get install -y task-samba-dc
    log "task-samba-dc установлен"
fi

# 2. Развертывание домена
if [ ! -f /etc/samba/smb.conf ]; then
    rm -f /etc/samba/smb.conf
    samba-tool domain provision \
        --realm="$REALM" --domain="$DOMAIN" \
        --adminpass="$DOMAIN_PASS" --server-role=dc \
        --dns-backend=SAMBA_INTERNAL \
        --option="dns forwarder = $DNS_FORWARDER"
    log "Домен развернут"
fi

# 3. Копирование krb5.conf
[ -f /var/lib/samba/private/krb5.conf ] && cp -f /var/lib/samba/private/krb5.conf /etc/krb5.conf
log "krb5.conf обновлен"

# 4. Настройка smb.conf (интерфейсы)
if ! grep -q "bind interfaces only" /etc/samba/smb.conf; then
    sed -i '/\[global\]/a \    interfaces = lo enp0s3\n    bind interfaces only = yes' /etc/samba/smb.conf
    systemctl restart samba
    log "Интерфейсы в smb.conf настроены"
fi
systemctl enable --now samba

# 5. Создание пользователей и группы
log "Создание пользователей..."
for i in 1 2 3 4 5; do
    samba-tool user create "hquser$i" "$DOMAIN_PASS" 2>/dev/null || warn "hquser$i уже есть"
done

if ! samba-tool group list | grep -q "^hq$"; then
    samba-tool group add hq
    log "Группа hq создана"
fi
samba-tool group addmembers hq hquser1,hquser2,hquser3,hquser4,hquser5 2>/dev/null || true

# 6. Установка схемы sudo
if ! rpm -q sudo-samba-schema &>/dev/null; then
    apt-repo add rpm http://altrepo.ru/local-p10 noarch local-p10 || true
    apt-get update -y
    apt-get install -y sudo-samba-schema
fi

# Применение схемы (автоматически)
if [ ! -f /var/lib/samba/private/sudo-schema.stamp ]; then
    printf "yes\n%s\n" "$DOMAIN_PASS" | sudo-schema-apply || warn "Схема уже применена"
fi

# 7. Создание правила hq_rules через LDIF
log "Создание правила sudo..."
cat > /tmp/hq_rules.ldif <<EOF
dn: CN=hq_rules,CN=sudoers,DC=au-team,DC=irpo
objectClass: top
objectClass: sudoRole
cn: hq_rules
sudoHost: ALL
sudoUser: %hq
sudoCommand: /usr/bin/id
sudoCommand: /bin/grep
sudoCommand: /bin/cat
EOF

# Добавляем или обновляем правило
if ldbsearch -H /var/lib/samba/private/sam.ldb "CN=hq_rules,CN=sudoers,DC=au-team,DC=irpo" &>/dev/null; then
    ldbmodify -H /var/lib/samba/private/sam.ldb <<EOF
dn: CN=hq_rules,CN=sudoers,DC=au-team,DC=irpo
changetype: modify
replace: sudoCommand
sudoCommand: /usr/bin/id
sudoCommand: /bin/grep
sudoCommand: /bin/cat
-
EOF
    log "Правило hq_rules обновлено"
else
    ldbadd -H /var/lib/samba/private/sam.ldb /tmp/hq_rules.ldif
    log "Правило hq_rules создано"
fi

systemctl restart samba
log "BR-SRV готов!"