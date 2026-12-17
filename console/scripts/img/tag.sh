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
  tag.sh SOURCE DEST

Tag a local Docker image (host Docker daemon).

Examples:
  tag.sh my-app:local europe-west1-docker.pkg.dev/PROJECT/REPO/my-app:latest
EOF
  common_flag_help
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi

require_arg "SOURCE" "${1:-}"
require_arg "DEST" "${2:-}"

if [[ "${DRY_RUN:-0}" == 1 ]]; then
  echo "docker tag $1 $2"
  exit 0
fi

docker tag "$1" "$2"
echo "Tagged $1 → $2" >&2
