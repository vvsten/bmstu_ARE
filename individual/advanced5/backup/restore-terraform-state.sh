#!/bin/sh
# Восстановление состояния Terraform во временный каталог и сверка состава.
set -eu
FILE=${1:?укажите файл состояния}
TF_DIR=${2:-terraform}
TEST_DIR=$(mktemp -d)

sha256sum -c "$FILE.sha256"
cp "$TF_DIR"/*.tf "$TEST_DIR"/
cp "$FILE" "$TEST_DIR/terraform.tfstate"

cd "$TEST_DIR"
terraform init -input=false >/dev/null
echo "--- ресурсы в восстановленном состоянии ---"
terraform state list
echo "--- выходные значения ---"
terraform output

echo "каталог проверки: $TEST_DIR (удалите вручную после сверки)"
