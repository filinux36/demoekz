#!/bin/bash
set -euo pipefail

log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

log "Установка Ansible..."
apt-get update -y
apt-get install -y ansible

# Генерация SSH-ключа (если нет)
if [ ! -f /root/.ssh/id_rsa ]; then
    log "Генерация SSH-ключа..."
    ssh-keygen -t rsa -b 2048 -f /root/.ssh/id_rsa -N ""
fi

# Настройка /etc/ansible/hosts
log "Настройка /etc/ansible/hosts..."
cat > /etc/ansible/hosts <<EOF
[clients]
hq-rtr ansible_host=192.168.1.1 ansible_user=net_admin ansible_port=2027
br-rtr ansible_host=10.10.10.1 ansible_user=net_admin ansible_port=2027
br-fw ansible_host=192.168.3.1 ansible_user=net_admin ansible_port=2027
hq-srv ansible_host=192.168.1.2 ansible_user=sshuser ansible_port=2027
hq-cli ansible_host=192.168.2.2 ansible_user=sshuser ansible_port=2027
EOF

log "Ansible готов. Проверка: ansible all -m ping"