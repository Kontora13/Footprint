# SPDX-License-Identifier: Apache-2.0
# shellcheck shell=bash
# Shared helpers. Do not print secret file contents.

set -euo pipefail

FOOTPRINT_INFRA_VERSION="0.1.0"
export FOOTPRINT_INFRA_VERSION

log() { printf '%s\n' "$*"; }
err() { printf '%s\n' "$*" >&2; }
die() { err "ошибка: $*"; exit 1; }

require_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "не найдена команда: $c"
  done
}

script_dir() {
  local src="${BASH_SOURCE[0]}"
  while [ -L "$src" ]; do
    local dir
    dir="$(cd -P "$(dirname "$src")" && pwd)"
    src="$(readlink "$src")"
    [[ $src != /* ]] && src="$dir/$src"
  done
  cd -P "$(dirname "$src")" && pwd
}

# deploy/ is two levels up from scripts/lib
deploy_dir() {
  local lib
  lib="$(script_dir)"
  cd "$lib/../.." && pwd
}

xml_escape() {
  local s=$1
  s=${s//&/&amp;}
  s=${s//</&lt;}
  s=${s//>/&gt;}
  s=${s//\"/&quot;}
  s=${s//\'/&apos;}
  printf '%s' "$s"
}

sql_quote() {
  local s=$1
  s=${s//\'/\'\'}
  printf "'%s'" "$s"
}

# Strip a single trailing LF/CRLF. Empty after strip is an error for secrets.
read_secret_file() {
  local f=$1
  [ -f "$f" ] || die "нет файла секрета: $f"
  [ -r "$f" ] || die "нет права на чтение секрета: $f"
  python3 - "$f" <<'PY'
import pathlib, sys
raw = pathlib.Path(sys.argv[1]).read_bytes()
if raw.endswith(b"\r\n"):
    raw = raw[:-2]
elif raw.endswith(b"\n"):
    raw = raw[:-1]
if not raw:
    sys.stderr.write("пустой секрет: %s\n" % sys.argv[1])
    sys.exit(1)
if b"\x00" in raw:
    sys.stderr.write("секрет содержит NUL: %s\n" % sys.argv[1])
    sys.exit(1)
sys.stdout.buffer.write(raw)
PY
}

sha256_hex() {
  printf '%s' "$1" | openssl dgst -sha256 -hex | awk '{print $NF}'
}

resolve_path() {
  local base=$1 rel=$2
  if [[ $rel = /* ]]; then
    printf '%s' "$rel"
  else
    cd "$base" && python3 - "$rel" <<'PY'
import os, sys
print(os.path.abspath(sys.argv[1]))
PY
  fi
}

load_env_file() {
  local f=$1
  [ -f "$f" ] || return 0
  set -a
  # shellcheck disable=SC1090
  source "$f"
  set +a
}

is_dry_run() {
  [ "${FOOTPRINT_DRY_RUN:-0}" = "1" ]
}

confirm() {
  local prompt=$1
  local expected=${2:-YES}
  local answer
  printf '%s ' "$prompt" >&2
  read -r answer
  [ "$answer" = "$expected" ]
}
