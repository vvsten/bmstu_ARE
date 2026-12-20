#!/usr/bin/env bash
set -euo pipefail

# ── Параметры ──────────────────────────────────────────────────────
CLUSTER_NAME="akub"
IMAGE_NAME="acme-audio-transcriber:latest"
CHART_DIR="$(cd "$(dirname "$0")" && pwd)/helm-chart"
KUBE_NAMESPACE="observability"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

# ── Проверка зависимостей ──────────────────────────────────────────
for cmd in docker kind kubectl helm; do
    command -v "$cmd" &>/dev/null || error "Не найдена команда: $cmd. Установите её перед запуском."
done

# ── Сборка Docker-образа ───────────────────────────────────────────
info "Сборка Docker-образа ${IMAGE_NAME} ..."
docker build -t "${IMAGE_NAME}" "$(dirname "$0")" || error "Ошибка сборки Docker-образа"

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
      # Один проброс на слушатель Gateway: интерфейсы различаются именем хоста.
      - containerPort: 8080
        hostPort: 18080
        protocol: TCP
KINDEOF

kind create cluster --name "${CLUSTER_NAME}" --image kindest/node:v1.29.2 --wait 120s --config "${KIND_CONFIG}"

info "Кластер '${CLUSTER_NAME}' создан."

# ── Установка Gateway API CRD ──────────────────────────────────────
info "Установка Gateway API CRD ..."
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gatewayclasses.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gateways.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_httproutes.yaml

# ── Контроллер Gateway ─────────────────────────────────────────────
# Traefik обслуживает объекты Gateway API и создаёт GatewayClass traefik.
info "Установка контроллера Traefik ..."
helm repo add traefik https://traefik.github.io/charts >/dev/null 2>&1 || true
helm repo update traefik >/dev/null 2>&1 || true
helm upgrade --install traefik traefik/traefik \
    --namespace traefik --create-namespace \
    --set providers.kubernetesGateway.enabled=true \
    --set providers.kubernetesIngressRoute.enabled=false \
    --set gateway.enabled=false \
    --set "ports.web.port=8080" \
    --set "ports.web.exposedPort=8080" \
    --set service.type=NodePort \
    --wait --timeout 300s

# ── Загрузка образа в кластер ──────────────────────────────────────
info "Загрузка Docker-образа в кластер ..."
kind load docker-image "${IMAGE_NAME}" --name "${CLUSTER_NAME}"

# ── Развёртывание через Helm ───────────────────────────────────────
info "Развёртывание приложения через Helm чарт ..."

# Создаём namespace если не существует
kubectl create namespace "${KUBE_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f - 2>/dev/null || true

# Помечаем namespace для Helm
kubectl label namespace "${KUBE_NAMESPACE}" app.kubernetes.io/managed-by=Helm --overwrite 2>/dev/null || true
kubectl annotate namespace "${KUBE_NAMESPACE}" meta.helm.sh/release-name="audio-transcriber" meta.helm.sh/release-namespace="${KUBE_NAMESPACE}" --overwrite 2>/dev/null || true

# Развёртывание Helm чарта
helm upgrade --install audio-transcriber "${CHART_DIR}" \
    --namespace "${KUBE_NAMESPACE}" \
    --create-namespace \
    --set image.repository="${IMAGE_NAME%:*}" \
    --set image.tag="${IMAGE_NAME##*:}" \
    --wait --timeout 900s

info "Развёртывание завершено."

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
info "Все интерфейсы доступны через один проброс порта 18080:"
info "  VoiceAPI:      http://voiceapi.localhost:18080/docs"
info "  Grafana:       http://grafana.localhost:18080            (admin/admin)"
info "  Jaeger:        http://jaeger.localhost:18080"
info "  Prometheus:    http://prometheus.localhost:18080"
info "  Elasticsearch: http://elasticsearch.localhost:18080"
info ""
info "Проброс порта на слушатель Gateway:"
info "  kubectl port-forward -n traefik svc/traefik 18080:8080"
info "────────────────────────────────────────────────────────────────"
echo ""
