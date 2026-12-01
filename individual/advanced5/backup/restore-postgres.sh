#!/bin/sh
# Восстановление в ОТДЕЛЬНУЮ базу и сверка с рабочей: рабочая не перезаписывается.
set -eu
DUMP=${1:?укажите путь к файлу дампа}
SRC=${2:-pdns_db}
DST="${SRC}_restore"

sha256sum -c "$DUMP.sha256"
dropdb   -U postgres --if-exists "$DST"
createdb -U postgres "$DST"
pg_restore -U postgres --exit-on-error -d "$DST" "$DUMP"

echo "--- сверка исходной и восстановленной базы ---"
for db in "$SRC" "$DST"; do
    printf '%-20s зон: %s, записей: %s\n' "$db" \
        "$(psql -U postgres -tAc 'select count(*) from domains' "$db")" \
        "$(psql -U postgres -tAc 'select count(*) from records' "$db")"
done
