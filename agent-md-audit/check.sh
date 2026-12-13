#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
mkdir -p /tmp/codex
if [ "$#" -eq 0 ]; then
  roots=()
  for dir in "$HOME"/{Documents,IdeaProjects,Dev,Mcp,Godot,Aurora,tools,finnardley-prompts,Desktop,Downloads} "$HOME"/.{config/opencode,gemini,claude,codex,agents}/{AGENTS.md,GEMINI.md,CLAUDE.md,skills,rules,commands,agents} "$HOME"/.config/opencode/*.md; do
    if [[ -e "$dir" ]]; then roots+=("$dir"); fi
  done
  set -- "${roots[@]}"
fi
report=$(mktemp /tmp/codex/agent-md.XXXXXXXX)
echo "Inventory saved to $report" >&2
ENTRY_LIMIT=${ENTRY_LIMIT:-1500} node "$root/audit.cjs" "$@" > "$report"
