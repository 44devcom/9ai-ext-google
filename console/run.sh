#!/usr/bin/env bash
# Run GCP CLI inside the 9ai-ext-google console image. Host gcloud is not required.
# Usage:
#   ./run.sh --help
#   ./run.sh gcloud auth list
#   ./run.sh /ext-google/gce/ssh-vps.sh vpnbox1 --dry-run
set -euo pipefail

EXT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${GCP_CONSOLE_IMAGE:-hahu-gcp-console:local}"
WORKSPACE="$EXT_ROOT"
FLAG_CREDS=""
FLAG_PROJECT=""

usage() {
  cat <<'EOF'
Usage:
  ./run.sh --help
  ./run.sh [options] [command ...]

Runs command in the 9ai-ext-google Docker console (gcloud, gsutil, bq).
Host gcloud is not required. Docker is required.
Empty arguments run bash.

Precedence is the flag, then the environment variable, then the default.
  --image             Overrides GCP_CONSOLE_IMAGE (default: hahu-gcp-console:local)
  --credentials-file  Overrides GCP_CREDENTIALS_FILE. When set, that file is used
                      instead of GCP_CREDENTIALS_JSON.
  --project           Overrides GCP_PROJECT
  --workspace         Overrides the repo-root mount (default: the parent of console/)

Credentials when --credentials-file is omitted (first match):
  GCP_CREDENTIALS_JSON     minified service-account JSON
  GCP_CREDENTIALS_FILE     path to JSON (e.g. gcp.key.json)

Examples:
  ./run.sh --credentials-file ./sa.json gcloud auth list
  ./run.sh --image hahu-gcp-console:local --workspace . gcloud auth list
  GCP_CREDENTIALS_FILE=./sa.json ./run.sh gcloud auth list
  ./run.sh --help
EOF
}

die() {
  echo "Error: $*" >&2
  echo "  ./run.sh --credentials-file ./sa.json gcloud auth list" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --image)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--image requires a value"
      IMAGE="$2"
      shift 2
      ;;
    --image=*)
      IMAGE="${1#*=}"
      [[ -n "$IMAGE" ]] || die "--image requires a value"
      shift
      ;;
    --credentials-file)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--credentials-file requires a path"
      FLAG_CREDS="$2"
      shift 2
      ;;
    --credentials-file=*)
      FLAG_CREDS="${1#*=}"
      [[ -n "$FLAG_CREDS" ]] || die "--credentials-file requires a path"
      shift
      ;;
    --project)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--project requires a value"
      FLAG_PROJECT="$2"
      shift 2
      ;;
    --project=*)
      FLAG_PROJECT="${1#*=}"
      [[ -n "$FLAG_PROJECT" ]] || die "--project requires a value"
      shift
      ;;
    --workspace)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--workspace requires a path"
      WORKSPACE="$2"
      shift 2
      ;;
    --workspace=*)
      WORKSPACE="${1#*=}"
      [[ -n "$WORKSPACE" ]] || die "--workspace requires a path"
      shift
      ;;
    --)
      shift
      break
      ;;
    -*)
      die "unknown option: $1"
      ;;
    *)
      break
      ;;
  esac
done

if [[ -n "$FLAG_PROJECT" ]]; then
  GCP_PROJECT="$FLAG_PROJECT"
  export GCP_PROJECT
fi

command -v docker >/dev/null || die "docker required for 9ai-ext-google console (no host gcloud)"

load_creds() {
  local f=""
  if [[ -n "$FLAG_CREDS" ]]; then
    f="$FLAG_CREDS"
  elif [[ -n "${GCP_CREDENTIALS_JSON:-}" ]]; then
    return 0
  else
    f="${GCP_CREDENTIALS_FILE:-}"
  fi
  [[ -n "$f" && -f "$f" ]] || die "set GCP_CREDENTIALS_JSON or pass --credentials-file (or GCP_CREDENTIALS_FILE)"
  GCP_CREDENTIALS_JSON="$(python3 -c 'import json,sys; p=sys.argv[1]; json.load(open(p)); print(open(p).read())' "$f")"
  export GCP_CREDENTIALS_JSON
}

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  docker build -t "$IMAGE" "${EXT_ROOT}/console"
fi

load_creds

if [[ $# -eq 0 ]]; then
  set -- bash
fi

exec docker run --rm \
  -e GCP_CREDENTIALS_JSON \
  -e GCP_PROJECT \
  -e EXT_GOOGLE_IN_CONSOLE=1 \
  -e SSH_VPS_SKIP_WAIT \
  -e SSH_VPS_PUBKEY \
  -e CLOUDSDK_COMPUTE_ZONE \
  -e CLOUDSDK_COMPUTE_REGION \
  -v "${WORKSPACE}:/ext-google" \
  -w /ext-google \
  "$IMAGE" \
  "$@"
