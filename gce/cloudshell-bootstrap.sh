#!/usr/bin/env bash
# Non-interactive Cloud Shell bootstrap: pick an active GCP project, Owner SA,
# write ./nineai-remote-owner.key.json and print JSON on stdout when allowed;
# when org policy blocks keys, print impersonation instructions instead.
# Cloud Shell Editor runs cloudshell-ready.sh on folderOpen; that script calls this.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  cloudshell-bootstrap.sh [--iam PATH] [iam.sh flags...]
  cloudshell-bootstrap.sh --help

Run iam.sh ensure-owner-sa. Remaining arguments are forwarded.
--dry-run is forwarded and is not run as a bootstrap flag.
Forwarded flags: --project, --sa-id, --display-name, --key-out, --no-key, and --dry-run.

Options:
  --iam PATH   iam.sh to run (default: ./iam.sh)
  --help, -h   Show this help

Examples:
  ./cloudshell-bootstrap.sh
  ./cloudshell-bootstrap.sh --iam ./iam.sh --project my-project --no-key
  ./cloudshell-bootstrap.sh --iam ./iam.sh --dry-run --project my-project
EOF
}

IAM=""
forward=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --iam)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --iam requires a path" >&2
        echo "  ./cloudshell-bootstrap.sh --iam ./iam.sh" >&2
        exit 1
      fi
      IAM="$2"
      shift 2
      ;;
    --iam=*)
      IAM="${1#*=}"
      if [[ -z "$IAM" ]]; then
        echo "error: --iam requires a path" >&2
        echo "  ./cloudshell-bootstrap.sh --iam ./iam.sh" >&2
        exit 1
      fi
      shift
      ;;
    *)
      forward+=("$1")
      shift
      ;;
  esac
done

caller_pwd="$(pwd)"
if [[ -n "$IAM" && "$IAM" != /* ]]; then
  IAM="${caller_pwd%/}/${IAM}"
fi

cd "$(dirname "${BASH_SOURCE[0]}")"
[[ -n "$IAM" ]] || IAM="./iam.sh"
if [[ ! -f "$IAM" ]]; then
  echo "error: iam script not found: ${IAM}" >&2
  echo "  ./cloudshell-bootstrap.sh --iam ./iam.sh" >&2
  exit 1
fi
chmod 755 lib.sh iam.sh cloudshell-bootstrap.sh

LOCK="${XDG_RUNTIME_DIR:-/tmp}/nineai-cloudshell-bootstrap.lock"
exec 9>"$LOCK"
flock 9

if [[ ${#forward[@]} -gt 0 ]]; then
  "$IAM" ensure-owner-sa "${forward[@]}"
else
  "$IAM" ensure-owner-sa
fi
