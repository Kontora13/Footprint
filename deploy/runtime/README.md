# Runtime

Generated, not committed. `footprint-infra` writes:

- `selection.env` — chosen component IDs and Compose project name (no secrets)
- `clickhouse/users.d/20-users.xml` — SHA-256 password hashes for XML users
- `clickhouse/client/*.xml` — client configs for healthcheck and admin SQL
- `clickhouse/bootstrap-users.sql` — temporary, mode 0600, removed after bootstrap
