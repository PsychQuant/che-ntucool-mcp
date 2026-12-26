# Changelog

## [Unreleased]

## [0.5.0] - 2026-12-26

### Added

- MCP 2026-07-28, next to the older versions.

### Changed

- **macOS 15 is required**, because swift-sdk 1.0 needs it. 0.4.0 is the last version for macOS 13 and 14.
- An idle server no longer wakes up. It used to look for input every 10 ms, once for each open client session.
- swift-sdk 1.x through [che-mcp-kit-swift](https://github.com/PsychQuant/che-mcp-kit-swift), and Swift 6 language mode. Building needs Swift 6.2.3.
- The confirmation before a write works with MCP 2026-07-28 as well, where the client asks the user and sends the call again. One answer allows one write.

## [0.4.0] - 2026-12-26

**Please update before you change a quiz question.** In 0.3.0,
`che-ntucool quiz update-question` could replace another question than the one
you named, for example when the quiz had been reordered on COOL or had a text
block in front. It also gave that question the name of the one you named, and it
set the question to 0.2 points unless `--points-each` was given. If you used it,
open that quiz on COOL and check that no question is missing, that no two
questions have the same name (`第 N 題`), and that the points are right. The MCP
server and Claude Desktop have no quiz commands and are not affected.

**Writing has not been tried against the real NTU COOL**, neither with these
fixes nor with the other commands and tools that write. The tests use stand-ins.
Use each one first in a course without students, and look at the result in COOL.
The list "Not yet tried against the real NTU COOL" of
[0.3.0](https://github.com/PsychQuant/che-ntucool/releases/tag/v0.3.0) still
holds, except that `module publish`, `quiz update-question` and `assignment set`
have automated tests now.

The plugin version that goes with these binaries is also **0.4.0**.

### Upgrading

**From plugin 0.3.x.**

```
claude plugin marketplace update che-ntucool
claude plugin update che-ntucool@che-ntucool
```

If `claude plugin list` shows `che-ntucool@che-ntucool-mcp`, write
`che-ntucool-mcp` for the marketplace in both lines. Then start a new Claude Code
session. The CLI and the MCP server each download their new binary the first time
they start. When that fails, the old one keeps running, so before you change a
quiz, let Claude Code run `che-ntucool --version`. It has to print `0.4.0`; 0.3.0
does not know the option. If it does not, do not use `quiz update-question` yet:
the plugin tries again an hour later, or at the next start after you delete
`~/bin/.che-ntucool.attempt`.

**From 0.2.x**, follow "Upgrading" of
[0.3.0](https://github.com/PsychQuant/che-ntucool/releases/tag/v0.3.0).

**Claude Desktop.** Install `che-ntucool-mcp-0.4.0.mcpb` from this release.

**The GitHub repository is now `PsychQuant/che-ntucool`** (it was
`che-ntucool-mcp`). GitHub redirects the old addresses, so a marketplace that was
added under the old name keeps working. Only links to a single issue are not
redirected.

### Added

- `che-ntucool --version` and `CheNtucoolMCP --version` print the version and
  exit. Both, and the version the MCP server tells its client, come from one
  place, and the release script stops when a built binary reports another
  version than the one being released (#18).

### Changed

- The release script takes the paths of the build machine out of both binaries
  before it signs them, and stops when one is left, when a binary needs another
  macOS than 13.0, or when it needs a library from outside macOS. The binaries of
  0.3.0 hold such paths.
- **The plugin's skill lets fewer commands run without asking.** It allowed
  every `che-ntucool` command, including those that write to a course or, with
  `enroll --append-csv`, to a local file. Now only these run without a prompt:
  `state`, `quiz list`, `assignment groups`, `assignment list` and
  `announce list`, alone or with `--json`, and `quiz build --dry-run …` with
  `--dry-run` first (#24).

### Fixed

- **`quiz update-question` could overwrite another question**, for example when
  the quiz had been reordered on COOL. It took the first question that had either the number
  as its position or `第 N 題` as its name. Now it goes by the name, and stops,
  writing nothing, when another question is at that position, when two questions
  have the name, or when only the position matches. The name of a question
  has to start with `第 N 題` (#27).
- **`quiz update-question` set the question to 0.2 points** unless
  `--points-each` was given. Now it keeps the points the question has, and stops
  when COOL does not say what they are (#28).
- `quiz update-question` says which question it replaces, how its old text
  starts, and whether the points change; for a published quiz it shows the old
  and the new text in full (#27, #28).
- **The plugin's skill and `/ntucool-courses` listed MCP tools under names an
  installed plugin does not have** (`mcp__ntucool__…`), so those entries
  allowed nothing. They now use the real names
  (`mcp__plugin_che-ntucool_ntucool__…`): from when the skill is invoked until
  your next message, the tools that read or preview no longer ask, including
  those that return the roster, submissions and grades. `post_grades` and
  `post_announcement` were on the skill's list and are not any more; their
  permission prompts are unchanged (#20).
- The plugin's README said a Canvas token has to be stored first, and linked to
  a section that does not exist (#20).

### Tests

- The functions behind `module publish`, `quiz update-question` and
  `assignment set`, which had no automated test in 0.3.0, have them now: what
  is sent, when a confirmation is needed, and that nothing is sent when it is
  refused (#19). How the command-line options reach them is still not tested,
  and there is no record of a run of these three against the real NTU COOL.

## [0.3.0] - 2026-12-25

The plugin is now **che-ntucool**: a command-line client alongside the MCP
server, over one shared Canvas library (PsychQuant/che-ntucool#1).

This release publishes the binaries. Plugin version 0.3.0 has been in the
marketplace since 2026-10-18, but without them: its `che-ntucool` command could
not be installed, and its MCP server was still the one from 0.2.2. The plugin
version that goes with these binaries is **0.3.1**.

Most commands, and the MCP server of this version, have not been run against
the real NTU COOL yet: of the 15 CLI commands, only `state` and `enroll` have.
See "Not yet tried against the real NTU COOL" below before using the others on
a live course.

### Upgrading

**From 0.2.x.** The plugin and its marketplace were renamed, so the old plugin
does not update in place. Remove the old one first, then install the new one:

```
claude plugin uninstall che-ntucool-mcp@che-ntucool-mcp
claude plugin marketplace remove che-ntucool-mcp
claude plugin marketplace add PsychQuant/che-ntucool
claude plugin install che-ntucool@che-ntucool
```

**From plugin 0.3.0.**

```
claude plugin marketplace update che-ntucool
claude plugin update che-ntucool@che-ntucool
```

If `claude plugin list` shows `che-ntucool@che-ntucool-mcp`, the marketplace is
still registered under its old name on your machine. Use that name instead:

```
claude plugin marketplace update che-ntucool-mcp
claude plugin update che-ntucool@che-ntucool-mcp
```

Plugin 0.3.0 downloads these binaries by itself the next time it starts them.
If it was installed on or before 2026-12-25, it may do so without checking them
against the published SHA-256. Version 0.3.1 checks every download, but not a
binary that is already there. To have these downloaded again and checked,
delete `~/bin/CheNtucoolMCP` and `~/bin/che-ntucool` after updating.

In both cases, start a new Claude Code session afterwards. The MCP server and
the CLI each download their binary the first time they start, unless plugin
0.3.0 already did.

**Claude Desktop.** Install `che-ntucool-mcp-0.3.0.mcpb` from this release. It
has the MCP server only.

Without a usable token, requests go through Safari. For that, turn on 開發 →
允許 Apple Events 執行 JavaScript in Safari once; macOS asks for Automation
permission on first use.

After an upgrade from 0.2.x the MCP tools have a new prefix,
`mcp__plugin_che-ntucool_ntucool__` instead of
`mcp__plugin_che-ntucool-mcp_ntucool__`; change permission rules that name the
old one.

The MCP binary keeps its name (`CheNtucoolMCP`), and so does the GitHub
repository for now (it was renamed after 0.3.0, see 0.4.0).

### Not yet tried against the real NTU COOL

These have been run against a real course, on the maintainer's Mac, through a
logged-in Safari tab, with a local build: `che-ntucool state` and
`che-ntucool enroll`. Both only read. `quiz build --dry-run` has read two real
quiz files; it does not connect.

For the following there is no record of a run against the real site:

- Everything in the CLI that writes: `module add-url`, `module publish`,
  `quiz build` without `--dry-run`, `quiz update-question`, `quiz set`,
  `assignment create`, `assignment set`, `announce post`, `announce edit`.
  Three of these, `module publish`, `quiz update-question` and
  `assignment set`, have no automated test either.
- These reads: `quiz list`, `assignment groups`, `assignment list`,
  `announce list`.
- The MCP server of this version, both with a token and through Safari,
  including posting grades and announcements.
- The desktop bundle (`.mcpb`) in Claude Desktop.
- The CLI with a keychain token, and the switch to Safari when NTU COOL rejects
  the token.
- Refusing another account in Safari with `expected_user_id` or
  `NTUCOOL_EXPECTED_USER_ID`. Automated tests cover the check, but not reading
  the environment variable. Requests made with a token are not checked.
- The signed binaries of this release. The runs above used a local build.

When you use one of these for the first time, do it in a course without
students, and look at the result in NTU COOL. Announcements have no hidden
mode: `announce post` and the MCP tool `post_announcement` notify the whole
class at once, and that cannot be taken back.

The tool's messages say that manually issued tokens expire after about an hour.
In September 2026 one did, another stopped working within three hours, and one
was still in use a week after it was made. We do not know the rule (#4).

### Added
- `che-ntucool` CLI (on the Bash tool's PATH via the plugin's `bin/`):
  `state`, `module add-url|publish`, `quiz list|build|update-question|set`,
  `assignment groups|list|create|set`, `announce list|post|edit`, `enroll`,
  with `--json`. Course settings in `ntucool.json` (`course_id`, week →
  module ids, `timezone`, `expected_user_id`, `quiz_option_sets`).
- Quizzes are built from a markdown file (`W<NN>/測驗.md` in the maintainer's
  own course repository, which is not public); `--dry-run` parses it and checks
  every answer against the option set offline.
  Announcements are posted from `announcements/*.md` (title line and
  `## 正文` only).
- Safari session fallback: when the keychain has no token, NTU COOL rejects it,
  or macOS would have to ask before releasing it to a program without a
  terminal, requests ride a logged-in Safari tab on cool.ntu.edu.tw. Used by
  both the CLI and the MCP server. The session owner is logged;
  `expected_user_id` / `NTUCOOL_EXPECTED_USER_ID` refuses any other account in
  Safari. The desktop bundle's description and privacy text describe it too.
- The MCP server no longer shows the keychain permission dialog. A token it may
  not read without that dialog is not used; it goes to Safari instead.
- `com.apple.security.automation.apple-events` entitlement on both binaries.

### Safety
- Everything the CLI creates, except announcements, starts unpublished. A
  student-visible write (body publishes, announcement post/edit, or the target
  is already published) prints a preview and needs `COOL_ALLOW_PUBLISH=1` plus
  `--yes` or an interactive `y`.
- Bearer tokens are only sent to the configured API origin over https:
  absolute URLs from callers or from Canvas `Link` headers pointing
  anywhere else are refused before a request is built. (Setting
  `NTUCOOL_API_BASE`, which is for testing, to an http address sends them
  there.)
- Only a credential-rejection 401 switches to Safari; a permission 401
  ("user not authorized") is returned as-is instead of being retried under
  whoever a Safari tab is logged in as.

### Fixed
- Safari tab listing emitted the word "tab" instead of a tab character
  (inside `tell application "Safari"`, `tab` is Safari's tab class), so the
  Safari path could never find a COOL tab. Found in the live acceptance run.

The rest are in the plugin: its launchers (the scripts that download and start
the binaries) and its SessionStart hook. They come with plugin 0.3.1, not with
the binaries:

- A downloaded binary is checked against the `<asset>.sha256` published next to
  it before anything is replaced. A mismatch, a missing checksum, or a failed
  `shasum` keeps the existing binary, or exits 1 when there is none (#2).
- Each run downloads into its own temporary file next to the binary instead of
  a shared `<binary>.tmp`, so two launchers starting together no longer spoil
  each other's download, and a symlink at the old path is not followed. A
  failed `chmod` or `mv` is a refusal, and so is a binary path that is a
  directory (#2).
- A refused download removes its temporary file. A run that was killed leaves
  it behind (`.<binary>.download.XXXXXX`), so each run that looks for a release
  first removes what is older than 30 minutes: that launcher's own such files,
  and the shared `<binary>.tmp` of earlier versions (#2, #13).
- When the version the plugin wants cannot be installed and there is a binary
  to run, the launchers no longer look it up and download it again at every
  start. The try is recorded in `~/bin/.<binary>.attempt`; until an hour later
  the binary that is there runs without any network request, then the first
  start tries again, so a version released meanwhile is installed. Another
  version in `plugin.json`, or no binary at all, is tried at once. If the
  latest release is what is already installed, it is not downloaded again
  (#8).
- `~/bin/.CheNtucoolMCP.runtime.json` names the version that runs, not the one
  the plugin wants. The SessionStart hook, which looks at the server started
  last, stops it only when starting it again would run another binary, and
  leaves it alone when the wanted version was tried, or is being tried, and is
  not installed (#9).
- An HTTP error during the download is reported as a failed download, not as a
  checksum that does not match, and one for the `.sha256` as a checksum that
  could not be fetched; both with `curl`'s exit code (#13).
- The launchers replace their state files in `~/bin` instead of writing into
  them, so a read-only one no longer makes every start download again (#8).

### Verified
- `che-ntucool state` against a live course matches the output of the script the
  maintainer used before it, item for item (17 modules, 47 items, 16
  discussions, 13 quizzes, 15 assignments, 3 files). Run in September 2026 with
  a local build.
- The launchers: `make test-plugin`, against a stand-in for GitHub.

## [0.2.2] - 2026-08-19

### Fixed
- The keychain account name was documented as `<login-id>`, with a note saying it
  could be any label. It cannot: the wrapper and the server both look up
  `${NTUCOOL_ACCOUNT:-default}`, so a token stored under a login-id is simply not
  found. Anyone following the setup instructions literally ended up with a token
  the server could not read. Now documented as `default`, with the override
  described as a lookup key rather than a label.

- Every example passed the token as `-w <token>`, which places it in the process
  argument list for the lifetime of the command — readable by any local process
  via `ps`, whether or not it was ever echoed. Omitting the value makes `security`
  prompt for it instead. Corrected in the README, the `ntucool-canvas` skill, the
  wrapper's stderr hint, the server's `instructions` string, and the token-missing
  error message.

  The last two matter beyond documentation: they are compiled into the binary, so
  until this release the shipped server told users — and told the model, through
  `instructions` — to run the leaking form.

## [0.2.1] - 2026-08-19

### Fixed
- Setup instructions pointed at a token path that dead-ends as written. The Canvas
  control lives under 帳戶 → 設定 → **已核准的整合** → 新訪問令牌, and NTU COOL's
  custom theme hides that entire block:

  ```css
  .approved_integration_headers, .approved_integration_content { display: none; }
  ```

  So a reader following the documented path looks for a button inside a section
  they cannot see, and concludes the feature is unavailable.

  Corrected in all four places that carried the old path: the README setup step,
  the server's own `instructions` string (delivered to the client — the model was
  reading the wrong path too, and would have relayed it), the `ntucool-canvas`
  skill, and the wrapper's token-missing stderr hint.

  The hide is cosmetic, not Canvas's `limit_personal_access_tokens` account
  setting — `.add_access_token_link` is still rendered into the page, so tokens
  remain obtainable. Verified against a live NTU COOL session 2026-08-19.

## [0.2.0] - 2026-08-19

### Added — write operations, human-confirmed (Foresay protocol)
- `preview_grade_change` / `post_grades` — set grades on an assignment
- `preview_announcement` / `post_announcement` — publish a course announcement

Both follow the [Foresay](https://github.com/kiki830621/foresay) confirmation
protocol. Foresay's `operation` rule is that an irreversible operation always
takes the confirm branch, and these are irreversible in its sense — students are
notified and a notification cannot be un-sent — so there is no scope threshold
below which the gate is skipped.

The gate has two independent layers, because they catch different failures:

- **Elicitation** (`elicitation/create`) puts the confirmation in front of the
  user through the client's own dialog. The model cannot skip it or answer it,
  because the answer does not pass through the model. This is what Foresay's own
  case study called its biggest gap — *"Foresay is a protocol, not a runtime"* —
  and it closes it, because this project controls the server rather than only
  the skill layer.
- **Payload-bound token.** A preview mints a single-use, 10-minute token bound
  to the exact payload it rendered; the write refuses any payload whose hash
  differs. This catches what the dialog structurally cannot: the human approved
  `[85, 92, 78]` and `[85, 92, 87]` reached the API. A mismatch burns the token,
  so the correction must be re-previewed rather than riding in on the old
  approval.

Fail-closed in every direction — no elicitation support, decline, cancel, or
transport error all refuse the write.

Reversibility is read from the assignment rather than assumed: an assignment on
a **manual** posting policy genuinely is recoverable (grades stay hidden until
posted), and the confirmation says so instead of crying wolf. An unreadable
posting policy is treated as automatic — unknown fails toward the more cautious
warning.

### Fixed
- `Server` now runs with `Configuration.strict`. The SDK's
  `validateClientCapability` is a **no-op unless strict mode is on**, and the
  default is off — so the elicitation capability check that this feature's
  safety was assumed to rest on was not actually running. Caught by reading the
  SDK rather than trusting the assumption.
- The elicitation capability is additionally checked *directly* by this server
  (captured at the initialize handshake) rather than relying only on the SDK's
  strict-mode path, so the safety property does not hinge on a global config
  flag that could later be flipped for an unrelated reason.
- `NTUCOOL_API_BASE` now overrides the Canvas base URL. `CanvasAPIClient`
  documented this as configurable "for testing", but the server hardcoded it,
  making the claim untrue and the write gate unverifiable offline.

### Verification
The gate was exercised end-to-end against a stub Canvas server: a valid token
was minted by a preview, the write was attempted from a client that declared no
elicitation support, the write was **refused rather than hung**, and the stub
recorded **zero** write requests. 16 unit tests cover replay, expiry, payload
drift, cross-payload-type redemption, and delimiter-collision resistance.

## [0.1.0] - 2026-08-19

### Added
- Initial release
- `list_courses`, `list_assignments`, `list_announcements`, `list_submissions`, `list_files`, `list_enrollments` tools
- Keychain-backed Canvas Personal Access Token storage (service `ntu-cool-canvas`)
- Read-only scope — write operations (grades, announcements) deliberately deferred

### Distribution
- Developer ID signing + notarization pipeline (`scripts/sign-and-notarize.sh`, `Sources/CheNtucoolMCP/Entitlements.plist`), reusing the shared `che-mcps-notary` keychain profile
- `scripts/release.sh` + `make release-signed` — universal (arm64+x86_64) binary build, sign, notarize, package `.mcpb`, tag, GitHub Release
- `scripts/build-mcpb.sh` / `scripts/package-mcpb.sh` — unsigned dev-build convenience path
- Not functionally required (this server makes only outbound HTTPS calls, no TCC-gated APIs) — applied for Gatekeeper cleanliness and family consistency
- Self-hosted Claude Code plugin at `plugin/` (`.claude-plugin/marketplace.json` at repo root), same pattern as `che-apple-mail-mcp`: version-aware auto-download wrapper, SessionStart staleness-detection hook, `ntucool-canvas` skill, `/ntucool-courses` command
