# fedora-agent

Run an opencode task on the Fedora box (`gces@100.69.192.67`) over ssh and wait for the result in one blocking call.

```
fedora-agent run "<task>" [--dir DIR] [--models A,B,C] [--timeout 45m] [--detach] [--no-sync]
fedora-agent status [id]
fedora-agent wait [id]
fedora-agent logs [id]
fedora-agent fetch [id] [dst]
fedora-agent jobs
```

## How it works

- Uploads `--dir` (default cwd) to `~/agent/jobs/<id>/work` with rsync over ssh (node_modules, .venv, target, dist excluded).
- Installs `~/.local/bin/fedora-agent-job` on the box when its checksum changes, writes `prompt.txt`, `models.txt`, `timeout.txt`, then starts the job detached with `setsid` so an ssh drop or a closed laptop never kills it.
- The job runs `opencode run --format json --auto -m <model>` in the work dir and records `out.<n>.json`, `err.<n>.log`, `attempts.log`, `exit.code`, `DONE`.
- Local side polls `state` over ssh every 3s until `DONE`, rsyncs the job dir to `~/.local/share/fedora-agent/<id>/`, and prints the result.

## Notification

The blocking call is the notification. Short jobs return inline; long ones are backgrounded by the calling harness, which reports back when the process exits with the job's exit code.

## Model fallback

`--models` defaults to `opencode/deepseek-v4.1-flash-free,opencode/mimo-v2.6-flash-free,opencode/nemotron-3.5-lightning-free`.

If an attempt fails with a provider error matching rate/quota/limit/429/402/unavailable/no-route/overload/capacity/timeout, the next model is tried on the **same session** (`--session <sid>`) with a note to continue rather than restart. Every other failure stops immediately. Each model is tried once; when all are spent the job exits `75` and leaves a `NEED_MODEL` marker. The model is per-message in opencode, so session continuity across models is native.

## Limits

- Final message text is truncated to `MAX_OUT` bytes (default 8192) in the terminal report; the full event log is in `out.<n>.json`.
- Changed files are listed from git status when the workspace is a repo, else from files newer than the prompt.
- `--timeout` is the per-attempt opencode timeout passed to GNU `timeout`.
