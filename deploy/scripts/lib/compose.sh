# SPDX-License-Identifier: Apache-2.0
# shellcheck shell=bash

COMPONENT_ID_RE='^[a-z][a-z0-9-]*/[a-z][a-z0-9-]*$'

component_dir() {
  local id=$1
  printf '%s/components/%s' "$DEPLOY_DIR" "$id"
}

component_compose() {
  local id=$1
  printf '%s/compose.yaml' "$(component_dir "$id")"
}

known_component() {
  local id=$1
  [ -f "$(component_compose "$id")" ]
}

validate_component_id() {
  local id=$1
  [[ $id =~ $COMPONENT_ID_RE ]] || die "некорректный ID компонента: $id"
  known_component "$id" || die "неизвестный компонент: $id (нет $(component_compose "$id"))"
}

parse_components() {
  local raw=${1:-}
  raw=${raw// /}
  [ -n "$raw" ] || die "не указаны компоненты; используйте --components layer/id"
  local IFS=,
  # shellcheck disable=SC2206
  local items=($raw)
  local id seen=""
  COMPONENTS=()
  for id in "${items[@]}"; do
    [ -n "$id" ] || continue
    validate_component_id "$id"
    case ",$seen," in
      *",$id,"*) die "компонент указан дважды: $id" ;;
    esac
    seen="${seen:+$seen,}$id"
    COMPONENTS+=("$id")
  done
  [ "${#COMPONENTS[@]}" -gt 0 ] || die "список компонентов пуст"
}

selection_file() {
  printf '%s/runtime/selection.env' "$DEPLOY_DIR"
}

save_selection() {
  local f
  f="$(selection_file)"
  mkdir -p "$(dirname "$f")"
  umask 077
  local joined
  joined="$(IFS=,; echo "${COMPONENTS[*]}")"
  cat >"$f" <<EOF
FOOTPRINT_COMPOSE_PROJECT=$PROJECT
FOOTPRINT_COMPONENTS=$joined
FOOTPRINT_PUBLISH=${CH_PUBLISH:-none}
EOF
}

load_selection() {
  local f
  f="$(selection_file)"
  [ -f "$f" ] || die "нет сохранённого выбора ($(selection_file)); сначала выполните up --components"
  # shellcheck disable=SC1090
  source "$f"
  PROJECT="${FOOTPRINT_COMPOSE_PROJECT:-footprint}"
  parse_components "${FOOTPRINT_COMPONENTS:-}"
  CH_PUBLISH="${FOOTPRINT_PUBLISH:-${CH_PUBLISH:-none}}"
}

compose_files_args() {
  COMPOSE_FILE_ARGS=(-f "$DEPLOY_DIR/compose.yaml")
  local id
  for id in "${COMPONENTS[@]}"; do
    COMPOSE_FILE_ARGS+=(-f "$(component_compose "$id")")
  done
  case "${CH_PUBLISH:-none}" in
    none | "") ;;
    loopback)
      local overlay="$DEPLOY_DIR/components/storage/clickhouse/compose.publish-loopback.yaml"
      local need=0
      for id in "${COMPONENTS[@]}"; do
        [ "$id" = "storage/clickhouse" ] && need=1
      done
      if [ "$need" = "1" ]; then
        [ -f "$overlay" ] || die "нет overlay публикации: $overlay"
        COMPOSE_FILE_ARGS+=(-f "$overlay")
      fi
      ;;
    *)
      die "неизвестное значение CH_PUBLISH=${CH_PUBLISH} (ожидается none или loopback)"
      ;;
  esac
}

compose_cmd() {
  compose_files_args
  local env_args=()
  if [ -n "${ENV_FILE:-}" ] && [ -f "$ENV_FILE" ]; then
    env_args=(--env-file "$ENV_FILE")
  elif [ -f "$DEPLOY_DIR/.env" ]; then
    env_args=(--env-file "$DEPLOY_DIR/.env")
  fi
  docker compose --project-directory "$DEPLOY_DIR" -p "$PROJECT" "${env_args[@]}" "${COMPOSE_FILE_ARGS[@]}" "$@"
}

# Quiet validation; does not print interpolated secrets.
compose_config_quiet() {
  compose_cmd config --quiet
}

list_service_names() {
  compose_cmd config --services
}

service_for_component() {
  local id=$1
  case "$id" in
    storage/clickhouse) printf '%s' "storage-clickhouse" ;;
    *)
      # Convention: layer-name with slash -> first path segment files use service prefix
      die "нет имени сервиса для компонента $id"
      ;;
  esac
}

check_loopback_ports_free() {
  [ "${CH_PUBLISH:-none}" = "loopback" ] || return 0
  require_cmd python3
  local http="${CH_HTTP_PORT:-8123}"
  local native="${CH_NATIVE_PORT:-9000}"
  python3 - "$http" "$native" <<'PY'
import socket, sys
ports = [int(sys.argv[1]), int(sys.argv[2])]
busy = []
for p in ports:
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("127.0.0.1", p))
    except OSError:
        busy.append(p)
    finally:
        s.close()
if busy:
    sys.stderr.write("конфликт порта loopback: %s\n" % ", ".join(str(p) for p in busy))
    sys.exit(1)
PY
}
