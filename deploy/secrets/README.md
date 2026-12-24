# Secrets

Password files are created by `./scripts/footprint-infra init-secrets` and are
not committed. Each file contains a single secret with an optional trailing
newline. Permissions should be `0600`.

Required files for `storage/clickhouse`:

- `ch_admin_password`
- `ch_migration_password`
- `ch_importer_password`
- `ch_viewer_password`
- `ch_health_password`

Optional:

- `ch_backup_password` — Zip password for native BACKUP/RESTORE

Back up these files with a separate, access-controlled method. They are not
included in the ClickHouse data backup.
