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
  cloudbuild.sh [SOURCE] [options]
  cloudbuild.sh --no-source [options]

Submit a Cloud Build job via the console container. Options are passed
through to `gcloud builds submit`. Machine type is not set unless you pass
--machine-type.

SOURCE defaults to "." and must be under the monorepo root (remapped to
/workspace). A gs:// URL, an http(s) Git URL, or a projects/... repository
resource is passed through unchanged. Do not pass SOURCE together with
--no-source.

--config and --ignore-file local paths are remapped to /workspace.
Use either --flag=value or --flag value.

Options:
  --config PATH                  Build config file (YAML or JSON)
  --tag IMAGE, -t IMAGE          Docker build in SOURCE and push IMAGE
  --pack builder=...,image=...   CNCF buildpacks (image= is required)
  --machine-type TYPE            e2-medium, e2-standard-2, e2-highcpu-8,
                                 e2-highcpu-32, n1-highcpu-8, n1-highcpu-32
  --disk-size GB                 Worker disk size in GB
  --timeout DURATION             For example 2h15m5s, or seconds if unitless
  --region REGION                Cloud Build region
  --substitutions K=V,...        Build substitutions
  --async                        Return after the build is created
  --no-cache                     Disable Kaniko layer cache
  --no-source                    Do not upload source
  --suppress-logs                Do not stream logs to stdout
  --service-account ACCOUNT      Build service account
  --worker-pool POOL             projects/.../locations/.../workerPools/...
  --worker-release CHANNEL       rapid, regular, stable, or a version
  --dir DIR                      Dir relative to a repository source
  --gcs-log-dir GCS_DIR          Cloud Storage directory for logs
  --gcs-source-staging-dir DIR   Cloud Storage directory for uploaded source
  --git-source-dir DIR           Dir relative to a Git source
  --git-source-revision REV      Git branch, tag, SHA, or ref
  --revision REV                 Revision for a 2nd-gen or Developer Connect repo
  --ignore-file PATH             Use this ignore file instead of .gcloudignore
  --default-buckets-behavior B   legacy-bucket or regional-user-owned-bucket
  --polling-interval SECONDS     Status poll interval (gcloud default: 1)
  --help, -h                     Show this help

gcloud-wide flags (--project, --quiet, and the rest) are passed through.

Examples:
  cloudbuild.sh . --config path/to/cloudbuild.yaml
  cloudbuild.sh apps/foo --tag REGION-docker.pkg.dev/PROJECT/REPO/IMAGE:tag
  cloudbuild.sh . --config path/to/cloudbuild.yaml \
    --machine-type=e2-standard-2 --disk-size=100
  cloudbuild.sh --no-source --config path/to/cloudbuild.yaml
EOF
  common_flag_help
}

# Map an absolute host path into the compose mount (/workspace = REPO_ROOT).
# REPO_ROOT may be "/" (this checkout mounts the filesystem root).
workspace_path() {
  local abs="$1"
  local rel

  if [[ "$abs" == "$REPO_ROOT" ]]; then
    printf '%s\n' "/workspace"
    return 0
  fi

  case "$abs" in
    "$REPO_ROOT"/*)
      rel="${abs#"$REPO_ROOT"/}"
      printf '%s\n' "/workspace/${rel}"
      return 0
      ;;
  esac

  if [[ "$REPO_ROOT" == "/" && "$abs" == /* ]]; then
    printf '%s\n' "/workspace${abs}"
    return 0
  fi

  return 1
}

# Resolve a host path and map it into the compose mount (/workspace = REPO_ROOT).
map_to_workspace() {
  local host_path="$1"
  local abs mapped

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

  if ! mapped="$(workspace_path "$abs")"; then
    echo "error: path must be under monorepo root ($REPO_ROOT): $host_path" >&2
    exit 1
  fi
  printf '%s\n' "$mapped"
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

is_switch() {
  case "$1" in
    --async|--no-cache|--suppress-logs|--quiet|--log-http|\
    --user-output-enabled|--no-user-output-enabled|-q)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

SOURCE=""
NO_SOURCE=0
gcloud_args=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --config|--ignore-file)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: $1 requires a path" >&2
        usage >&2
        exit 1
      fi
      gcloud_args+=("$1" "$(map_to_workspace "$2")")
      shift 2
      ;;
    --config=*|--ignore-file=*)
      flag="${1%%=*}"
      value="${1#*=}"
      if [[ -z "$value" ]]; then
        echo "error: $flag requires a path" >&2
        usage >&2
        exit 1
      fi
      gcloud_args+=("$flag" "$(map_to_workspace "$value")")
      shift
      ;;
    --no-source)
      NO_SOURCE=1
      gcloud_args+=(--no-source)
      shift
      ;;
    -*)
      if [[ "$1" == *=* ]] || is_switch "$1"; then
        gcloud_args+=("$1")
        shift
      elif [[ $# -ge 2 && "$2" != -* ]]; then
        gcloud_args+=("$1" "$2")
        shift 2
      else
        gcloud_args+=("$1")
        shift
      fi
      ;;
    *)
      if [[ -n "$SOURCE" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 1
      fi
      SOURCE="$1"
      shift
      ;;
  esac
done

if [[ -n "$SOURCE" && "$NO_SOURCE" -eq 1 ]]; then
  echo "error: do not pass SOURCE together with --no-source" >&2
  usage >&2
  exit 1
fi

args=(builds submit)
if [[ "$NO_SOURCE" -eq 0 ]]; then
  SOURCE="${SOURCE:-.}"
  if is_remote_source "$SOURCE"; then
    args+=("$SOURCE")
  else
    args+=("$(map_to_workspace "$SOURCE")")
  fi
fi
if [[ ${#gcloud_args[@]} -gt 0 ]]; then
  args+=("${gcloud_args[@]}")
fi

run_gcp gcloud "${args[@]}"
