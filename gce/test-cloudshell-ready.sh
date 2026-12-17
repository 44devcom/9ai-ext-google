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
assert_contains "missing tutorial message" "$combined" "tutorial not found: tutorial.md"
assert_contains "missing tutorial names an invocation" "$combined" "./cloudshell-ready.sh --tutorial tutorial.md"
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

help_out="$(bash "$ROOT/cloudshell-ready.sh" --help)"
assert_contains "ready help Examples" "$help_out" "Examples:"
assert_contains "ready help bootstrap" "$help_out" "--bootstrap"
boot_help="$(bash "$ROOT/cloudshell-bootstrap.sh" --help)"
assert_contains "bootstrap help Examples" "$boot_help" "Examples:"
assert_contains "bootstrap help iam" "$boot_help" "--iam"
start_help="$(bash "$ROOT/cloudshell-start.sh" --help)"
assert_contains "start help Examples" "$start_help" "Examples:"
assert_contains "start help precedence" "$start_help" "flag, then the environment variable, then the default"

injected="$tmpdir/injected-bootstrap.sh"
cat > "$injected" << 'EOF'
#!/bin/bash
printf '%s\n' "injected-bootstrap $*" >> "${BOOT_LOG:?}"
printf '%s\n' '{"type":"service_account"}' > ./nineai-remote-owner.key.json
exit 0
EOF
chmod 755 "$injected"
work="$(WITH_TUTORIAL=1 new_work)"
combined="$(BOOT_MODE=key run_ready "$work" --bootstrap "$injected")" || {
  echo "FAIL --bootstrap exits 0"
  fail=1
  combined=""
}
assert_contains "bootstrap flag selected" "$(cat "$BOOT_LOG")" "injected-bootstrap"
assert_not_contains "PATH bootstrap not used" "$(cat "$BOOT_LOG")" "path-bootstrap"

work="$(WITH_TUTORIAL=1 new_work)"
: > "$CLOUD_LOG"
: > "$BOOT_LOG"
combined="$(
  cd "$work"
  env PATH="${stub_bin}:/usr/bin:/bin" \
    CLOUD_LOG="$CLOUD_LOG" \
    BOOT_LOG="$BOOT_LOG" \
    GCLOUD_ACCOUNT=user@example.com \
    BOOT_MODE=key \
    LAUNCH_TUTORIAL=1 \
    ./cloudshell-ready.sh --launch-tutorial 0
)" || {
  echo "FAIL --launch-tutorial 0 exits 0"
  fail=1
  combined=""
}
[[ ! -s "$CLOUD_LOG" ]] && echo "OK --launch-tutorial wins over LAUNCH_TUTORIAL" || {
  echo "FAIL --launch-tutorial wins over LAUNCH_TUTORIAL"
  fail=1
}
assert_contains "bootstrap still runs when flag skips tutorial" "$(cat "$BOOT_LOG")" "path-bootstrap"

# A relative --tutorial is resolved from the caller's directory, before cd.
work="$(WITH_TUTORIAL=1 new_work)"
mkdir -p "$work/sub"
: > "$CLOUD_LOG"
: > "$BOOT_LOG"
rel_tut="$(
  cd "$work/sub"
  env PATH="${stub_bin}:/usr/bin:/bin" \
    CLOUD_LOG="$CLOUD_LOG" \
    BOOT_LOG="$BOOT_LOG" \
    GCLOUD_ACCOUNT=user@example.com \
    BOOT_MODE=key \
    "$work/cloudshell-ready.sh" --tutorial ../tutorial.md
)" || {
  echo "FAIL relative --tutorial exits 0"
  fail=1
  rel_tut=""
}
assert_contains "relative tutorial is opened" "$(cat "$CLOUD_LOG")" "tutorial.md"
assert_contains "relative tutorial still bootstraps" "$(cat "$BOOT_LOG")" "path-bootstrap"
assert_not_contains "relative tutorial is not the missing-file error" "$rel_tut" "tutorial not found"

set +e
empty_tut="$(bash "$ROOT/cloudshell-ready.sh" --tutorial= 2>&1)"
empty_tut_rc=$?
set -e
[[ "$empty_tut_rc" -ne 0 ]] && echo "OK empty --tutorial= fails" || {
  echo "FAIL empty --tutorial= fails"
  fail=1
}
assert_contains "empty --tutorial= names an invocation" "$empty_tut" "./cloudshell-ready.sh --tutorial tutorial.md"

bdir="$tmpdir/bootrel"
mkdir -p "$bdir/gce" "$bdir/elsewhere"
printf '%s\n' '#!/bin/bash' > "$bdir/gce/lib.sh"
printf '%s\n' '#!/bin/bash' > "$bdir/gce/iam.sh"
cp "$ROOT/cloudshell-bootstrap.sh" "$bdir/gce/cloudshell-bootstrap.sh"
chmod 755 "$bdir/gce/"*
cat > "$bdir/elsewhere/iam.sh" << 'EOF'
#!/bin/bash
printf '%s\n' "$*"
exit 0
EOF
chmod 755 "$bdir/elsewhere/iam.sh"
rel_iam="$(cd "$bdir" && ./gce/cloudshell-bootstrap.sh --iam elsewhere/iam.sh --dry-run --project p)" || {
  echo "FAIL relative --iam exits 0"
  fail=1
  rel_iam=""
}
assert_eq "relative --iam forwards dry-run" "$rel_iam" "ensure-owner-sa --dry-run --project p"

notty_bin="$tmpdir/notty-bin"
mkdir -p "$notty_bin"
cat > "$notty_bin/git" << 'EOF'
#!/bin/bash
exit 1
EOF
chmod 755 "$notty_bin/git"
set +e
notty_out="$(PATH="$notty_bin" REPO_SLUG=from-env "$(command -v bash)" "$ROOT/cloudshell-start.sh" --repo-slug from-flag </dev/null 2>"$tmpdir/notty.err")"
notty_rc=$?
set -e
notty_err="$(cat "$tmpdir/notty.err")"
[[ "$notty_rc" -ne 0 ]] && echo "OK non-TTY without token fails" || {
  echo "FAIL non-TTY without token fails"
  fail=1
}
assert_contains "flag slug wins over REPO_SLUG" "$notty_out" "from-flag"
assert_not_contains "env slug did not win" "$notty_out" "from-env"
assert_contains "non-TTY names gh auth login" "$notty_err" "gh auth login -p https -w"
assert_not_contains "non-TTY does not prompt" "$notty_err" "GitHub token:"

token_bin="$tmpdir/token-bin"
mkdir -p "$token_bin"
token_file="$tmpdir/github.token"
printf '%s\n' 'from-file-token' > "$token_file"
cred_log="$tmpdir/git-cred.log"
: > "$cred_log"
cat > "$token_bin/git" << 'EOF'
#!/bin/bash
log="${GIT_CRED_LOG:?}"
if [[ "${1:-}" == credential && "${2:-}" == approve ]]; then
  cat >> "$log"
  exit 0
fi
if [[ "${1:-}" == config ]]; then
  exit 0
fi
if [[ "${1:-}" == ls-remote ]]; then
  if grep -q 'password=from-file-token' "$log"; then
    exit 0
  fi
  exit 1
fi
if [[ "${1:-}" == clone ]]; then
  printf 'git-clone %s\n' "$*" >> "$log"
  dest="${5:-}"
  mkdir -p "${dest}/gce"
  printf '%s\n' '#!/bin/bash' 'exit 0' > "${dest}/gce/cloudshell-ready.sh"
  chmod 755 "${dest}/gce/cloudshell-ready.sh"
  exit 0
fi
printf 'git-unhandled %s\n' "$*" >> "$log"
exit 1
EOF
cat > "$token_bin/gh" << 'EOF'
#!/bin/bash
printf 'gh %s\n' "$*" >> "${GIT_CRED_LOG:?}"
if [[ "${1:-}" == auth && "${2:-}" == status ]]; then
  exit 0
fi
if [[ "${1:-}" == repo && "${2:-}" == view ]]; then
  exit 1
fi
exit 0
EOF
chmod 755 "$token_bin/git" "$token_bin/gh"
token_dest="$tmpdir/token-dest"
set +e
token_out="$(
  PATH="$token_bin:/usr/bin:/bin" \
    GH_TOKEN=from-env-token \
    GIT_CRED_LOG="$cred_log" \
    bash "$ROOT/cloudshell-start.sh" \
      --token-file "$token_file" \
      --repo-https https://example.invalid/private.git \
      --dest "$token_dest" \
      --launch-tutorial 0 \
      </dev/null 2>"$tmpdir/token.err"
)"
token_rc=$?
set -e
[[ "$token_rc" -eq 0 ]] && echo "OK token-file clone exits 0" || {
  echo "FAIL token-file clone exits 0 (rc=${token_rc} err=$(cat "$tmpdir/token.err") out=${token_out})"
  fail=1
}
cred_body="$(cat "$cred_log")"
assert_contains "token file wins over GH_TOKEN" "$cred_body" "password=from-file-token"
assert_not_contains "GH_TOKEN did not supply the password" "$cred_body" "password=from-env-token"
assert_contains "token clone uses git" "$cred_body" "git-clone"
assert_not_contains "token clone does not use gh" "$cred_body" "gh repo clone"

if [[ "$fail" -eq 0 ]]; then
  echo "All cloudshell-ready tests passed."
else
  echo "Some cloudshell-ready tests failed."
  exit 1
fi
