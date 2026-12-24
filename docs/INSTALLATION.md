# Установка инфраструктуры Footprint

Самостоятельное развёртывание из этого дерева **без** импортёра, 1С, Go-приложения и закрытых репозиториев. Первый компонент — ClickHouse в слое storage.

Поддерживаемая приёмка: Linux amd64, Docker Engine 24+ и Docker Compose v2. На этой машине разработка может идти на другой ОС; это не замена приёмки.

Закреплённый образ: `clickhouse/clickhouse-server:25.8.12.129@sha256:356f0bbb1c4bade74ca32637e944d8f42109d18f13c51f991ba334f0f0749d20` (LTS 25.8, не `latest`).

## Требования к хосту

| Ресурс | Ориентир для последующего импорта ~200 ГБ архивов |
|---|---|
| CPU | 4–8 vCPU |
| RAM | 8–16 ГБ |
| Диск данных | 200 ГБ расширяемого SSD/NVMe, отдельно от исходных архивов и бэкапов |
| ОС | Linux amd64 |

Ориентир не является гарантией вместимости. До массовой загрузки проверьте 2–5 ГБ выборки. Предупреждение при заполнении 70%, критический порог 85%. Остановку новых импортов при нехватке места выполняет импортёр.

Нужны: Docker Compose v2, Bash, OpenSSL, Python 3. Make необязателен.

## Быстрый старт

```sh
cd deploy
cp .env.example .env          # при необходимости поправьте лимиты памяти
./scripts/footprint-infra init-secrets
./scripts/footprint-infra up --components storage/clickhouse
./scripts/footprint-infra status
```

Порты на хост **не** публикуются. С хоста: `./scripts/footprint-infra up --components storage/clickhouse --publish loopback` (только `127.0.0.1`).

Повторный `up` не удаляет тома и не сбрасывает пароли существующих SQL-пользователей.

## Выбор компонентов

```sh
./scripts/footprint-infra up --components storage/clickhouse
./scripts/footprint-infra status
./scripts/footprint-infra logs storage/clickhouse
./scripts/footprint-infra stop storage/clickhouse
./scripts/footprint-infra down          # тома сохраняются
```

Список компонентов и имя проекта записываются в `deploy/runtime/selection.env` (без секретов). Команды status/logs/stop/down используют тот же набор файлов Compose.

Несколько компонентов одного слоя задаются через запятую, когда появятся их ТЗ и каталоги. Несколько экземпляров одного типа — отдельные `--project`. `--remove-orphans` оболочка не передаёт.

Проверка без запуска: `./scripts/footprint-infra plan --components storage/clickhouse`. Конфигурация с секретами в stdout не выводится (`docker compose config --quiet`).

Неизвестный ID, конфликт loopback-порта, отсутствующий секрет или ошибка Compose — ненулевой код до запуска контейнеров.

## Данные и секреты

- Данные ClickHouse: том `storage-clickhouse-data` → `/var/lib/clickhouse`.
- Логи: `storage-clickhouse-logs`, ротация в `config.d/10-logger.xml`.
- Бэкапы: `storage-clickhouse-backup` (не диск данных).
- Пароли: `deploy/secrets/*`, права 0600, не коммитить. Резервировать отдельно от бэкапа БД.

Пользователи: `ch_admin`, `ch_migration`, `ch_importer`, `ch_viewer`, `ch_health`. БД `footprint` создаётся пустой. Таблицы журнала 1С **не** входят в этот слой; см. `database/clickhouse/migrations/`.

## Резервное копирование и восстановление

```sh
./scripts/clickhouse-backup                  # native BACKUP DATABASE footprint
./scripts/clickhouse-restore --from ./footprint-YYYYMMDDThhmmssZ.zip \
    --target-project footprint-restore
```

Восстановление в рабочий проект без `--i-understand-overwrite` отклоняется. Проверяйте число строк и контрольные выборки на копии. Политика по умолчанию: 7 ежедневных копий (`CH_BACKUP_KEEP_DAYS`). RPO 24 часа — цель; RTO измерьте на своём объёме.

`purge` уничтожает тома: `./scripts/footprint-infra purge --i-understand-data-loss --backup-ok`.

## Обновление образа

Автообновлений нет. Порядок: release notes → бэкап → копия → новый тег+digest в `CH_IMAGE` → `up` → health и выборки. Откат образа не гарантирует совместимость формата данных.

## Диагностика

```sh
./scripts/footprint-infra diagnose
```

Диск, uptime, parts, merges, коды ошибок `system.query_log` без текста событий и без секретов. Grafana/Prometheus для MVP не требуются.

## Границы

- Loki, Grafana, Alloy, VictoriaLogs не поставляются на этом этапе.
- Импортёр Go и Viewer 1С — отдельные поставки.
- Публикация в публичный репозиторий выполняется только с разрешения владельца.
