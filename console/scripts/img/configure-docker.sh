#!/usr/bin/env bash
set -euo pipefail

_lib_default="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"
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
# shellcheck source=./_common.sh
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
  configure-docker.sh [REGION|HOST ...]

Obtain an access token via the GCP console container and run
`docker login` on the host for Artifact Registry (no host gcloud SDK required).

Arguments:
  REGION or HOST   Region (e.g. europe-west1) or full host
                   (e.g. europe-west1-docker.pkg.dev).
                   Default: europe-west1 → europe-west1-docker.pkg.dev
                   Also accepts gcr.io / REGION-docker.pkg.dev forms.

Examples:
  configure-docker.sh
  configure-docker.sh europe-west1
  configure-docker.sh us-central1-docker.pkg.dev gcr.io

Requires Artifact Registry Reader (pull) or Writer (push) on the SA.
Tokens expire (~1h); re-run this script when pulls/pushes start failing auth.
EOF
  common_flag_help
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi

hosts=()
if [[ $# -eq 0 ]]; then
  hosts+=("europe-west1-docker.pkg.dev")
else
  for arg in "$@"; do
    if [[ "$arg" == *.* ]]; then
      hosts+=("$arg")
    else
      hosts+=("${arg}-docker.pkg.dev")
    fi
  done
fi

if [[ "${DRY_RUN:-0}" == 1 ]]; then
  echo "docker compose -f ${COMPOSE_FILE} run --rm gcp gcloud auth print-access-token"
  for host in "${hosts[@]}"; do
    echo "docker login -u oauth2accesstoken --password-stdin https://${host}"
  done
  exit 0
fi

token="$(run_gcp gcloud auth print-access-token)"
if [[ -z "$token" ]]; then
  echo "error: failed to obtain access token" >&2
  exit 1
fi

for host in "${hosts[@]}"; do
  printf '%s' "$token" | docker login -u oauth2accesstoken --password-stdin "https://${host}"
  echo "Logged in host Docker to: ${host}" >&2
done
