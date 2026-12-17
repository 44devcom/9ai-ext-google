#!/usr/bin/env bash
# One-time (idempotent) project setup for free_tier scripts.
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

DEFAULT_REGION="us-central1"

APIS=(
  cloudbuild.googleapis.com
  compute.googleapis.com
  storage.googleapis.com
  logging.googleapis.com
  artifactregistry.googleapis.com
  secretmanager.googleapis.com
  pubsub.googleapis.com
  run.googleapis.com
  cloudfunctions.googleapis.com
  appengine.googleapis.com
)

# Cloud Build service agent (staging bucket, build orchestration).
CLOUDBUILD_SA_ROLES=(
  roles/cloudbuild.builds.builder
  roles/storage.admin
)

# Default Compute Engine SA runs regional Cloud Build workers on many projects.
COMPUTE_SA_ROLES=(
  roles/storage.objectViewer
  roles/logging.logWriter
  roles/artifactregistry.writer
)

usage() {
  cat <<'EOF'
Usage:
  initialize.sh [--region REGION] [--skip-apis] [--skip-iam] [--skip-bucket]

Enable APIs and IAM needed for the free_tier scripts.

Requires a credential that can enable services and set project IAM
(typically Owner or roles/owner on the billing project).

Options:
  --region REGION   Cloud Build staging bucket location (default: us-central1)
  --skip-apis       Skip gcloud services enable
  --skip-iam        Skip IAM policy bindings
  --skip-bucket     Skip gs://PROJECT_ID_cloudbuild bucket check/create
  --help, -h        Show this help

Reads project from GCP_PROJECT or gcloud config (via console/.env credentials).

Sets:
  APIs: Cloud Build, Compute, Storage, Logging, Artifact Registry,
    Secret Manager, Pub/Sub, Cloud Run, Cloud Functions, App Engine
  IAM on PROJECT_NUMBER@cloudbuild.gserviceaccount.com:
    cloudbuild.builds.builder, storage.admin
  IAM on PROJECT_NUMBER-compute@developer.gserviceaccount.com:
    storage.objectViewer, logging.logWriter, artifactregistry.writer
  Staging bucket: gs://PROJECT_ID_cloudbuild (if missing)

Examples:
  initialize.sh --region us-central1
  initialize.sh --dry-run
  initialize.sh --lib console/scripts/img/_common.sh
EOF
  common_flag_help
}

REGION="$DEFAULT_REGION"
SKIP_APIS=0
SKIP_IAM=0
SKIP_BUCKET=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --region)
      REGION="${2:-}"
      if [[ -z "$REGION" ]]; then
        echo "error: --region requires a REGION" >&2
        exit 1
      fi
      shift 2
      ;;
    --region=*)
      REGION="${1#*=}"
      shift
      ;;
    --skip-apis)
      SKIP_APIS=1
      shift
      ;;
    --skip-iam)
      SKIP_IAM=1
      shift
      ;;
    --skip-bucket)
      SKIP_BUCKET=1
      shift
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      echo "error: unexpected argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

project_id() {
  if [[ -n "${GCP_PROJECT:-}" ]]; then
    printf '%s\n' "$GCP_PROJECT"
    return 0
  fi
  run_gcp gcloud config get-value project 2>/dev/null
}

has_iam_binding() {
  local project="$1"
  local member="$2"
  local role="$3"
  run_gcp gcloud projects get-iam-policy "$project" \
    --flatten='bindings[].members' \
    --filter="bindings.members:$member AND bindings.role:$role" \
    --format='value(bindings.role)' 2>/dev/null | grep -qxF "$role"
}

bind_iam() {
  local project="$1"
  local member="$2"
  local role="$3"

  if has_iam_binding "$project" "$member" "$role"; then
    echo "iam: $member already has $role"
    return 0
  fi

  echo "iam: granting $role to $member"
  run_gcp gcloud projects add-iam-policy-binding "$project" \
    --member="$member" \
    --role="$role" \
    --condition=None \
    --quiet
}

if [[ "${DRY_RUN:-0}" == 1 ]]; then
  project="${GCP_PROJECT:-PROJECT}"
  bucket="${project}_cloudbuild"
  if [[ "$SKIP_APIS" -eq 0 ]]; then
    echo "docker compose -f ${COMPOSE_FILE} run --rm gcp gcloud services enable ${APIS[*]} --project=${project}"
  fi
  if [[ "$SKIP_IAM" -eq 0 ]]; then
    echo "docker compose -f ${COMPOSE_FILE} run --rm gcp gcloud projects add-iam-policy-binding ${project} --role=roles/cloudbuild.builds.builder"
  fi
  if [[ "$SKIP_BUCKET" -eq 0 ]]; then
    echo "docker compose -f ${COMPOSE_FILE} run --rm gcp gsutil mb -p ${project} -l ${REGION} gs://${bucket}"
  fi
  echo "project: ${project}"
  echo "project_number: PROJECT_NUMBER"
  echo "bucket: gs://${bucket}"
  echo "next: console/free_tier/storage.sh BUCKET --location=${REGION}"
  exit 0
fi

ensure_credentials
PROJECT="$(project_id)"
if [[ -z "$PROJECT" ]]; then
  echo "error: could not resolve GCP project (set GCP_PROJECT or gcloud config)" >&2
  exit 1
fi

echo "project: $PROJECT"

PROJECT_NUMBER="$(run_gcp gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
if [[ -z "$PROJECT_NUMBER" ]]; then
  echo "error: could not resolve project number for $PROJECT" >&2
  exit 1
fi

echo "project_number: $PROJECT_NUMBER"

CLOUDBUILD_SA="serviceAccount:${PROJECT_NUMBER}@cloudbuild.gserviceaccount.com"
COMPUTE_SA="serviceAccount:${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"

if [[ "$SKIP_APIS" -eq 0 ]]; then
  echo "enabling APIs..."
  run_gcp gcloud services enable "${APIS[@]}" --project="$PROJECT"
else
  echo "skipping API enable"
fi

if [[ "$SKIP_IAM" -eq 0 ]]; then
  echo "configuring Cloud Build service account IAM..."
  for role in "${CLOUDBUILD_SA_ROLES[@]}"; do
    bind_iam "$PROJECT" "$CLOUDBUILD_SA" "$role"
  done

  echo "configuring default Compute Engine service account IAM (Cloud Build worker)..."
  for role in "${COMPUTE_SA_ROLES[@]}"; do
    bind_iam "$PROJECT" "$COMPUTE_SA" "$role"
  done
else
  echo "skipping IAM bindings"
fi

BUCKET="${PROJECT}_cloudbuild"
if [[ "$SKIP_BUCKET" -eq 0 ]]; then
  echo "checking staging bucket gs://${BUCKET}..."
  if run_gcp gsutil ls -b "gs://${BUCKET}" >/dev/null 2>&1; then
    echo "bucket: gs://${BUCKET} exists"
  else
    echo "bucket: creating gs://${BUCKET} in ${REGION}"
    run_gcp gsutil mb -p "$PROJECT" -l "$REGION" "gs://${BUCKET}"
  fi
else
  echo "skipping staging bucket"
fi

echo "bucket: gs://${BUCKET}"
echo "next: console/free_tier/storage.sh BUCKET --location=${REGION}"
