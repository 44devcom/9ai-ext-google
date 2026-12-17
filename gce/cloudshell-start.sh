#!/usr/bin/env bash
# Fallback when Open in Cloud Shell auto-clone fails (private fork; GitHub
# prompts disabled). Public 9ai-ext-google uses the README OiCS button instead.
#
#   gh auth login -p https -w
#   gh repo clone 44devcom/9ai-ext-google ~/9ai-ext-google
#   cd ~/9ai-ext-google/gce && ./cloudshell-start.sh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  cloudshell-start.sh [options]
  cloudshell-start.sh --help

Clone this repo when Open in Cloud Shell cannot, then run cloudshell-ready.sh.
Precedence is the flag, then the environment variable, then the default.

Options:
  --repo-slug SLUG         Wins over REPO_SLUG (default: 44devcom/9ai-ext-google)
  --repo-https URL         Wins over REPO_HTTPS (default: https://github.com/$REPO_SLUG.git)
  --dest PATH              Wins over DEST (default: $HOME/9ai-ext-google)
  --launch-tutorial VALUE  Wins over LAUNCH_TUTORIAL (default: 1)
  --ready PATH             cloudshell-ready.sh to run (default: $DEST/gce/cloudshell-ready.sh)
  --token-file PATH        GitHub token file. Wins over GH_TOKEN.
  --help, -h               Show this help

A hidden read runs only on a TTY when --token-file and GH_TOKEN are both absent
and the repo is unreachable. A non-TTY with no token exits with gh auth login.

Examples:
  ./cloudshell-start.sh --token-file ./github.token
  ./cloudshell-start.sh --repo-slug 44devcom/9ai-ext-google --dest ~/9ai-ext-google
  gh auth login -p https -w
EOF
}

die() {
  echo "error: $*" >&2
  echo "  ./cloudshell-start.sh --token-file ./github.token" >&2
  exit 1
}

HAVE_SLUG=0
HAVE_HTTPS=0
HAVE_DEST=0
HAVE_LAUNCH=0
HAVE_READY=0
SLUG_FLAG=""
HTTPS_FLAG=""
DEST_FLAG=""
LAUNCH_FLAG=""
READY_FLAG=""
TOKEN_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --repo-slug)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--repo-slug requires a value"
      SLUG_FLAG="$2"
      HAVE_SLUG=1
      shift 2
      ;;
    --repo-slug=*)
      SLUG_FLAG="${1#*=}"
      [[ -n "$SLUG_FLAG" ]] || die "--repo-slug requires a value"
      HAVE_SLUG=1
      shift
      ;;
    --repo-https)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--repo-https requires a value"
      HTTPS_FLAG="$2"
      HAVE_HTTPS=1
      shift 2
      ;;
    --repo-https=*)
      HTTPS_FLAG="${1#*=}"
      [[ -n "$HTTPS_FLAG" ]] || die "--repo-https requires a value"
      HAVE_HTTPS=1
      shift
      ;;
    --dest)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--dest requires a path"
      DEST_FLAG="$2"
      HAVE_DEST=1
      shift 2
      ;;
    --dest=*)
      DEST_FLAG="${1#*=}"
      [[ -n "$DEST_FLAG" ]] || die "--dest requires a path"
      HAVE_DEST=1
      shift
      ;;
    --launch-tutorial)
      [[ $# -ge 2 ]] || die "--launch-tutorial requires a value"
      LAUNCH_FLAG="$2"
      HAVE_LAUNCH=1
      shift 2
      ;;
    --launch-tutorial=*)
      LAUNCH_FLAG="${1#*=}"
      HAVE_LAUNCH=1
      shift
      ;;
    --ready)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--ready requires a path"
      READY_FLAG="$2"
      HAVE_READY=1
      shift 2
      ;;
    --ready=*)
      READY_FLAG="${1#*=}"
      [[ -n "$READY_FLAG" ]] || die "--ready requires a path"
      HAVE_READY=1
      shift
      ;;
    --token-file)
      [[ $# -ge 2 && -n "${2:-}" ]] || die "--token-file requires a path"
      TOKEN_FILE="$2"
      shift 2
      ;;
    --token-file=*)
      TOKEN_FILE="${1#*=}"
      [[ -n "$TOKEN_FILE" ]] || die "--token-file requires a path"
      shift
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

if [[ "$HAVE_SLUG" == 1 ]]; then
  REPO_SLUG="$SLUG_FLAG"
else
  REPO_SLUG="${REPO_SLUG:-44devcom/9ai-ext-google}"
fi
if [[ "$HAVE_HTTPS" == 1 ]]; then
  REPO_HTTPS="$HTTPS_FLAG"
else
  REPO_HTTPS="${REPO_HTTPS:-https://github.com/${REPO_SLUG}.git}"
fi
if [[ "$HAVE_DEST" == 1 ]]; then
  DEST="$DEST_FLAG"
else
  DEST="${DEST:-${HOME}/9ai-ext-google}"
fi
if [[ "$HAVE_LAUNCH" == 1 ]]; then
  LAUNCH_TUTORIAL="$LAUNCH_FLAG"
else
  LAUNCH_TUTORIAL="${LAUNCH_TUTORIAL:-1}"
fi
if [[ "$HAVE_READY" == 1 ]]; then
  READY="$READY_FLAG"
else
  READY="${DEST}/gce/cloudshell-ready.sh"
fi

# Git's own prompt would hide the token file / TTY read / non-TTY error.
export GIT_TERMINAL_PROMPT=0
AUTH_VIA=""

github_reachable() {
  git ls-remote --heads "$REPO_HTTPS" HEAD >/dev/null 2>&1
}

apply_github_token() {
  local token="$1"
  git config --global credential.helper store
  printf 'protocol=https\nhost=github.com\nusername=x-access-token\npassword=%s\n\n' "$token" \
    | git credential approve
}

ensure_github_auth() {
  if github_reachable; then
    echo "github: repo reachable (public or already authenticated)"
    return 0
  fi

  echo "github: ${REPO_SLUG} is private or unreachable without credentials"

  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    gh auth setup-git >/dev/null 2>&1 || true
    if github_reachable || gh repo view "$REPO_SLUG" >/dev/null 2>&1; then
      echo "github: authenticated via gh"
      return 0
    fi
  fi

  local token=""
  if [[ -n "${TOKEN_FILE:-}" ]]; then
    [[ -r "$TOKEN_FILE" ]] || die "cannot read token file ${TOKEN_FILE}"
    token="$(tr -d '[:space:]' < "$TOKEN_FILE")"
    [[ -n "$token" ]] || die "token file is empty: ${TOKEN_FILE}"
  elif [[ -n "${GH_TOKEN:-}" ]]; then
    token="$GH_TOKEN"
  elif [[ -t 0 ]]; then
    echo "Paste a GitHub personal access token with 'repo' scope (input hidden)," >&2
    echo "or press Enter to abort and run: gh auth login -p https -w" >&2
    read -r -s -p "GitHub token: " token
    echo
    [[ -n "$token" ]] || die "no token"
  else
    echo "error: no GitHub token" >&2
    echo "  gh auth login -p https -w" >&2
    exit 1
  fi

  apply_github_token "$token"
  unset token
  github_reachable || die "still cannot access ${REPO_HTTPS}"
  AUTH_VIA=token
  echo "github: authenticated via token"
}

ensure_clone() {
  if [[ -d "${DEST}/.git" ]]; then
    echo "repo: ${DEST} exists; fetching"
    git -C "$DEST" fetch --depth 1 origin master >/dev/null 2>&1 \
      || git -C "$DEST" fetch --depth 1 origin main >/dev/null 2>&1 \
      || true
    git -C "$DEST" checkout master >/dev/null 2>&1 \
      || git -C "$DEST" checkout main >/dev/null 2>&1 \
      || true
    git -C "$DEST" reset --hard origin/master >/dev/null 2>&1 \
      || git -C "$DEST" reset --hard origin/main >/dev/null 2>&1 \
      || true
    return 0
  fi

  echo "cloning ${REPO_HTTPS} -> ${DEST}"
  # A token stored for git must not be ignored in favor of a different gh login.
  if [[ "$AUTH_VIA" != token ]] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    gh repo clone "$REPO_SLUG" "$DEST"
  else
    git clone --depth 1 "$REPO_HTTPS" "$DEST"
  fi
}

launch_tutorial() {
  local gce ready_name
  [[ -f "$READY" ]] || die "missing ${READY}"
  gce="$(cd "$(dirname "$READY")" && pwd)"
  ready_name="$(basename "$READY")"
  cd "$gce"
  chmod 755 "$ready_name"
  LAUNCH_TUTORIAL="${LAUNCH_TUTORIAL}" "./${ready_name}"
  if [[ "${LAUNCH_TUTORIAL}" != 1 ]]; then
    echo "cwd=${gce} (tutorial skipped; LAUNCH_TUTORIAL=0)" >&2
  fi
}

ensure_github_auth
ensure_clone
launch_tutorial
