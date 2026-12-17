#!/usr/bin/env bash
set -euo pipefail

_lib_default="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../scripts/img/_common.sh"
_lib="$_lib_default"
_pick=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --lib)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --lib requires a path" >&2
        echo "  --lib console/scripts/img/_common.sh" >&2
        exit 1
      fi
      _lib="$2"
      shift 2
      ;;
    --lib=*)
      _lib="${1#*=}"
      if [[ -z "$_lib" ]]; then
        echo "error: --lib requires a path" >&2
        echo "  --lib console/scripts/img/_common.sh" >&2
        exit 1
      fi
      shift
      ;;
    *)
      _pick+=("$1")
      shift
      ;;
  esac
done
# shellcheck disable=SC1090
# shellcheck source=../scripts/img/_common.sh
source "$_lib"
consume_injected_flags "${_pick[@]+"${_pick[@]}"}"
if [[ ${#INJECTED_ARGS[@]} -gt 0 ]]; then
  set -- "${INJECTED_ARGS[@]}"
else
  set --
fi
unset _lib _lib_default _pick

usage() {
  cat <<'EOF'
Usage:
  secrets.sh SECRET [--data-file PATH] [options]

Create a Secret Manager secret.

Always Free covers 6 active secret versions, 10,000 access operations,
and 3 rotation notifications per month. Those caps are account-wide.
This script does not count versions or access operations.

--replication-policy defaults to automatic, which bills as one location.
user-managed replication is allowed. Each location counts toward the 6
active versions.

--data-file adds one secret version after the secret is created. A local
path under the monorepo root is rewritten to /workspace.

Other `gcloud secrets create` flags are passed through.
Use either --flag=value or --flag value.

Examples:
  secrets.sh api-key --data-file=./secrets/api-key.txt
  secrets.sh api-key --replication-policy=user-managed --locations=us-central1
EOF
  common_flag_help
}

# Resolve a host path and map it into the compose mount (/workspace = REPO_ROOT).
map_to_workspace() {
  local host_path="$1"
  local abs

  case "$host_path" in
    /workspace|/workspace/*)
      printf '%s\n' "$host_path"
      return 0
      ;;
  esac

  if [[ -d "$host_path" ]]; then
    abs="$(cd "$host_path" && pwd)"
  elif [[ -e "$host_path" ]]; then
    abs="$(cd "$(dirname "$host_path")" && pwd)/$(basename "$host_path")"
  else
    echo "error: path does not exist: $host_path" >&2
    exit 1
  fi

  case "$abs" in
    "$REPO_ROOT")
      printf '%s\n' "/workspace"
      ;;
    "$REPO_ROOT"/*)
      printf '%s\n' "/workspace/${abs#"$REPO_ROOT"/}"
      ;;
    *)
      echo "error: path must be under monorepo root ($REPO_ROOT): $host_path" >&2
      exit 1
      ;;
  esac
}

is_switch() {
  case "$1" in
    --quiet|-q|--async|--log-http|--user-output-enabled|--no-user-output-enabled)
      return 0
      ;;
    --no-*|--clear-*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

require_value() {
  local flag="$1"
  local value="${2:-}"
  if [[ -z "$value" || "$value" == -* ]]; then
    echo "error: $flag requires a value" >&2
    usage >&2
    exit 1
  fi
}

SECRET=""
DATA_FILE=""
HAS_REPLICATION=0
PROJECT=""
quiet=()
extra=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --data-file)
      require_value "$1" "${2:-}"
      DATA_FILE="$(map_to_workspace "$2")"
      shift 2
      ;;
    --data-file=*)
      value="${1#*=}"
      require_value "--data-file" "$value"
      DATA_FILE="$(map_to_workspace "$value")"
      shift
      ;;
    --replication-policy)
      require_value "$1" "${2:-}"
      HAS_REPLICATION=1
      extra+=("$1" "$2")
      shift 2
      ;;
    --replication-policy=*)
      value="${1#*=}"
      require_value "--replication-policy" "$value"
      HAS_REPLICATION=1
      extra+=("$1")
      shift
      ;;
    --project)
      require_value "$1" "${2:-}"
      PROJECT="$2"
      shift 2
      ;;
    --project=*)
      PROJECT="${1#*=}"
      require_value "--project" "$PROJECT"
      shift
      ;;
    --quiet|-q)
      quiet+=("$1")
      shift
      ;;
    -*)
      if [[ "$1" == *=* ]] || is_switch "$1"; then
        extra+=("$1")
        shift
      elif [[ $# -ge 2 && "$2" != -* ]]; then
        extra+=("$1" "$2")
        shift 2
      else
        extra+=("$1")
        shift
      fi
      ;;
    *)
      if [[ -n "$SECRET" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      SECRET="$1"
      shift
      ;;
  esac
done

if [[ -z "$SECRET" ]]; then
  echo "error: SECRET is required" >&2
  usage >&2
  exit 1
fi

args=(secrets create "$SECRET")
if [[ "$HAS_REPLICATION" -eq 0 ]]; then
  args+=(--replication-policy=automatic)
fi
if [[ -n "$PROJECT" ]]; then
  args+=("--project=${PROJECT}")
fi
if [[ ${#quiet[@]} -gt 0 ]]; then
  args+=("${quiet[@]}")
fi
if [[ ${#extra[@]} -gt 0 ]]; then
  args+=("${extra[@]}")
fi

run_gcp gcloud "${args[@]}"

if [[ -n "$DATA_FILE" ]]; then
  vargs=(secrets versions add "$SECRET" "--data-file=${DATA_FILE}")
  if [[ -n "$PROJECT" ]]; then
    vargs+=("--project=${PROJECT}")
  fi
  if [[ ${#quiet[@]} -gt 0 ]]; then
    vargs+=("${quiet[@]}")
  fi
  run_gcp gcloud "${vargs[@]}"
fi
