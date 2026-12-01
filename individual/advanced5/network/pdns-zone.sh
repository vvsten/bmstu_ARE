#!/bin/sh
# Зона bmstu.edu в PowerDNS: инфраструктурные записи и wildcard для сервисов srv.
set -eu
ZONE=bmstu.edu
PVE=172.16.0.10
SRV=172.16.0.11
GIT=172.16.0.12

pdnsutil create-zone "$ZONE" ns1."$ZONE" 2>/dev/null || echo "зона $ZONE уже существует"
pdnsutil add-record "$ZONE" ns1    A "$PVE"
pdnsutil add-record "$ZONE" @      A "$PVE"
pdnsutil add-record "$ZONE" srv    A "$SRV"
pdnsutil add-record "$ZONE" git    A "$GIT"
pdnsutil add-record "$ZONE" '*.srv' A "$SRV"
pdnsutil rectify-zone "$ZONE"
pdnsutil list-zone "$ZONE"

echo "--- проверка разрешения имён ---"
for name in "$ZONE" srv."$ZONE" git."$ZONE" voiceapi.srv."$ZONE"; do
    printf '%-28s -> ' "$name"
    dig +short "$name" @"$PVE" || echo "НЕ РАЗРЕШЕНО"
done
