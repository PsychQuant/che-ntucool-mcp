# che-ntucool (plugin)

Claude Code plugin for NTU COOL (Canvas LMS): the `che-ntucool` CLI (on the
Bash tool's PATH via `bin/che-ntucool`) for course building, and the MCP server
for reads plus human-confirmed grade and announcement writes.

## Install

```
claude plugin marketplace add PsychQuant/che-ntucool-mcp
claude plugin install che-ntucool@che-ntucool
```

Both wrappers (`bin/che-ntucool`, `bin/che-ntucool-mcp-wrapper.sh`, sharing
`lib/ensure-binary.sh`) auto-download their binary from
this repo's GitHub Releases on first use, and re-download it when the plugin's
`binary_version` differs from what's installed.
A download is installed only if it matches the `<asset>.sha256` published
with the release; otherwise the existing binary is kept (or, with none, the
wrapper exits 1).

When the wanted version cannot be installed (not released yet, no network, a
download that was refused), the wrapper runs the binary it has and tries again
at the first start an hour or more after the last try. To try at the next
start, delete `~/bin/.CheNtucoolMCP.attempt` (MCP server) or
`~/bin/.che-ntucool.attempt` (CLI). With no binary installed, every start
tries. A session that is already open keeps its MCP server: start a new
session to get the new version.

## Setup

Store a Canvas Personal Access Token in the macOS keychain — see the top-level
[README](../README.md#setup) or `skills/ntucool-canvas/SKILL.md`.

## What's in here

- `bin/` — the auto-download wrapper
- `hooks/` — SessionStart staleness detection (kills a stale running binary so
  Claude Code respawns the updated one; not when the updated one could not be
  installed)
- `commands/` — quick slash commands
- `skills/` — tool usage guide, loaded automatically when relevant

## Binary source

The actual Swift MCP server lives at the repo root — see the top-level
[README](../README.md) for build/development instructions.
