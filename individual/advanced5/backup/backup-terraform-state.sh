#!/bin/sh
# Снимок состояния Terraform. Сам state в репозиторий не коммитится.
set -eu
TF_DIR=${1:-terraform}
DIR=${BACKUP_DIR:-/root/backups/terraform}
STAMP=$(date +%Y%m%d-%H%M%S)
FILE="$DIR/akub-terraform-${STAMP}.tfstate"

mkdir -p "$DIR"
( cd "$TF_DIR" && terraform state pull ) > "$FILE"
sha256sum "$FILE" > "$FILE.sha256"
ln -sf "$FILE" "$DIR/akub-terraform-latest.tfstate"

echo "ресурсов в снимке: $(python3 -c "import json;print(len(json.load(open('$FILE'))['resources']))")"
ls -lh "$FILE"
