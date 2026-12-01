#!/bin/sh
# Проверка отказоустойчивости: гасим один control-plane и считаем успешные ответы.
set -eu
CLUSTER=akub-full-ha
CTX="kind-$CLUSTER"
URL=${URL:-http://127.0.0.1:9092/health}
NODE="${CLUSTER}-control-plane2"

probe() {
    label=$1; ok=0; kok=0
    for i in $(seq 1 10); do
        curl -fsS --max-time 5 "$URL" >/dev/null 2>&1 && ok=$((ok+1))
    done
    for i in $(seq 1 10); do
        kubectl --context "$CTX" get --raw /readyz >/dev/null 2>&1 && kok=$((kok+1))
    done
    printf '%-24s VoiceAPI: %d/10   Kubernetes API: %d/10\n' "$label" "$ok" "$kok"
}

probe "до отказа"
echo "--- остановка узла $NODE ---"
docker stop "$NODE" >/dev/null
sleep 20
probe "во время отказа"
echo "--- возврат узла $NODE ---"
docker start "$NODE" >/dev/null
sleep 60
probe "после восстановления"

kubectl --context "$CTX" get nodes
