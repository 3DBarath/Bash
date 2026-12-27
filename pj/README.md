# pj (Project Jumper)

Frictionless fuzzy project navigator with MRU (Most Recently Used) tracking, terminal integration, and a Spotlight/Raycast-style floating launcher.

## Features

- **MRU Recency**: Selected and added projects automatically bump to the top. The most recently accessed project is always highlighted first.
- **Clean Display**: Strips redundant `$HOME/` prefixes; displays project names with dimmed relative paths.
- **Full Shell Support**: Native Fish and Bash wrappers delegate to a single source-of-truth Bash script.
- **Floating Spotlight Launcher**: Lightweight borderless popup window powered by Alacritty and `fzf` without running a heavy daemon.
- **Directory Preview**: Press `?` in fuzzy search to preview files inside the highlighted project directory.

## CLI Usage

```bash
# Fuzzy jump to a project (recent projects)
pj

# Browse a workspace (root + immediate visible directories + nested saved paths)
pj godot
pj idea
pj web

# Save current directory to project list
pj this

# Save a remote host with a display name (opens with ssh -A)
pj ssh Fedora gces@100.69.192.67

# Open a saved remote host
pj connect gces@100.69.192.67

# Interactively remove a project from the list
pj rm

# Remove current directory from the list
pj rm this

# Print raw saved project paths
pj list
```

## System Integration Architecture

### 1. Single Core Script
All business logic, sorting, formatting, and `fzf` configuration live in:
```
Documents/Bash/pj/pj.sh -> ~/.local/bin/pj-cli
```

### 2. Shell Wrappers (for in-process `cd`)
Because a child process cannot change its parent shell's working directory, thin shell wrappers handle the `cd`:

- **Fish** (`~/.config/fish/functions/pj.fish`):
  ```fish
  function pj --description 'Fuzzy jump to a project'
      switch "$argv[1]"
          case this rm list help -h --help
              pj-cli $argv
          case '*'
              set -l target (pj-cli $argv)
              and test -n "$target"
              and test -d "$target"
              and cd "$target"
      end
  end
  ```

- **Bash** (`~/.bashrc`):
  ```bash
  pj() {
    case "${1:-}" in
      this|ssh|connect|rm|list|help|-h|--help)
        pj-cli "$@"
        ;;
      *)
        local target
        target=$(pj-cli "$@") && [[ -n "$target" && -d "$target" ]] && cd "$target"
        ;;
    esac
  }
  ```

### 3. Floating GUI Launcher (`pj-gui`)
- **Script**: `Documents/Bash/pj/pj-gui.sh` -> `~/.local/bin/pj-gui`
- **Config**: `Documents/Bash/pj/popup.toml` (borderless Alacritty floating profile)
- **Desktop Entry**: `~/.local/share/applications/pj.desktop`
- **Keybinding**: Bind `pj.desktop` to a global shortcut (e.g., `Meta+P`) in KDE System Settings.

In the popup picker, hold Alt with a key to switch views or start a tool in the selected project:

| Key | Action |
| --- | --- |
| `Alt+1` | Switch to Godot workspace |
| `Alt+2` | Switch to IdeaProjects workspace |
| `Alt+3` | Switch to Web workspace |
| `Alt+0` | Switch to Recent projects |
| `Enter` | Open a plain Alacritty window |
| `Alt+A` | Start `agy` in Alacritty (remote host: `ssh -A`) |
| `Alt+O` | Start `opencode` in Alacritty |
| `Alt+D`, `Alt+E` | Open the folder in Dolphin. For a remote host: `fedora-transfer gui` |

Workspace views show the workspace root, its immediate visible directories, and any nested saved paths. Browsing a workspace does not save entries; run `pj this` to save a directory.

Plain `a`, `o`, `d`, and `e` stay available for filtering the list.

### 3.1 SSH hosts

`pj ssh Fedora user@host` saves a remote host with the name `Fedora`. Use one argument to save a host without a name. The popup shows the name, and the dimmed text shows `user@host`.

Select the host in the popup to open `ssh -A` in a new Alacritty window.
`Alt+D` or `Alt+E` on a host runs `fedora-transfer gui` with that host, which opens Dolphin
at `sftp://USER@HOST/home/USER/Downloads`.

Before the connect, `pj` checks tailscale:
- If `tailscaled` is inactive, `pj` runs `sudo systemctl start tailscaled`.
- If the backend state is not `Running`, `pj` runs `sudo tailscale up`. The sudo prompt appears in the same window.
- Then `pj` waits until TCP port 22 on the host answers, and runs `ssh -A` with `ConnectTimeout=15`.

The password is not in the script. Put it in `pj/.env` (ignored by git):
```bash
cp pj/.env.example pj/.env
# set PJ_SSH_PASSWORD in pj/.env
```
`pj` reads this file and sends the password through `sshpass -e`, so it does not show in `ps`.

### 4. Storage Location
Project paths are saved to standard XDG data directory:
```
~/.local/share/pj/projects
```
Remote hosts are saved in the same file with the `ssh:` prefix.
