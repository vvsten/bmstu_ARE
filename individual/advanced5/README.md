# Отказоустойчивая кластерная инфраструктура

Дополнительное задание повышенной сложности: учебный production-ready стенд с
изоляцией сред, внутренним DNS, собственным центром сертификации, многоузловым
Kubernetes, конвейером CI/CD, мониторингом и планом восстановления.

Стенд собран на одном физическом хосте (Mac, ARM64) в UTM. Узел Альт
Виртуализации PVE несёт сетевые и инфраструктурные службы, прикладная нагрузка
разнесена по LXC-контейнерам и кластеру KIND.

## Архитектура

```mermaid
graph TB
    subgraph host["Физический хост — UTM"]
        subgraph pve["PVE bmstu · 172.16.0.10"]
            PDNS["PowerDNS<br/>зона bmstu.edu + *.srv"]
            PG[("PostgreSQL<br/>pdns_db")]
            CA["Step CA<br/>ACME"]
            GUAC["Guacamole<br/>SSH / VNC"]
        end

        subgraph ct101["CT 101 · srv.bmstu.edu · 172.16.0.11"]
            TR1["Traefik"]
            API["VoiceAPI :8000"]
        end

        subgraph ct102["CT 102 · git.bmstu.edu · 172.16.0.12"]
            TR2["Traefik"]
            GITEA["Gitea"]
            REG["Docker Registry :5000"]
            RUN["Gitea Runner"]
        end

        subgraph kind["KIND akub-full-ha"]
            CP["3 × control-plane<br/>etcd кворум"]
            W1["worker zone-a<br/>voiceapi"]
            W2["worker zone-b<br/>voiceapi"]
            ENVOY["Envoy Gateway ×2<br/>Gateway + HTTPRoute"]
        end
    end

    SFERA["Сфера<br/>внешний репозиторий"] -->|pull mirror| GITEA
    GITEA --> RUN
    RUN -->|lint · test · build| REG
    RUN -->|ansible-playbook| API
    PDNS -.разрешение имён.-> TR1 & TR2
    CA -.ACME-сертификаты.-> TR1 & TR2
    TR1 --> API
    TR2 --> GITEA & REG
    ENVOY --> W1 & W2
    GUAC -.удалённый доступ.-> ct101
```

### Сегментация сред

| Среда   | Мост   | Подсеть         | Назначение                     |
|---------|--------|-----------------|--------------------------------|
| dev     | vmbr1  | 172.16.10.0/24  | ветки разработки               |
| staging | vmbr2  | 172.16.20.0/24  | предпродуктивные проверки      |
| prod    | vmbr3  | 172.16.30.0/24  | рабочая нагрузка               |
| mgmt    | vmbr0  | 172.16.0.0/24   | узел PVE, LXC, служебный трафик|

Транзит между сегментами закрыт: политика `FORWARD` — `DROP`, разрешён только
трафик внутри своего моста и ответы уже установленных соединений. Правила
восстанавливаются при загрузке через `environment-firewall.service`. Внутри
Kubernetes то же разделение продублировано `NetworkPolicy` по пространствам
`dev` / `staging` / `prod`.

## Состав каталога

| Путь                                | Что содержит                                       |
|-------------------------------------|----------------------------------------------------|
| `kind-ha-config.yaml`               | кластер из 3 control-plane и 2 worker               |
| `k8s/`                              | пространства имён, NetworkPolicy, Deployment, Service, Gateway, HTTPRoute, EnvoyProxy |
| `network/pdns-zone.sh`              | зона `bmstu.edu`, wildcard `*.srv`                  |
| `network/environment-firewall.*`    | изоляция сегментов и служба её восстановления       |
| `lxc/ct-limits.sh`                  | ограничения CPU, памяти, swap и `nesting=1`         |
| `tls/traefik-acme.yml`              | выпуск сертификатов через внутренний Step CA        |
| `tls/distribute-root-ca.sh`         | распространение корневого сертификата на узлы       |
| `monitoring/`                       | проверка 13 позиций и таймер systemd                |
| `backup/`                           | резервное копирование и восстановление PostgreSQL и состояния Terraform |
| `scripts/deploy-ha.sh`              | развёртывание кластера одной командой               |
| `scripts/failover-test.sh`          | проверка поведения при отказе управляющего узла     |

## Развёртывание

Сеть, имена и сертификаты (на узле PVE):

```sh
install -m 755 network/environment-firewall.sh /usr/local/sbin/
install -m 644 network/environment-firewall.service /etc/systemd/system/
systemctl enable --now environment-firewall.service

sh network/pdns-zone.sh
sh lxc/ct-limits.sh
sh tls/distribute-root-ca.sh
```

Кластер и приложение:

```sh
cd individual/advanced5
./scripts/deploy-ha.sh
```

Мониторинг:

```sh
install -m 755 monitoring/infrastructure-health.sh /usr/local/sbin/
install -m 644 monitoring/infrastructure-health.service /etc/systemd/system/
install -m 644 monitoring/infrastructure-health.timer   /etc/systemd/system/
systemctl enable --now infrastructure-health.timer
journalctl -u infrastructure-health.service --no-pager -n 20
```

## Управление

```sh
kubectl --context kind-akub-full-ha get nodes -o wide
kubectl --context kind-akub-full-ha -n prod get pods,svc,gateway,httproute
kubectl --context kind-akub-full-ha -n prod logs -l app=voiceapi --tail=50
```

```sh
curl -s http://127.0.0.1:9092/health
curl -s http://git.bmstu.edu:5000/v2/_catalog
systemctl status infrastructure-health.timer
```

Проверка отказоустойчивости:

```sh
./scripts/failover-test.sh
```

## План восстановления после сбоя

| Объект                | Чем резервируется                 | Как восстановить                              | Проверка                       |
|-----------------------|-----------------------------------|-----------------------------------------------|--------------------------------|
| База PowerDNS         | `backup/backup-postgres.sh` (pg_dump -Fc + SHA-256) | `backup/restore-postgres.sh <dump>` | число зон и записей совпадает  |
| Состояние Terraform   | `backup/backup-terraform-state.sh` | `backup/restore-terraform-state.sh <state>`   | `terraform state list` и `output` совпадают |
| Конфигурация стенда   | git-репозиторий, ветка `lab3`     | `git clone` и повторный прогон скриптов       | `./scripts/deploy-ha.sh` доходит до конца |
| Образы приложения     | приватный Registry                | `docker pull git.bmstu.edu:5000/vvsten/bmstu_are:latest` | образ есть в `/v2/_catalog` |
| Корневой CA           | `/root/web/root_ca.crt`           | `tls/distribute-root-ca.sh`                   | HTTPS без `-k` проходит        |

Восстановление проверяется на копии: дамп разворачивается в отдельную базу
`pdns_db_restore`, состояние Terraform — во временный каталог. Рабочие данные при
проверке не затрагиваются.

Порядок при полной потере стенда: узел PVE и сеть → зона DNS из дампа → Step CA и
корневой сертификат → LXC-контейнеры с ограничениями → Gitea и Registry →
кластер KIND и приложение → мониторинг.

## Устранение неисправностей

**Gateway остаётся в `Programmed=Unknown`.** Контроллер Gateway API не
установлен либо ещё поднимается. Проверить `kubectl -n envoy-gateway-system get
pods`; до готовности контроллера маршрут не публикуется.

**Поды `voiceapi` не расходятся по узлам.** `topologySpreadConstraints` с
`DoNotSchedule` оставит под в `Pending`, если свободного worker нет. Смотреть
`kubectl -n prod describe pod`.

**`etcd` теряет кворум после перезапуска Docker.** Узлы KIND меняют адреса.
Лечится пересозданием кластера; состояние приложения хранится вне кластера.

**Нехватка места при загрузке образа.** `kind load` на все узлы сразу
распаковывает образ многократно. В `deploy-ha.sh` загрузка идёт по одному узлу.

**`/ready` отвечает 503 после старта.** Модель ещё грузится. Пробы настроены на
`initialDelaySeconds: 180`; при более медленном диске значение увеличить.

**`database is locked` в Gitea сразу после синхронизации зеркала.** SQLite занят
фоновой задачей. Повторный запрос с небольшой паузой проходит.

**Межсредовой трафик неожиданно проходит.** Правила сбросились при перезагрузке
без включённой службы: `systemctl enable --now environment-firewall.service`.

## Ограничения стенда

Всё работает на одном физическом хосте, поэтому его отказ останавливает стенд
целиком. Внешняя точка входа одна. Нулевая длительность простоя не заявляется:
при отказе управляющего узла первые обращения к Kubernetes API завершаются
ошибкой, прикладной трафик при этом не прерывается. Внешняя резервная площадка
не создавалась — резервные копии хранятся на том же хосте.
