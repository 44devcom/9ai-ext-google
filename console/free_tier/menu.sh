#!/usr/bin/env bash
# Checkbox list of free_tier scripts. Questions for one script are an inputmenu.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<EOF
Usage:
  menu.sh [--options PATH] [--list]
  menu.sh --help

Checkbox list of the free_tier scripts when a terminal and dialog are available.
Space selects scripts. Run runs the checked scripts. Run All runs every script.
Options edits the highlighted script in one inputmenu.
Cancel or Esc goes back. dialog is the TTY fallback.

--list prints runnable script paths, one per line, and does not open dialog.
Agents run those scripts directly.

Options:
  --options PATH   Option catalog (default: ${ROOT}/menu_options.sh)
  --list           Print script paths and do not open dialog
  --help, -h       Show this help

Examples:
  menu.sh
  menu.sh --list
  menu.sh --options ${ROOT}/menu_options.sh --list
  \`${ROOT}/storage.sh my-bucket --location=us-central1\`
EOF
}

# First prose line after the Usage block. Fills defaults from the same help text.
load_help() {
  local script="$1"
  local help line phase=0
  local prose=""

  help="$(bash "$script" --help)"
  q_apply_help_defaults "$(basename "$script")" "$help"

  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$phase" in
      0)
        [[ "$line" == "Usage:" ]] && phase=1
        ;;
      1)
        if [[ -z "$line" ]]; then
          phase=2
          continue
        fi
        ;;
      2)
        [[ -z "$line" ]] && continue
        prose="${line#"${line%%[![:space:]]*}"}"
        prose="${prose%"${prose##*[![:space:]]}"}"
        break
        ;;
    esac
  done <<<"$help"

  if [[ -z "$prose" ]]; then
    prose="$(basename "$script")"
  fi
  prose_of["$(basename "$script")"]="$prose"
}

# Rows, columns, and pixel size of the tty window. Dialog uses the cells.
read_screen() {
  local got="" rows cols
  SCREEN_ROWS=24
  SCREEN_COLS=80
  SCREEN_XPIX=0
  SCREEN_YPIX=0

  if got="$(
    python3 -c '
import fcntl, struct, termios
try:
    fd = open("/dev/tty", "rb", buffering=0)
    buf = fcntl.ioctl(fd.fileno(), termios.TIOCGWINSZ, struct.pack("HHHH", 0, 0, 0, 0))
except OSError:
    raise SystemExit(1)
rows, cols, xpix, ypix = struct.unpack("HHHH", buf)
print(rows, cols, xpix, ypix)
' 2>/dev/null
  )"; then
    read -r rows cols SCREEN_XPIX SCREEN_YPIX <<<"$got"
    if [[ "$rows" =~ ^[0-9]+$ && "$cols" =~ ^[0-9]+$ && "$rows" -gt 0 && "$cols" -gt 0 ]]; then
      # A non-zero pixel size confirms the same window. The box still uses cells.
      if [[ "$SCREEN_XPIX" =~ ^[0-9]+$ && "$SCREEN_YPIX" =~ ^[0-9]+$ \
        && "$SCREEN_XPIX" -gt 0 && "$SCREEN_YPIX" -gt 0 ]]; then
        SCREEN_ROWS=$rows
        SCREEN_COLS=$cols
        return 0
      fi
      SCREEN_ROWS=$rows
      SCREEN_COLS=$cols
      return 0
    fi
  fi

  got="$({ stty size </dev/tty || true; } 2>/dev/null)"
  if [[ "$got" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
    rows="${BASH_REMATCH[1]}"
    cols="${BASH_REMATCH[2]}"
    if [[ "$rows" -gt 0 && "$cols" -gt 0 ]]; then
      SCREEN_ROWS=$rows
      SCREEN_COLS=$cols
    fi
  fi
}

# Height and width for a text box: follow the text, then clamp to the window.
text_box() {
  local text="$1"
  local line n=0 longest=0
  local box_h box_w h w
  read -r box_h box_w _ < <(fit_box "$SCREEN_ROWS" "$SCREEN_COLS")
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    if ((${#line} > longest)); then
      longest=${#line}
    fi
  done <<<"$text"
  h=$((n + 6))
  w=$((longest + 4))
  if ((h < 4)); then h=4; fi
  if ((w < 20)); then w=20; fi
  if ((h > box_h)); then h=$box_h; fi
  if ((w > box_w)); then w=$box_w; fi
  if ((h > SCREEN_ROWS)); then h=$SCREEN_ROWS; fi
  if ((w > SCREEN_COLS)); then w=$SCREEN_COLS; fi
  if ((h < 1)); then h=1; fi
  if ((w < 1)); then w=1; fi
  printf '%s %s\n' "$h" "$w"
}

fit_item() {
  local text="$1" max="$2"
  if ((max < 1)); then
    return 0
  fi
  if ((${#text} > max)); then
    if ((max <= 3)); then
      printf '%s' "${text:0:max}"
    else
      printf '%s...' "${text:0:max-3}"
    fi
  else
    printf '%s' "$text"
  fi
}

# Widget on the terminal, result text in the nameref. Returns dialog's status.
dialog_out() {
  local -n _dialog_text="$1"
  shift
  local rc
  set +e
  _dialog_text="$(dialog "$@" 2>&1 >/dev/tty)"
  rc=$?
  set -e
  return "$rc"
}

dialog_msg() {
  local h w
  read_screen
  read -r h w < <(text_box "$1")
  dialog --backtitle "free_tier" --no-collapse --msgbox "$1" "$h" "$w" >/dev/tty || true
}

dialog_yes() {
  local h w
  read_screen
  read -r h w < <(text_box "$1")
  dialog --backtitle "free_tier" --no-collapse --clear --yesno "$1" "$h" "$w" >/dev/tty
}

help_tag() {
  local out="$1" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == HELP\ * ]]; then
      printf '%s' "${line#HELP }"
      return 0
    fi
  done <<<"$out"
  return 1
}

command_line() {
  local name="$1"
  shift
  local part line="$name"
  for part in "$@"; do
    line+=" ${part}"
  done
  printf '%s' "$line"
}

confirm_and_run() {
  local name miss preview line rc
  local -a chosen=("$@") args=()
  local -a missing=()

  if [[ ${#chosen[@]} -eq 0 ]]; then
    dialog_msg "Check one or more scripts."
    return 0
  fi

  for name in "${chosen[@]}"; do
    miss="$(q_missing "$name")"
    if [[ -n "$miss" ]]; then
      missing+=("$name"$'\n'"$miss")
    fi
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    preview=""
    for line in "${missing[@]}"; do
      preview+="${line}"$'\n'
    done
    dialog_msg "$preview"
    return 0
  fi

  preview="Run these commands?"$'\n'
  for name in "${chosen[@]}"; do
    q_build "$name" args
    preview+=$'\n'"$(command_line "$name" "${args[@]}")"
  done
  if ! dialog_yes "$preview"; then
    return 0
  fi

  for name in "${chosen[@]}"; do
    q_build "$name" args
    printf 'running: %s\n' "$(command_line "$name" "${args[@]}")"
    set +e
    "${path_of[$name]}" "${args[@]}"
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then
      printf 'failed (exit %s)\n\n' "$rc"
    else
      printf 'done (exit 0)\n\n'
    fi
  done
  read -r -p "Press Enter to return to the menu" _ || true
}

edit_script() {
  local name="$1"
  local out tag value rest err rc room show
  local box_h box_w list_h
  local -a items=() shown=()
  local i

  if [[ -z "${q_ids[$name]:-}" ]]; then
    dialog_msg "No questions for $name."
    return 0
  fi

  while true; do
    read_screen
    read -r box_h box_w list_h < <(fit_box "$SCREEN_ROWS" "$SCREEN_COLS")
    q_menu_items "$name" items
    shown=()
    i=0
    while ((i < ${#items[@]})); do
      tag="${items[$i]}"
      value="${items[$((i + 1))]}"
      room=$((box_w - ${#tag} - 8))
      if ((room < 4)); then room=4; fi
      shown+=("$tag" "$(fit_item "$value" "$room")")
      i=$((i + 2))
    done
    show=$((${#shown[@]} / 2))
    if ((show < 1)); then show=1; fi
    if ((show > list_h)); then show=$list_h; fi
    rc=0
    dialog_out out --backtitle "free_tier" --title "$name" \
      --inputmenu "Rename sets the highlighted answer. OK returns." \
      "$box_h" "$box_w" "$show" "${shown[@]}" || rc=$?
    case "$rc" in
      0|1|255) return 0 ;;
      3)
        rest="${out#RENAMED }"
        if [[ "$out" != RENAMED\ * ]]; then
          continue
        fi
        if [[ "$rest" == *" "* ]]; then
          tag="${rest%% *}"
          value="${rest#* }"
        else
          tag="$rest"
          value=""
        fi
        err=""
        if ! err="$(q_apply "$name" "$tag" "$value")"; then
          dialog_msg "$err"
        fi
        ;;
      *)
        printf 'dialog failed (exit %s)\n%s\n' "$rc" "$out" >&2
        return 0
        ;;
    esac
  done
}

main_menu() {
  local out name rc tag max show
  local box_h box_w list_h
  local -a items=() chosen=()

  while true; do
    read_screen
    read -r box_h box_w list_h < <(fit_box "$SCREEN_ROWS" "$SCREEN_COLS")
    max=$((box_w - 24))
    if ((max < 8)); then max=8; fi
    items=()
    for name in "${names[@]}"; do
      items+=("$name" "$(fit_item "${prose_of[$name]}" "$max")" off)
    done
    show=$((${#items[@]} / 3))
    if ((show < 1)); then show=1; fi
    if ((show > list_h)); then show=$list_h; fi
    rc=0
    dialog_out out --backtitle "free_tier" --title "Free tier" \
      --ok-label "Run" \
      --extra-button --extra-label "Run All" \
      --help-button --help-label "Options" \
      --separate-output \
      --checklist "Space checks scripts. Options edits the highlighted script." \
      "$box_h" "$box_w" "$show" "${items[@]}" || rc=$?
    case "$rc" in
      0)
        chosen=()
        while IFS= read -r name || [[ -n "$name" ]]; do
          [[ -z "$name" ]] && continue
          chosen+=("$name")
        done <<<"$out"
        confirm_and_run "${chosen[@]}"
        ;;
      3)
        confirm_and_run "${names[@]}"
        ;;
      2)
        if tag="$(help_tag "$out")" && [[ -n "${path_of[$tag]:-}" ]]; then
          edit_script "$tag"
        else
          dialog_msg "Highlight a script, then choose Options."
        fi
        ;;
      1|255)
        clear
        return 0
        ;;
      *)
        printf 'dialog failed (exit %s)\n%s\n' "$rc" "$out" >&2
        return 1
        ;;
    esac
  done
}

declare -A path_of prose_of
names=()
SCREEN_ROWS=24
SCREEN_COLS=80
SCREEN_XPIX=0
SCREEN_YPIX=0

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  OPTIONS="$ROOT/menu_options.sh"
  LIST_ONLY=0
  SHOW_HELP=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help|-h)
        SHOW_HELP=1
        shift
        ;;
      --list)
        LIST_ONLY=1
        shift
        ;;
      --options)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          echo "error: --options requires a path" >&2
          echo "  menu.sh --options menu_options.sh --list" >&2
          exit 1
        fi
        OPTIONS="$2"
        shift 2
        ;;
      --options=*)
        OPTIONS="${1#*=}"
        if [[ -z "$OPTIONS" ]]; then
          echo "error: --options requires a path" >&2
          echo "  menu.sh --options menu_options.sh --list" >&2
          exit 1
        fi
        shift
        ;;
      *)
        echo "error: unexpected argument: $1" >&2
        echo "  menu.sh --list" >&2
        echo "  ${ROOT}/storage.sh my-bucket --location=us-central1" >&2
        exit 1
        ;;
    esac
  done

  if [[ "$SHOW_HELP" == 1 ]]; then
    usage
    exit 0
  fi

  if [[ ! -f "$OPTIONS" ]]; then
    echo "error: options file not found: $OPTIONS" >&2
    echo "  menu.sh --options ${ROOT}/menu_options.sh --list" >&2
    exit 1
  fi
  # shellcheck disable=SC1090
  # shellcheck source=menu_options.sh
  source "$OPTIONS"

  if [[ "$LIST_ONLY" == 1 ]]; then
    for script in "$ROOT"/*.sh; do
      name="$(basename "$script")"
      case "$name" in
        menu.sh|menu_options.sh|test-free-tier.sh) continue ;;
      esac
      printf '%s\n' "$script"
    done
    exit 0
  fi

  if ! command -v dialog >/dev/null 2>&1; then
    echo "error: dialog is required" >&2
    echo "  ${ROOT}/menu.sh --list" >&2
    echo "  ${ROOT}/storage.sh my-bucket --location=us-central1" >&2
    exit 1
  fi
  if ! { : >/dev/tty; } 2>/dev/null; then
    echo "error: menu.sh needs a terminal" >&2
    echo "  ${ROOT}/menu.sh --list" >&2
    echo "  ${ROOT}/storage.sh my-bucket --location=us-central1" >&2
    exit 1
  fi

  for script in "$ROOT"/*.sh; do
    name="$(basename "$script")"
    case "$name" in
      menu.sh|menu_options.sh|test-free-tier.sh) continue ;;
    esac
    path_of["$name"]="$script"
    load_help "$script"
    names+=("$name")
  done

  if [[ ${#names[@]} -eq 0 ]]; then
    echo "error: no free_tier scripts found" >&2
    exit 1
  fi

  main_menu
fi
