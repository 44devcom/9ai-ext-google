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
  pubsub.sh TOPIC [--subscription NAME] [options]

Create a Pub/Sub topic. Optionally create a pull subscription on it.

Always Free covers 10 GiB of messages per month. That cap is account-wide.
This script does not publish messages.

--subscription NAME is not a topic flag. After the topic exists it runs
`gcloud pubsub subscriptions create NAME --topic=TOPIC`.

Other `gcloud pubsub topics create` flags are passed through.
Use either --flag=value or --flag value.

Examples:
  pubsub.sh events
  pubsub.sh events --subscription=events-pull
EOF
  common_flag_help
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

TOPIC=""
SUBSCRIPTION=""
PROJECT=""
quiet=()
extra=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --subscription)
      require_value "$1" "${2:-}"
      SUBSCRIPTION="$2"
      shift 2
      ;;
    --subscription=*)
      SUBSCRIPTION="${1#*=}"
      require_value "--subscription" "$SUBSCRIPTION"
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
      if [[ -n "$TOPIC" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      TOPIC="$1"
      shift
      ;;
  esac
done

if [[ -z "$TOPIC" ]]; then
  echo "error: TOPIC is required" >&2
  usage >&2
  exit 1
fi

args=(pubsub topics create "$TOPIC")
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

if [[ -n "$SUBSCRIPTION" ]]; then
  sargs=(pubsub subscriptions create "$SUBSCRIPTION" "--topic=${TOPIC}")
  if [[ -n "$PROJECT" ]]; then
    sargs+=("--project=${PROJECT}")
  fi
  if [[ ${#quiet[@]} -gt 0 ]]; then
    sargs+=("${quiet[@]}")
  fi
  run_gcp gcloud "${sargs[@]}"
fi
