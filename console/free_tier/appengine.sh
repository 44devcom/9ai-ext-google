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
  appengine.sh create --region REGION [options]
  appengine.sh deploy [APP_YAML] [options]

App Engine Standard Environment only.

Always Free covers 28 instance-hours per day of F1 instances, 9
instance-hours per day of B1 instances, and 1 GB of egress per day.
The flexible environment is refused. This script does not meter usage.

create runs `gcloud app create`. Region is not restricted.
deploy runs `gcloud app deploy`. APP_YAML defaults to app.yaml. If env
is flex or flexible, deploy exits before gcloud.

A local APP_YAML under the monorepo root is rewritten to /workspace.
Other flags are passed through. Use either --flag=value or --flag value.

Examples:
  appengine.sh create --region=us-central1
  appengine.sh deploy
  appengine.sh deploy app.yaml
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

# Print the top-level env value from an App Engine yaml, or nothing.
yaml_env() {
  local file="$1"
  local line val
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" ]] && continue
    [[ "$line" == [[:space:]]* ]] && continue
    [[ "$line" == env:* ]] || continue
    val="${line#env:}"
    val="${val#"${val%%[![:space:]]*}"}"
    val="${val%"${val##*[![:space:]]}"}"
    case "$val" in
      \"*\") val="${val#\"}"; val="${val%\"}" ;;
      \'*\') val="${val#\'}"; val="${val%\'}" ;;
    esac
    printf '%s\n' "$val"
    return 0
  done < "$file"
}

is_switch() {
  case "$1" in
    --quiet|-q|--async|--log-http|--user-output-enabled|--no-user-output-enabled|\
    --promote|--stop-previous-version)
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

if [[ $# -eq 0 ]]; then
  echo "error: command is required (create or deploy)" >&2
  usage >&2
  exit 1
fi

case "$1" in
  --help|-h)
    usage
    exit 0
    ;;
  create|deploy)
    COMMAND="$1"
    shift
    ;;
  *)
    echo "error: unknown command: $1" >&2
    usage >&2
    exit 1
    ;;
esac

if [[ "$COMMAND" == "create" ]]; then
  REGION=""
  extra=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help|-h)
        usage
        exit 0
        ;;
      --region)
        require_value "$1" "${2:-}"
        REGION="$2"
        shift 2
        ;;
      --region=*)
        REGION="${1#*=}"
        require_value "--region" "$REGION"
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
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
        ;;
    esac
  done

  if [[ -z "$REGION" ]]; then
    echo "error: --region is required" >&2
    usage >&2
    exit 1
  fi

  args=(app create "--region=${REGION}")
  if [[ ${#extra[@]} -gt 0 ]]; then
    args+=("${extra[@]}")
  fi
  run_gcp gcloud "${args[@]}"
  exit 0
fi

YAML=""
extra=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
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
      if [[ -n "$YAML" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      YAML="$1"
      shift
      ;;
  esac
done

YAML="${YAML:-app.yaml}"
if [[ -d "$YAML" ]]; then
  YAML="${YAML%/}/app.yaml"
fi
if [[ ! -f "$YAML" ]]; then
  echo "error: APP_YAML not found: $YAML" >&2
  usage >&2
  exit 1
fi

env_val="$(yaml_env "$YAML")"
env_lc="$(printf '%s' "$env_val" | tr '[:upper:]' '[:lower:]')"
case "$env_lc" in
  flex|flexible)
    echo "error: App Engine flexible environment is outside the Always Free allowance (Standard only)" >&2
    usage >&2
    exit 1
    ;;
esac

args=(app deploy "$(map_to_workspace "$YAML")")
if [[ ${#extra[@]} -gt 0 ]]; then
  args+=("${extra[@]}")
fi
run_gcp gcloud "${args[@]}"
