#!/usr/bin/env bash
# fedora-transfer: fast, minimal file sync with remote Fedora box.
#
# Usage:
#   fedora-transfer                  Interactive menu
#   fedora-transfer up   <src> [dst] Upload local file or directory
#   fedora-transfer down <src> [dst] Download remote file or directory
#   fedora-transfer sync up|down [dir] [remote]
#                                    Sync only shared filenames, one way
#   fedora-transfer diff <remote> [local]
#                                    Show what a sync would change
#   fedora-transfer ls   [dir]       List remote directory
#   fedora-transfer gui              Open remote in file manager
#   fedora-transfer status           Check remote connectivity
#
# Flags: --json --quiet --verbose --dry-run --delete --checksum
#        --exclude PAT --include PAT --timeout SEC
set -euo pipefail

REMOTE_USER="${REMOTE_USER:-gces}"
REMOTE_HOST="${REMOTE_HOST:-100.69.192.67}"
REMOTE_DIR="${REMOTE_DIR:-/home/gces/Downloads}"
REMOTE_GUI_DIR="${REMOTE_GUI_DIR:-/home/gces}"
LOCAL_DIR="${LOCAL_DIR:-$PWD}"
PASS_FILE="${PASS_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/fedora-transfer/pass}"

JSON=0
QUIET=0
VERB=0
DRY=0
DEL=0
CHECKSUM=0
SSH_TIMEOUT="${SSH_TIMEOUT:-10}"
EXCLUDES=()
INCLUDES=()

CM_DIR="/tmp/opencode/ssh-cm"
mkdir -p "$CM_DIR"

SSH_OPTS=(
  -o StrictHostKeyChecking=accept-new
  -o "ConnectTimeout=$SSH_TIMEOUT"
  -o ServerAliveInterval=30
  -o ServerAliveCountMax=3
  -o ControlMaster=auto
  -o "ControlPath=$CM_DIR/%r@%h:%p"
  -o ControlPersist=30m
)

auth_mode() {
  if [[ -n "${REMOTE_PASS:-}" ]] || [[ -r "$PASS_FILE" ]]; then
    printf 'password'
  else
    printf 'key'
  fi
}

if [[ "$(auth_mode)" == "password" ]]; then
  if ! command -v sshpass >/dev/null 2>&1; then
    printf 'fedora-transfer: sshpass missing but a password is configured\n' >&2
    exit 3
  fi
  [[ -n "${REMOTE_PASS:-}" ]] || REMOTE_PASS="$(<"$PASS_FILE")"
  SSH_OPTS+=(-o BatchMode=no)
else
  SSH_OPTS+=(-o BatchMode=yes)
fi

run_ssh() {
  if [[ "$(auth_mode)" == "password" ]]; then
    SSHPASS="$REMOTE_PASS" sshpass -e ssh "${SSH_OPTS[@]}" "$REMOTE_USER@$REMOTE_HOST" "$@"
  else
    ssh "${SSH_OPTS[@]}" "$REMOTE_USER@$REMOTE_HOST" "$@"
  fi
}

rsync_flags() {
  printf -- '-a'
  printf -- ' --partial'
  ((DRY)) && printf -- ' --dry-run'
  ((DEL)) && printf -- ' --delete'
  ((CHECKSUM)) && printf -- ' --checksum'
  for p in "${EXCLUDES[@]:-}"; do [[ -n "$p" ]] && printf -- " --exclude=%s" "$p"; done
  for p in "${INCLUDES[@]:-}"; do [[ -n "$p" ]] && printf -- " --include=%s" "$p"; done
  ((VERB)) && printf -- ' -v'
  return 0
}

run_sync() {
  local src="$1" dst="$2"
  shift 2
  local flags
  flags="$(rsync_flags)"
  # shellcheck disable=SC2086
  if [[ "$(auth_mode)" == "password" ]]; then
    SSHPASS="$REMOTE_PASS" sshpass -e rsync $flags "$@" -e "ssh ${SSH_OPTS[*]}" "$src" "$dst"
  else
    rsync $flags "$@" -e "ssh ${SSH_OPTS[*]}" "$src" "$dst"
  fi
}

jesc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

kv() {
  local key="$1" val="$2"
  printf '"%s":"%s"' "$key" "$(jesc "$val")"
}

emit() {
  ((QUIET)) && return 0
  printf '%s\n' "$*"
}

fail() {
  local msg="$1" code="${2:-1}"
  if ((JSON)); then
    printf '{"ok":false,"error":"%s","code":%d}\n' "$(jesc "$msg")" "$code" >&2
  else
    printf 'fedora-transfer: %s\n' "$msg" >&2
  fi
  exit "$code"
}

ok_json() {
  local extra="${1:-}"
  [[ -n "$extra" ]] && extra=",$extra"
  printf '{"ok":true%s}\n' "$extra"
}

# ---- commands ---------------------------------------------------------------

cmd_status() {
  local up
  if ! up="$(run_ssh uptime 2>&1)"; then
    fail "host unreachable or auth failed ($REMOTE_USER@$REMOTE_HOST): $up" 3
  fi
  if ((JSON)); then
    ok_json "$(kv host "$REMOTE_USER@$REMOTE_HOST"),$(kv auth "$(auth_mode)"),$(kv uptime "$(printf '%s' "$up" | sed 's/^ *//')")"
  else
    emit "host: $REMOTE_USER@$REMOTE_HOST  auth: $(auth_mode)"
    emit "$up"
  fi
}

cmd_ls() {
  local dir="${1:-$REMOTE_DIR}"
  if ((JSON)); then
    local out name size mtime type first=1
    out="$(run_ssh "find \"$dir\" -mindepth 1 -maxdepth 1 -printf '%f\t%s\t%TY-%Tm-%Td %TH:%TM\t%y\n'" 2>&1)" ||
      fail "cannot list $dir: $out" 2
    printf '{"ok":true,"dir":"%s","entries":[' "$(jesc "$dir")"
    while IFS=$'\t' read -r name size mtime type; do
      [[ -z "${name:-}" ]] && continue
      ((first)) || printf ','
      first=0
      printf '{"name":"%s","size":%s,"mtime":"%s","type":"%s"}' \
        "$(jesc "$name")" "${size:-0}" "$(jesc "${mtime:-}")" "${type:-f}"
    done <<<"$out"
    printf ']}\n'
    return 0
  fi
  emit "$REMOTE_USER@$REMOTE_HOST:$dir"
  run_ssh "ls -lh --color=always '$dir'" || fail "failed to list $dir" 2
}

cmd_down() {
  local src="${1:-}" dst="${2:-$LOCAL_DIR}"
  [[ -n "$src" ]] || fail "usage: fedora-transfer down <remote_path> [local_dir]" 1
  local out
  if ! out="$(run_sync "$REMOTE_USER@$REMOTE_HOST:$src" "$dst" --stats --no-human-readable 2>&1)"; then
    ((JSON)) && printf '{"ok":false,"error":"download failed"}\n' >&2 || printf '%s\n' "$out" >&2
    exit 4
  fi
  if ((JSON)); then
    ok_json "$(kv direction down),$(kv src "$REMOTE_USER@$REMOTE_HOST:$src"),$(kv dst "$dst"),$(stats_json "$out")"
  else
    emit "downloaded $src -> $dst"
    ((VERB)) && printf '%s\n' "$out"
  fi
}

cmd_up() {
  local src="${1:-}" dst="${2:-$REMOTE_DIR}"
  [[ -n "$src" ]] || fail "usage: fedora-transfer up <local_path> [remote_dir]" 1
  [[ -e "$src" ]] || fail "path not found: $src" 2
  local out
  if ! out="$(run_sync "$src" "$REMOTE_USER@$REMOTE_HOST:$dst" --stats --no-human-readable 2>&1)"; then
    ((JSON)) && printf '{"ok":false,"error":"upload failed"}\n' >&2 || printf '%s\n' "$out" >&2
    exit 4
  fi
  if ((JSON)); then
    ok_json "$(kv direction up),$(kv src "$src"),$(kv dst "$REMOTE_USER@$REMOTE_HOST:$dst"),$(stats_json "$out")"
  else
    emit "uploaded $src -> $dst"
    ((VERB)) && printf '%s\n' "$out"
  fi
}

stats_json() {
  local out="$1" files bytes
  files="$(printf '%s\n' "$out" | sed -n 's/^Number of regular files transferred: *//p' | tr -d ',')"
  bytes="$(printf '%s\n' "$out" | sed -n 's/^Total transferred file size: *//p' | sed 's/ .*//' | tr -d ',')"
  printf '%s,%s' "$(kv files "${files:-0}")" "$(kv bytes "${bytes:-0}")"
}

cmd_diff() {
  local remote="${1:-}" local_dir="${2:-$LOCAL_DIR}"
  [[ -n "$remote" ]] || fail "usage: fedora-transfer diff <remote_dir> [local_dir]" 1
  [[ -d "$local_dir" ]] || fail "local directory not found: $local_dir" 2
  local out
  out="$(run_sync "$REMOTE_USER@$REMOTE_HOST:${remote%/}/" "${local_dir%/}/" --dry-run -i --out-format='%i %n' 2>&1)" ||
    fail "diff failed: $out" 4
  local changes
  changes="$(printf '%s\n' "$out" | grep -E '^[<>ch.][fdLDS]' || true)"
  if ((JSON)); then
    printf '{"ok":true,"remote":"%s","local":"%s","changes":[' "$(jesc "$remote")" "$(jesc "$local_dir")"
    local first=1 flag name
    while read -r flag name; do
      [[ -z "${flag:-}" ]] && continue
      ((first)) || printf ','
      first=0
      printf '{"flag":"%s","name":"%s"}' "$(jesc "$flag")" "$(jesc "$name")"
    done <<<"$changes"
    printf '],"count":%d}\n' "$(printf '%s' "$changes" | grep -c . || true)"
    return 0
  fi
  if [[ -z "$changes" ]]; then
    emit "in sync: $local_dir"
  else
    printf '%s\n' "$changes"
    emit "$(printf '%s' "$changes" | grep -c .) change(s)"
  fi
}

local_names() {
  find "$1" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | LC_ALL=C sort
}

remote_names() {
  run_ssh "find \"$1\" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null" | LC_ALL=C sort
}

cmd_sync() {
  local direction="${1:-}" dir="${2:-$LOCAL_DIR}" remote="${3:-$REMOTE_DIR}"
  case "$direction" in
    up|down) ;;
    *) fail "usage: fedora-transfer sync up|down [local_dir] [remote_dir]" 1 ;;
  esac
  [[ -d "$dir" ]] || fail "local directory not found: $dir" 2

  local list count
  list="/tmp/opencode/fedora-sync.$$.list"
  comm -12 <(local_names "$dir") <(remote_names "$remote") >"$list"
  count=$(wc -l <"$list")
  if ((count == 0)); then
    rm -f "$list"
    fail "no filename exists in both $dir and $REMOTE_HOST:$remote" 2
  fi

  local out
  if [[ "$direction" == up ]]; then
    out="$(run_sync "${dir%/}/" "$REMOTE_USER@$REMOTE_HOST:${remote%/}/" --files-from="$list" -ii --stats --no-human-readable 2>&1)" || {
      rm -f "$list"
      fail "sync up failed" 4
    }
  else
    out="$(run_sync "$REMOTE_USER@$REMOTE_HOST:${remote%/}/" "${dir%/}/" --files-from="$list" -ii --stats --no-human-readable 2>&1)" || {
      rm -f "$list"
      fail "sync down failed" 4
    }
  fi
  rm -f "$list"

  if ((JSON)); then
    ok_json "$(kv direction "$direction"),$(kv local "$dir"),$(kv remote "$remote"),$(kv shared "$count"),$(stats_json "$out")"
  else
    emit "synced $count shared file(s) $direction"
    ((VERB)) && printf '%s\n' "$out"
  fi
}

interactive() {
  command -v whiptail >/dev/null 2>&1 || { usage; return 0; }
  local choice
  choice=$(whiptail --title " Fedora Transfer " --menu "" 16 56 6 \
    "1" "Upload to remote" \
    "2" "Download from remote" \
    "3" "List remote directory" \
    "4" "Show changes vs local" \
    "5" "Connection status" \
    "6" "Quit" 3>&1 1>&2 2>&3) || return 0
  case "$choice" in
    1)
      local src dst
      src=$(whiptail --title "Upload" --inputbox "Local file or directory" 10 58 "$LOCAL_DIR/" 3>&1 1>&2 2>&3) || return 0
      dst=$(whiptail --title "Upload" --inputbox "Remote destination" 10 58 "$REMOTE_DIR" 3>&1 1>&2 2>&3) || return 0
      clear; cmd_up "$src" "$dst" || true
      ;;
    2)
      local src dst
      src=$(whiptail --title "Download" --inputbox "Remote file or directory" 10 58 "$REMOTE_DIR/" 3>&1 1>&2 2>&3) || return 0
      dst=$(whiptail --title "Download" --inputbox "Local destination" 10 58 "$LOCAL_DIR" 3>&1 1>&2 2>&3) || return 0
      clear; cmd_down "$src" "$dst" || true
      ;;
    3)
      local dir
      dir=$(whiptail --title "List Remote" --inputbox "Remote directory" 10 58 "$REMOTE_DIR" 3>&1 1>&2 2>&3) || return 0
      clear; cmd_ls "$dir" || true
      ;;
    4)
      local dir
      dir=$(whiptail --title "Diff" --inputbox "Remote directory" 10 58 "$REMOTE_DIR" 3>&1 1>&2 2>&3) || return 0
      clear; cmd_diff "$dir" "$LOCAL_DIR" || true
      ;;
    5) clear; cmd_status || true ;;
    6) return 0 ;;
  esac
}

cmd_gui() {
  local dir="${1:-$REMOTE_GUI_DIR}"
  if command -v dolphin >/dev/null 2>&1; then
    dolphin "sftp://$REMOTE_USER@$REMOTE_HOST$dir" >/dev/null 2>&1 &
    emit "opened $REMOTE_USER@$REMOTE_HOST:$dir in Dolphin"
  elif command -v code >/dev/null 2>&1; then
    code --remote "ssh-remote+$REMOTE_USER@$REMOTE_HOST" "$dir" >/dev/null 2>&1 &
    emit "opened $REMOTE_USER@$REMOTE_HOST:$dir in VS Code"
  else
    fail "no GUI file manager found (dolphin or code)" 2
  fi
}

usage() {
  cat <<'EOF'
fedora-transfer - rsync file sync with the Fedora box

commands:
  up|upload    <src> [dst]           local -> remote (dst default: remote Downloads)
  down|download <src> [dst]          remote -> local (dst default: cwd)
  sync         up|down [dir] [remote] named files present on both sides only
  diff         <remote_dir> [local]  dry-run, list what a pull would change
  ls           [dir]                 list remote dir
  status                             host + auth check
  gui          [dir]                 open remote dir (default /home/gces)

flags:
  --json       one JSON object per command on stdout, errors as JSON on stderr
  -q --quiet   no decorative output, errors only
  -v --verbose rsync per-file output
  -n --dry-run show what would transfer, change nothing
  --delete     delete files missing at the destination (opt-in)
  --checksum   compare by checksum, not size+mtime
  --exclude PAT, --include PAT  rsync filters, repeatable
  --timeout SEC ssh connect timeout, default 10

exit: 0 ok | 1 usage | 2 path missing | 3 connection or auth | 4 transfer failed
env:  REMOTE_USER REMOTE_HOST REMOTE_DIR REMOTE_GUI_DIR LOCAL_DIR REMOTE_PASS PASS_FILE
EOF
}

# ---- dispatch ---------------------------------------------------------------

ARGS=()
while (($#)); do
  case "$1" in
    --json) JSON=1 ;;
    -q | --quiet) QUIET=1 ;;
    -v | --verbose) VERB=1 ;;
    -n | --dry-run) DRY=1 ;;
    --delete) DEL=1 ;;
    --checksum) CHECKSUM=1 ;;
    --exclude) EXCLUDES+=("${2:-}"); shift ;;
    --exclude=*) EXCLUDES+=("${1#*=}") ;;
    --include) INCLUDES+=("${2:-}"); shift ;;
    --include=*) INCLUDES+=("${1#*=}") ;;
    --timeout) SSH_TIMEOUT="${2:-10}"; shift ;;
    -h | --help | help) usage; exit 0 ;;
    --) shift; ARGS+=("$@"); break ;;
    -*) fail "unknown flag: $1" 1 ;;
    *) ARGS+=("$1") ;;
  esac
  shift
done
set -- "${ARGS[@]:-}"

cmd="${1:-}"
[[ $# -gt 0 ]] && shift
if [[ "$(basename "$0")" == fedora-download* ]]; then
  case "$cmd" in
    up|upload|down|download|sync|diff|ls|gui|status|ping|"") ;;
    *) set -- "$cmd" "$@"; cmd=down ;;
  esac
fi

case "$cmd" in
  up | upload) cmd_up "$@" ;;
  down | download) cmd_down "$@" ;;
  sync) cmd_sync "$@" ;;
  diff) cmd_diff "$@" ;;
  ls) cmd_ls "$@" ;;
  gui) cmd_gui "$@" ;;
  status | ping) cmd_status ;;
  "") [[ -t 0 ]] && { interactive; exit 0; }; usage; exit 1 ;;
  *) fail "unknown command: $cmd (try --help)" 1 ;;
esac
