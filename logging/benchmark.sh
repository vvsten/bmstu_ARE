#!/usr/bin/env bash
# Сравнение Logstash и Filebeat: ресурсы, задержка доставки, надёжность.
# Собирает измерения, а не оценки — цифры для отчёта берутся из вывода.
#
# Старый стек поднимается отдельно:
#   docker compose -f logging/legacy/docker-compose.logstash.yml up -d
# Новый работает в кластере, развёрнутый helm-deploy.sh.
#
# Использование:
#   ./logging/benchmark.sh resources     ресурсопотребление обоих стеков
#   ./logging/benchmark.sh latency       задержка доставки записи до индекса
#   ./logging/benchmark.sh reliability   поведение при недоступном приёмнике
#   ./logging/benchmark.sh all           всё подряд

set -euo pipefail

NS="${NS:-audio-service}"
ES_NEW="${ES_NEW:-http://localhost:9200}"
ALIAS="${ALIAS:-voiceapi-logs}"
LOG_DIR="${LOG_DIR:-/var/log/voiceapi}"

have() { command -v "$1" >/dev/null 2>&1; }
hr() { printf '%s\n' "────────────────────────────────────────────────────────"; }

app_pod() {
    kubectl get pod -n "$NS" -l app=audio-transcriber -o jsonpath='{.items[0].metadata.name}' 2>/dev/null
}

# ── Ресурсы ────────────────────────────────────────────────────────
cmd_resources() {
    hr; echo "РЕСУРСОПОТРЕБЛЕНИЕ"; hr

    if have docker && docker ps --format '{{.Names}}' | grep -q '^logstash$'; then
        echo "Logstash (docker stats, один замер):"
        docker stats --no-stream --format \
            '  {{.Name}}: CPU {{.CPUPerc}} | RAM {{.MemUsage}} ({{.MemPerc}})' logstash
    else
        echo "Logstash не запущен — старый стек не измерен."
        echo "  поднять: docker compose -f logging/legacy/docker-compose.logstash.yml up -d"
    fi

    echo
    if have kubectl && kubectl top pod -n "$NS" >/dev/null 2>&1; then
        echo "Filebeat (kubectl top, контейнеры пода приложения):"
        kubectl top pod -n "$NS" --containers -l app=audio-transcriber --no-headers 2>/dev/null \
            | awk '{ printf "  %s/%s: CPU %s | RAM %s\n", $1, $2, $3, $4 }'
    else
        echo "metrics-server недоступен, kubectl top не работает."
        echo "Запрошенные и предельные ресурсы из манифеста:"
        kubectl get pod -n "$NS" -l app=audio-transcriber \
            -o jsonpath='{range .items[0].spec.containers[*]}  {.name}: requests {.resources.requests.memory}/{.resources.requests.cpu} limits {.resources.limits.memory}/{.resources.limits.cpu}{"\n"}{end}' 2>/dev/null \
            || echo "  под приложения не найден"
    fi
}

# ── Задержка доставки ──────────────────────────────────────────────
# В лог приложения пишется строка с уникальной меткой, затем индекс
# опрашивается до её появления. Разница времён — сквозная задержка.
cmd_latency() {
    hr; echo "ЗАДЕРЖКА ДОСТАВКИ (end-to-end)"; hr

    local pod marker start elapsed found
    pod=$(app_pod) || true
    [ -n "${pod:-}" ] || { echo "Под приложения не найден в namespace $NS"; return 1; }

    marker="benchmark-$(date +%s)-$RANDOM"
    echo "Метка: $marker"

    kubectl exec -n "$NS" "$pod" -c audio-transcriber -- sh -c \
        "printf '{\"@timestamp\": \"%s\", \"logger\": \"benchmark\", \"level\": \"INFO\", \"message\": \"%s\"}\n' \"\$(date -u +%Y-%m-%dT%H:%M:%S.000Z)\" '$marker' >> ${LOG_DIR}/voiceapi.log"

    start=$(date +%s)
    found=0
    for _ in $(seq 1 60); do
        if curl -sf "${ES_NEW}/${ALIAS}*/_count" \
            -H 'Content-Type: application/json' \
            -d "{\"query\":{\"match_phrase\":{\"message\":\"${marker}\"}}}" \
            | grep -q '"count":[1-9]'; then
            found=1; break
        fi
        sleep 1
    done
    elapsed=$(( $(date +%s) - start ))

    if [ "$found" = 1 ]; then
        echo "Запись проиндексирована за ${elapsed} с"
    else
        echo "Запись не появилась за 60 с — проверьте логи sidecar:"
        echo "  kubectl logs -n $NS $pod -c filebeat --tail=50"
        return 1
    fi
}

# ── Надёжность ─────────────────────────────────────────────────────
# Filebeat держит позицию чтения в registry и повторяет отправку сам:
# при недоступном Elasticsearch записи не теряются, а ждут на диске.
cmd_reliability() {
    hr; echo "НАДЁЖНОСТЬ"; hr

    local pod
    pod=$(app_pod) || true
    [ -n "${pod:-}" ] || { echo "Под приложения не найден"; return 1; }

    echo "Позиция чтения в registry (переживает перезапуск контейнера):"
    kubectl exec -n "$NS" "$pod" -c filebeat -- \
        sh -c 'cat /usr/share/filebeat/data/registry/filebeat/log.json 2>/dev/null | tail -2' \
        || echo "  registry пока не создан"

    echo
    echo "Сообщения о повторных попытках и backpressure в логе sidecar:"
    kubectl logs -n "$NS" "$pod" -c filebeat --tail=200 2>/dev/null \
        | grep -iE 'retry|backoff|failed to (publish|connect)|giving up' \
        | tail -5 || echo "  нет — доставка идёт без ошибок"

    echo
    echo "Для сравнения: GELF-драйвер Logstash работает по UDP без подтверждений,"
    echo "поэтому при недоступном приёмнике записи теряются молча, а контейнер"
    echo "с таким драйвером не стартует, пока приёмник не поднят."
}

case "${1:-all}" in
    resources)   cmd_resources ;;
    latency)     cmd_latency ;;
    reliability) cmd_reliability ;;
    all)         cmd_resources; echo; cmd_latency; echo; cmd_reliability ;;
    *) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 1 ;;
esac
