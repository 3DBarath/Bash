#!/usr/bin/env bash
# pj-gui: Fast, minimal popup launcher for pj
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.bun/bin:$PATH"

SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
CONFIG_FILE="$SCRIPT_DIR/popup.toml"
TMP_TARGET="/tmp/pj-target.$$"

# Clean up on exit
trap 'rm -f "$TMP_TARGET"' EXIT

# Launch popup picker with IPC disabled and scrollback turned off for instant startup
alacritty \
  --config-file "$CONFIG_FILE" \
  --class "pj-popup,pj-popup" \
  --title "Project Jumper" \
  -e bash -c "PJ_ACTIONS=1 pj-cli > '$TMP_TARGET'"

# If target selected, launch the chosen tool inside it
if [[ -s "$TMP_TARGET" ]]; then
  mapfile -t LINES < "$TMP_TARGET"
  KEY="${LINES[0]:-}"
  TARGET="${LINES[1]:-}"
  if [[ -n "$TARGET" ]]; then
    pj-cli touch "$TARGET"
    if [[ "$TARGET" == ssh:* ]]; then
      entry="${TARGET#ssh:}"
      dest="${entry#*|}"
      if [[ "$KEY" == "alt-d" || "$KEY" == "alt-e" ]] && [[ "$dest" == *@* ]]; then
        if command -v fedora-transfer >/dev/null 2>&1; then
          REMOTE_USER="${dest%@*}" REMOTE_HOST="${dest##*@}" fedora-transfer gui &
        else
          notify-send "pj" "fedora-transfer not found in PATH" || true
        fi
      else
        alacritty -e pj-cli connect "$TARGET" &
      fi
    else
      case "$KEY" in
        alt-a) alacritty --working-directory "$TARGET" -e agy & ;;
        alt-o) alacritty --working-directory "$TARGET" -e opencode & ;;
        alt-d | alt-e) dolphin "$TARGET" & ;;
        *) alacritty --working-directory "$TARGET" & ;;
      esac
    fi
    disown
  fi
fi
