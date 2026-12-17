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
  storage.sh BUCKET [--location LOCATION] [--project PROJECT] [options]

Create a regional Cloud Storage bucket with storage class STANDARD.

Always Free covers 5 GB-month of Standard storage in us-central1, us-east1,
and us-west1, plus 5,000 Class A operations, 50,000 Class B operations, and
100 GB of North America egress per month (excluding China and Australia).
Those caps are account-wide. They are not a bucket quota, and this script
does not upload objects or pre-allocate 5 GB.

BUCKET is a name or a gs:// URL.
--location defaults to us-central1 and must be one of:
  us-central1, us-east1, us-west1
Storage class is always STANDARD.

Other `gcloud storage buckets create` flags are passed through
(--uniform-bucket-level-access, --public-access-prevention, --labels, and
the rest). --default-storage-class is not accepted.

Examples:
  storage.sh my-bucket
  storage.sh my-bucket --location=us-east1
  storage.sh gs://my-bucket --location=us-west1 --project=my-proj
EOF
  common_flag_help
}

is_free_location() {
  case "$1" in
    us-central1|us-east1|us-west1)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_switch() {
  case "$1" in
    --uniform-bucket-level-access|--no-uniform-bucket-level-access|\
    --enable-autoclass|--no-enable-autoclass|\
    --enable-hierarchical-namespace|--no-enable-hierarchical-namespace|\
    --quiet|--log-http|--user-output-enabled|--no-user-output-enabled|-q)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

BUCKET=""
LOCATION="us-central1"
PROJECT=""
extra=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --location)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --location requires a LOCATION" >&2
        usage >&2
        exit 1
      fi
      LOCATION="$2"
      shift 2
      ;;
    --location=*)
      LOCATION="${1#*=}"
      if [[ -z "$LOCATION" ]]; then
        echo "error: --location requires a LOCATION" >&2
        usage >&2
        exit 1
      fi
      shift
      ;;
    --default-storage-class|--default-storage-class=*)
      echo "error: storage class is always STANDARD" >&2
      usage >&2
      exit 1
      ;;
    --project)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --project requires a PROJECT" >&2
        usage >&2
        exit 1
      fi
      PROJECT="$2"
      shift 2
      ;;
    --project=*)
      PROJECT="${1#*=}"
      if [[ -z "$PROJECT" ]]; then
        echo "error: --project requires a PROJECT" >&2
        usage >&2
        exit 1
      fi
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
      if [[ -n "$BUCKET" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      BUCKET="$1"
      shift
      ;;
  esac
done

if [[ -z "$BUCKET" ]]; then
  echo "error: BUCKET is required" >&2
  usage >&2
  exit 1
fi

if ! is_free_location "$LOCATION"; then
  echo "error: --location must be us-central1, us-east1, or us-west1 (got: $LOCATION)" >&2
  echo "error: Standard storage outside those regions is outside the 5 GB Always Free allowance" >&2
  usage >&2
  exit 1
fi

case "$BUCKET" in
  gs://*)
    uri="$BUCKET"
    ;;
  *)
    uri="gs://${BUCKET}"
    ;;
esac

args=(
  storage buckets create "$uri"
  "--location=${LOCATION}"
  --default-storage-class=STANDARD
)
if [[ -n "$PROJECT" ]]; then
  args+=("--project=${PROJECT}")
fi
if [[ ${#extra[@]} -gt 0 ]]; then
  args+=("${extra[@]}")
fi

run_gcp gcloud "${args[@]}"
