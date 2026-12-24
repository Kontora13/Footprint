# Инфраструктура Footprint

Compose v2, компонентная сборка, без обязательного хранилища для всей платформы.

```text
deploy/
  compose.yaml                         # общая сеть, без сервисов
  .env.example
  components/storage/clickhouse/       # первый компонент слоя storage
  stacks/                              # примеры выбора
  scripts/footprint-infra
  scripts/clickhouse-backup
  scripts/clickhouse-restore
```

Документация: [docs/INSTALLATION.md](../docs/INSTALLATION.md). Контракт компонента: [components/storage/clickhouse/README.md](components/storage/clickhouse/README.md).

```sh
./scripts/footprint-infra init-secrets
./scripts/footprint-infra up --components storage/clickhouse
```

Каталоги будущих компонентов не создаются до отдельного ТЗ. Прикладные миграции ЖР 1С лежат в `database/clickhouse/migrations/` и не монтируются сюда.
