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

Normally nothing to store: log in to NTU COOL in Safari and keep that tab open;
requests use its session. The first time, turn on 開發 → 允許 Apple Events 執行
JavaScript in Safari, and allow the Automation prompt macOS shows. A Canvas
token in the macOS keychain is optional. Details are in the top-level README,
under [Credentials](../README.md#credentials).

### What runs without asking

When the `ntucool-canvas` skill is invoked, and until your next message, Claude
can use these without a permission prompt:

- the MCP tools that read or preview. What they return includes the course's
  roster, submissions and grades.
- the `che-ntucool` commands that only read: `state`, `quiz list`,
  `assignment groups`, `assignment list` and `announce list`, alone or with
  `--json`; and `quiz build --dry-run …` with any options after it, which checks
  a local file and does not contact NTU COOL.

Everything else asks first: the commands that create or change something,
`enroll` (with `--append-csv` it writes to a local file), the first five above
with any other option, and the two MCP tools that write, `post_grades` and
`post_announcement`. A command that changes something students can see also needs
`COOL_ALLOW_PUBLISH=1` and `--yes`.

This is what the skill allows. If your own Claude Code settings allow more, for
example `Bash(che-ntucool:*)`, that still applies. Do not keep
`COOL_ALLOW_PUBLISH` set in your shell or settings: together with such a rule,
Claude could publish without a prompt.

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
