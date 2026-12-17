#!/usr/bin/env bash
# Unit tests for console/run.sh (no live GCP / no image build).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN="${ROOT}/console/run.sh"
fail=0

assert_contains() {
  local msg="$1" hay="$2" needle="$3"
  if [[ "$hay" == *"$needle"* ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg} (missing ${needle})"
    fail=1
  fi
}

[[ -x "$RUN" ]] || { echo "FAIL run.sh not executable"; exit 1; }
bash -n "$RUN" && echo "OK bash -n run.sh" || { echo "FAIL bash -n"; fail=1; }

help_out=$(bash "$RUN" --help)
assert_contains "help Usage" "$help_out" "Usage:"
assert_contains "help Examples" "$help_out" "Examples:"
assert_contains "help no host gcloud" "$help_out" "Host gcloud is not required"
assert_contains "help image flag" "$help_out" "--image"
assert_contains "help precedence" "$help_out" "flag, then the environment variable, then the default"

set +e
empty="${tmpdir:-$(mktemp -d)}/nodocker"
mkdir -p "$empty"
out=$(PATH="$empty" /bin/bash "$RUN" gcloud auth list 2>&1)
rc=$?
set -e
if [[ $rc -ne 0 && "$out" == *"docker required"* ]]; then
  echo "OK no docker fails closed"
else
  echo "FAIL no-docker (rc=${rc} out=${out})"
  fail=1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/docker" << 'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "${DOCKER_LOG:?}"
if [[ -n "${GCP_PROJECT:-}" ]]; then
  printf 'project=%s\n' "$GCP_PROJECT" >> "${DOCKER_LOG:?}"
fi
if [[ -n "${GCP_CREDENTIALS_JSON:-}" ]]; then
  printf 'creds=%s\n' "$GCP_CREDENTIALS_JSON" >> "${DOCKER_LOG:?}"
fi
exit 0
EOF
chmod 755 "$work/docker"
printf '%s\n' '{"type":"service_account","client_email":"a@b.c","private_key":"from-file"}' > "$work/sa.json"
mkdir -p "$work/ws"
DOCKER_LOG="$work/log"
: > "$DOCKER_LOG"
set +e
PATH="$work:$PATH" \
  GCP_CONSOLE_IMAGE=from-env \
  GCP_CREDENTIALS_JSON='{"from":"env"}' \
  GCP_PROJECT=from-env \
  DOCKER_LOG="$DOCKER_LOG" \
  bash "$RUN" --image injected:tag --credentials-file "$work/sa.json" --project proj-flag --workspace "$work/ws" gcloud auth list
img_rc=$?
set -e
log="$(cat "$DOCKER_LOG")"
if [[ "$img_rc" -eq 0 ]]; then
  echo "OK injected image run exits 0"
else
  echo "FAIL injected image run (rc=${img_rc})"
  fail=1
fi
assert_contains "image flag selected" "$log" "image inspect injected:tag"
assert_not_contains() {
  local msg="$1" hay="$2" needle="$3"
  if [[ "$hay" == *"$needle"* ]]; then
    echo "FAIL ${msg} (unexpected ${needle})"
    fail=1
  else
    echo "OK ${msg}"
  fi
}
assert_not_contains "image env did not win" "$log" "image inspect from-env"
assert_contains "project flag selected" "$log" "project=proj-flag"
assert_contains "credentials file selected" "$log" "from-file"
assert_contains "workspace flag selected" "$log" "$work/ws:/ext-google"

exit "$fail"
