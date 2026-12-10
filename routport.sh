#!/bin/bash
set -euo pipefail

HOSTNAME=$(hostname -s)
log()  { echo -e "\e[32m[OK]\e[0m $*"; }
warn() { echo -e "\e[33m[WARN]\e[0m $*"; }

log "Настройка проброса портов на $HOSTNAME..."

if [ "$HOSTNAME" == "hq-rtr" ]; then
    # HQ-RTR: Внешний IP 172.16.1.2, сервер HQ-SRV 192.168.1.2
    log "Создание правил для HQ-RTR (HQ-SRV)..."
    
    # Проброс веб-приложения (8080 -> 80)
    iptables -t nat -C PREROUTING -d 172.16.1.2 -p tcp --dport 8080 -j DNAT --to-destination 192.168.1.2:80 2>/dev/null || \
    iptables -t nat -A PREROUTING -d 172.16.1.2 -p tcp --dport 8080 -j DNAT --to-destination 192.168.1.2:80
    log "Проброс 8080 -> 192.168.1.2:80"

    # Проброс SSH (2027 -> 2027)
    iptables -t nat -C PREROUTING -d 172.16.1.2 -p tcp --dport 2027 -j DNAT --to-destination 192.168.1.2:2027 2>/dev/null || \
    iptables -t nat -A PREROUTING -d 172.16.1.2 -p tcp --dport 2027 -j DNAT --to-destination 192.168.1.2:2027
    log "Проброс 2027 -> 192.168.1.2:2027"

elif [ "$HOSTNAME" == "br-rtr" ]; then
    # BR-RTR: Внешний IP 172.16.2.2, сервер BR-SRV 192.168.3.2
    log "Создание правил для BR-RTR (BR-SRV)..."
    
    # Проброс Docker-приложения (8080 -> 8080)
    iptables -t nat -C PREROUTING -d 172.16.2.2 -p tcp --dport 8080 -j DNAT --to-destination 192.168.3.2:8080 2>/dev/null || \
    iptables -t nat -A PREROUTING -d 172.16.2.2 -p tcp --dport 8080 -j DNAT --to-destination 192.168.3.2:8080
    log "Проброс 8080 -> 192.168.3.2:8080"

    # Проброс SSH (2027 -> 2027)
    iptables -t nat -C PREROUTING -d 172.16.2.2 -p tcp --dport 2027 -j DNAT --to-destination 192.168.3.2:2027 2>/dev/null || \
    iptables -t nat -A PREROUTING -d 172.16.2.2 -p tcp --dport 2027 -j DNAT --to-destination 192.168.3.2:2027
    log "Проброс 2027 -> 192.168.3.2:2027"

else
    warn "Неизвестный хост $HOSTNAME. Пропуск."
    exit 1
fi

# Сохранение правил
iptables-save > /root/iptables_rules
log "Правила сохранены в /root/iptables_rules"

log "Проверка (iptables -t nat -L PREROUTING -n):"
iptables -t nat -L PREROUTING -n