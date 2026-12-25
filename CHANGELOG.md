# Changelog

## [Unreleased]

### Fixed
- `plugin/lib/ensure-binary.sh` (both wrappers) now checks a downloaded binary
  against the `<asset>.sha256` that `scripts/release.sh` publishes next to it,
  before replacing anything. A mismatch, a missing checksum, or a failed
  `shasum` keeps the existing binary, or exits 1 when there is none (#2).
  Test: `make test-plugin` (`scripts/test-ensure-binary.sh`).
- Each run now downloads into its own `mktemp` file next to the binary instead
  of a shared `<binary>.tmp`, so two wrappers starting together no longer make
  each other refuse a good download or install bytes that were not hashed, and
  a symlink at the old path is not followed. A failed `chmod` or `mv` is now a
  refusal (no version recorded, no "verified" message), and so is a binary
  path that is a directory (#2, review of PR #5).
- No signal trap: a signal ends a download as before. The temporary file is
  named `.<binary>.download.XXXXXX`; a refusal removes it. A run that was
  killed leaves it behind, so each run that looks for a release first removes
  that wrapper's own such files older than 30 minutes, and the shared
  `<binary>.tmp` that earlier versions left (#2, #13).
- When the version the plugin wants cannot be installed and there is a binary
  to run, the wrappers no longer look it up and download it again at every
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
  could not be fetched; both with `curl`'s exit code. A binary path that is a
  directory is refused also when the recorded version matches (#13).
- The wrappers replace their state files in `~/bin` instead of writing into
  them, so a read-only one no longer makes every start download again.
  Tests: `make test-plugin` also runs `scripts/test-session-start.sh`.

## [0.3.0] - 2026-09-24

The plugin is now **che-ntucool**: a command-line client alongside the MCP
server, over one shared Canvas library (PsychQuant/che-ntucool-mcp#1).

### Upgrading

The plugin and its marketplace were renamed, so the old install does not update
in place:

```
claude plugin uninstall che-ntucool-mcp@che-ntucool-mcp
claude plugin marketplace remove che-ntucool-mcp
claude plugin marketplace add PsychQuant/che-ntucool-mcp
claude plugin install che-ntucool@che-ntucool
```

The MCP binary keeps its name (`CheNtucoolMCP`) so existing macOS permission
grants stay valid. The GitHub repository keeps its name until it is renamed
separately; the download URL works either way.

### Added
- `che-ntucool` CLI (on the Bash tool's PATH via the plugin's `bin/`):
  `state`, `module add-url|publish`, `quiz list|build|update-question|set`,
  `assignment groups|list|create|set`, `announce list|post|edit`, `enroll`,
  with `--json`. Course settings in `ntucool.json` (`course_id`, week →
  module ids, `timezone`, `expected_user_id`, `quiz_option_sets`).
- Quizzes are built from the course repo's `W<NN>/測驗.md` format;
  `--dry-run` parses and checks every answer against the option set offline.
  Announcements are posted from `announcements/*.md` (title line and
  `## 正文` only).
- Safari session fallback: when the keychain has no token or NTU COOL
  rejects it (manual tokens expire after about an hour), requests ride a
  logged-in Safari tab on cool.ntu.edu.tw. Used by both the CLI and the MCP
  server. The session owner is logged; `expected_user_id` /
  `NTUCOOL_EXPECTED_USER_ID` refuses any other account.
- `com.apple.security.automation.apple-events` entitlement on both binaries.

### Safety
- Everything the CLI creates is unpublished. A student-visible write (body
  publishes, announcement post/edit, or the target is already published)
  prints a preview and needs `COOL_ALLOW_PUBLISH=1` plus `--yes` or an
  interactive `y` — the same contract as the course repo's `cool_build.py`,
  so the repo's publish hook still fires.
- Bearer tokens are only sent to the configured API origin over https:
  absolute URLs from callers or from Canvas `Link` headers pointing
  anywhere else are refused before a request is built.
- Only a credential-rejection 401 switches to Safari; a permission 401
  ("user not authorized") is returned as-is instead of being retried under
  whoever a Safari tab is logged in as.

### Fixed
- Safari tab listing emitted the word "tab" instead of a tab character
  (inside `tell application "Safari"`, `tab` is Safari's tab class), so the
  Safari path could never find a COOL tab. Found in the live acceptance run.

### Verified
- `che-ntucool state` against course 64652 matches `cool_build.py state`
  item for item (17 modules, 47 items, 16 discussions, 13 quizzes, 15
  assignments, 3 files).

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
