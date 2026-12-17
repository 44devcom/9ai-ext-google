#!/usr/bin/env bash
# Unit tests for console/scripts/install.sh (no apt, no Docker).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL="${ROOT}/scripts/install.sh"
fail=0
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

assert_contains() {
  local msg="$1" hay="$2" needle="$3"
  if [[ "$hay" == *"$needle"* ]]; then
    echo "OK ${msg}"
  else
    echo "FAIL ${msg} (missing ${needle})"
    fail=1
  fi
}

if bash -n "$INSTALL"; then
  echo "OK bash -n install.sh"
else
  echo "FAIL bash -n install.sh"
  fail=1
fi

stub_bin="$tmpdir/bin"
mkdir -p "$stub_bin"
apt_log="$tmpdir/apt-get.log"

cat >"$stub_bin/gcloud" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
cat >"$stub_bin/python3" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
cat >"$stub_bin/apt-get" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${APT_LOG:?}"
exit 1
STUB
chmod 755 "$stub_bin/gcloud" "$stub_bin/python3" "$stub_bin/apt-get"

set +e
out="$(
  PATH="${stub_bin}:${PATH}" APT_LOG="$apt_log" "$INSTALL" 2>&1
)"
status=$?
set -e

if [[ "$status" -eq 0 ]]; then
  echo "OK already installed exits 0"
else
  echo "FAIL already installed exits 0 (rc=${status})"
  fail=1
fi
assert_contains "already installed message" "$out" "gcloud and python3 already installed"
if [[ -s "$apt_log" ]]; then
  echo "FAIL apt-get was called: $(cat "$apt_log")"
  fail=1
else
  echo "OK apt-get not called"
fi

help_out="$(bash "$INSTALL" --help)"
assert_contains "help Usage" "$help_out" "Usage:"
assert_contains "help Examples" "$help_out" "Examples:"
assert_contains "help dry-run" "$help_out" "--dry-run"

dry_bin="$tmpdir/drybin"
mkdir -p "$dry_bin"
dry_log="$tmpdir/dry-apt.log"
cat > "$dry_bin/apt-get" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${APT_LOG:?}"
exit 99
STUB
chmod 755 "$dry_bin/apt-get"
bash_dir="$(mktemp -d)"
ln -s "$(command -v bash)" "$bash_dir/bash"
set +e
dry_out="$(PATH="${dry_bin}:${bash_dir}" APT_LOG="$dry_log" "$INSTALL" --dry-run 2>&1)"
dry_rc=$?
set -e
if [[ "$dry_rc" -eq 0 ]]; then
  echo "OK dry-run exits 0"
else
  echo "FAIL dry-run exits 0 (rc=${dry_rc} out=${dry_out})"
  fail=1
fi
assert_contains "dry-run prints apt-get" "$dry_out" "apt-get update"
if [[ -s "$dry_log" ]]; then
  echo "FAIL dry-run called apt-get: $(cat "$dry_log")"
  fail=1
else
  echo "OK dry-run did not call apt-get"
fi

if [[ "$fail" -eq 0 ]]; then
  echo "All install tests passed."
else
  echo "Some install tests failed."
  exit 1
fi
