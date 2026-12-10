# fedora-transfer

rsync wrapper for the Fedora build box at `gces@100.69.192.67`. Key auth is
used when no password is configured. Every command has a JSON mode for agents.

```bash
fedora-transfer up   <local> [remote_dir]     # local -> remote
fedora-transfer down <remote> [local_dir]     # remote -> local
fedora-transfer diff <remote_dir> [local_dir] # dry-run, what a pull changes
fedora-transfer sync up|down [local] [remote] # shared filenames only
fedora-transfer ls   [dir]                    # list remote
fedora-transfer status                        # host + auth check
fedora-transfer gui [dir]                     # Dolphin or VS Code, default /home/gces
```

`~/.local/bin/fedora-download` is a link to the same script. Called under that
name, a bare path is treated as `down`:

```bash
fedora-download /home/gces/.bin/.s/Blender/Waving.fbx ./assets
```

The destination is the parent directory. `down <remote_dir> /tmp/x` creates
`/tmp/x/<remote_dir_name>`.

## Flags

| Flag | Effect |
| --- | --- |
| `--json` | One JSON object per command on stdout, errors as JSON on stderr |
| `-q, --quiet` | No decoration, errors only |
| `-v, --verbose` | rsync per-file output |
| `-n, --dry-run` | Show what would transfer, change nothing |
| `--delete` | Delete files missing at the destination. Opt-in |
| `--checksum` | Compare by checksum, not size and mtime |
| `--exclude PAT` | rsync filter, repeatable |
| `--include PAT` | rsync filter, repeatable |
| `--timeout SEC` | SSH connect timeout, default 10 |

`gui` opens `sftp://USER@HOST/home/gces` unless a directory is given or
`REMOTE_GUI_DIR` is set. `up` still defaults to the remote `Downloads`.
| `-h, --help` | Usage |

Flags go before or after the command.

## JSON

```bash
fedora-transfer --json status
{"ok":true,"host":"gces@100.69.192.67","auth":"key","uptime":"..."}

fedora-transfer --json down /home/gces/.bin/.s/Blender/Waving.fbx /tmp/a
{"ok":true,"direction":"down","src":"...","dst":"...","files":"1","bytes":"356160"}

fedora-transfer --json ls /home/gces/.bin/.s/Blender/Android\ Mascot
{"ok":true,"dir":"...","entries":[{"name":"Waving.fbx","size":356160,"mtime":"...","type":"f"}]}

fedora-transfer --json diff /remote/dir /local/dir
{"ok":true,"remote":"...","local":"...","changes":[{"flag":">f+++++++++","name":"x.fbx"}],"count":1}
```

Failures:

```json
{"ok":false,"error":"host unreachable or auth failed (...)","code":3}
```

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | ok |
| 1 | usage or unknown flag |
| 2 | path missing |
| 3 | connection or auth |
| 4 | transfer failed |

## Auth

Key auth is used when `$HOME/.config/fedora-transfer/pass` is absent and
`REMOTE_PASS` is unset. Otherwise the password is read from that file or the
environment and passed with `sshpass`. Keep the file at mode 600:

```bash
install -m 600 /dev/null ~/.config/fedora-transfer/pass
```

The host key is accepted on first use (`StrictHostKeyChecking=accept-new`),
so a changed host key still fails the connection.

## Agent recipes

```bash
# plan before pulling a 175M folder
fedora-transfer --json diff "/home/gces/.bin/.s/Blender/Android Mascot" ./Android\ Mascot

# pull without image passes
fedora-transfer --json -q down "/home/gces/.bin/.s/Blender/Android Mascot" . --exclude '*.exr'

# pull one file, parse the size
fedora-transfer --json down "/home/gces/.bin/.s/Blender/Waving.fbx" /tmp
```

`sync` only touches names that exist on both sides. `--delete` is required to
remove anything.
