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
  functions.sh NAME [options]

Deploy a Cloud Run function (1st gen) with `gcloud functions deploy --no-gen2`.

Always Free for 1st gen covers 2 million invocations, 400,000 GB-seconds,
200,000 GHz-seconds, and 5 GB of egress per month. This script does not
meter that usage.

--gen2 is refused. A newly deployed 2nd-gen function shares the Cloud Run
pool; use cloudrun.sh for that. --no-gen2 is always set.

--source local paths under the monorepo root are rewritten to /workspace.

Other `gcloud functions deploy` flags are passed through.
Use either --flag=value or --flag value.

Examples:
  functions.sh hello --runtime=python312 --trigger-http --source=.
  functions.sh hello --runtime=python312 --trigger-topic=events --region=us-east1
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

is_remote_source() {
  case "$1" in
    gs://*|http://*|https://*|projects/*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

map_source() {
  local path="$1"
  if is_remote_source "$path"; then
    printf '%s\n' "$path"
    return 0
  fi
  map_to_workspace "$path"
}

is_switch() {
  case "$1" in
    --quiet|-q|--async|--log-http|--user-output-enabled|--no-user-output-enabled|\
    --allow-unauthenticated|--retry|--serve-all-traffic-latest-revision|--trigger-http)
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

refuse_gen2() {
  echo "error: --gen2 is outside the 1st-gen Always Free allowance" >&2
  echo "error: a 2nd-gen function shares the Cloud Run pool; use cloudrun.sh" >&2
  usage >&2
  exit 1
}

NAME=""
extra=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --gen2|--gen2=true|--gen2=True)
      refuse_gen2
      ;;
    --no-gen2|--gen2=false|--gen2=False)
      shift
      ;;
    --source)
      require_value "$1" "${2:-}"
      extra+=(--source "$(map_source "$2")")
      shift 2
      ;;
    --source=*)
      value="${1#*=}"
      require_value "--source" "$value"
      extra+=(--source "$(map_source "$value")")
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
      if [[ -n "$NAME" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      NAME="$1"
      shift
      ;;
  esac
done

if [[ -z "$NAME" ]]; then
  echo "error: NAME is required" >&2
  usage >&2
  exit 1
fi

args=(functions deploy "$NAME" --no-gen2)
if [[ ${#extra[@]} -gt 0 ]]; then
  args+=("${extra[@]}")
fi

run_gcp gcloud "${args[@]}"
