#!/usr/bin/env bash
# Install gcloud, gsutil, bq, and python3 on Debian or Ubuntu.
# The console image runs this on debian:13-slim. A host can run the same script.
# If gcloud and python3 are already on PATH, this does not call apt-get.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  install.sh [--dry-run]
  install.sh --help

Install gcloud, gsutil, bq, and python3 on Debian or Ubuntu.
If gcloud and python3 are already on PATH, this does not call apt-get.

Options:
  --dry-run   Print the apt commands and do not run them
  --help, -h  Show this help

Examples:
  ./install.sh
  ./install.sh --dry-run
EOF
}

DRY_RUN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    *)
      echo "error: unknown option: $1" >&2
      echo "  ./install.sh --dry-run" >&2
      exit 1
      ;;
  esac
done

if command -v gcloud >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  echo "gcloud and python3 already installed"
  exit 0
fi

os_id=""
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  os_id="${ID:-}"
fi
case "$os_id" in
  debian|ubuntu) ;;
  *)
    echo "error: install.sh supports Debian and Ubuntu only" >&2
    echo "  ./install.sh --dry-run" >&2
    exit 1
    ;;
esac

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "apt-get update"
  echo "apt-get install -y --no-install-recommends ca-certificates curl gnupg python3"
  echo "install -d -m 0755 /usr/share/keyrings"
  echo "curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg | gpg --batch --yes --dearmor -o /usr/share/keyrings/cloud.google.gpg"
  printf '%s\n' "printf '%s\\n' 'deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main' > /etc/apt/sources.list.d/google-cloud-sdk.list"
  echo "apt-get update"
  echo "apt-get install -y --no-install-recommends google-cloud-cli"
  exit 0
fi

if [[ "$(id -u)" -ne 0 ]]; then
  if ! command -v sudo >/dev/null 2>&1; then
    echo "error: root or sudo required" >&2
    echo "  ./install.sh --dry-run" >&2
    exit 1
  fi
  exec sudo -- "$0"
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl gnupg python3
install -d -m 0755 /usr/share/keyrings
curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
  | gpg --batch --yes --dearmor -o /usr/share/keyrings/cloud.google.gpg
printf '%s\n' 'deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main' \
  > /etc/apt/sources.list.d/google-cloud-sdk.list
apt-get update
apt-get install -y --no-install-recommends google-cloud-cli
echo "installed google-cloud-cli"
