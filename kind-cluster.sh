#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="akub"
IMAGE="kindest/node:v1.29.2"
DOCKERFILE_DIR="$(cd "$(dirname "$0")" && pwd)"
IMAGE_NAME="acme-audio-transcriber:latest"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

# ── Проверка зависимостей ──────────────────────────────────────────
for cmd in docker kind kubectl; do
    command -v "$cmd" &>/dev/null || error "Не найдена команда: $cmd. Установите её перед запуском."
done

# ── Сборка Docker-образа ───────────────────────────────────────────
info "Сборка Docker-образа ${IMAGE_NAME} ..."
docker build -t "${IMAGE_NAME}" "${DOCKERFILE_DIR}" || error "Ошибка сборки Docker-образа"

# ── Создание кластера KIND ─────────────────────────────────────────
if kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$"; then
    warn "Кластер '${CLUSTER_NAME}' уже существует. Удаляю и создаю заново ..."
    kind delete cluster --name "${CLUSTER_NAME}"
fi

info "Создание кластера '${CLUSTER_NAME}' ..."

KIND_CONFIG=$(mktemp)
trap "rm -f '${KIND_CONFIG}'" EXIT

cat > "${KIND_CONFIG}" <<KINDEOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraPortMappings:
      - containerPort: 8000
        hostPort: 8000
        protocol: TCP
KINDEOF

kind create cluster --name "${CLUSTER_NAME}" --image "${IMAGE}" --wait 120s --config "${KIND_CONFIG}"

info "Кластер '${CLUSTER_NAME}' создан."

# ── Установка Gateway API CRD ──────────────────────────────────────
info "Установка Gateway API CRD ..."
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gatewayclasses.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gateways.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_httproutes.yaml

# ── Загрузка образа в кластер ──────────────────────────────────────
info "Загрузка Docker-образа в кластер ..."
kind load docker-image "${IMAGE_NAME}" --name "${CLUSTER_NAME}"

# ── Развёртывание приложения ───────────────────────────────────────
info "Развёртывание приложения в кластер ..."
kubectl apply -f "${DOCKERFILE_DIR}/k8s/deployment.yaml"
kubectl apply -f "${DOCKERFILE_DIR}/k8s/service.yaml"
kubectl apply -f "${DOCKERFILE_DIR}/k8s/gateway-class.yaml"
kubectl apply -f "${DOCKERFILE_DIR}/k8s/gateway.yaml"
kubectl apply -f "${DOCKERFILE_DIR}/k8s/httproute.yaml"

info "Развёртывание завершено."

# ── Вывод статуса ──────────────────────────────────────────────────
echo ""
info "Статус подов:"
kubectl get pods -n audio-service

echo ""
info "Сервисы:"
kubectl get svc -n audio-service

echo ""
info "Gateway:"
kubectl get gateway -n audio-service

echo ""
info "HTTPRoute:"
kubectl get httproute -n audio-service

echo ""
info "────────────────────────────────────────────────────────────────"
info "Health:  http://localhost:8000/health"
info "Swagger UI:           http://localhost:8000/docs"
info "────────────────────────────────────────────────────────────────"
echo ""
