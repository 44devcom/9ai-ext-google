#!/usr/bin/env bash
# Checks free_tier help text and refusals that happen before gcloud.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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

assert_rc_contains() {
  local msg="$1" rc="$2" hay="$3" needle="$4"
  if [[ "$rc" -ne 0 && "$hay" == *"$needle"* && "$hay" != *"GCP_CREDENTIALS"* ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg} (rc=${rc})"
    echo "$hay"
    fail=1
  fi
}

for script in "$ROOT"/*.sh; do
  name="$(basename "$script")"
  [[ "$name" == "test-free-tier.sh" ]] && continue
  if bash -n "$script"; then
    echo "OK bash -n ${name}"
  else
    echo "FAIL bash -n ${name}"
    fail=1
  fi
  help_out="$(bash "$script" --help)"
  assert_contains "${name} help" "$help_out" "Usage:"
done

storage_help="$(bash "$ROOT/storage.sh" --help)"
assert_contains "storage class A" "$storage_help" "5,000 Class A"
assert_contains "storage egress" "$storage_help" "100 GB of North America egress"

compute_help="$(bash "$ROOT/compute.sh" --help)"
assert_contains "compute e2-micro" "$compute_help" "e2-micro"
assert_contains "compute ipv4" "$compute_help" "3.65"

secrets_help="$(bash "$ROOT/secrets.sh" --help)"
assert_contains "secrets versions" "$secrets_help" "6 active secret versions"

pubsub_help="$(bash "$ROOT/pubsub.sh" --help)"
assert_contains "pubsub messages" "$pubsub_help" "10 GiB"

run_help="$(bash "$ROOT/cloudrun.sh" --help)"
assert_contains "run requests" "$run_help" "2 million requests"
assert_contains "run tier 1" "$run_help" "Tier 1"

fn_help="$(bash "$ROOT/functions.sh" --help)"
assert_contains "functions gb-seconds" "$fn_help" "400,000 GB-seconds"
assert_contains "functions pool" "$fn_help" "cloudrun.sh"

app_help="$(bash "$ROOT/appengine.sh" --help)"
assert_contains "app f1" "$app_help" "28 instance-hours"
assert_contains "app flex" "$app_help" "flexible"

init_help="$(bash "$ROOT/initialize.sh" --help)"
assert_contains "init secret manager" "$init_help" "Secret Manager"

set +e
out="$(bash "$ROOT/storage.sh" my-bucket --location=europe-west1 2>&1)"
rc=$?
set -e
assert_rc_contains "storage region refused" "$rc" "$out" "us-central1"

set +e
out="$(bash "$ROOT/cloudrun.sh" web --image=example --no-cpu-throttling 2>&1)"
rc=$?
set -e
assert_rc_contains "run instance billing refused" "$rc" "$out" "instance-based billing"

set +e
out="$(bash "$ROOT/functions.sh" hello --gen2 2>&1)"
rc=$?
set -e
assert_rc_contains "functions gen2 refused" "$rc" "$out" "1st-gen"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/app.yaml" <<'EOF'
runtime: python312
env: flex
EOF
set +e
out="$(bash "$ROOT/appengine.sh" deploy "$tmp/app.yaml" 2>&1)"
rc=$?
set -e
assert_rc_contains "app flex refused" "$rc" "$out" "Standard only"

cat > "$tmp/app.yaml" <<'EOF'
runtime: python312
env: "flexible"
EOF
set +e
out="$(bash "$ROOT/appengine.sh" deploy "$tmp/app.yaml" 2>&1)"
rc=$?
set -e
assert_rc_contains "app flexible refused" "$rc" "$out" "Standard only"

exit "$fail"
