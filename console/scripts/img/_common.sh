#!/usr/bin/env bash
# Shared helpers for Artifact Registry scripts. Sourced, not executed.

set -euo pipefail

CONSOLE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REPO_ROOT="$(cd "$CONSOLE_ROOT/../../../../.." && pwd)"
COMPOSE_FILE="$CONSOLE_ROOT/docker-compose.yml"
DEFAULT_CREDS="$REPO_ROOT/gcp.json"
EXPORT_SCRIPT="$CONSOLE_ROOT/scripts/export.sh"
CREDENTIALS_FILE=""
DRY_RUN="${DRY_RUN:-0}"
INJECTED_ARGS=()

# Flags shared by every caller. A path flag wins over the default.
# Credentials stay: GCP_CREDENTIALS_JSON, then --credentials-file, then
# console/.env, then repo gcp.json.
common_flag_help() {
  cat <<'EOF'

Shared path flags. A flag wins over the default.
Credentials: GCP_CREDENTIALS_JSON, then --credentials-file, then console/.env, then repo gcp.json.
  --lib PATH              Helper to source (default: console/scripts/img/_common.sh)
  --compose-file PATH     Compose file (default: console/docker-compose.yml)
  --credentials-file PATH Service account JSON file
  --export-script PATH    export.sh for a key file (default: console/scripts/export.sh)
  --dry-run               Print planned commands; do not call docker or gcloud
EOF
}

consume_injected_flags() {
  local flag="" val=""
  INJECTED_ARGS=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --lib|--compose-file|--credentials-file|--export-script)
        flag="$1"
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          echo "error: ${flag} requires a path" >&2
          echo "  ${flag} PATH" >&2
          exit 1
        fi
        val="$2"
        case "$flag" in
          --lib) ;;
          --compose-file) COMPOSE_FILE="$val" ;;
          --credentials-file) CREDENTIALS_FILE="$val" ;;
          --export-script) EXPORT_SCRIPT="$val" ;;
        esac
        shift 2
        ;;
      --lib=*|--compose-file=*|--credentials-file=*|--export-script=*)
        flag="${1%%=*}"
        val="${1#*=}"
        if [[ -z "$val" ]]; then
          echo "error: ${flag} requires a path" >&2
          echo "  ${flag} PATH" >&2
          exit 1
        fi
        case "$flag" in
          --lib) ;;
          --compose-file) COMPOSE_FILE="$val" ;;
          --credentials-file) CREDENTIALS_FILE="$val" ;;
          --export-script) EXPORT_SCRIPT="$val" ;;
        esac
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      *)
        INJECTED_ARGS+=("$1")
        shift
        ;;
    esac
  done
}

credentials_json_valid() {
  [[ -n "${GCP_CREDENTIALS_JSON:-}" ]] || return 1
  python3 -c '
import json, os, sys
raw = os.environ["GCP_CREDENTIALS_JSON"]
for candidate in (raw, raw.encode().decode("unicode_escape")):
    try:
        json.loads(candidate)
        sys.exit(0)
    except json.JSONDecodeError:
        continue
sys.exit(1)
' >/dev/null 2>&1
}

load_console_dotenv() {
  local env_file="$CONSOLE_ROOT/.env"
  [[ -f "$env_file" ]] || return 1
  [[ -z "${GCP_CREDENTIALS_JSON:-}" ]] || return 0

  local exported
  if ! exported="$(
    python3 - "$env_file" <<'PY'
import json
import sys
from pathlib import Path

env = Path(sys.argv[1])
for line in env.read_text().splitlines():
    if not line.startswith("GCP_CREDENTIALS_JSON="):
        continue
    val = line.split("=", 1)[1].strip()
    if (val.startswith('"') and val.endswith('"')) or (
        val.startswith("'") and val.endswith("'")
    ):
        val = val[1:-1]
    for candidate in (val, val.encode().decode("unicode_escape")):
        try:
            data = json.loads(candidate)
            print(json.dumps(data, separators=(",", ":")))
            sys.exit(0)
        except json.JSONDecodeError:
            continue
    sys.exit(1)
PY
  )"; then
    return 1
  fi

  export GCP_CREDENTIALS_JSON="$exported"
}

load_credentials_file() {
  local file="$1"
  if [[ ! -f "$file" ]]; then
    echo "error: credentials file not found: $file" >&2
    echo "  --credentials-file /path/to/sa.json" >&2
    exit 1
  fi
  # shellcheck disable=SC1090
  eval "$(bash "$EXPORT_SCRIPT" "$file")"
  export GCP_CREDENTIALS_JSON
}

ensure_credentials() {
  if credentials_json_valid; then
    return 0
  fi
  unset GCP_CREDENTIALS_JSON
  if [[ -n "$CREDENTIALS_FILE" ]]; then
    load_credentials_file "$CREDENTIALS_FILE"
    return 0
  fi
  if load_console_dotenv; then
    return 0
  fi
  if [[ -f "$DEFAULT_CREDS" ]]; then
    load_credentials_file "$DEFAULT_CREDS"
    return 0
  fi
  echo "error: GCP_CREDENTIALS_JSON is unset and $DEFAULT_CREDS was not found" >&2
  echo "  --credentials-file /path/to/sa.json" >&2
  exit 1
}

run_gcp() {
  if [[ "${DRY_RUN:-0}" == 1 ]]; then
    printf 'docker compose -f %s run --rm gcp' "$COMPOSE_FILE"
    if [[ $# -gt 0 ]]; then
      printf ' %s' "$@"
    fi
    printf '\n'
    return 0
  fi
  ensure_credentials
  docker compose -f "$COMPOSE_FILE" run --rm gcp "$@"
}

require_arg() {
  local name="$1"
  local value="${2:-}"
  if [[ -z "$value" ]]; then
    echo "error: missing required argument: $name" >&2
    usage >&2
    exit 1
  fi
}
