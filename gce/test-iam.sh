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

stub_bin="$tmpdir/bin"
mkdir -p "$stub_bin"

cat >"$stub_bin/gcloud" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  config)
    [[ "${2:-}" == set && "${3:-}" == project ]] && exit 0
    ;;
  auth)
    if [[ "${2:-}" == list ]]; then
      echo "user@example.com"
      exit 0
    fi
    ;;
  services)
    [[ "${2:-}" == enable ]] && exit 0
    ;;
  projects)
    if [[ "${2:-}" == add-iam-policy-binding ]]; then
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
        add-iam-policy-binding) exit 0 ;;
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

combined=$(
  cd "$ROOT" && ./iam.sh ensure-owner-sa --project stub-project --key-out "$key_out" 2>&1
) || true

assert_ok "ensure-owner-sa exits 0 when keys blocked" bash -c "
  export PATH='$stub_bin':\$PATH PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS=
  cd '$ROOT' && ./iam.sh ensure-owner-sa --project stub-project --key-out '$key_out' >/dev/null
"

combined=$(
  export PATH="$stub_bin:$PATH" PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS=
  cd "$ROOT" && ./iam.sh ensure-owner-sa --project stub-project --key-out "$key_out" 2>&1
)

assert_contains "stderr mentions TokenCreator" "$combined" "serviceAccountTokenCreator"
assert_contains "stderr mentions impersonate" "$combined" "impersonate_service_account"
assert_contains "stderr remote_manage=impersonation" "$combined" "remote_manage=impersonation"
assert_not_contains "stdout has no key JSON" "$(
  export PATH="$stub_bin:$PATH" PROJECT=stub-project GOOGLE_APPLICATION_CREDENTIALS=
  cd "$ROOT" && ./iam.sh ensure-owner-sa --project stub-project --key-out "$key_out" 2>/dev/null || true
)" '"type": "service_account"'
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

if [[ "$fail" -eq 0 ]]; then
  echo "All iam tests passed."
else
  echo "Some iam tests failed."
  exit 1
fi
