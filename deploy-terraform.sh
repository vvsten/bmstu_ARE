#!/usr/bin/env bash
set -euo pipefail

# ── Параметры ──────────────────────────────────────────────────────
CLUSTER_NAME="akub"
IMAGE_NAME="acme-audio-transcriber:latest"
TERRAFORM_DIR="$(cd "$(dirname "$0")" && pwd)/terraform"
CHART_DIR="$(cd "$(dirname "$0")" && pwd)/helm-chart"
KUBE_NAMESPACE="audio-service"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

# ── Проверка зависимостей ──────────────────────────────────────────
for cmd in docker kind kubectl helm terraform; do
    command -v "$cmd" &>/dev/null || error "Не найдена команда: $cmd. Установите её перед запуском."
done

# ── Сборка Docker-образа ───────────────────────────────────────────
info "Сборка Docker-образа ${IMAGE_NAME} ..."
docker build -t "${IMAGE_NAME}" "$(dirname "$0")" || error "Ошибка сборки Docker-образа"

# ── Инициализация Terraform ────────────────────────────────────────
info "Инициализация Terraform ..."
cd "${TERRAFORM_DIR}"
terraform init || error "Ошибка инициализации Terraform"

# ── Управление кластером через Terraform ───────────────────────────
if kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$"; then
    warn "Кластер '${CLUSTER_NAME}' уже существует. Удаляю и создаю заново ..."
    terraform destroy -auto-approve || warn "Ошибка удаления кластера через Terraform"
    kind delete cluster --name "${CLUSTER_NAME}" || true
fi

info "Создание кластера '${CLUSTER_NAME}' через Terraform ..."
terraform apply -auto-approve || error "Ошибка создания кластера через Terraform"

info "Кластер '${CLUSTER_NAME}' создан."

# ── Настройка KUBECONFIG ──────────────────────────────────────────
export KUBECONFIG="${HOME}/.kube/kind-config-${CLUSTER_NAME}.yaml"

# ── Загрузка образа в кластер ──────────────────────────────────────
info "Загрузка Docker-образа в кластер ..."
kind load docker-image "${IMAGE_NAME}" --name "${CLUSTER_NAME}"

# ── Развёртывание через Helm ───────────────────────────────────────
if [ "${DEPLOY_APP:-true}" = "true" ]; then
    info "Развёртывание приложения через Helm чарт ..."

    # Создаём namespace если не существует
    kubectl create namespace "${KUBE_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null || true

    # Помечаем namespace для Helm
    kubectl label namespace "${KUBE_NAMESPACE}" app.kubernetes.io/managed-by=Helm --overwrite 2>/dev/null || true
    kubectl annotate namespace "${KUBE_NAMESPACE}" meta.helm.sh/release-name="audio-transcriber" meta.helm.sh/release-namespace="${KUBE_NAMESPACE}" --overwrite 2>/dev/null || true

    # Развёртывание Helm чарта
    helm upgrade --install "audio-transcriber" "${CHART_DIR}" \
        --namespace "${KUBE_NAMESPACE}" \
        --create-namespace \
        --set image.repository="${IMAGE_NAME%:*}" \
        --set image.tag="${IMAGE_NAME##*:}" \
        --wait --timeout 300s

    info "Развёртывание завершено."
else
    warn "Развёртывание приложения пропущено (DEPLOY_APP=false)."
fi

# ── Вывод статуса ──────────────────────────────────────────────────
echo ""
info "Статус подов:"
kubectl get pods -n "${KUBE_NAMESPACE}"

echo ""
info "Сервисы:"
kubectl get svc -n "${KUBE_NAMESPACE}"

echo ""
info "Gateway:"
kubectl get gateway -n "${KUBE_NAMESPACE}"

echo ""
info "HTTPRoute:"
kubectl get httproute -n "${KUBE_NAMESPACE}"

echo ""
info "────────────────────────────────────────────────────────────────"
info "Health:  http://localhost:8000/health"
info "Swagger UI:           http://localhost:8000/docs"
info "────────────────────────────────────────────────────────────────"
echo ""

# ── Команды для удобства ──────────────────────────────────────────
echo ""
info "Полезные команды:"
info "  kubectl --kubeconfig=${KUBECONFIG} get pods -n ${KUBE_NAMESPACE}"
info "  export KUBECONFIG=${KUBECONFIG} && kubectl get all -n ${KUBE_NAMESPACE}"
echo ""
info "Или вручную: kind delete cluster --name ${CLUSTER_NAME}"
echo ""
