#!/usr/bin/env bash
# Cloud Shell folderOpen check. chmod scripts, open tutorial.md (workspace-relative;
# cloudshell_open joins --tutorial onto --open_workspace), then owner bootstrap.
# Prints one remaining command only when the user still has to act.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
chmod 755 ./*.sh

if [[ ! -f tutorial.md ]]; then
  echo "error: tutorial.md is missing next to cloudshell-ready.sh" >&2
  exit 1
fi

launch_tutorial() {
  local launcher=""
  local -a args=()
  if command -v cloudshell >/dev/null 2>&1; then
    launcher="cloudshell"
    args=(launch-tutorial tutorial.md)
  elif command -v teachme >/dev/null 2>&1; then
    launcher="teachme"
    args=(tutorial.md)
  else
    return 0
  fi
  if "$launcher" "${args[@]}"; then
    return 0
  fi
  echo "warning: ${launcher} ${args[*]} failed; continuing with owner bootstrap" >&2
}

if [[ "${LAUNCH_TUTORIAL:-1}" == 1 ]]; then
  launch_tutorial
fi

if ! command -v gcloud >/dev/null 2>&1; then
  ../console/scripts/install.sh
fi

account="$(gcloud auth list --filter='status:ACTIVE' --format='value(account)' 2>/dev/null | head -1 || true)"
if [[ -z "${account}" ]]; then
  echo "no active gcloud account" >&2
  echo "gcloud auth login && ./cloudshell-ready.sh"
  exit 1
fi

run_bootstrap() {
  local bootstrap=""
  bootstrap="$(command -v cloudshell-bootstrap.sh || true)"
  if [[ -n "$bootstrap" ]]; then
    "$bootstrap" "$@"
  else
    ./cloudshell-bootstrap.sh "$@"
  fi
}

set +e
run_bootstrap "$@"
boot_status=$?
set -e
if [[ "$boot_status" -ne 0 ]]; then
  echo "run: ./cloudshell-ready.sh" >&2
  exit "$boot_status"
fi

key_out="./nineai-remote-owner.key.json"
no_key=0
prev=""
for arg in "$@"; do
  if [[ "$prev" == "--key-out" ]]; then
    key_out="$arg"
  fi
  [[ "$arg" == "--no-key" ]] && no_key=1
  prev="$arg"
done

if [[ "$no_key" == 1 ]]; then
  echo "ready: owner service account ensured" >&2
elif [[ -f "$key_out" ]]; then
  echo "ready: key file ${key_out}" >&2
elif [[ "${CLOUD_SHELL:-}" == "true" ]]; then
  echo "ready: this session impersonates the owner service account" >&2
else
  echo "ready: impersonation commands are on stderr" >&2
fi
