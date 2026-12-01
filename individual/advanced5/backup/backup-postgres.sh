#!/bin/sh
# Резервная копия базы PowerDNS в формате custom + контрольная сумма.
set -eu
DB=${1:-pdns_db}
DIR=${BACKUP_DIR:-/root/backups/postgresql}
STAMP=$(date +%Y%m%d-%H%M%S)
FILE="$DIR/${DB}-${STAMP}.dump"

mkdir -p "$DIR"
pg_dump -U postgres -Fc "$DB" > "$FILE"
sha256sum "$FILE" > "$FILE.sha256"
ln -sf "$FILE" "$DIR/${DB}-latest.dump"

ls -lh "$FILE"
cat "$FILE.sha256"
