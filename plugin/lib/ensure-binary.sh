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
        # a missing or unreachable checksum, a mismatch, or no way to compute
        # one all refuse.
        #
        # Each run downloads into its own mktemp file next to $BINARY (same
        # file system, so the mv is a rename), never a shared name: two
        # wrappers starting together cannot truncate each other's download, and
        # the bytes that are hashed are the bytes that are installed. mktemp
        # also refuses an existing path, so a planted symlink is not followed.
        #
        # No trap: a signal ends the run as it always did. A refusal removes
        # its file below; a run that was killed leaves one, so before creating
        # ours, remove this wrapper's own downloads older than 60 minutes (no
        # download takes that long: curl gives up after 300 s).
        FAILURE=""
        TMP_BINARY=""
        if [[ -d "$BINARY" ]]; then
            FAILURE="$BINARY is a directory, not a file; remove or rename it"
        else
            find "$INSTALL_DIR" -maxdepth 1 -type f -name ".${BINARY_NAME}.download.*" \
                -mmin +60 -exec rm -f {} + 2>/dev/null || true
            if ! TMP_BINARY=$(mktemp "${INSTALL_DIR}/.${BINARY_NAME}.download.XXXXXX" 2>/dev/null) || [[ -z "$TMP_BINARY" ]]; then
                TMP_BINARY=""
                FAILURE="could not create a temporary file in $INSTALL_DIR"
            fi
        fi
        if [[ -z "$FAILURE" ]] && ! curl -sL --max-time 300 "$URL" -o "$TMP_BINARY" 2>/dev/null; then
            FAILURE="download failed"
        fi
        if [[ -z "$FAILURE" ]]; then
            SHA_RC=0
            SHA_BODY=$(curl -sL --max-time 30 "${URL}.sha256" 2>/dev/null) || SHA_RC=$?
            EXPECTED_SHA=$(printf '%s\n' "$SHA_BODY" \
                | grep -oE '^[0-9a-fA-F]{64}' | head -1 | tr 'A-F' 'a-f')
            if [[ $SHA_RC -ne 0 ]]; then
                FAILURE="could not fetch the published SHA-256 from ${URL}.sha256 (request failed or timed out, curl exit $SHA_RC)"
            elif [[ -z "$EXPECTED_SHA" ]]; then
                # curl without -f exits 0 on an HTTP error (404, 429, 5xx), so
                # an answer with no digest in it may be any of these.
                FAILURE="no SHA-256 in the answer from ${URL}.sha256 (not published, or an HTTP error)"
            elif ! ACTUAL_SHA=$(shasum -a 256 < "$TMP_BINARY" 2>/dev/null) || [[ -z "$ACTUAL_SHA" ]]; then
                FAILURE="could not compute the SHA-256 of the download (shasum failed)"
            elif [[ "${ACTUAL_SHA%% *}" != "$EXPECTED_SHA" ]]; then
                FAILURE="download does not match its published SHA-256 (expected $EXPECTED_SHA, got ${ACTUAL_SHA%% *})"
            elif ! chmod 755 "$TMP_BINARY" 2>/dev/null; then
                FAILURE="could not make the verified download executable (chmod failed)"
            elif ! mv -f "$TMP_BINARY" "$BINARY" 2>/dev/null; then
                FAILURE="could not move the verified download into place at $BINARY (mv failed)"
            fi
        fi

        [[ -n "$TMP_BINARY" ]] && rm -f "$TMP_BINARY" 2>/dev/null

        if [[ -z "$FAILURE" ]]; then
            ACTUAL_VERSION=$(echo "$URL" | sed -nE 's|.*/releases/download/v?([^/]+)/.*|\1|p')
            echo "${ACTUAL_VERSION:-${DESIRED_VERSION:-unknown}}" > "$VERSION_FILE"
            echo "$BINARY_NAME: installed v${ACTUAL_VERSION:-${DESIRED_VERSION:-latest}} (SHA-256 verified)" >&2
        else
            if [[ -f "$BINARY" && -x "$BINARY" ]]; then
                echo "$BINARY_NAME: WARNING — $FAILURE, keeping existing binary" >&2
            else
                echo "$BINARY_NAME: ERROR — $FAILURE. Install manually: https://github.com/$REPO/releases" >&2
                exit 1
            fi
        fi
    fi
fi

