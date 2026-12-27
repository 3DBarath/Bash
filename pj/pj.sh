#!/usr/bin/env bash
# pj: Fast, minimal project jumper CLI with MRU tracking and GUI launch support.
set -euo pipefail

PJ_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/pj"
PJ_FILE="$PJ_DATA_DIR/projects"
PJ_ACTIONS="${PJ_ACTIONS:-0}"

mkdir -p "$PJ_DATA_DIR"
touch "$PJ_FILE"

# Colors
if [[ -t 2 ]]; then
  BOLD="\033[1m"
  DIM="\033[38;5;241m"
  ACCENT="\033[38;5;105m"
  SUCCESS="\033[38;5;150m"
  ERROR="\033[38;5;203m"
  RESET="\033[0m"
else
  BOLD=""
  DIM=""
  ACCENT=""
  SUCCESS=""
  ERROR=""
  RESET=""
fi

# Workspace views are transient. Keep the root first, then saved projects
# in recency order, then the remaining visible folders alphabetically.
project_paths() {
  local root path
  case "$1" in
    Godot) root="$HOME/Godot" ;;
    IdeaProjects) root="$HOME/IdeaProjects" ;;
    Web) root="$HOME/Documents/Web" ;;
    *) cat "$PJ_FILE"; return ;;
  esac
  [[ -d "$root" ]] || return 0
  printf '%s\n' "$root"
  while IFS= read -r path; do
    if [[ "$path" == "$root/"* && -d "$path" ]]; then
      printf '%s\n' "${path%/}"
    fi
  done < "$PJ_FILE"
  for path in "$root"/*/; do
    if [[ -d "$path" ]]; then printf '%s\n' "${path%/}"; fi
  done
}

format_projects() {
  project_paths "${1:-Recent}" | awk -v home="$HOME/" 'NF && !seen[$0]++ {
    orig = $0
    if (orig ~ /^ssh:/) {
      e = substr(orig, 5)
      if (index(e, "|")) {
        name = substr(e, 1, index(e, "|") - 1)
        dest = substr(e, index(e, "|") + 1)
      } else {
        name = e
        dest = e
      }
      printf "\033[38;5;115m%-7s\033[0m %-22s %s\t%s\n", "SSH", name, dest, orig
      next
    }
    rel = orig
    if (index(rel, home) == 1) rel = substr(rel, length(home)+1)
    sub(/\/$/, "", rel)
    group = "Other"; color = 183
    if (rel ~ /^Godot(\/|$)/) { group = "Godot"; color = 111 }
    if (rel ~ /^IdeaProjects(\/|$)/) { group = "Idea"; color = 114 }
    if (rel ~ /^Documents\/Web(\/|$)/) { group = "Web"; color = 231 }
    if (rel ~ /^Documents\/Rust(\/|$)/) { group = "Rust"; color = 208 }
    if (rel ~ /^Documents\/Python(\/|$)/) { group = "Python"; color = 221 }
    if (rel ~ /^Documents\/Bash(\/|$)/) { group = "Bash"; color = 81 }
    if (rel ~ /^Documents\/Automation(\/|$)/) { group = "Auto"; color = 79 }
    if (rel ~ /^Documents\/ExperimentalLab(\/|$)/) { group = "Lab"; color = 141 }
    if (rel ~ /^Documents\/FinalProject(\/|$)/) { group = "Final"; color = 180 }
    if (rel ~ /^Documents\/Marketing(\/|$)/) { group = "Market"; color = 212 }
    if (rel ~ /^Documents\/aztrox-release(\/|$)/) { group = "Release"; color = 203 }
    n = split(rel, p, "/")
    parent = substr(rel, 1, length(rel)-length(p[n]))
    if (rel ~ /^(Godot|IdeaProjects|Documents\/Web)$/) parent = "Open workspace"
    printf "\033[38;5;%dm%-7s \033[1m%-22s\033[0m \033[38;5;245m%s\033[0m\t%s\n", color, group, p[n], parent, orig
  }'
}

# Entry layout is ssh:NAME|user@host; NAME is optional
ssh_name() {
  local e="${1#ssh:}"
  printf '%s\n' "${e%%|*}"
}

ssh_dest() {
  local e="${1#ssh:}"
  printf '%s\n' "${e#*|}"
}

# Bring tailscale up before an SSH connect; sudo prompts in the terminal
ensure_tailnet() {
  if ! command -v tailscale >/dev/null 2>&1; then
    return 0
  fi
  if ! systemctl is-active --quiet tailscaled 2>/dev/null; then
    printf "${DIM}Starting tailscaled...${RESET}\n" >&2
    sudo systemctl start tailscaled || return 1
  fi
  tailscale status --json 2>/dev/null | grep -q '"BackendState": *"Running"' && return 0
  printf "${DIM}Tailscale is not up. Connecting...${RESET}\n" >&2
  sudo tailscale up
}

# Wait for TCP on the peer. An ssh socket opened before the tailnet route is
# ready binds to the LAN address and never recovers, so probe first.
wait_ssh_port() {
  local host="${1##*@}" port="${2:-22}" i
  timeout 2 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null && return 0
  printf "${DIM}Waiting for %s:%s...${RESET}\n" "$host" "$port" >&2
  for i in {1..5}; do
    timeout 2 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null && return 0
  done
  return 0
}

# Open an SSH session. The key pair does the authentication, so no password is stored
connect_ssh() {
  local dest
  dest=$(ssh_dest "$1")
  ensure_tailnet || return 1
  wait_ssh_port "$dest"
  ssh -A -o ConnectTimeout=15 "$dest"
}

# Touch / bump project to top of list (MRU)
touch_mru() {
  local target="$1"
  if grep -Fxq "$target" "$PJ_FILE" 2>/dev/null; then
    # Move to top: put target first, then remaining lines
    { echo "$target"; grep -Fvx "$target" "$PJ_FILE" || true; } > "$PJ_FILE.tmp"
    mv "$PJ_FILE.tmp" "$PJ_FILE"
  fi
}

case "${1:-}" in
  --rows)
    format_projects "$2"
    ;;

  this)
    cur="${2:-$PWD}"
    if ! grep -Fxq "$cur" "$PJ_FILE" 2>/dev/null; then
      # New project goes to the top
      (echo "$cur"; cat "$PJ_FILE") > "$PJ_FILE.tmp" && mv "$PJ_FILE.tmp" "$PJ_FILE"
      printf "${SUCCESS}✓${RESET}  Added: %s\n" "$cur" >&2
    else
      touch_mru "$cur"
      printf "${DIM}Updated recency:${RESET} %s\n" "$cur" >&2
    fi
    ;;

  touch)
    if [[ -n "${2:-}" ]]; then
      touch_mru "$2"
    fi
    ;;

  ssh)
    if [[ -z "${2:-}" ]]; then
      printf "${DIM}Usage: pj ssh [name] user@host${RESET}\n" >&2
      exit 1
    fi
    if [[ -n "${3:-}" ]]; then
      entry="ssh:${2}|${3#ssh:}"
    else
      entry="ssh:${2#ssh:}"
    fi
    if ! grep -Fxq "$entry" "$PJ_FILE" 2>/dev/null; then
      (echo "$entry"; cat "$PJ_FILE") > "$PJ_FILE.tmp" && mv "$PJ_FILE.tmp" "$PJ_FILE"
      printf "${SUCCESS}✓${RESET}  Added: %s\n" "$entry" >&2
    else
      touch_mru "$entry"
      printf "${DIM}Updated recency:${RESET} %s\n" "$entry" >&2
    fi
    ;;

  connect)
    if [[ -z "${2:-}" ]]; then
      printf "${DIM}Usage: pj connect user@host${RESET}\n" >&2
      exit 1
    fi
    connect_ssh "$2"
    ;;

  rm)
    if [[ "${2:-}" == "this" ]]; then
      cur="${3:-$PWD}"
      if grep -Fxq "$cur" "$PJ_FILE" 2>/dev/null; then
        { grep -Fvx "$cur" "$PJ_FILE" || true; } > "$PJ_FILE.tmp"
        mv "$PJ_FILE.tmp" "$PJ_FILE"
        printf "${ERROR}✓${RESET}  Removed: %s\n" "$cur" >&2
      else
        printf "${DIM}Not in project list:${RESET} %s\n" "$cur" >&2
      fi
      exit 0
    fi

    if [[ ! -s "$PJ_FILE" ]]; then
      printf "${DIM}No projects to remove.${RESET}\n" >&2
      exit 0
    fi

    selection=$(format_projects | fzf \
      --ansi \
      --delimiter='\t' \
      --with-nth=1 \
      --prompt="✕ Remove > " \
      --pointer="▶" \
      --no-info \
      --height=45% \
      --layout=reverse \
      --border=rounded) || exit 0

    target=$(printf "%s" "$selection" | cut -f2)
    if [[ -n "$target" ]]; then
      { grep -Fvx "$target" "$PJ_FILE" || true; } > "$PJ_FILE.tmp"
      mv "$PJ_FILE.tmp" "$PJ_FILE"
      printf "${ERROR}✓${RESET}  Removed: %s\n" "$target" >&2
    fi
    ;;

  list)
    if [[ -s "$PJ_FILE" ]]; then
      cat "$PJ_FILE"
    else
      printf "${DIM}No projects saved yet. Use 'pj this' inside a project.${RESET}\n" >&2
    fi
    ;;

  gui)
    # Floating popup launcher (can be called by KDE global shortcut)
    exec "${PJ_GUI:-pj-gui}"
    ;;

  -h|--help|help)
    printf "\n  ${BOLD}${ACCENT}pj${RESET}  ${DIM}· fuzzy project jumper (MRU)${RESET}\n\n" >&2
    printf "  ${BOLD}Commands${RESET}\n\n" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj" "Fuzzy select and cd into project (MRU order)" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj godot" "Browse a workspace: godot, idea or web" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj this" "Save current directory" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj ssh" "Save a remote host (name user@host)" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj connect" "Open an SSH session (ssh -A)" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj rm" "Select a project to remove" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj rm this" "Remove current directory" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n" "pj list" "Print saved projects" >&2
    printf "    ${ACCENT}%-12s${RESET} %s\n\n" "pj gui" "Floating window launcher" >&2
    ;;

  *)
    case "${1:-}" in
      godot) view=Godot ;;
      idea|ideaprojects) view=IdeaProjects ;;
      web) view=Web ;;
      *) view=Recent ;;
    esac
    PJ_SCRIPT=$(readlink -f "${BASH_SOURCE[0]}")
    export PJ_SCRIPT
    switches=()
    views=(Recent Godot IdeaProjects Web)
    for i in "${!views[@]}"; do
      label=${views[i]}
      switches+=(--bind="alt-$i:clear-query+change-prompt($label > )+reload(bash \"\$PJ_SCRIPT\" --rows $label)+first")
    done

    expect_args=()
    if [[ "$PJ_ACTIONS" == "1" ]]; then
      expect_args=(--expect=alt-a,alt-o,alt-d,alt-e)
    fi

    selection=$(format_projects "$view" | fzf \
      --ansi \
      --delimiter='\t' \
      --with-nth=1 \
      --header='Alt-0 Recent   Alt-1 Godot   Alt-2 IdeaProjects   Alt-3 Web' \
      --header-first \
      "${switches[@]}" \
      --prompt="$view > " \
      --pointer="▶" \
      --no-info \
      --height=100% \
      --layout=reverse \
      --border=rounded \
      --color='border:#5e6378,prompt:#a594fd,pointer:#bb9af7' \
      --preview='ls -la --color=always {2} 2>/dev/null' \
      --preview-window=right:45%:hidden \
      --bind='?:toggle-preview' \
      "${expect_args[@]}") || exit 0

    key=""
    if [[ "$PJ_ACTIONS" == "1" ]]; then
      key="${selection%%$'\n'*}"
      selection="${selection#*$'\n'}"
    fi

    target=$(printf "%s" "$selection" | cut -f2)
    if [[ "$target" == ssh:* ]]; then
      touch_mru "$target"
      if [[ "$PJ_ACTIONS" == "1" ]]; then
        printf "%s\n%s\n" "$key" "$target"
      else
        printf "${DIM}Remote host. Run:${RESET} pj connect %s\n" "$(ssh_dest "$target")" >&2
      fi
    elif [[ -n "$target" && -d "$target" ]]; then
      touch_mru "$target"
      if [[ "$PJ_ACTIONS" == "1" ]]; then
        printf "%s\n%s\n" "$key" "$target"
      else
        printf "%s\n" "$target"
      fi
    elif [[ -n "$target" ]]; then
      printf "${ERROR}✕ Directory not found:${RESET} %s\n" "$target" >&2
    fi
    ;;
esac
