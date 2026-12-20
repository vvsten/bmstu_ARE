#!/usr/bin/env bash
# Проверка цепочки уведомлений Grafana -> N8N -> Mattermost по шагам.
#
# Токен бота выпускается в интерфейсе Mattermost, через API его не получить:
#   System Console -> Integrations -> Bot Accounts -> Enable Bot Account Creation = true
#   System Console -> Integrations -> Integration Management -> Enable Personal Access Tokens = true
#   Integrations -> Bot Accounts -> Add Bot Account -> имя notifications, роль System Admin
#   у созданного бота -> Create New Token -> скопировать значение
# Токен показывается один раз, восстановить его нельзя — только выпустить новый.
# Бота нужно добавить в канал, иначе POST в него вернёт 403.
#
# Дальше токен подставляется в заголовок Authorization: Bearer <токен> — так
# Mattermost аутентифицирует запросы к /api/v4 вместо логина с паролем.
#
# Использование:
#   export MM_TOKEN=<токен бота>
#   ./alerting/webhook-tools.sh whoami
#   ./alerting/webhook-tools.sh channels <имя команды>
#   ./alerting/webhook-tools.sh post <channel_id> "текст сообщения"
#   ./alerting/webhook-tools.sh webhook
#   ./alerting/webhook-tools.sh chain <channel_id>

set -euo pipefail

MM_URL="${MM_URL:-http://localhost:8065}"
N8N_WEBHOOK="${N8N_WEBHOOK:-http://localhost:5678/webhook/grafana}"
PAYLOAD="$(cd "$(dirname "$0")" && pwd)/grafana-webhook-payload.json"

die() { echo "Ошибка: $*" >&2; exit 1; }

need_token() {
    [ -n "${MM_TOKEN:-}" ] || die "не задан MM_TOKEN. Выпустите токен бота и выполните: export MM_TOKEN=<токен>"
}

# Кто ходит с этим токеном. Пустой ответ или 401 означает, что токен
# неверный, отозван или персональные токены выключены в System Console.
cmd_whoami() {
    need_token
    curl -sS -w '\nHTTP %{http_code}\n' \
        -H "Authorization: Bearer ${MM_TOKEN}" \
        "${MM_URL}/api/v4/users/me"
}

# Каналы команды: нужен channel_id канала, куда будут падать уведомления.
cmd_channels() {
    need_token
    local team="${1:-}"
    [ -n "$team" ] || die "укажите имя команды, например: $0 channels devops"
    curl -sS \
        -H "Authorization: Bearer ${MM_TOKEN}" \
        "${MM_URL}/api/v4/teams/name/${team}/channels" \
        | python3 -c 'import json,sys
for c in json.load(sys.stdin):
    print(c["id"], c["name"], "|", c["display_name"])'
}

# Тестовое сообщение напрямую в канал, минуя Grafana и N8N.
cmd_post() {
    need_token
    local channel="${1:-}" message="${2:-Тестовое сообщение от бота notifications}"
    [ -n "$channel" ] || die "укажите channel_id, например: $0 post abc123 \"привет\""
    local body
    body=$(python3 -c 'import json,sys; print(json.dumps({"channel_id": sys.argv[1], "message": sys.argv[2]}))' "$channel" "$message")
    curl -sS -w '\nHTTP %{http_code}\n' \
        -X POST \
        -H "Authorization: Bearer ${MM_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$body" \
        "${MM_URL}/api/v4/posts"
}

# Образец сообщения Grafana в вебхук N8N: проверяет, что workflow активен
# и что многострочное поле message не ломает JSON на стороне Mattermost.
cmd_webhook() {
    [ -f "$PAYLOAD" ] || die "не найден файл $PAYLOAD"
    curl -sS -w '\nHTTP %{http_code}\n' \
        -X POST \
        -H "Content-Type: application/json" \
        --data-binary "@${PAYLOAD}" \
        "${N8N_WEBHOOK}"
}

# Вся цепочка по шагам: токен -> прямая отправка -> отправка через N8N.
cmd_chain() {
    need_token
    local channel="${1:-}"
    [ -n "$channel" ] || die "укажите channel_id"
    echo "1/3 проверка токена"; cmd_whoami >/dev/null && echo "  токен принят"
    echo "2/3 прямая отправка в канал"; cmd_post "$channel" "Проверка цепочки: прямая отправка" >/dev/null && echo "  сообщение отправлено"
    echo "3/3 отправка образца Grafana в N8N"; cmd_webhook >/dev/null && echo "  вебхук принят, проверьте канал"
}

case "${1:-}" in
    whoami)   shift; cmd_whoami ;;
    channels) shift; cmd_channels "$@" ;;
    post)     shift; cmd_post "$@" ;;
    webhook)  shift; cmd_webhook ;;
    chain)    shift; cmd_chain "$@" ;;
    *) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 1 ;;
esac
