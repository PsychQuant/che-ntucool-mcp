#!/bin/bash
# Version-aware auto-download wrapper for CheNtucoolMCP.
#
# Design (mirrors che-apple-mail-mcp's wrapper):
# - Reads desired version from plugin.json (plugin's intended binary version)
# - Compares against ~/bin/.CheNtucoolMCP.version sidecar
# - Re-downloads when plugin has been updated but binary is stale; when that
#   fails, runs the binary it has and tries again an hour later
# - Downloads into a per-run temp file in ~/bin, checks it against the
#   published <asset>.sha256, then mv: a partial or bad download never
#   replaces the binary (lib/ensure-binary.sh)
# - Falls back to releases/latest if plugin.json unreadable or pinned tag missing
#
# No credential handling here: the binary reads the keychain token itself
# (CanvasAuth.swift) or falls back to the Safari session; nothing secret
# passes through this wrapper or an env var.

set -u

BINARY_NAME="CheNtucoolMCP"
# shellcheck source=../lib/ensure-binary.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib/ensure-binary.sh"
RUNTIME_FILE="$INSTALL_DIR/.${BINARY_NAME}.runtime.json"

# Write runtime state so session-start hook can detect mid-session staleness.
# The version is that of the binary started below, which is not the one the
# plugin wants when that one could not be installed (#9).
{
    printf '{"pid":%d,"started_at":%d,"version_at_spawn":"%s"}\n' \
        "$$" "$(date +%s)" "${INSTALLED_VERSION:-unknown}" \
        > "${RUNTIME_FILE}.tmp" \
        && mv "${RUNTIME_FILE}.tmp" "$RUNTIME_FILE"
} 2>/dev/null || true

# No keychain token is fine: the server falls back to a logged-in Safari tab on
# cool.ntu.edu.tw (manually issued COOL tokens die after about an hour, #1).
if ! security find-generic-password -s ntu-cool-canvas -a "${NTUCOOL_ACCOUNT:-default}" >/dev/null 2>&1; then
    echo "$BINARY_NAME: no keychain token — requests will use the Safari session (keep a cool.ntu.edu.tw tab logged in)" >&2
fi

exec "$BINARY" "$@"
