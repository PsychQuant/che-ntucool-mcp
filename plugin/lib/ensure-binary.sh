#!/bin/bash
# Shared by bin/che-ntucool-mcp-wrapper.sh (MCP server) and bin/che-ntucool (CLI):
# make sure ~/bin/$BINARY_NAME exists and matches the plugin's binary_version,
# downloading it from the GitHub release when it does not. The download is
# installed only if it matches the <asset>.sha256 published with it (#2).
#
# Lives outside bin/ on purpose: every file in a plugin's bin/ is put on the
# Bash tool's PATH, and this is not a command.
#
# Caller sets BINARY_NAME, then sources this file. Sets BINARY and
# DESIRED_VERSION. Progress goes to stderr only — the CLI's stdout is data.

# REPO stays on the current name: GitHub redirects old → new after a repo
# rename, never new → old, so this works before and after `gh repo rename`.
REPO="PsychQuant/che-ntucool-mcp"
INSTALL_DIR="$HOME/bin"
BINARY="$INSTALL_DIR/$BINARY_NAME"
VERSION_FILE="$INSTALL_DIR/.${BINARY_NAME}.version"

# Locate plugin root via wrapper's own path (more reliable than $CLAUDE_PLUGIN_ROOT
# which isn't guaranteed in MCP spawn env). This file lives at PLUGIN_ROOT/lib/.
PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_JSON="$PLUGIN_ROOT/.claude-plugin/plugin.json"

DESIRED_VERSION=""
if [[ -f "$PLUGIN_JSON" ]]; then
    DESIRED_VERSION=$(grep -oE '"binary_version":[[:space:]]*"[^"]+"' "$PLUGIN_JSON" 2>/dev/null \
        | head -1 | cut -d'"' -f4 || true)
    if [[ -z "$DESIRED_VERSION" ]]; then
        DESIRED_VERSION=$(grep -oE '"version":[[:space:]]*"[^"]+"' "$PLUGIN_JSON" 2>/dev/null \
            | head -1 | cut -d'"' -f4 || true)
    fi
fi

INSTALLED_VERSION=""
[[ -f "$VERSION_FILE" ]] && INSTALLED_VERSION=$(tr -d '[:space:]' < "$VERSION_FILE" 2>/dev/null || true)

NEED_DOWNLOAD=false
REASON=""
if [[ ! -x "$BINARY" ]]; then
    NEED_DOWNLOAD=true
    REASON="binary not installed"
elif [[ -n "$DESIRED_VERSION" ]] && [[ "$INSTALLED_VERSION" != "$DESIRED_VERSION" ]]; then
    NEED_DOWNLOAD=true
    REASON="plugin wants v${DESIRED_VERSION}, installed is v${INSTALLED_VERSION:-unknown}"
fi

if $NEED_DOWNLOAD; then
    echo "$BINARY_NAME: $REASON — downloading from $REPO..." >&2
    mkdir -p "$INSTALL_DIR"

    URL=""
    for API_URL in \
        "${DESIRED_VERSION:+https://api.github.com/repos/$REPO/releases/tags/v$DESIRED_VERSION}" \
        "https://api.github.com/repos/$REPO/releases/latest"
    do
        [[ -z "$API_URL" ]] && continue
        URL=$(curl -sL --max-time 30 "$API_URL" 2>/dev/null \
            | grep '"browser_download_url"' | grep "/$BINARY_NAME\"" | head -1 \
            | sed 's/.*"\(https[^"]*\)".*/\1/')
        [[ -n "$URL" ]] && break
    done

    if [[ -z "$URL" ]]; then
        if [[ -x "$BINARY" ]]; then
            echo "$BINARY_NAME: WARNING — no download URL found, keeping existing binary" >&2
        else
            echo "$BINARY_NAME: ERROR — no download URL found at $REPO. Install manually: https://github.com/$REPO/releases" >&2
            exit 1
        fi
    else
        # scripts/release.sh uploads <asset>.sha256 (the bare hex digest) next to
        # each binary. Nothing is installed unless the download matches it (#2):
        # a missing checksum, a mismatch, or no way to compute one all refuse.
        FAILURE=""
        if ! curl -sL --max-time 300 "$URL" -o "${BINARY}.tmp" 2>/dev/null; then
            FAILURE="download failed"
        else
            EXPECTED_SHA=$(curl -sL --max-time 30 "${URL}.sha256" 2>/dev/null \
                | grep -oE '^[0-9a-fA-F]{64}' | head -1 | tr 'A-F' 'a-f')
            if [[ -z "$EXPECTED_SHA" ]]; then
                FAILURE="no published SHA-256 at ${URL}.sha256"
            elif ! ACTUAL_SHA=$(shasum -a 256 < "${BINARY}.tmp" 2>/dev/null) || [[ -z "$ACTUAL_SHA" ]]; then
                FAILURE="could not compute the SHA-256 of the download (shasum failed)"
            elif [[ "${ACTUAL_SHA%% *}" != "$EXPECTED_SHA" ]]; then
                FAILURE="download does not match its published SHA-256 (expected $EXPECTED_SHA, got ${ACTUAL_SHA%% *})"
            fi
        fi

        if [[ -z "$FAILURE" ]]; then
            chmod +x "${BINARY}.tmp"
            mv "${BINARY}.tmp" "$BINARY"
            ACTUAL_VERSION=$(echo "$URL" | sed -nE 's|.*/releases/download/v?([^/]+)/.*|\1|p')
            echo "${ACTUAL_VERSION:-${DESIRED_VERSION:-unknown}}" > "$VERSION_FILE"
            echo "$BINARY_NAME: installed v${ACTUAL_VERSION:-${DESIRED_VERSION:-latest}} (SHA-256 verified)" >&2
        else
            rm -f "${BINARY}.tmp" 2>/dev/null
            if [[ -x "$BINARY" ]]; then
                echo "$BINARY_NAME: WARNING — $FAILURE, keeping existing binary" >&2
            else
                echo "$BINARY_NAME: ERROR — $FAILURE. Install manually: https://github.com/$REPO/releases" >&2
                exit 1
            fi
        fi
    fi
fi

