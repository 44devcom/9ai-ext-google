#!/usr/bin/env bash
# Cloud Shell folderOpen check. chmod scripts, open tutorial.md (workspace-relative;
# cloudshell_open joins --tutorial onto --open_workspace), then owner bootstrap.
# Prints one remaining command only when the user still has to act.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  cloudshell-ready.sh [options] [iam flags...]
  cloudshell-ready.sh --help

Open the tutorial, install gcloud when it is missing, then run owner bootstrap.
Remaining arguments are forwarded to the bootstrap script.
--launch-tutorial wins over LAUNCH_TUTORIAL.

Options:
  --tutorial PATH         Tutorial file (default: tutorial.md)
  --install PATH          Host installer (default: ../console/scripts/install.sh)
  --bootstrap PATH        Bootstrap script (default: cloudshell-bootstrap.sh on PATH, else ./cloudshell-bootstrap.sh)
  --launch-tutorial VALUE Wins over LAUNCH_TUTORIAL (default: 1)
  --help, -h              Show this help

Examples:
  ./cloudshell-ready.sh
  ./cloudshell-ready.sh --launch-tutorial 0
  `./cloudshell-ready.sh --bootstrap ./cloudshell-bootstrap.sh --no-key`
EOF
}

TUTORIAL=""
INSTALL=""
BOOTSTRAP=""
LAUNCH_SET=0
LAUNCH_VAL=""
forward=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --tutorial)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --tutorial requires a path" >&2
        echo "  ./cloudshell-ready.sh --tutorial tutorial.md" >&2
        exit 1
      fi
      TUTORIAL="$2"
      shift 2
      ;;
    --tutorial=*)
      TUTORIAL="${1#*=}"
      if [[ -z "$TUTORIAL" ]]; then
        echo "error: --tutorial requires a path" >&2
        echo "  ./cloudshell-ready.sh --tutorial tutorial.md" >&2
        exit 1
      fi
      shift
      ;;
    --install)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --install requires a path" >&2
        echo "  ./cloudshell-ready.sh --install ../console/scripts/install.sh" >&2
        exit 1
      fi
      INSTALL="$2"
      shift 2
      ;;
    --install=*)
      INSTALL="${1#*=}"
      if [[ -z "$INSTALL" ]]; then
        echo "error: --install requires a path" >&2
        echo "  ./cloudshell-ready.sh --install ../console/scripts/install.sh" >&2
        exit 1
      fi
      shift
      ;;
    --bootstrap)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --bootstrap requires a path" >&2
        echo "  ./cloudshell-ready.sh --bootstrap ./cloudshell-bootstrap.sh" >&2
        exit 1
      fi
      BOOTSTRAP="$2"
      shift 2
      ;;
    --bootstrap=*)
      BOOTSTRAP="${1#*=}"
      if [[ -z "$BOOTSTRAP" ]]; then
        echo "error: --bootstrap requires a path" >&2
        echo "  ./cloudshell-ready.sh --bootstrap ./cloudshell-bootstrap.sh" >&2
        exit 1
      fi
      shift
      ;;
    --launch-tutorial)
      if [[ $# -lt 2 ]]; then
        echo "error: --launch-tutorial requires a value" >&2
        echo "  ./cloudshell-ready.sh --launch-tutorial 0" >&2
        exit 1
      fi
      LAUNCH_VAL="$2"
      LAUNCH_SET=1
      shift 2
      ;;
    --launch-tutorial=*)
      LAUNCH_VAL="${1#*=}"
      LAUNCH_SET=1
      shift
      ;;
    *)
      forward+=("$1")
      shift
      ;;
  esac
done

caller_pwd="$(pwd)"
to_abs() {
  local p="$1"
  if [[ "$p" == /* ]]; then
    printf '%s\n' "$p"
  else
    printf '%s\n' "${caller_pwd%/}/$p"
  fi
}
[[ -z "$TUTORIAL" ]] || TUTORIAL="$(to_abs "$TUTORIAL")"
[[ -z "$INSTALL" ]] || INSTALL="$(to_abs "$INSTALL")"
[[ -z "$BOOTSTRAP" ]] || BOOTSTRAP="$(to_abs "$BOOTSTRAP")"

cd "$(dirname "${BASH_SOURCE[0]}")"
chmod 755 ./*.sh

[[ -n "$TUTORIAL" ]] || TUTORIAL="tutorial.md"
[[ -n "$INSTALL" ]] || INSTALL="../console/scripts/install.sh"
if [[ "$LAUNCH_SET" == 1 ]]; then
  LAUNCH_TUTORIAL="$LAUNCH_VAL"
else
  LAUNCH_TUTORIAL="${LAUNCH_TUTORIAL:-1}"
fi
if [[ -z "$BOOTSTRAP" ]]; then
  BOOTSTRAP="$(command -v cloudshell-bootstrap.sh || true)"
  [[ -n "$BOOTSTRAP" ]] || BOOTSTRAP="./cloudshell-bootstrap.sh"
fi

if [[ ! -f "$TUTORIAL" ]]; then
  echo "error: tutorial not found: ${TUTORIAL}" >&2
  echo "  ./cloudshell-ready.sh --tutorial tutorial.md" >&2
  exit 1
fi

launch_tutorial() {
  local launcher=""
  local -a args=()
  if command -v cloudshell >/dev/null 2>&1; then
    launcher="cloudshell"
    args=(launch-tutorial "$TUTORIAL")
  elif command -v teachme >/dev/null 2>&1; then
    launcher="teachme"
    args=("$TUTORIAL")
  else
    return 0
  fi
  if "$launcher" "${args[@]}"; then
    return 0
  fi
  echo "warning: ${launcher} ${args[*]} failed; continuing with owner bootstrap" >&2
}

if [[ "${LAUNCH_TUTORIAL}" == 1 ]]; then
  launch_tutorial
fi

if ! command -v gcloud >/dev/null 2>&1; then
  if [[ ! -f "$INSTALL" ]]; then
    echo "error: install script not found: ${INSTALL}" >&2
    echo "  ./cloudshell-ready.sh --install ../console/scripts/install.sh" >&2
    exit 1
  fi
  "$INSTALL"
fi

account="$(gcloud auth list --filter='status:ACTIVE' --format='value(account)' 2>/dev/null | head -1 || true)"
if [[ -z "${account}" ]]; then
  echo "no active gcloud account" >&2
  echo "gcloud auth login && ./cloudshell-ready.sh"
  exit 1
fi

if [[ ! -f "$BOOTSTRAP" ]]; then
  echo "error: bootstrap script not found: ${BOOTSTRAP}" >&2
  echo "  ./cloudshell-ready.sh --bootstrap ./cloudshell-bootstrap.sh" >&2
  exit 1
fi

set +e
if [[ ${#forward[@]} -gt 0 ]]; then
  "$BOOTSTRAP" "${forward[@]}"
else
  "$BOOTSTRAP"
fi
boot_status=$?
set -e
if [[ "$boot_status" -ne 0 ]]; then
  echo "run: ./cloudshell-ready.sh" >&2
  exit "$boot_status"
fi

key_out="./nineai-remote-owner.key.json"
no_key=0
prev=""
for arg in "${forward[@]+"${forward[@]}"}"; do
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
