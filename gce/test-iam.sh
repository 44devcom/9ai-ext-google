#!/usr/bin/env bash
# Unit tests for gce/iam.sh key-blocked / impersonation path (no live GCP).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail=0
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

assert_ok() {
  local msg="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg}"
    fail=1
  fi
}

assert_contains() {
  local msg="$1" hay="$2" needle="$3"
  if [[ "$hay" == *"$needle"* ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg} (missing ${needle})"
    fail=1
  fi
}

assert_not_contains() {
  local msg="$1" hay="$2" needle="$3"
  if [[ "$hay" == *"$needle"* ]]; then
    echo "FAIL ${msg} (unexpected ${needle})"
    fail=1
  else
    echo "OK ${msg}"
  fi
}

assert_status() {
  local msg="$1" got="$2" want="$3"
  if [[ "$got" -eq "$want" ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg} (exit ${got}, want ${want})"
    fail=1
  fi
}

# Line number of the first fixed-string match, or empty. Avoids pipefail/SIGPIPE.
first_line_number() {
  local file="$1" needle="$2" hit
  hit=$(grep -F -n -- "$needle" "$file" || true)
  hit=${hit%%$'\n'*}
  printf '%s\n' "${hit%%:*}"
}

assert_before() {
  local msg="$1" file="$2" earlier="$3" later="$4" e_line l_line
  e_line=$(first_line_number "$file" "$earlier")
  l_line=$(first_line_number "$file" "$later")
  if [[ "$e_line" =~ ^[0-9]+$ && "$l_line" =~ ^[0-9]+$ && "$e_line" -lt "$l_line" ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg} (earlier=${e_line:-missing} later=${l_line:-missing})"
    fail=1
  fi
}

run_iam() {
  local out_file="$1" err_file="$2"
  shift 2
  (
    export PATH="$stub_bin:$PATH" PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS=""
    export GOOGLE_CLOUD_PROJECT="" CLOUDSDK_CORE_PROJECT="" DEVSHELL_PROJECT_ID=""
    cd "$ROOT" && env "$@" ./iam.sh ensure-owner-sa --project stub-project --key-out "$key_out" \
      >"$out_file" 2>"$err_file"
  )
}

stub_bin="$tmpdir/bin"
mkdir -p "$stub_bin"
GCLOUD_CONFIG_LOG="$tmpdir/gcloud-config.log"
GCLOUD_CALL_LOG="$tmpdir/gcloud-calls.log"
: >"$GCLOUD_CONFIG_LOG"
: >"$GCLOUD_CALL_LOG"
export GCLOUD_CONFIG_LOG GCLOUD_CALL_LOG
unset CLOUD_SHELL GCLOUD_FAIL_OWNER GCLOUD_FAIL_TOKEN_CREATOR GCLOUD_FAIL_IMPERSONATE_SET GCLOUD_ACCOUNT

cat >"$stub_bin/gcloud" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${GCLOUD_CALL_LOG:?}"
case "${1:-}" in
  config)
    if [[ "${2:-}" == set ]]; then
      printf '%s\n' "$*" >> "${GCLOUD_CONFIG_LOG:?}"
      if [[ "${3:-}" == auth/impersonate_service_account && "${GCLOUD_FAIL_IMPERSONATE_SET:-}" == 1 ]]; then
        echo "config set failed" >&2
        exit 1
      fi
      exit 0
    fi
    ;;
  auth)
    if [[ "${2:-}" == list ]]; then
      if [[ "${GCLOUD_ACCOUNT:-user@example.com}" == none ]]; then
        exit 0
      fi
      printf '%s\n' "${GCLOUD_ACCOUNT:-user@example.com}"
      exit 0
    fi
    ;;
  services)
    [[ "${2:-}" == enable ]] && exit 0
    ;;
  projects)
    if [[ "${2:-}" == add-iam-policy-binding ]]; then
      if [[ "${GCLOUD_FAIL_OWNER:-}" == 1 ]]; then
        echo "owner binding failed" >&2
        exit 1
      fi
      exit 0
    fi
    if [[ "${2:-}" == list ]]; then
      echo "stub-project"
      exit 0
    fi
    ;;
  iam)
    if [[ "${2:-}" == service-accounts ]]; then
      case "${3:-}" in
        describe) exit 0 ;;
        create) exit 0 ;;
        keys)
          [[ "${4:-}" == create ]] || exit 1
          echo "ERROR: (gcloud.iam.service-accounts.keys.create) FAILED_PRECONDITION: Key creation is not allowed on this service account." >&2
          echo "  violations:" >&2
          echo "  - type: constraints/iam.disableServiceAccountKeyCreation" >&2
          exit 1
          ;;
        add-iam-policy-binding)
          if [[ "${GCLOUD_FAIL_TOKEN_CREATOR:-}" == 1 ]]; then
            echo "token creator binding failed" >&2
            exit 1
          fi
          exit 0
          ;;
      esac
    fi
    ;;
esac
echo "stub gcloud: unhandled: $*" >&2
exit 1
STUB
chmod 755 "$stub_bin/gcloud"

# key_creation_blocked detection (same logic as iam.sh)
key_creation_blocked() {
  local err="$1"
  [[ "$err" == *disableServiceAccountKeyCreation* ]] && return 0
  [[ "$err" == *"Key creation is not allowed"* ]] && return 0
  return 1
}

sample_err='FAILED_PRECONDITION: Key creation is not allowed
type: constraints/iam.disableServiceAccountKeyCreation'
assert_ok "key_creation_blocked detects org policy" key_creation_blocked "$sample_err"
if key_creation_blocked "permission denied"; then
  echo "FAIL key_creation_blocked rejects other errors"
  fail=1
else
  echo "OK key_creation_blocked rejects other errors"
fi

key_out="$tmpdir/nineai-remote-owner.key.json"
export PATH="$stub_bin:$PATH"
export PROJECT=stub-project
export GOOGLE_APPLICATION_CREDENTIALS=
export GOOGLE_CLOUD_PROJECT=
export CLOUDSDK_CORE_PROJECT=
export DEVSHELL_PROJECT_ID=

assert_ok "ensure-owner-sa exits 0 when keys blocked" bash -c "
  export PATH='$stub_bin':\$PATH PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS=
  cd '$ROOT' && ./iam.sh ensure-owner-sa --project stub-project --key-out '$key_out' >/dev/null
"

plain_out="$tmpdir/plain.out"
plain_err="$tmpdir/plain.err"
set +e
run_iam "$plain_out" "$plain_err"
plain_status=$?
set -e
assert_status "ensure-owner-sa exits 0 when keys blocked" "$plain_status" 0
plain_stdout=$(cat "$plain_out")
plain_stderr=$(cat "$plain_err")
assert_contains "stderr mentions TokenCreator" "$plain_stderr" "serviceAccountTokenCreator"
assert_contains "stderr mentions impersonate" "$plain_stderr" "impersonate_service_account"
assert_contains "stderr remote_manage=impersonation" "$plain_stderr" "remote_manage=impersonation"
assert_not_contains "stdout has no key JSON" "$plain_stdout" '"type": "service_account"'
assert_not_contains "stdout has no impersonation instructions" "$plain_stdout" "impersonate_service_account"
assert_not_contains "stdout does not record impersonation_set" "$plain_stdout" "impersonation_set="
[[ ! -f "$key_out" ]] && echo "OK key file not created when blocked" || { echo "FAIL key file created when blocked"; fail=1; }

stdout_only="$(
  export PATH="$stub_bin:$PATH" PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS=
  cd "$ROOT" && ./iam.sh ensure-owner-sa --project stub-project --key-out "$key_out" 2>/dev/null || true
)"
assert_contains "stdout names sa_email" "$stdout_only" "sa_email="
sa_count="$(grep -c '^sa_email=' <<<"$stdout_only" || true)"
if [[ "$sa_count" == 1 ]]; then
  echo "OK one sa_email line when keys are blocked"
else
  echo "FAIL one sa_email line when keys are blocked (got ${sa_count})"
  fail=1
fi

key_bin="$tmpdir/keybin"
mkdir -p "$key_bin"
key_written="$tmpdir/written.key.json"
cat > "$key_bin/gcloud" << 'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == iam && "${3:-}" == keys && "${4:-}" == create ]]; then
  printf '%s\n' '{"type":"service_account","client_email":"a@b.c","private_key":"x"}' > "$5"
  exit 0
fi
exit 0
STUB
chmod 755 "$key_bin/gcloud"
key_stdout="$(
  PATH="$key_bin:/usr/bin:/bin" PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS= \
    "$ROOT/iam.sh" ensure-owner-sa --project stub-project --key-out "$key_written" 2>/dev/null || true
)"
key_body="$(cat "$key_written")"
if [[ "$key_stdout" == "$key_body" ]]; then
  echo "OK key JSON is the stdout body"
else
  echo "FAIL key JSON is the stdout body"
  printf 'stdout=%s\n' "$key_stdout" >&2
  fail=1
fi
assert_not_contains "key stdout has no sa_email" "$key_stdout" "sa_email="

help_out="$(bash "$ROOT/iam.sh" --help)"
assert_contains "help Examples" "$help_out" "Examples:"
assert_contains "help dry-run" "$help_out" "--dry-run"

dry_bin="$tmpdir/drybin"
mkdir -p "$dry_bin"
dry_log="$tmpdir/dry-gcloud.log"
: > "$dry_log"
cat > "$dry_bin/gcloud" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GCLOUD_CALLED:?}"
exit 1
STUB
chmod 755 "$dry_bin/gcloud"
dry_out="$(
  PATH="${dry_bin}:/usr/bin:/bin" GCLOUD_CALLED="$dry_log" \
    "$ROOT/iam.sh" ensure-owner-sa --dry-run --project stub-project
)"
assert_contains "dry-run sa_email" "$dry_out" "sa_email=nineai-remote-owner@stub-project.iam.gserviceaccount.com"
assert_contains "dry-run prints gcloud" "$dry_out" "gcloud services enable"
if [[ -s "$dry_log" ]]; then
  echo "FAIL dry-run called gcloud: $(cat "$dry_log")"
  fail=1
else
  echo "OK dry-run did not call gcloud"
fi

config_log="$(cat "$GCLOUD_CONFIG_LOG")"
assert_contains "config log sets project" "$config_log" "set project"
assert_not_contains "config log does not set impersonation without CLOUD_SHELL" "$config_log" "impersonate_service_account"
assert_not_contains "stderr does not record impersonation_set without CLOUD_SHELL" "$plain_stderr" "impersonation_set="

: >"$GCLOUD_CONFIG_LOG"
: >"$GCLOUD_CALL_LOG"
cloud_out="$tmpdir/cloud.out"
cloud_err="$tmpdir/cloud.err"
set +e
run_iam "$cloud_out" "$cloud_err" CLOUD_SHELL=true
cloud_status=$?
set -e
assert_status "Cloud Shell blocked path exits 0" "$cloud_status" 0
cloud_stdout=$(cat "$cloud_out")
cloud_stderr=$(cat "$cloud_err")
cloud_log="$(cat "$GCLOUD_CONFIG_LOG")"
impersonate_set_line="config set auth/impersonate_service_account nineai-remote-owner@stub-project.iam.gserviceaccount.com --quiet"
assert_contains "Cloud Shell sets impersonation" "$cloud_log" "$impersonate_set_line"
assert_contains "Cloud Shell prints impersonation_set on stderr" "$cloud_stderr" "impersonation_set=nineai-remote-owner@stub-project.iam.gserviceaccount.com"
assert_not_contains "impersonation_set is not on stdout" "$cloud_stdout" "impersonation_set="
assert_contains "Cloud Shell still prints impersonation commands on stderr" "$cloud_stderr" "gcloud auth login"
assert_contains "Cloud Shell stderr still names the config set" "$cloud_stderr" "impersonate_service_account"
assert_contains "Cloud Shell still names the impersonator" "$cloud_stderr" "impersonator=user@example.com"
assert_contains "Cloud Shell still reports remote_manage" "$cloud_stderr" "remote_manage=impersonation"
assert_before "impersonation_set is printed before the copy-paste block" "$cloud_err" \
  "impersonation_set=" "Org policy blocks service account keys"
assert_before "owner binding runs before TokenCreator grant" "$GCLOUD_CALL_LOG" \
  "projects add-iam-policy-binding" "service-accounts add-iam-policy-binding"
assert_before "TokenCreator grant runs before impersonation config set" "$GCLOUD_CALL_LOG" \
  "service-accounts add-iam-policy-binding" "config set auth/impersonate_service_account"

: >"$GCLOUD_CONFIG_LOG"
: >"$GCLOUD_CALL_LOG"
set +e
run_iam "$tmpdir/token.out" "$tmpdir/token.err" CLOUD_SHELL=true GCLOUD_FAIL_TOKEN_CREATOR=1
token_status=$?
set -e
assert_status "TokenCreator failure still exits 0" "$token_status" 0
token_err=$(cat "$tmpdir/token.err")
assert_contains "TokenCreator failure explains the binding error" "$token_err" "token creator binding failed"
assert_not_contains "TokenCreator failure does not set impersonation" "$(cat "$GCLOUD_CONFIG_LOG")" "impersonate_service_account"
assert_not_contains "TokenCreator failure does not print impersonation_set" "$token_err" "impersonation_set="
assert_not_contains "TokenCreator failure does not claim impersonator" "$token_err" "impersonator="
assert_contains "TokenCreator failure still prints the copy-paste block" "$token_err" "gcloud auth login"

: >"$GCLOUD_CONFIG_LOG"
set +e
run_iam "$tmpdir/owner.out" "$tmpdir/owner.err" CLOUD_SHELL=true GCLOUD_FAIL_OWNER=1
owner_status=$?
set -e
assert_status "owner binding failure exits 1" "$owner_status" 1
assert_not_contains "owner binding failure does not set impersonation" "$(cat "$GCLOUD_CONFIG_LOG")" "impersonate_service_account"
assert_not_contains "owner binding failure does not print impersonation_set" "$(cat "$tmpdir/owner.err")" "impersonation_set="

: >"$GCLOUD_CONFIG_LOG"
set +e
run_iam "$tmpdir/setfail.out" "$tmpdir/setfail.err" CLOUD_SHELL=true GCLOUD_FAIL_IMPERSONATE_SET=1
setfail_status=$?
set -e
assert_status "config set failure still exits 0" "$setfail_status" 0
setfail_err=$(cat "$tmpdir/setfail.err")
assert_contains "config set failure is reported" "$setfail_err" "config set failed"
assert_not_contains "config set failure does not print impersonation_set" "$setfail_err" "impersonation_set="
assert_contains "config set failure still prints the copy-paste block" "$setfail_err" "gcloud auth login"
assert_contains "config set failure still names the impersonator" "$setfail_err" "impersonator=user@example.com"

: >"$GCLOUD_CONFIG_LOG"
set +e
run_iam "$tmpdir/noacct.out" "$tmpdir/noacct.err" CLOUD_SHELL=true GCLOUD_ACCOUNT=none
noacct_status=$?
set -e
assert_status "missing gcloud account still exits 0" "$noacct_status" 0
noacct_err=$(cat "$tmpdir/noacct.err")
assert_contains "missing account explains TokenCreator was not granted" "$noacct_err" "no active gcloud account"
assert_not_contains "missing account does not set impersonation" "$(cat "$GCLOUD_CONFIG_LOG")" "impersonate_service_account"
assert_not_contains "missing account does not print impersonation_set" "$noacct_err" "impersonation_set="
assert_contains "missing account still prints the copy-paste block" "$noacct_err" "gcloud auth login"

for cloud_shell_value in 1 TRUE false "true "; do
  : >"$GCLOUD_CONFIG_LOG"
  set +e
  run_iam "$tmpdir/gate.out" "$tmpdir/gate.err" "CLOUD_SHELL=${cloud_shell_value}"
  gate_status=$?
  set -e
  assert_status "CLOUD_SHELL=$(printf %q "$cloud_shell_value") still exits 0" "$gate_status" 0
  assert_not_contains "CLOUD_SHELL=$(printf %q "$cloud_shell_value") does not set impersonation" \
    "$(cat "$GCLOUD_CONFIG_LOG")" "impersonate_service_account"
  assert_not_contains "CLOUD_SHELL=$(printf %q "$cloud_shell_value") does not print impersonation_set" \
    "$(cat "$tmpdir/gate.err")" "impersonation_set="
  assert_contains "CLOUD_SHELL=$(printf %q "$cloud_shell_value") still prints impersonation commands" \
    "$(cat "$tmpdir/gate.err")" "impersonate_service_account"
done

if [[ "$fail" -eq 0 ]]; then
  echo "All iam tests passed."
else
  echo "Some iam tests failed."
  exit 1
fi
