# SPDX-License-Identifier: Apache-2.0
# shellcheck shell=bash

SECRET_NAMES=(ch_admin_password ch_migration_password ch_importer_password ch_viewer_password ch_health_password)

password_file_for() {
  local name=$1
  case "$name" in
    ch_admin_password) resolve_path "$DEPLOY_DIR" "${CH_ADMIN_PASSWORD_FILE:-./secrets/ch_admin_password}" ;;
    ch_migration_password) resolve_path "$DEPLOY_DIR" "${CH_MIGRATION_PASSWORD_FILE:-./secrets/ch_migration_password}" ;;
    ch_importer_password) resolve_path "$DEPLOY_DIR" "${CH_IMPORTER_PASSWORD_FILE:-./secrets/ch_importer_password}" ;;
    ch_viewer_password) resolve_path "$DEPLOY_DIR" "${CH_VIEWER_PASSWORD_FILE:-./secrets/ch_viewer_password}" ;;
    ch_health_password) resolve_path "$DEPLOY_DIR" "${CH_HEALTH_PASSWORD_FILE:-./secrets/ch_health_password}" ;;
    *) die "неизвестный секрет: $name" ;;
  esac
}

init_secrets() {
  mkdir -p "$DEPLOY_DIR/secrets"
  local name path
  for name in "${SECRET_NAMES[@]}"; do
    path="$(password_file_for "$name")"
    if [ -f "$path" ]; then
      log "секрет уже есть: secrets/$(basename "$path")"
      continue
    fi
    if is_dry_run; then
      log "plan: создать секрет $(basename "$path")"
      continue
    fi
    umask 077
    openssl rand -hex 24 >"$path"
    chmod 600 "$path"
    log "создан секрет: secrets/$(basename "$path") (права 0600)"
  done
}

require_secrets_for_clickhouse() {
  local name path
  for name in "${SECRET_NAMES[@]}"; do
    path="$(password_file_for "$name")"
    [ -f "$path" ] || die "отсутствует секрет: $path (выполните init-secrets)"
    [ -s "$path" ] || die "пустой секрет: $path"
  done
}

write_client_xml() {
  local dest=$1 user=$2 password=$3
  mkdir -p "$(dirname "$dest")"
  umask 077
  cat >"$dest" <<EOF
<config>
    <user>$(xml_escape "$user")</user>
    <password>$(xml_escape "$password")</password>
    <host>127.0.0.1</host>
    <port>9000</port>
</config>
EOF
  chmod 600 "$dest"
}

write_xml_users() {
  local admin_user="${CH_ADMIN_USER:-ch_admin}"
  local health_user="${CH_HEALTH_USER:-ch_health}"
  local admin_pw health_pw admin_hash health_hash
  admin_pw="$(read_secret_file "$(password_file_for ch_admin_password)")"
  health_pw="$(read_secret_file "$(password_file_for ch_health_password)")"
  admin_hash="$(sha256_hex "$admin_pw")"
  health_hash="$(sha256_hex "$health_pw")"

  local dest="$DEPLOY_DIR/runtime/clickhouse/users.d/20-users.xml"
  mkdir -p "$(dirname "$dest")"
  umask 077
  cat >"$dest" <<EOF
<clickhouse>
    <users>
        <${admin_user}>
            <password_sha256_hex>${admin_hash}</password_sha256_hex>
            <networks>
                <ip>127.0.0.1</ip>
                <ip>::1</ip>
                <ip>10.0.0.0/8</ip>
                <ip>172.16.0.0/12</ip>
                <ip>192.168.0.0/16</ip>
            </networks>
            <profile>footprint_admin</profile>
            <quota>default</quota>
            <access_management>1</access_management>
        </${admin_user}>
        <${health_user}>
            <password_sha256_hex>${health_hash}</password_sha256_hex>
            <networks>
                <ip>127.0.0.1</ip>
                <ip>::1</ip>
                <ip>10.0.0.0/8</ip>
                <ip>172.16.0.0/12</ip>
                <ip>192.168.0.0/16</ip>
            </networks>
            <profile>footprint_health</profile>
            <quota>default</quota>
            <access_management>0</access_management>
        </${health_user}>
    </users>
</clickhouse>
EOF
  chmod 600 "$dest"

  write_client_xml "$DEPLOY_DIR/runtime/clickhouse/client/admin.xml" "$admin_user" "$admin_pw"
  write_client_xml "$DEPLOY_DIR/runtime/clickhouse/client/health.xml" "$health_user" "$health_pw"
  write_client_xml "$DEPLOY_DIR/runtime/clickhouse/client/migration.xml" "${CH_MIGRATION_USER:-ch_migration}" \
    "$(read_secret_file "$(password_file_for ch_migration_password)")"
  write_client_xml "$DEPLOY_DIR/runtime/clickhouse/client/importer.xml" "${CH_IMPORTER_USER:-ch_importer}" \
    "$(read_secret_file "$(password_file_for ch_importer_password)")"
  write_client_xml "$DEPLOY_DIR/runtime/clickhouse/client/viewer.xml" "${CH_VIEWER_USER:-ch_viewer}" \
    "$(read_secret_file "$(password_file_for ch_viewer_password)")"
}

sql_host_clause() {
  printf "HOST IP '127.0.0.1', IP '::1', IP '10.0.0.0/8', IP '172.16.0.0/12', IP '192.168.0.0/16'"
}

write_bootstrap_users_sql() {
  local dest="$DEPLOY_DIR/runtime/clickhouse/bootstrap-users.sql"
  local mig imp view
  local mig_h imp_h view_h
  mig="$(read_secret_file "$(password_file_for ch_migration_password)")"
  imp="$(read_secret_file "$(password_file_for ch_importer_password)")"
  view="$(read_secret_file "$(password_file_for ch_viewer_password)")"
  mig_h="$(sha256_hex "$mig")"
  imp_h="$(sha256_hex "$imp")"
  view_h="$(sha256_hex "$view")"
  local mu="${CH_MIGRATION_USER:-ch_migration}"
  local iu="${CH_IMPORTER_USER:-ch_importer}"
  local vu="${CH_VIEWER_USER:-ch_viewer}"
  mkdir -p "$(dirname "$dest")"
  umask 077
  cat >"$dest" <<EOF
CREATE USER IF NOT EXISTS ${mu} IDENTIFIED WITH sha256_hash BY '${mig_h}' $(sql_host_clause);
CREATE USER IF NOT EXISTS ${iu} IDENTIFIED WITH sha256_hash BY '${imp_h}' $(sql_host_clause);
CREATE USER IF NOT EXISTS ${vu} IDENTIFIED WITH sha256_hash BY '${view_h}' $(sql_host_clause);
GRANT footprint_migration TO ${mu};
GRANT footprint_importer TO ${iu};
GRANT footprint_viewer TO ${vu};
SET DEFAULT ROLE footprint_migration TO ${mu};
SET DEFAULT ROLE footprint_importer TO ${iu};
SET DEFAULT ROLE footprint_viewer TO ${vu};
EOF
  chmod 600 "$dest"
}

prepare_clickhouse_runtime() {
  require_secrets_for_clickhouse
  if is_dry_run; then
    log "plan: сгенерировать runtime XML пользователей и client config (хеши, без вывода секретов)"
    return 0
  fi
  write_xml_users
  write_bootstrap_users_sql
}
