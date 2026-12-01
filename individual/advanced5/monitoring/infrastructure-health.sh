#!/bin/sh
# Сводная проверка состояния стенда: 13 позиций.
set -u
OK=0; FAIL=0
CA=/root/web/root_ca.crt

check() {
    name=$1; shift
    if "$@" >/dev/null 2>&1; then
        printf '[  OK  ] %s\n' "$name"; OK=$((OK+1))
    else
        printf '[ FAIL ] %s\n' "$name"; FAIL=$((FAIL+1))
    fi
}
http()  { curl -fsS --max-time 10 "$1"; }
https() { curl -fsS --max-time 10 --cacert "$CA" "$1"; }

check "PowerDNS (служба)"     systemctl is-active --quiet pdns
check "DNS: voiceapi.srv"     dig +short +time=3 voiceapi.srv.bmstu.edu @172.16.0.10
check "PostgreSQL"            su - postgres -c "psql -tAc 'select 1'"
check "Step CA: каталог ACME" https https://bmstu.edu/acme/acme/directory
check "Docker Registry"       http  http://git.bmstu.edu:5000/v2/
check "Guacamole (веб)"       http  http://172.16.0.10:8080/guacamole/
check "guacd"                 systemctl is-active --quiet guacd
check "Tomcat"                systemctl is-active --quiet tomcat
check "Gitea"                 http  http://git.bmstu.edu:3000/api/healthz
check "VoiceAPI /health"      https https://voiceapi.srv.bmstu.edu/health
check "VoiceAPI /ready"       https https://voiceapi.srv.bmstu.edu/ready
check "Runner (основной)"     systemctl is-active --quiet gitea-act
check "Runner (зеркало)"      systemctl is-active --quiet gitea-act-mirror

printf '\nИтог: пройдено %d, отказало %d из %d\n' "$OK" "$FAIL" "$((OK+FAIL))"
[ "$FAIL" -eq 0 ]
