#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
if [ "$#" -eq 0 ]; then
  set -- "$HOME/Documents" "$HOME/IdeaProjects" "$HOME/.config/opencode/AGENTS.md" "$HOME/.gemini/GEMINI.md" "$HOME/.codex/AGENTS.md" "$HOME/.agents/skills" "$HOME/.codex/skills" "$HOME/.gemini/skills" "$HOME/.claude/skills"
fi
mkdir -p /tmp/codex
report=$(mktemp /tmp/codex/agent-md.XXXXXXXX)
echo "Inventory saved to $report" >&2
ENTRY_LIMIT=${ENTRY_LIMIT:-1500} node "$root/audit.cjs" "$@" > "$report"
