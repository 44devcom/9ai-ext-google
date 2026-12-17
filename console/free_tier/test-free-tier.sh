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
  if [[ "$rc" -ne 0 && "$hay" == *"$needle"* && "$hay" != *"GCP_CREDENTIALS_JSON is unset"* ]]; then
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

# shellcheck source=console/free_tier/menu_options.sh
source "$ROOT/menu_options.sh"

assert_eq() {
  local msg="$1" got="$2" want="$3"
  if [[ "$got" == "$want" ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg}"
    printf ' got: %s\n want: %s\n' "$got" "$want"
    fail=1
  fi
}

assert_eq "storage location choices" \
  "${q_choices[storage.sh|location]}" \
  "us-central1|us-east1|us-west1"
assert_eq "compute no-address type" "${q_type[compute.sh|no-address]}" "bool"
assert_eq "compute interface type" "${q_type[compute.sh|boot-disk-interface]}" "enum"
assert_eq "compute interface choices" \
  "${q_choices[compute.sh|boot-disk-interface]}" \
  "SCSI|NVME"

q_apply_help_defaults storage.sh "$(bash "$ROOT/storage.sh" --help)"
q_apply_help_defaults secrets.sh "$(bash "$ROOT/secrets.sh" --help)"
q_apply_help_defaults cloudbuild.sh "$(bash "$ROOT/cloudbuild.sh" --help)"
q_apply_help_defaults appengine.sh "$(bash "$ROOT/appengine.sh" --help)"
q_apply_help_defaults initialize.sh "$(bash "$ROOT/initialize.sh" --help)"
q_apply_help_defaults cloudrun.sh "$(bash "$ROOT/cloudrun.sh" --help)"
assert_eq "storage default" "${q_val[storage.sh|location]:-}" "us-central1"
assert_eq "secrets default" "${q_val[secrets.sh|replication-policy]:-}" "automatic"
assert_eq "cloudbuild source default" "${q_val[cloudbuild.sh|source]:-}" "."
assert_eq "cloudbuild poll default" "${q_val[cloudbuild.sh|polling-interval]:-}" "1"
assert_eq "appengine yaml default" "${q_val[appengine.sh|app-yaml]:-}" "app.yaml"
assert_eq "initialize region default" "${q_val[initialize.sh|region]:-}" "us-central1"
assert_eq "cloudrun region default" "${q_val[cloudrun.sh|region]:-}" "us-central1"

read -r box_h box_w box_list < <(fit_box 24 80)
if ((box_h <= 24 && box_w <= 80 && box_h >= 1 && box_w >= 1 && box_list >= 1 && box_list <= box_h)); then
  echo "OK fit 24x80"
else
  echo "FAIL fit 24x80 (${box_h}x${box_w} list ${box_list})"
  fail=1
fi
read -r box_h box_w box_list < <(fit_box 10 30)
if ((box_h <= 10 && box_w <= 30 && box_h >= 1 && box_w >= 1 && box_list >= 1 && box_list <= box_h)); then
  echo "OK fit 10x30"
else
  echo "FAIL fit 10x30 (${box_h}x${box_w} list ${box_list})"
  fail=1
fi

set +e
err="$(q_apply storage.sh 'location(us-central1|us-east1|us-west1)' europe-west1)"
rc=$?
set -e
assert_rc_contains "storage location rejected" "$rc" "$err" "us-central1"

q_apply storage.sh bucket my-bucket
q_apply storage.sh 'location(us-central1|us-east1|us-west1)' us-east1
storage_args=()
q_build storage.sh storage_args
got="$(printf '%s\n' "${storage_args[@]}")"
assert_eq "storage argv" "$got" $'my-bucket\n--location=us-east1'

q_apply compute.sh 'create-disk#add' 'name=a,size=1'
q_apply compute.sh 'create-disk#add' 'name=b,size=2'
compute_args=()
q_build compute.sh compute_args
got="$(printf '%s\n' "${compute_args[@]}")"
assert_contains "create-disk a" "$got" "--create-disk=name=a,size=1"
assert_contains "create-disk b" "$got" "--create-disk=name=b,size=2"

q_apply compute.sh 'no-address(on|off)' on
q_apply compute.sh 'boot-disk-auto-delete(on|off)' off
compute_args=()
q_build compute.sh compute_args
got="$(printf '%s\n' "${compute_args[@]}")"
assert_contains "no-address flag" "$got" "--no-address"
assert_contains "boot disk off" "$got" "--no-boot-disk-auto-delete"

set +e
err="$(q_apply compute.sh custom-cpu 10GB)"
rc=$?
set -e
assert_rc_contains "cpu integer rejected" "$rc" "$err" "integer required"

flags=""
for script in initialize.sh compute.sh storage.sh secrets.sh pubsub.sh cloudrun.sh functions.sh appengine.sh cloudbuild.sh; do
  while IFS= read -r id || [[ -n "$id" ]]; do
    [[ -z "$id" ]] && continue
    flags+=" ${q_flag[$script|$id]:-} ${q_neg[$script|$id]:-}"
  done <<<"${q_ids[$script]}"
done
if [[ "$flags" == *--no-cpu-throttling* || "$flags" == *--gen2* || "$flags" == *--default-storage-class* ]]; then
  echo "FAIL refused flags absent"
  fail=1
else
  echo "OK refused flags absent"
fi

lib_stub="$tmp/lib-stub.sh"
cat > "$lib_stub" << 'EOF'
echo LIB_STUB_SOURCED
consume_injected_flags() {
  INJECTED_ARGS=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) DRY_RUN=1; shift ;;
      --compose-file|--credentials-file|--export-script) shift 2 ;;
      --compose-file=*|--credentials-file=*|--export-script=*) shift ;;
      *) INJECTED_ARGS+=("$1"); shift ;;
    esac
  done
}
common_flag_help() { :; }
EOF
lib_out="$(bash "$ROOT/storage.sh" --lib "$lib_stub" --help)"
assert_contains "storage --lib sourced" "$lib_out" "LIB_STUB_SOURCED"
assert_contains "storage --lib help" "$lib_out" "Usage:"

opt_stub="$tmp/options-stub.sh"
echo 'echo OPTIONS_STUB_SOURCED' > "$opt_stub"
list_out="$(bash "$ROOT/menu.sh" --options "$opt_stub" --list)"
assert_contains "menu --options sourced" "$list_out" "OPTIONS_STUB_SOURCED"
assert_contains "menu --list storage" "$list_out" "storage.sh"
if [[ "$list_out" == *"dialog"* ]]; then
  echo "FAIL menu --list mentioned dialog"
  fail=1
else
  echo "OK menu --list has no dialog"
fi

menu_help="$(bash "$ROOT/menu.sh" --help)"
assert_contains "menu help examples" "$menu_help" "Examples:"
assert_contains "menu help list" "$menu_help" "--list"
assert_contains "menu help options default" "$menu_help" "menu_options.sh"

init_help="$(bash "$ROOT/initialize.sh" --help)"
assert_contains "init examples" "$init_help" "Examples:"
assert_contains "init dry-run flag" "$init_help" "--dry-run"

exit "$fail"
