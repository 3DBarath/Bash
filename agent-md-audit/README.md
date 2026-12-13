# Agent Markdown audit

Run `node audit.cjs . > /tmp/codex/audit.json` from this directory or pass one or more project paths. Use Node 18+ with gpt-tokenizer 3.4.0 installed locally or in the Bun cache. Run `node test.cjs` for fixture checks.

Set `ENTRY_LIMIT=1500` to exit 2 if an individual entry exceeds the budget. Inventory includes conventional agent files, skills, docs, references and remaining Markdown files under other (including .mdc and .markdown). Symlinks and common generated directories are skipped. JSON lists absolute paths, o200k_base counts, SHA-256 and exact duplicates. Keep reports private.

Inventory totals measure file contents. Agent discovery, configured globs, model tokenization and caching determine actual prompt costs. Review duplicates in context before editing. Keep mandatory rules in entry files and link task-specific details with explicit read triggers.

Run `./check.sh` to scan project roots, Desktop, Downloads, global instructions, commands, rules and skill directories (see check.sh for the list). Pass paths to narrow the check. The wrapper writes a private report under `/tmp/codex/` and defaults to a 1,500-token entry limit. Override with `ENTRY_LIMIT`. Existing large projects can trigger exit 2. No files are rewritten.

## Compress entry files

Preview from this directory with `./compress.sh --move='Quick Start' --move='Commands' /path/to/AGENTS.md /path/to/CLAUDE.md`. Add `--apply` after review. Use exact level-two titles without hashes, or pass level-three headings such as `--move='### Data Flow'` in a separate invocation. All matching headings are selected. Review mandatory instructions and links before moving sections.

This reduces initial reads by moving intact sections to a sibling like `AGENTS.reference.md` and leaving read triggers. Total text grows slightly. The tool checks reconstruction before writing, skips entries without savings, saves originals under /tmp/codex and refuses to overwrite existing references. Each file is handled independently. Review the diff before committing both files. Restore by copying the printed backup over its source and removing the generated reference. Use version control for long-term recovery.

Use conventional fenced Markdown only. Complex HTML, embedded templates and YAML are outside the parser's scope. Avoid files auto-loaded by wildcard alongside their references.
