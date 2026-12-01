#!/bin/sh
# Развёртывание отказоустойчивого кластера с Gateway API.
set -eu
CLUSTER=akub-full-ha
CTX="kind-$CLUSTER"
IMAGE=${IMAGE:-acme-audio-transcriber:latest}

echo "==> 1/5 создание кластера (3 control-plane + 2 worker)"
kind get clusters | grep -qx "$CLUSTER" || kind create cluster --config kind-ha-config.yaml

echo "==> 2/5 загрузка образа на узлы по одному"
for node in $(kubectl --context "$CTX" get nodes -o name | sed 's|node/||'); do
    kind load docker-image "$IMAGE" --name "$CLUSTER" --nodes "$node"
done

echo "==> 3/5 установка Envoy Gateway"
helm upgrade --install eg oci://docker.io/envoyproxy/gateway-helm \
    --version v1.5.9 --kube-context "$CTX" \
    -n envoy-gateway-system --create-namespace --wait

echo "==> 4/5 применение манифестов"
kubectl --context "$CTX" apply -f k8s/

echo "==> 5/5 ожидание готовности"
kubectl --context "$CTX" -n prod rollout status deploy/voiceapi --timeout=10m
kubectl --context "$CTX" -n prod wait --for=condition=Programmed gateway/voiceapi-gateway --timeout=5m

kubectl --context "$CTX" get nodes -o wide
kubectl --context "$CTX" -n prod get pods -o wide
kubectl --context "$CTX" -n prod get gateway,httproute
