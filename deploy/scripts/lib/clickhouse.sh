# SPDX-License-Identifier: Apache-2.0
# shellcheck shell=bash

CH_SERVICE="storage-clickhouse"

have_clickhouse_component() {
  local id
  for id in "${COMPONENTS[@]}"; do
    [ "$id" = "storage/clickhouse" ] && return 0
  done
  return 1
}

ch_exec_sql_file() {
  local file=$1
  [ -f "$file" ] || die "нет SQL файла: $file"
  compose_cmd exec -T "$CH_SERVICE" \
    clickhouse-client --config-file /etc/clickhouse-client/footprint-admin.xml --multiquery <"$file"
}

ch_exec_sql() {
  local sql=$1
  compose_cmd exec -T "$CH_SERVICE" \
    clickhouse-client --config-file /etc/clickhouse-client/footprint-admin.xml --query "$sql"
}

ch_exec_sql_as() {
  local client_xml=$1
  local sql=$2
  compose_cmd exec -T "$CH_SERVICE" \
    clickhouse-client --config-file "$client_xml" --query "$sql"
}

wait_clickhouse_healthy() {
  local timeout="${1:-120}"
  local elapsed=0
  log "ожидание healthcheck storage-clickhouse (таймаут ${timeout}s)..."
  while [ "$elapsed" -lt "$timeout" ]; do
    local status
    status="$(compose_cmd ps --format '{{.Name}} {{.Health}}' 2>/dev/null | awk '/storage-clickhouse/ {print $2; exit}')"
    if [ "$status" = "healthy" ]; then
      log "storage-clickhouse: healthy"
      return 0
    fi
    sleep 3
    elapsed=$((elapsed + 3))
  done
  err "storage-clickhouse не стал healthy за ${timeout}s"
  compose_cmd ps || true
  err "данные не удалялись. Повтор: footprint-infra up или docker compose logs storage-clickhouse"
  return 1
}

bootstrap_clickhouse() {
  have_clickhouse_component || return 0
  if is_dry_run; then
    log "plan: bootstrap БД footprint, роли и пользователи (CREATE IF NOT EXISTS, без смены паролей)"
    return 0
  fi
  wait_clickhouse_healthy 180 || return 1
  local init="$DEPLOY_DIR/components/storage/clickhouse/init"
  ch_exec_sql_file "$init/01_database.sql" || return 1
  ch_exec_sql_file "$init/02_roles.sql" || return 1
  ch_exec_sql_file "$init/03_grants.sql" || return 1
  ch_exec_sql_file "$DEPLOY_DIR/runtime/clickhouse/bootstrap-users.sql" || return 1
  rm -f "$DEPLOY_DIR/runtime/clickhouse/bootstrap-users.sql"
  log "bootstrap ClickHouse выполнен (идемпотентно)"
}

disk_usage_report() {
  have_clickhouse_component || return 0
  local raw
  raw="$(compose_cmd exec -T "$CH_SERVICE" df -P /var/lib/clickhouse /var/lib/clickhouse-backup /var/log/clickhouse-server)"
  printf '%s\n' "$raw" | python3 -c '
import sys
warn = int(sys.argv[1])
crit = int(sys.argv[2])
status = 0
seen = set()
for line in sys.stdin:
    parts = line.split()
    if len(parts) < 6 or parts[0] == "Filesystem":
        continue
    mount = parts[5]
    if mount in seen:
        continue
    seen.add(mount)
    cap = parts[4].rstrip("%")
    try:
        pct = float(cap)
    except ValueError:
        continue
    level = "ok"
    if pct >= crit:
        level = "critical"
        status = 2
    elif pct >= warn:
        level = "warning"
        if status < 1:
            status = 1
    print("%s %s used=%sKi total=%sKi pct=%.1f" % (level, mount, parts[2], parts[1], pct))
sys.exit(status)
' "${CH_DISK_WARN_PCT:-70}" "${CH_DISK_CRIT_PCT:-85}"
}

diagnose_clickhouse() {
  have_clickhouse_component || die "storage/clickhouse не выбран"
  log "=== compose ps ==="
  compose_cmd ps
  log "=== диск ==="
  disk_usage_report || true
  log "=== версия ==="
  ch_exec_sql "SELECT version(), uptime()"
  log "=== память / CPU (метрики сервера, без содержимого событий) ==="
  ch_exec_sql "SELECT metric, value FROM system.metrics WHERE metric IN ('Query','Merge','PartMutation','MemoryTracking','BackgroundMergesAndMutationsPoolTask') FORMAT TSV"
  log "=== disks ==="
  ch_exec_sql "SELECT name, path, formatReadableSize(free_space) AS free, formatReadableSize(total_space) AS total FROM system.disks FORMAT TSV"
  log "=== parts ==="
  ch_exec_sql "SELECT database, table, count() AS parts, formatReadableSize(sum(bytes_on_disk)) AS bytes FROM system.parts WHERE active GROUP BY database, table ORDER BY database, table FORMAT TSV"
  log "=== merges ==="
  ch_exec_sql "SELECT database, table, elapsed, progress FROM system.merges FORMAT TSV"
  log "=== ошибки запросов (коды, без текста запроса и событий) ==="
  ch_exec_sql "SELECT event_time, type, exception_code FROM system.query_log WHERE event_date >= today() - 1 AND type IN ('ExceptionBeforeStart','ExceptionWhileProcessing') ORDER BY event_time DESC LIMIT 20 FORMAT TSV"
}
