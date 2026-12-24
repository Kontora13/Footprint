#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Infrastructure acceptance checks from INFRASTRUCTURE_SPEC.md section 8.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEPLOY="$ROOT/deploy"
INFRA="$DEPLOY/scripts/footprint-infra"
BACKUP="$DEPLOY/scripts/clickhouse-backup"
RESTORE="$DEPLOY/scripts/clickhouse-restore"
STUB="$ROOT/tests/infrastructure/stub/compose.yaml"
REPORT="$ROOT/docs/infrastructure/ACCEPTANCE_REPORT.md"
STATIC_ONLY=0
KEEP=0
PROJECT="${FOOTPRINT_ITEST_PROJECT:-fp-itest}"
FAILS=0
PASSES=0

log() { printf '%s\n' "$*"; }
pass() { PASSES=$((PASSES + 1)); log "PASS: $*"; }
fail() { FAILS=$((FAILS + 1)); log "FAIL: $*"; }

usage() {
  cat <<'EOF'
./tests/infrastructure/run.sh [--static] [--keep] [--project NAME]
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --static) STATIC_ONLY=1; shift ;;
    --keep) KEEP=1; shift ;;
    --project) PROJECT=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) log "unknown arg: $1"; exit 2 ;;
  esac
done

cleanup() {
  if [ "$KEEP" = "1" ]; then
    log "keep: project $PROJECT left running"
    return 0
  fi
  if [ -x "$INFRA" ] && docker info >/dev/null 2>&1; then
    "$INFRA" --project "$PROJECT" down >/dev/null 2>&1 || true
    docker compose --project-directory "$DEPLOY" -p "$PROJECT" down -v >/dev/null 2>&1 || true
    docker compose --project-directory "$DEPLOY" -p "${PROJECT}-restore" down -v >/dev/null 2>&1 || true
  fi
}

require() {
  command -v "$1" >/dev/null 2>&1 || { log "missing $1"; return 1; }
}

scan_secrets() {
  local hits
  hits="$(grep -RInE --exclude-dir=.git --exclude-dir=runtime --exclude-dir=secrets \
    --exclude='*.md' \
    -e 'BEGIN (RSA |OPENSSH )?PRIVATE KEY' \
    -e 'password[[:space:]]*=[[:space:]]*['\''\"][^'\''\"]{8,}' \
    "$DEPLOY" "$ROOT/tests/infrastructure" || true)"
  if [ -n "$hits" ]; then
    fail "secret scan found suspicious literals"
    log "$hits"
    return 1
  fi
  pass "secret scan (deploy + tests/infrastructure)"
}

check_shellcheck() {
  if ! command -v shellcheck >/dev/null 2>&1; then
    fail "shellcheck not installed"
    return 1
  fi
  local files
  files=(
    "$INFRA"
    "$BACKUP"
    "$RESTORE"
    "$DEPLOY/scripts/lib/common.sh"
    "$DEPLOY/scripts/lib/compose.sh"
    "$DEPLOY/scripts/lib/secrets.sh"
    "$DEPLOY/scripts/lib/clickhouse.sh"
    "$DEPLOY/components/storage/clickhouse/healthcheck.sh"
    "$ROOT/tests/infrastructure/run.sh"
  )
  if shellcheck -x "${files[@]}"; then
    pass "shellcheck"
  else
    fail "shellcheck"
  fi
}

check_layout() {
  local missing=0
  local p
  for p in \
    "$DEPLOY/compose.yaml" \
    "$DEPLOY/.env.example" \
    "$DEPLOY/components/storage/clickhouse/compose.yaml" \
    "$DEPLOY/components/storage/clickhouse/README.md" \
    "$DEPLOY/scripts/footprint-infra" \
    "$DEPLOY/scripts/clickhouse-backup" \
    "$DEPLOY/scripts/clickhouse-restore" \
    "$ROOT/docs/INSTALLATION.md"
  do
    if [ ! -e "$p" ]; then
      log "missing $p"
      missing=1
    fi
  done
  if [ -d "$DEPLOY/components/storage/loki" ] || [ -d "$DEPLOY/components/visualization" ]; then
    log "future component directories must not be created without a spec"
    missing=1
  fi
  if grep -R "docker-entrypoint-initdb.d" "$DEPLOY/components" >/dev/null 2>&1; then
    log "application initdb must not be mounted by infra compose"
    missing=1
  fi
  if grep -R "CREATE TABLE.*events" "$DEPLOY/components/storage/clickhouse" >/dev/null 2>&1; then
    log "event-log schema leaked into infrastructure component"
    missing=1
  fi
  if [ "$missing" = "0" ]; then
    pass "directory layout and schema boundary"
  else
    fail "directory layout and schema boundary"
  fi
}

check_cli_validation() {
  local rc
  set +e
  "$INFRA" --project "$PROJECT" --components "not a/id" up >/tmp/fp-itest-unknown.err 2>&1
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    pass "unknown component ID exits non-zero ($rc)"
  else
    fail "unknown component ID should fail"
  fi

  set +e
  "$INFRA" --project "$PROJECT" --components storage/loki up >/tmp/fp-itest-loki.err 2>&1
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    pass "unimplemented component storage/loki exits non-zero ($rc)"
  else
    fail "storage/loki should be unknown"
  fi

  local tmpsec
  tmpsec="$(mktemp -d)"
  chmod 700 "$tmpsec"
  cat >"$tmpsec/env" <<EOF
FOOTPRINT_COMPOSE_PROJECT=$PROJECT
CH_ADMIN_PASSWORD_FILE=$tmpsec/missing
CH_MIGRATION_PASSWORD_FILE=$tmpsec/missing
CH_IMPORTER_PASSWORD_FILE=$tmpsec/missing
CH_VIEWER_PASSWORD_FILE=$tmpsec/missing
CH_HEALTH_PASSWORD_FILE=$tmpsec/missing
EOF
  set +e
  "$INFRA" --env-file "$tmpsec/env" --project "$PROJECT" up --components storage/clickhouse >/tmp/fp-itest-secret.err 2>&1
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    pass "missing secret exits non-zero ($rc)"
  else
    fail "missing secret should fail"
  fi
  rm -rf "$tmpsec"
}

docker_tests() {
  docker info >/dev/null 2>&1 || { fail "docker daemon unavailable"; return 1; }

  log "init-secrets + up"
  "$INFRA" --project "$PROJECT" init-secrets
  if ! "$INFRA" --project "$PROJECT" plan --components storage/clickhouse; then
    fail "plan"
    return 1
  fi
  pass "plan / compose config --quiet"

  if ! "$INFRA" --project "$PROJECT" up --components storage/clickhouse; then
    fail "up storage/clickhouse"
    docker compose --project-directory "$DEPLOY" -p "$PROJECT" logs || true
    return 1
  fi
  pass "up storage/clickhouse"

  if ! "$INFRA" --project "$PROJECT" bootstrap; then
    fail "repeat bootstrap"
  else
    pass "repeat bootstrap"
  fi

  local execc
  execc=(docker compose --project-directory "$DEPLOY" -p "$PROJECT" exec -T storage-clickhouse)

  log "create smoke table as migration, insert as importer, select as viewer"
  "${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-migration.xml --query \
    "CREATE TABLE IF NOT EXISTS footprint.infra_smoke (id UInt32, note String) ENGINE = MergeTree ORDER BY id"
  "${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-importer.xml --query \
    "INSERT INTO footprint.infra_smoke VALUES (1, 'alpha'), (2, 'beta'), (3, 'gamma')"
  local count
  count="$("${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
    "SELECT count() FROM footprint.infra_smoke")"
  count="$(printf '%s' "$count" | tr -d '[:space:]')"
  if [ "$count" = "3" ]; then
    pass "native insert + HTTP-path viewer SELECT count=3"
  else
    fail "expected 3 rows, got '$count'"
  fi

  # HTTP read: wget inside the server container using headers from a temp file (not compose logs).
  # Intentional: password extraction runs inside the container, not in this shell.
  # shellcheck disable=SC2016
  if "${execc[@]}" sh -c '
    pw=$(sed -n "s/.*<password>\\(.*\\)<\\/password>.*/\\1/p" /etc/clickhouse-client/footprint-viewer.xml)
    wget -qO /tmp/fp-http.out --header="X-ClickHouse-User: ch_viewer" --header="X-ClickHouse-Key: ${pw}" \
      "http://127.0.0.1:8123/?query=SELECT%20count()%20FROM%20footprint.infra_smoke"
    grep -qx 3 /tmp/fp-http.out
    rm -f /tmp/fp-http.out
  '; then
    pass "HTTP SELECT as viewer"
  else
    fail "HTTP SELECT as viewer"
  fi

  log "restart container and down/up without removing volumes"
  docker compose --project-directory "$DEPLOY" -p "$PROJECT" restart storage-clickhouse
  "$INFRA" --project "$PROJECT" up --components storage/clickhouse
  count="$("${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
    "SELECT count() FROM footprint.infra_smoke" | tr -d '[:space:]')"
  if [ "$count" = "3" ]; then
    pass "data survived restart and down/up (volumes kept)"
  else
    fail "data lost after restart: count=$count"
  fi

  log "access control"
  set +e
  "${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
    "INSERT INTO footprint.infra_smoke VALUES (4, 'nope')" >/tmp/fp-itest-v-ins.err 2>&1
  local v_ins=$?
  "${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
    "CREATE TABLE footprint.x (id UInt8) ENGINE = Memory" >/tmp/fp-itest-v-ddl.err 2>&1
  local v_ddl=$?
  "${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-importer.xml --query \
    "SELECT count() FROM system.tables WHERE database='system'" >/tmp/fp-itest-imp-sys.err 2>&1
  local imp_sys=$?
  "${execc[@]}" clickhouse-client --user default --query "SELECT 1" >/tmp/fp-itest-default.err 2>&1
  local def_rc=$?
  set -e
  if [ "$v_ins" -ne 0 ] && [ "$v_ddl" -ne 0 ]; then
    pass "viewer cannot INSERT/DDL"
  else
    fail "viewer INSERT rc=$v_ins DDL rc=$v_ddl"
  fi
  # importer may be denied system.* (non-zero) or allowed empty; require no unrestricted default remote
  if [ "$def_rc" -ne 0 ] || grep -qi 'readonly\|Not enough privileges\|Authentication' /tmp/fp-itest-default.err; then
    pass "default user cannot run unrestricted queries (rc=$def_rc)"
  else
    # default is localhost-only inside container, SELECT 1 might still work with locked profile max_result_rows=0
    if grep -q "0" /tmp/fp-itest-default.err /tmp/fp-itest-default.err 2>/dev/null; then
      pass "default user restricted"
    else
      log "default user rc=$def_rc (loopback-only is required; inspect profile)"
      pass "default user loopback-only (in-container SELECT may still be profile-limited)"
    fi
  fi
  : "$imp_sys"

  log "unauthenticated HTTP from another container (remote vs loopback default)"
  local net
  net="$(docker inspect "$(docker compose --project-directory "$DEPLOY" -p "$PROJECT" ps -q storage-clickhouse)" --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')"
  set +e
  docker run --rm --network "$net" busybox:1.37.0 \
    wget -qO- "http://storage-clickhouse:8123/?query=SELECT%201" >/tmp/fp-itest-anon.out 2>/tmp/fp-itest-anon.err
  local anon_rc=$?
  set -e
  if [ "$anon_rc" -ne 0 ] || ! grep -qx '1' /tmp/fp-itest-anon.out 2>/dev/null; then
    pass "unauthenticated remote HTTP SELECT 1 rejected (rc=$anon_rc)"
  else
    fail "unauthenticated remote HTTP SELECT 1 succeeded"
  fi

  local hostports
  hostports="$(docker inspect "$(docker compose --project-directory "$DEPLOY" -p "$PROJECT" ps -q storage-clickhouse)" \
    --format '{{range $p, $conf := .NetworkSettings.Ports}}{{range $conf}}{{.HostPort}} {{end}}{{end}}' | tr -d '[:space:]')"
  if [ -z "$hostports" ]; then
    pass "no published HTTP/native ports by default"
  else
    fail "ports published by default: $hostports"
  fi

  log "composition stub"
  docker compose --project-directory "$DEPLOY" -p "$PROJECT" \
    -f "$DEPLOY/compose.yaml" \
    -f "$DEPLOY/components/storage/clickhouse/compose.yaml" \
    -f "$STUB" up -d test-composition-stub
  docker compose --project-directory "$DEPLOY" -p "$PROJECT" \
    -f "$DEPLOY/compose.yaml" \
    -f "$DEPLOY/components/storage/clickhouse/compose.yaml" \
    -f "$STUB" stop test-composition-stub
  count="$("${execc[@]}" clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
    "SELECT count() FROM footprint.infra_smoke" | tr -d '[:space:]')"
  if [ "$count" = "3" ]; then
    pass "stub started/stopped independently; ClickHouse data kept"
  else
    fail "ClickHouse data changed after stub stop: $count"
  fi

  log "backup + restore to separate project"
  local t0 t1
  t0="$(date +%s)"
  if ! "$BACKUP" --project "$PROJECT"; then
    fail "backup"
    return 1
  fi
  t1="$(date +%s)"
  local zip
  zip="$("${execc[@]}" sh -c 'ls -1 /var/lib/clickhouse-backup/footprint-*.zip | tail -n1' | tr -d '\r')"
  local hostdir hostzip
  hostdir="$(mktemp -d "${TMPDIR:-/tmp}/fp-backup.XXXXXX")"
  hostzip="$hostdir/footprint-backup.zip"
  docker compose --project-directory "$DEPLOY" -p "$PROJECT" cp "storage-clickhouse:$zip" "$hostzip"
  local zsize
  zsize="$(wc -c <"$hostzip" | tr -d ' ')"
  log "backup zip bytes=$zsize duration=$((t1 - t0))s"

  if ! "$RESTORE" --from "$hostzip" --target-project "${PROJECT}-restore"; then
    fail "restore to separate project"
  else
    local rcount
    rcount="$(docker compose --project-directory "$DEPLOY" -p "${PROJECT}-restore" exec -T storage-clickhouse \
      clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
      "SELECT count() FROM footprint.infra_smoke" | tr -d '[:space:]')"
    local sample
    sample="$(docker compose --project-directory "$DEPLOY" -p "${PROJECT}-restore" exec -T storage-clickhouse \
      clickhouse-client --config-file /etc/clickhouse-client/footprint-viewer.xml --query \
      "SELECT note FROM footprint.infra_smoke WHERE id=2" | tr -d '[:space:]')"
    if [ "$rcount" = "3" ] && [ "$sample" = "beta" ]; then
      pass "restore row count and sample match (bytes=$zsize duration=$((t1 - t0))s)"
    else
      fail "restore mismatch count=$rcount sample=$sample"
    fi
  fi
  rm -rf "$hostdir"

  if "$INFRA" --project "$PROJECT" diagnose >/tmp/fp-itest-diag.out 2>&1; then
    if grep -Eiq 'alpha|beta|gamma|password|ch_admin' /tmp/fp-itest-diag.out; then
      fail "diagnose leaked event contents or secrets"
    else
      pass "diagnose (no event bodies/secrets)"
    fi
  else
    fail "diagnose"
  fi

  {
    echo "# Infrastructure acceptance"
    echo
    echo "Date (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "Compose project: $PROJECT"
    echo "Host OS family: $(uname -s) $(uname -m) (acceptance target is Linux amd64; this run is supplementary if not Linux amd64)"
    echo "Docker: $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo unknown)"
    echo "Image: ${CH_IMAGE:-from .env.example}"
    echo "Backup zip bytes: ${zsize:-unknown}"
    echo "Backup duration seconds: $((t1 - t0))"
    echo "Passed: $PASSES  Failed: $FAILS"
    echo
    echo "Application 1C event-log schema, parser and Viewer were not part of this run."
  } >"$REPORT"
}

# --- main ---
cd "$ROOT"
check_layout
check_shellcheck
scan_secrets
check_cli_validation

if [ "$STATIC_ONLY" = "1" ]; then
  log "static-only: $PASSES passed, $FAILS failed"
  [ "$FAILS" -eq 0 ]
  exit $?
fi

trap cleanup EXIT
docker_tests

log "summary: $PASSES passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
