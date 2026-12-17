#!/usr/bin/env bash
# Unit tests for gce/cloudshell-ready.sh (no live GCP).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail=0
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
unset CLOUD_SHELL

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

assert_eq() {
  local msg="$1" got="$2" want="$3"
  if [[ "$got" == "$want" ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg}"
    echo "  got:  ${got}"
    echo "  want: ${want}"
    fail=1
  fi
}

stub_bin="$tmpdir/bin"
mkdir -p "$stub_bin"
CLOUD_LOG="$tmpdir/cloudshell.log"
BOOT_LOG="$tmpdir/bootstrap.log"

cat >"$stub_bin/gcloud" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == auth && "${2:-}" == list ]]; then
  if [[ "${GCLOUD_ACCOUNT:-user@example.com}" == none ]]; then
    exit 0
  fi
  printf '%s\n' "${GCLOUD_ACCOUNT:-user@example.com}"
  exit 0
fi
echo "stub gcloud: unhandled: $*" >&2
exit 1
STUB

cat >"$stub_bin/cloudshell" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${CLOUD_LOG:?}"
if [[ "${CLOUD_FAIL:-}" == 1 ]]; then
  exit 1
fi
exit 0
STUB

cat >"$stub_bin/teachme" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "teachme $*" >> "${CLOUD_LOG:?}"
exit 0
STUB

cat >"$stub_bin/cloudshell-bootstrap.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "path-bootstrap $*" >> "${BOOT_LOG:?}"
case "${BOOT_MODE:-key}" in
  key)
    printf '%s\n' '{"type":"service_account"}' > ./nineai-remote-owner.key.json
    ;;
  impersonate)
    echo "remote_manage=impersonation" >&2
    ;;
  fail)
    echo "bootstrap failed" >&2
    exit 7
    ;;
esac
exit 0
STUB
chmod 755 "$stub_bin/gcloud" "$stub_bin/cloudshell" "$stub_bin/teachme" "$stub_bin/cloudshell-bootstrap.sh"

new_work() {
  local work="$tmpdir/work"
  rm -rf "$work"
  mkdir -p "$work"
  cp "$ROOT/cloudshell-ready.sh" "$work/cloudshell-ready.sh"
  chmod 755 "$work/cloudshell-ready.sh"
  if [[ "${WITH_TUTORIAL:-1}" == 1 ]]; then
    printf '%s\n' "# tutorial" > "$work/tutorial.md"
  fi
  : >"$CLOUD_LOG"
  : >"$BOOT_LOG"
  printf '%s\n' "$work"
}

run_ready() {
  local work="$1"
  shift
  (
    cd "$work"
    env -u LAUNCH_TUTORIAL \
      PATH="$stub_bin:$PATH" \
      CLOUD_LOG="$CLOUD_LOG" \
      BOOT_LOG="$BOOT_LOG" \
      GCLOUD_ACCOUNT="${GCLOUD_ACCOUNT:-user@example.com}" \
      CLOUD_FAIL="${CLOUD_FAIL:-}" \
      BOOT_MODE="${BOOT_MODE:-key}" \
      CLOUD_SHELL="${CLOUD_SHELL:-}" \
      ./cloudshell-ready.sh "$@"
  )
}

# Account present: launch tutorial.md (not gce/tutorial.md) and call PATH bootstrap.
work="$(WITH_TUTORIAL=1 new_work)"
combined="$(BOOT_MODE=key GCLOUD_ACCOUNT=user@example.com run_ready "$work" 2>&1)" || {
  echo "FAIL ready exits 0 when account and key bootstrap succeed"
  fail=1
  combined=""
}
assert_eq "cloudshell argv is tutorial.md" "$(cat "$CLOUD_LOG")" "launch-tutorial tutorial.md"
assert_not_contains "tutorial path is not gce/tutorial.md" "$(cat "$CLOUD_LOG")" "gce/tutorial.md"
assert_contains "PATH bootstrap invoked" "$(cat "$BOOT_LOG")" "path-bootstrap"
assert_contains "status names key file" "$combined" "ready: key file ./nineai-remote-owner.key.json"
[[ -f "$work/nineai-remote-owner.key.json" ]] && echo "OK key file written by bootstrap" || {
  echo "FAIL key file written by bootstrap"
  fail=1
}

# Impersonation: no key file, one status line, bootstrap still ran.
work="$(WITH_TUTORIAL=1 new_work)"
combined="$(BOOT_MODE=impersonate run_ready "$work" 2>&1)" || {
  echo "FAIL ready exits 0 on impersonation"
  fail=1
  combined=""
}
assert_contains "status points at stderr impersonation" "$combined" "ready: impersonation commands are on stderr"
[[ ! -f "$work/nineai-remote-owner.key.json" ]] && echo "OK no key file on impersonation" || {
  echo "FAIL no key file on impersonation"
  fail=1
}

# Cloud Shell: no key file, status says this session impersonates the owner SA.
work="$(WITH_TUTORIAL=1 new_work)"
combined="$(CLOUD_SHELL=true BOOT_MODE=impersonate run_ready "$work" 2>&1)" || {
  echo "FAIL ready exits 0 when Cloud Shell impersonates"
  fail=1
  combined=""
}
assert_contains "Cloud Shell status names session impersonation" "$combined" "ready: this session impersonates the owner service account"
assert_not_contains "Cloud Shell status is not the stderr hint" "$combined" "ready: impersonation commands are on stderr"
[[ ! -f "$work/nineai-remote-owner.key.json" ]] && echo "OK no key file when Cloud Shell impersonates" || {
  echo "FAIL no key file when Cloud Shell impersonates"
  fail=1
}

# A key file wins over CLOUD_SHELL. The session message is only for no key file.
work="$(WITH_TUTORIAL=1 new_work)"
combined="$(CLOUD_SHELL=true BOOT_MODE=key run_ready "$work" 2>&1)" || {
  echo "FAIL ready exits 0 when Cloud Shell has a key file"
  fail=1
  combined=""
}
assert_contains "key file wins over Cloud Shell status" "$combined" "ready: key file ./nineai-remote-owner.key.json"
assert_not_contains "key file is not described as session impersonation" "$combined" "ready: this session impersonates the owner service account"

# CLOUD_SHELL must be exactly true. Other values keep the stderr hint.
for cloud_shell_value in 1 TRUE false "true "; do
  work="$(WITH_TUTORIAL=1 new_work)"
  combined="$(CLOUD_SHELL="$cloud_shell_value" BOOT_MODE=impersonate run_ready "$work" 2>&1)" || {
    echo "FAIL ready exits 0 when CLOUD_SHELL=$(printf %q "$cloud_shell_value")"
    fail=1
    combined=""
  }
  assert_contains "CLOUD_SHELL=$(printf %q "$cloud_shell_value") keeps stderr hint" "$combined" "ready: impersonation commands are on stderr"
  assert_not_contains "CLOUD_SHELL=$(printf %q "$cloud_shell_value") does not claim session impersonation" "$combined" "ready: this session impersonates the owner service account"
done

# No account: print gcloud auth login only; do not start bootstrap.
work="$(WITH_TUTORIAL=1 new_work)"
set +e
stdout="$(GCLOUD_ACCOUNT=none run_ready "$work" 2>"$tmpdir/no-account.err")"
no_account_status=$?
set -e
err="$(cat "$tmpdir/no-account.err")"
assert_eq "no-account exit status" "$no_account_status" "1"
assert_eq "no-account command is gcloud auth login" "$stdout" "gcloud auth login && ./cloudshell-ready.sh"
assert_contains "no-account explains why" "$err" "no active gcloud account"
assert_not_contains "no-account does not claim ready" "$err" "ready:"
[[ ! -s "$BOOT_LOG" ]] && echo "OK bootstrap skipped without an account" || {
  echo "FAIL bootstrap skipped without an account"
  fail=1
}
assert_eq "tutorial still launched before auth check" "$(cat "$CLOUD_LOG")" "launch-tutorial tutorial.md"

# Tutorial launch failure does not skip bootstrap.
work="$(WITH_TUTORIAL=1 new_work)"
combined="$(CLOUD_FAIL=1 BOOT_MODE=key run_ready "$work" 2>&1)" || {
  echo "FAIL ready continues after launch-tutorial failure"
  fail=1
  combined=""
}
assert_contains "launch failure is reported" "$combined" "launch-tutorial tutorial.md failed"
assert_contains "bootstrap still ran after launch failure" "$(cat "$BOOT_LOG")" "path-bootstrap"
assert_contains "key status after launch failure" "$combined" "ready: key file ./nineai-remote-owner.key.json"

# Missing tutorial.md stops before bootstrap.
work="$(WITH_TUTORIAL=0 new_work)"
set +e
combined="$(run_ready "$work" 2>&1)"
missing_status=$?
set -e
assert_eq "missing tutorial exit status" "$missing_status" "1"
assert_contains "missing tutorial message" "$combined" "tutorial.md is missing"
[[ ! -s "$BOOT_LOG" ]] && echo "OK bootstrap skipped when tutorial.md is missing" || {
  echo "FAIL bootstrap skipped when tutorial.md is missing"
  fail=1
}

# No launcher on PATH: sibling bootstrap still runs.
work="$(WITH_TUTORIAL=1 new_work)"
cat >"$work/cloudshell-bootstrap.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "sibling-bootstrap" >> "${BOOT_LOG:?}"
printf '%s\n' '{"type":"service_account"}' > ./nineai-remote-owner.key.json
STUB
chmod 755 "$work/cloudshell-bootstrap.sh"
: >"$CLOUD_LOG"
: >"$BOOT_LOG"
launcher_bin="$tmpdir/bin-no-launch"
mkdir -p "$launcher_bin"
cp "$stub_bin/gcloud" "$launcher_bin/gcloud"
combined="$(
  cd "$work"
  env PATH="${launcher_bin}:/usr/bin:/bin" \
    CLOUD_LOG="$CLOUD_LOG" \
    BOOT_LOG="$BOOT_LOG" \
    GCLOUD_ACCOUNT=user@example.com \
    ./cloudshell-ready.sh 2>&1
)" || {
  echo "FAIL sibling bootstrap path exits 0"
  fail=1
  combined=""
}
assert_contains "sibling bootstrap invoked" "$(cat "$BOOT_LOG")" "sibling-bootstrap"
assert_not_contains "PATH bootstrap not used when absent" "$(cat "$BOOT_LOG")" "path-bootstrap"
[[ ! -s "$CLOUD_LOG" ]] && echo "OK no tutorial launch without cloudshell or teachme" || {
  echo "FAIL no tutorial launch without cloudshell or teachme"
  fail=1
}
assert_contains "sibling path still reports key file" "$combined" "ready: key file ./nineai-remote-owner.key.json"

# teachme is the fallback launcher.
work="$(WITH_TUTORIAL=1 new_work)"
teach_bin="$tmpdir/bin-teach"
mkdir -p "$teach_bin"
cp "$stub_bin/gcloud" "$teach_bin/gcloud"
cp "$stub_bin/teachme" "$teach_bin/teachme"
cp "$stub_bin/cloudshell-bootstrap.sh" "$teach_bin/cloudshell-bootstrap.sh"
: >"$CLOUD_LOG"
: >"$BOOT_LOG"
combined="$(
  cd "$work"
  env PATH="${teach_bin}:/usr/bin:/bin" \
    CLOUD_LOG="$CLOUD_LOG" \
    BOOT_LOG="$BOOT_LOG" \
    GCLOUD_ACCOUNT=user@example.com \
    BOOT_MODE=impersonate \
    ./cloudshell-ready.sh 2>&1
)" || {
  echo "FAIL teachme fallback exits 0"
  fail=1
  combined=""
}
assert_eq "teachme argv is tutorial.md" "$(cat "$CLOUD_LOG")" "teachme tutorial.md"
assert_contains "teachme path still bootstraps" "$(cat "$BOOT_LOG")" "path-bootstrap"

# LAUNCH_TUTORIAL=0 skips the tutorial and still bootstraps.
work="$(WITH_TUTORIAL=1 new_work)"
: >"$CLOUD_LOG"
: >"$BOOT_LOG"
combined="$(
  cd "$work"
  env PATH="${stub_bin}:/usr/bin:/bin" \
    CLOUD_LOG="$CLOUD_LOG" \
    BOOT_LOG="$BOOT_LOG" \
    GCLOUD_ACCOUNT=user@example.com \
    BOOT_MODE=key \
    LAUNCH_TUTORIAL=0 \
    ./cloudshell-ready.sh 2>&1
)" || {
  echo "FAIL LAUNCH_TUTORIAL=0 exits 0"
  fail=1
  combined=""
}
[[ ! -s "$CLOUD_LOG" ]] && echo "OK tutorial skipped when LAUNCH_TUTORIAL=0" || {
  echo "FAIL tutorial skipped when LAUNCH_TUTORIAL=0"
  fail=1
}
assert_contains "bootstrap still runs when tutorial skipped" "$(cat "$BOOT_LOG")" "path-bootstrap"

# Bootstrap failure surfaces one re-run command.
work="$(WITH_TUTORIAL=1 new_work)"
set +e
combined="$(BOOT_MODE=fail run_ready "$work" 2>&1)"
boot_fail_status=$?
set -e
assert_eq "bootstrap failure exit status" "$boot_fail_status" "7"
assert_contains "bootstrap failure asks to re-run ready" "$combined" "run: ./cloudshell-ready.sh"
assert_not_contains "bootstrap failure is not a ready status" "$combined" "ready:"

if [[ "$fail" -eq 0 ]]; then
  echo "All cloudshell-ready tests passed."
else
  echo "Some cloudshell-ready tests failed."
  exit 1
fi
