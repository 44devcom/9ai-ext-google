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
  cloudrun.sh SERVICE (--image IMAGE | --source PATH) [--region REGION] [options]

Deploy a Cloud Run service with request-based billing.

Always Free, for request-based billing, covers 2 million requests,
360,000 GB-seconds of memory, 180,000 vCPU-seconds, and 1 GB of
North America egress per month. Usage is priced at Tier 1 (us-central1)
equivalent rates. This script does not meter that usage.

Jobs and worker pools are not deployed here. --no-cpu-throttling
(instance-based billing) is refused. --cpu-throttling is always set.

--region defaults to us-central1. Any region is accepted.
--source local paths under the monorepo root are rewritten to /workspace.

Other `gcloud run deploy` flags are passed through.
Use either --flag=value or --flag value.

Examples:
  cloudrun.sh web --image=us-central1-docker.pkg.dev/PROJECT/REPO/web:tag
  cloudrun.sh web --source=.
  cloudrun.sh web --source=. --region=us-east1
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
    --allow-unauthenticated|--cpu-boost|--default-url|--deploy-health-check|\
    --gpu-zonal-redundancy|--iap|--invoker-iam-check|--session-affinity|\
    --automatic-updates|--use-http2)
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

refuse_instance_billing() {
  echo "error: $1 is instance-based billing, outside the Cloud Run Always Free allowance" >&2
  usage >&2
  exit 1
}

SERVICE=""
HAS_IMAGE=0
HAS_SOURCE=0
HAS_REGION=0
extra=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --no-cpu-throttling|--cpu-throttling=false|--cpu-throttling=False|--cpu-throttling=0)
      refuse_instance_billing "$1"
      ;;
    --cpu-throttling|--cpu-throttling=true|--cpu-throttling=True)
      shift
      ;;
    --image)
      require_value "$1" "${2:-}"
      HAS_IMAGE=1
      extra+=(--image "$2")
      shift 2
      ;;
    --image=*)
      value="${1#*=}"
      require_value "--image" "$value"
      HAS_IMAGE=1
      extra+=("--image=${value}")
      shift
      ;;
    --source)
      require_value "$1" "${2:-}"
      HAS_SOURCE=1
      extra+=(--source "$(map_source "$2")")
      shift 2
      ;;
    --source=*)
      value="${1#*=}"
      require_value "--source" "$value"
      HAS_SOURCE=1
      extra+=(--source "$(map_source "$value")")
      shift
      ;;
    --region)
      require_value "$1" "${2:-}"
      HAS_REGION=1
      extra+=(--region "$2")
      shift 2
      ;;
    --region=*)
      value="${1#*=}"
      require_value "--region" "$value"
      HAS_REGION=1
      extra+=("$1")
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
      if [[ -n "$SERVICE" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      SERVICE="$1"
      shift
      ;;
  esac
done

if [[ -z "$SERVICE" ]]; then
  echo "error: SERVICE is required" >&2
  usage >&2
  exit 1
fi

if [[ "$HAS_IMAGE" -eq 0 && "$HAS_SOURCE" -eq 0 ]]; then
  echo "error: --image or --source is required" >&2
  usage >&2
  exit 1
fi

args=(run deploy "$SERVICE")
if [[ "$HAS_REGION" -eq 0 ]]; then
  args+=(--region=us-central1)
fi
args+=(--cpu-throttling)
if [[ ${#extra[@]} -gt 0 ]]; then
  args+=("${extra[@]}")
fi

run_gcp gcloud "${args[@]}"
