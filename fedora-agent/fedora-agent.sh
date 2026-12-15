#!/usr/bin/env bash
# fedora-agent: run an opencode task on the Fedora box, block until it finishes.
# The blocking call is the notification: short jobs return inline, long ones get
# backgrounded by the calling harness, which reports back on exit.
#
#   fedora-agent run "<task>" [--dir DIR] [--models A,B,C] [--timeout 45m]
#                             [--detach] [--no-sync]
#   fedora-agent status [id]      one-line state, newest job by default
#   fedora-agent wait [id]        block until DONE (resumes a lost wait)
#   fedora-agent logs [id]        full opencode event log
#   fedora-agent fetch [id] [dst] pull the job workspace back (default: local store)
#   fedora-agent jobs             recent jobs, newest first
set -uo pipefail

REMOTE_USER="${REMOTE_USER:-gces}"
REMOTE_HOST="${REMOTE_HOST:-100.69.192.67}"
REMOTE_JOBS='agent/jobs'   # relative to the remote home, so scp and rsync agree
LOCAL_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/fedora-agent"
RUNNER_NAME="fedora-agent-job"
MODELS_DEFAULT="opencode/deepseek-v4.1-flash-free,opencode/mimo-v2.6-flash-free,opencode/nemotron-3.5-lightning-free"
EXCLUDES=(node_modules .venv venv __pycache__ target build dist .gradle .next vendor)
SSH_OPTS=(-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10
          -o ServerAliveInterval=30 -o ServerAliveCountMax=3
          -o ControlMaster=auto -o "ControlPath=/tmp/opencode/ssh-cm/%r@%h:%p" -o ControlPersist=30m)
mkdir -p /tmp/opencode/ssh-cm "$LOCAL_ROOT"

rsh() { ssh "${SSH_OPTS[@]}" "$REMOTE_USER@$REMOTE_HOST" "$@"; }
die() { printf 'fedora-agent: %s\n' "$1" >&2; exit "${2:-1}"; }

# ---- remote runner, installed on the box ------------------------------------
runner_src() {
  cat <<'RUNNER'
#!/usr/bin/env bash
# fedora-agent-job: one job on the box. Installed by fedora-agent; do not edit.
#   dispatch <id>  start detached and return
#   run <id>       worker (called by dispatch via setsid)
#   state <id>     key=value state for the local CLI
set -uo pipefail
JOBS="$HOME/agent/jobs"

case "${1:-}" in
  dispatch)
    id="$2"; d="$JOBS/$id"
    [[ -f "$d/prompt.txt" ]] || { echo "no prompt for $id" >&2; exit 2; }
    setsid nohup "$HOME/.local/bin/fedora-agent-job" run "$id" \
      </dev/null >"$d/runner.log" 2>&1 &
    echo dispatched
    ;;
  state)
    id="$2"; d="$JOBS/$id"
    [[ -d "$d" ]] || { echo "missing=1"; exit 0; }
    [[ -f "$d/DONE" ]] && echo "done=1" || echo "done=0"
    echo "exit=$(cat "$d/exit.code" 2>/dev/null || echo none)"
    echo "attempts=$(grep -c '^exit=' "$d/attempts.log" 2>/dev/null || echo 0)"
    echo "model=$(sed -n 's/.*model=\([^ ]*\).*/\1/p' "$d/attempts.log" 2>/dev/null | tail -1)"
    echo "session=$(sed -n 's/^session=//p' "$d/attempts.log" 2>/dev/null | tail -1)"
    echo "last=$(tail -1 "$d/attempts.log" 2>/dev/null)"
    ;;
  run)
    id="$2"; d="$JOBS/$id"; work="$d/work"
    cd "$d" || exit 2
    task="$(cat "$d/prompt.txt")"
    IFS=, read -r -a models <"$d/models.txt"
    limit="$(cat "$d/timeout.txt" 2>/dev/null || echo 45m)"
    sid=""; note=""; n=0
    : >attempts.log
    for m in "${models[@]}"; do
      n=$((n+1))
      [[ -d "$work/.git" ]] && git -C "$work" status --porcelain >"git.before.$n" 2>/dev/null
      args=(--format json --auto -m "$m" --title "job $id")
      [[ -n "$sid" ]] && args+=(--session "$sid")
      text="$task"
      [[ -n "$note" ]] && text="$note Continue from the current state of the working directory; do not redo completed steps. Task: $task"
      printf '%s attempt=%d model=%s sid=%s\n' "$(date +%H:%M:%S)" "$n" "$m" "${sid:-new}" >>attempts.log
      ( cd "$work" && timeout "$limit" opencode run "${args[@]}" "$text" ) \
        >"out.$n.json" 2>"err.$n.log" </dev/null
      code=$?
      sid="$(jq -r '.sessionID // empty' "out.$n.json" 2>/dev/null | head -1)"
      echo "exit=$code" >>attempts.log
      echo "session=$sid" >>attempts.log
      [[ -d "$work/.git" ]] && git -C "$work" status --porcelain >"git.after.$n" 2>/dev/null
      if [[ $code -eq 0 ]]; then echo 0 >exit.code; touch DONE; exit 0; fi
      err="$(jq -r 'select(.type=="error") | ((.error.type // "") + " " + (.error.message // ""))' "out.$n.json" 2>/dev/null | head -1)"
      echo "error=$err" >>attempts.log
      # only a spent/absent provider moves us to the next model; a real bug stops here
      if ! grep -qiE 'rate|quota|limit|429|402|unavailable|no-route|overload|capacity|timeout|timed out' <<<"$err code=$code"; then
        echo "$code" >exit.code; touch DONE; exit "$code"
      fi
      note="The previous model was cut off by a usage limit before finishing."
    done
    echo 75 >exit.code; : >NEED_MODEL; touch DONE; exit 75
    ;;
  *) echo "usage: fedora-agent-job dispatch|run|state <id>" >&2; exit 1 ;;
esac
RUNNER
}

ensure_runner() {
  local tmp want have
  tmp="/tmp/opencode/$RUNNER_NAME.$$"
  runner_src >"$tmp"
  want="$(md5sum "$tmp" | cut -d' ' -f1)"
  have="$(rsh "md5sum ~/.local/bin/$RUNNER_NAME 2>/dev/null | cut -d' ' -f1" 2>/dev/null || true)"
  if [[ "$want" != "$have" ]]; then
    rsh "mkdir -p ~/.local/bin" || die "cannot reach $REMOTE_HOST" 3
    scp -q -o BatchMode=yes "$tmp" "$REMOTE_USER@$REMOTE_HOST:.local/bin/$RUNNER_NAME" ||
      die "failed to install runner on $REMOTE_HOST" 3
    rsh "chmod +x ~/.local/bin/$RUNNER_NAME" || die "chmod failed" 3
  fi
  rm -f "$tmp"
}

# ---- local commands ---------------------------------------------------------

newest_job() { ls -1 "$LOCAL_ROOT" 2>/dev/null | sort | tail -1; }

remote_state() { rsh "~/.local/bin/$RUNNER_NAME state $1" 2>/dev/null; }

poll() {
  local id="$1" limit="${2:-3600}" started=$SECONDS fails=0
  while :; do
    local out
    if out="$(remote_state "$id")"; then
      fails=0
      if grep -q '^done=1' <<<"$out"; then return 0; fi
    else
      fails=$((fails + 1))
      (( fails > 20 )) && die "lost contact with $REMOTE_HOST and gave up waiting" 3
    fi
    (( SECONDS - started > limit )) && die "still running after ${limit}s; fedora-agent wait $id" 4
    sleep 3
  done
}

cmd_run() {
  local task="${1:-}" dir="." models="$MODELS_DEFAULT" limit="45m" detach=0 sync=1
  shift || true
  while (($#)); do
    case "$1" in
      --dir) dir="$2"; shift ;;
      --models) models="$2"; shift ;;
      --timeout) limit="$2"; shift ;;
      --detach) detach=1 ;;
      --no-sync) sync=0 ;;
      *) die "unknown flag for run: $1" 1 ;;
    esac
    shift
  done
  [[ -n "$task" ]] || die "usage: fedora-agent run \"<task>\" [--dir DIR] [--models M1,M2]" 1
  [[ -d "$dir" ]] || die "not a directory: $dir" 2

  local id; id="$(date +%Y%m%d-%H%M%S)-$(printf '%04x' $RANDOM)"
  local ldir="$LOCAL_ROOT/$id" rdir="$REMOTE_JOBS/$id"

  ensure_runner
  rsh "mkdir -p $rdir/work" || die "cannot create job dir on $REMOTE_HOST" 3
  printf '%s' "$task" >"/tmp/opencode/$id.prompt"
  scp -q -o BatchMode=yes "/tmp/opencode/$id.prompt" "$REMOTE_USER@$REMOTE_HOST:$rdir/prompt.txt" ||
    die "failed to send prompt" 3
  rsh "printf '%s' '$models' > $rdir/models.txt; printf '%s' '$limit' > $rdir/timeout.txt" ||
    die "failed to write job config" 3

  local -a xf=(); local e
  for e in "${EXCLUDES[@]}"; do xf+=(--exclude "$e"); done
  if (( sync )); then
    rsync -a --partial --stats --no-human-readable -e "ssh ${SSH_OPTS[*]}" "${xf[@]}" \
      "${dir%/}/" "$REMOTE_USER@$REMOTE_HOST:$rdir/work/" >"/tmp/opencode/$id.rsync" 2>&1 ||
      { tail -3 "/tmp/opencode/$id.rsync" >&2; die "workspace upload failed" 4; }
    printf 'uploaded %s\n' "$(sed -n 's/^Number of regular files transferred: *//p' "/tmp/opencode/$id.rsync" | tr -d ',')"
  fi

  local window=$(( 3600 ))
  [[ "$limit" =~ ^([0-9]+)m$ ]] && window=$(( ${BASH_REMATCH[1]} * 60 * ${#models} ))

  rsh "~/.local/bin/$RUNNER_NAME dispatch $id" >/dev/null || die "dispatch failed" 3
  printf 'job %s dispatched to %s (%s)\n' "$id" "$REMOTE_HOST" "$(date +%H:%M:%S)"
  (( detach )) && { printf 'detached: fedora-agent wait %s\n' "$id"; return 0; }

  poll "$id" "$window"
  mkdir -p "$ldir"
  local state; state="$(remote_state "$id")"
  rsync -a --partial -e "ssh ${SSH_OPTS[*]}" \
    "$REMOTE_USER@$REMOTE_HOST:$rdir/" "$ldir/" 2>/dev/null || true

  local code last_log
  code="$(sed -n 's/^exit=//p' <<<"$state")"
  last_log="$(ls -1 "$ldir"/out.*.json 2>/dev/null | sort -V | tail -1)"
  report "$id" "$code" "$state" "$last_log" "$ldir"
  case "$code" in 0) return 0 ;; 75) return 75 ;; *) return "${code:-1}" ;; esac
}

report() {
  local id="$1" code="$2" state="$3" log="$4" ldir="$5"
  local dur model session attempts text changed
  model="$(sed -n 's/^model=//p' <<<"$state")"
  session="$(sed -n 's/^session=//p' <<<"$state")"
  attempts="$(sed -n 's/^attempts=//p' <<<"$state")"
  text="$(jq -r 'select(.type=="text")|.part.text' "$log" 2>/dev/null | tail -c "${MAX_OUT:-8192}")"
  changed="$(git -C "$ldir/work" status --porcelain 2>/dev/null | grep -v __pycache__ | head -20)"
  [[ -z "$changed" ]] && changed="$(find "$ldir/work" -newer "$ldir/prompt.txt" -type f 2>/dev/null | sed "s|$ldir/work/|  |" | head -20)"

  printf 'job %s  exit %s  attempts %s  model %s\n' "$id" "${code:-?}" "${attempts:-?}" "${model:-?}"
  printf 'session %s\n' "${session:-none}"
  [[ -n "$changed" ]] && { printf 'changed:\n%s\n' "$changed"; } || printf 'changed: nothing\n'
  printf 'local   %s/work\n' "$ldir"
  printf 'log     %s/out.%s.json\n' "$ldir" "${attempts:-1}"
  [[ "$code" == "75" ]] && printf 'NEED_MODEL: every model in the chain is spent; fedora-agent logs %s\n' "$id"
  [[ -n "$text" ]] && { printf -- '--- final message ---\n%s\n' "$text"; }
}

cmd_status() {
  local id="${1:-$(newest_job)}"
  [[ -n "$id" ]] || die "no jobs yet" 2
  printf 'job %s\n' "$id"
  remote_state "$id" | sed 's/^/  /'
}

cmd_wait() {
  local id="${1:-$(newest_job)}"; [[ -n "$id" ]] || die "no jobs yet" 2
  poll "$id" "${2:-3600}"
  local state ldir code
  state="$(remote_state "$id")"; ldir="$LOCAL_ROOT/$id"; mkdir -p "$ldir"
  rsync -a --partial -e "ssh ${SSH_OPTS[*]}" "$REMOTE_USER@$REMOTE_HOST:$REMOTE_JOBS/$id/" "$ldir/" 2>/dev/null || true
  code="$(sed -n 's/^exit=//p' <<<"$state")"
  report "$id" "$code" "$state" "$(ls -1 "$ldir"/out.*.json 2>/dev/null | sort -V | tail -1)" "$ldir"
}

cmd_logs() {
  local id="${1:-$(newest_job)}"; [[ -n "$id" ]] || die "no jobs yet" 2
  rsh "cat $REMOTE_JOBS/$id/attempts.log 2>/dev/null; echo ---; tail -c 20000 $REMOTE_JOBS/$id/err.*.log 2>/dev/null"
}

cmd_fetch() {
  local id="${1:-$(newest_job)}" dst="${2:-}" ; [[ -n "$id" ]] || die "no jobs yet" 2
  dst="${dst:-$LOCAL_ROOT/$id/work}"
  mkdir -p "$dst"
  rsync -a --partial --stats --no-human-readable -e "ssh ${SSH_OPTS[*]}" \
    "$REMOTE_USER@$REMOTE_HOST:$REMOTE_JOBS/$id/work/" "$dst/" >/tmp/opencode/fetch.$$ 2>&1 ||
    { tail -3 /tmp/opencode/fetch.$$ >&2; die "fetch failed" 4; }
  printf 'fetched %s -> %s\n' "$id" "$dst"
}

cmd_jobs() {
  local id
  for id in $(ls -1 "$LOCAL_ROOT" 2>/dev/null | sort -r | head -10); do
    printf '%s  %s\n' "$id" "$(remote_state "$id" | tr '\n' ' ')"
  done
  [[ -z "$(ls -1 "$LOCAL_ROOT" 2>/dev/null)" ]] && printf 'no jobs yet\n'
}

usage() {
  cat <<'EOF'
fedora-agent - run an opencode task on the Fedora box and wait for the result

  run "<task>" [--dir DIR] [--models A,B,C] [--timeout 45m] [--detach] [--no-sync]
  status [id]        one-line state (newest job by default)
  wait [id]          block until DONE
  logs [id]          attempt log and stderr from the box
  fetch [id] [dst]   pull the job workspace back
  jobs               recent jobs

exit: 0 ok | 1 usage | 2 path missing | 3 connection | 4 transfer/wait | 75 every model spent
env:  REMOTE_USER REMOTE_HOST MAX_OUT
EOF
}

cmd="${1:-}"; shift || true
case "$cmd" in
  run) cmd_run "$@" ;;
  status) cmd_status "$@" ;;
  wait) cmd_wait "$@" ;;
  logs) cmd_logs "$@" ;;
  fetch) cmd_fetch "$@" ;;
  jobs) cmd_jobs "$@" ;;
  ""|-h|--help|help) usage ;;
  *) die "unknown command: $cmd (try --help)" 1 ;;
esac
