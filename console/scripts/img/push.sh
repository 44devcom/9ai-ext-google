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
  push.sh IMAGE [--tag SOURCE] [--configure]

Push an image with the host Docker daemon (after Artifact Registry auth).

Options:
  --tag SOURCE             docker tag SOURCE IMAGE before push
  --configure              Run configure-docker.sh for the image's registry host first
  --configure-script PATH  configure-docker.sh to run (default: configure-docker.sh next to this script)
  --help, -h               Show this help

Examples:
  push.sh europe-west1-docker.pkg.dev/PROJECT/REPO/IMAGE:tag
  push.sh europe-west1-docker.pkg.dev/PROJECT/REPO/IMAGE:tag --tag my-app:local
  push.sh europe-west1-docker.pkg.dev/PROJECT/REPO/IMAGE:tag --tag my-app:local --configure
  push.sh europe-west1-docker.pkg.dev/PROJECT/REPO/IMAGE:tag --configure --configure-script ./configure-docker.sh --dry-run
EOF
  common_flag_help
}

CONFIGURE=0
IMAGE=""
TAG_SOURCE=""
CONFIGURE_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/configure-docker.sh"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --configure)
      CONFIGURE=1
      shift
      ;;
    --configure-script)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --configure-script requires a path" >&2
        echo "  push.sh IMAGE --configure --configure-script ./configure-docker.sh" >&2
        exit 1
      fi
      CONFIGURE_SCRIPT="$2"
      shift 2
      ;;
    --configure-script=*)
      CONFIGURE_SCRIPT="${1#*=}"
      if [[ -z "$CONFIGURE_SCRIPT" ]]; then
        echo "error: --configure-script requires a path" >&2
        echo "  push.sh IMAGE --configure --configure-script ./configure-docker.sh" >&2
        exit 1
      fi
      shift
      ;;
    --tag)
      TAG_SOURCE="${2:-}"
      if [[ -z "$TAG_SOURCE" ]]; then
        echo "error: --tag requires a SOURCE image" >&2
        usage >&2
        exit 1
      fi
      shift 2
      ;;
    --tag=*)
      TAG_SOURCE="${1#*=}"
      shift
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -n "$IMAGE" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      IMAGE="$1"
      shift
      ;;
  esac
done

require_arg "IMAGE" "$IMAGE"

host="${IMAGE%%/*}"
if [[ "${DRY_RUN:-0}" == 1 ]]; then
  if [[ "$CONFIGURE" -eq 1 ]]; then
    echo "$CONFIGURE_SCRIPT $host"
  fi
  if [[ -n "$TAG_SOURCE" ]]; then
    echo "docker tag $TAG_SOURCE $IMAGE"
  fi
  echo "docker push $IMAGE"
  exit 0
fi

if [[ "$CONFIGURE" -eq 1 ]]; then
  "$CONFIGURE_SCRIPT" "$host"
fi

if [[ -n "$TAG_SOURCE" ]]; then
  docker tag "$TAG_SOURCE" "$IMAGE"
  echo "Tagged $TAG_SOURCE → $IMAGE" >&2
fi

docker push "$IMAGE"
