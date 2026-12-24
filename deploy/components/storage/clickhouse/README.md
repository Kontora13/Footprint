# storage/clickhouse

Инфраструктурный компонент слоя **storage**. Не содержит схемы журнала регистрации 1С: таблицы событий создаёт прикладной компонент отдельными миграциями.

| Поле | Значение |
|---|---|
| ID | `storage/clickhouse` |
| Слой | storage |
| Образ | `clickhouse/clickhouse-server:25.8.12.129@sha256:356f0bbb1c4bade74ca32637e944d8f42109d18f13c51f991ba334f0f0749d20` |
| Режим | один сервер MergeTree, без Keeper, без репликации |
| Зависимости | нет (другой инфраструктурный компонент не требуется) |
| Сеть | Compose `footprint`; DNS-имя сервиса `storage-clickhouse` |

## Endpoints

Внутри сети Compose (по умолчанию **не** публикуются на хост):

| Протокол | Порт | Назначение |
|---|---|---|
| HTTP | 8123 | запросы 1С Viewer и диагностика |
| Native TCP | 9000 | импортёр Go |

Публикация на хост — только явно: `--publish loopback` (bind `127.0.0.1`). Незащищённые порты в Интернет не открывать. TLS (обычно 8443/9440) — отдельная настройка, в этом компоненте не включена.

Готовность healthcheck **не** означает, что прикладная схема ЖР создана.

## Учётные записи

| Пользователь | Роль | Назначение |
|---|---|---|
| `ch_admin` | `footprint_admin` | эксплуатация, BACKUP/RESTORE, диагностика |
| `ch_migration` | `footprint_migration` | DDL целевой БД `footprint` |
| `ch_importer` | `footprint_importer` | INSERT и SELECT для сверки |
| `ch_viewer` | `footprint_viewer` | SELECT с лимитами |
| `ch_health` | XML readonly | `SELECT 1` для healthcheck |

Пользователь `default` ограничен loopback и профилем без DDL. Анонимный удалённый доступ запрещён. Фильтры UI не являются авторизацией.

Пароли — файлы `CH_*_PASSWORD_FILE`. XML хранит SHA-256 хеши `ch_admin` и `ch_health`. Остальные пользователи создаются SQL `CREATE USER IF NOT EXISTS` и **не** меняют пароль при повторном bootstrap.

## Переменные (`CH_`)

См. `deploy/.env.example`. Имена с префиксом `CH_`. Секреты в Git не входят.

## Тома

| Том | Путь в контейнере | Содержимое |
|---|---|---|
| `storage-clickhouse-data` | `/var/lib/clickhouse` | данные |
| `storage-clickhouse-logs` | `/var/log/clickhouse-server` | логи с ротацией |
| `storage-clickhouse-backup` | `/var/lib/clickhouse-backup` | native BACKUP, отдельный том |

Данные не хранятся в writable layer образа. Для SSD/NVMe используйте bind-mount overlay (см. примеры в `deploy/stacks/`).

## Healthcheck

`clickhouse-client --config-file /etc/clickhouse-client/footprint-health.xml --query "SELECT 1"` — пароль не передаётся в командной строке Compose и не пишется в логи оболочки.

Политика: `restart: unless-stopped`, `stop_grace_period` 60s, лимиты памяти Compose + `max_server_memory_usage_to_ram_ratio`.

## Ресурсы (ориентир)

Хост для последующего импорта ~200 ГБ архивов: 4–8 vCPU, 8–16 ГБ RAM, 200 ГБ расширяемого диска отдельно от исходников и бэкапов. Это не гарантия вместимости. Предупреждение при заполнении 70%, критический порог 85% (`CH_DISK_WARN_PCT` / `CH_DISK_CRIT_PCT`). Остановку импорта при нехватке места выполняет импортёр, не этот компонент.

## Резервирование

`deploy/scripts/clickhouse-backup` — `BACKUP DATABASE footprint TO File('/var/lib/clickhouse-backup/...')`. Восстановление — `clickhouse-restore` в **отдельный** Compose-проект. Перезапись рабочего хранилища без явного флага запрещена. Секреты бэкапить отдельно. Конфигурация и версия образа сохраняются рядом с архивом.

Политика по умолчанию: 7 ежедневных копий после начала регулярного сбора. RPO 24 часа — цель. RTO измеряется на реальном объёме.

TTL событий приложения выключен. Ограничения TTL касаются только системных логов ClickHouse.

## Обновление

1. Прочитать release notes образа.
2. Снять бэкап.
3. Проверить на копии.
4. Закрепить новый тег и digest в `CH_IMAGE`.
5. `footprint-infra up`, проверить health, запросы и данные.

Автообновления нет. Откат образа не гарантирует совместимость формата данных.

## Удаление

`footprint-infra stop storage/clickhouse` или `down` сохраняет тома. `purge` удаляет тома только после подтверждения и проверки бэкапа.

## Прикладные миграции

Каталог `database/clickhouse/migrations/` **не** монтируется в этот компонент. Схема ЖР 1С принадлежит приложению и выполняется отдельной командой импортёра.
