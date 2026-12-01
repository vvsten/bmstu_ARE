#!/bin/sh
# Изоляция сред dev / staging / prod: транзит между подсетями запрещён.
set -eu
DEV_BR=vmbr1;   DEV_NET=172.16.10.0/24
STAGE_BR=vmbr2; STAGE_NET=172.16.20.0/24
PROD_BR=vmbr3;  PROD_NET=172.16.30.0/24

iptables -P FORWARD DROP

for pair in "$DEV_BR $DEV_NET" "$STAGE_BR $STAGE_NET" "$PROD_BR $PROD_NET"; do
    set -- $pair
    iptables -C FORWARD -i "$1" -o "$1" -j ACCEPT 2>/dev/null || \
        iptables -A FORWARD -i "$1" -o "$1" -j ACCEPT
done

block() {
    iptables -C FORWARD -s "$1" -d "$2" -j DROP 2>/dev/null || \
        iptables -A FORWARD -s "$1" -d "$2" -j DROP
}
block "$DEV_NET"   "$STAGE_NET"; block "$STAGE_NET" "$DEV_NET"
block "$DEV_NET"   "$PROD_NET";  block "$PROD_NET"  "$DEV_NET"
block "$STAGE_NET" "$PROD_NET";  block "$PROD_NET"  "$STAGE_NET"

iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
    iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

iptables -S FORWARD
