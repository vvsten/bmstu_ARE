#!/usr/bin/env bash
set -euo pipefail

# ── Параметры ──────────────────────────────────────────────────────
CLUSTER_NAME="akub"
IMAGE_NAME="acme-audio-transcriber:latest"
KUBE_NAMESPACE="audio-service"
ARGOCD_VERSION="v2.13.2"
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
ARGOCD_UI_PORT=8080

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }



# ── Проверка зависимостей ──────────────────────────────────────────
for cmd in docker kind kubectl git; do
    command -v "$cmd" &>/dev/null || error "Не найдена команда: $cmd. Установите её перед запуском."
done

# ── Сборка Docker-образа ───────────────────────────────────────────
info "Сборка Docker-образа ${IMAGE_NAME} ..."
docker build -t "${IMAGE_NAME}" "${REPO_DIR}" || error "Ошибка сборки Docker-образа"

# ── Создание кластера KIND ─────────────────────────────────────────
if kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$"; then
    warn "Кластер '${CLUSTER_NAME}' уже существует. Удаляю и создаю заново ..."
    kind delete cluster --name "${CLUSTER_NAME}"
fi

info "Создание кластера '${CLUSTER_NAME}' ..."

KIND_CONFIG_TMP=$(mktemp)


cat > "${KIND_CONFIG_TMP}" <<KINDEOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraPortMappings:
      - containerPort: 8000
        hostPort: 8000
        protocol: TCP
KINDEOF

kind create cluster --name "${CLUSTER_NAME}" --image kindest/node:v1.29.2 --wait 120s --config "${KIND_CONFIG_TMP}"

info "Кластер '${CLUSTER_NAME}' создан."

# ── Установка Gateway API CRD ──────────────────────────────────────
info "Установка Gateway API CRD ..."
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gatewayclasses.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gateways.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_httproutes.yaml

# ── Загрузка образа в кластер ──────────────────────────────────────
info "Загрузка Docker-образа в кластер ..."
kind load docker-image "${IMAGE_NAME}" --name "${CLUSTER_NAME}"

# ── Создание namespace ─────────────────────────────────────────────
info "Создание namespace '${KUBE_NAMESPACE}' ..."
kubectl create namespace "${KUBE_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null || true

# ── Установка ArgoCD ───────────────────────────────────────────────
info "Установка ArgoCD ${ARGOCD_VERSION} ..."

kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null || true

kubectl apply -n argocd -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"

info "Ожидание запуска ArgoCD (до 180 секунд) ..."
for pod in $(kubectl get pods -n argocd -o jsonpath='{.items[*].metadata.name}'); do
    kubectl wait --for=condition=ready pod "$pod" -n argocd --timeout=180s 2>/dev/null || true
done

# ── Настройка доступа к ArgoCD ─────────────────────────────────────
info "Настройка доступа к ArgoCD UI ..."



ARGOCD_PASSWORD=$(kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath="{.data.password}" | base64 -d)

# ── Вывод статуса ──────────────────────────────────────────────────
echo ""
echo ""
info "────────────────────────────────────────────────────────────────"
info "ArgoCD UI:        https://localhost:${ARGOCD_UI_PORT}"
info "ArgoCD User:      admin"
info "ArgoCD Password:  ${ARGOCD_PASSWORD}"
info "────────────────────────────────────────────────────────────────"

echo ""
info "Статус подов ArgoCD:"
kubectl get pods -n argocd
echo ""
info "────────────────────────────────────────────────────────────────"
info "Далее: зарегистрируйте git-репозиторий и создайте Application —"
info "────────────────────────────────────────────────────────────────"
echo ""


info "Проброс портов ${ARGOCD_UI_PORT} -> 443 (CTRL+X для завершения) ..."
kubectl port-forward --address 0.0.0.0 -n argocd service/argocd-server ${ARGOCD_UI_PORT}:443

