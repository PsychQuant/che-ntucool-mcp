#!/bin/bash
# Shared by bin/che-ntucool-mcp-wrapper.sh (MCP server) and bin/che-ntucool (CLI):
# make sure ~/bin/$BINARY_NAME exists and matches the plugin's binary_version,
# downloading it from the GitHub release when it does not. The download is
# installed only if it matches the <asset>.sha256 published with it (#2).
# With a binary to run meanwhile, a version that could not be installed is
# tried again at the first start an hour after the last try (#8).
#
# Lives outside bin/ on purpose: every file in a plugin's bin/ is put on the
# Bash tool's PATH, and this is not a command.
#
# Caller sets BINARY_NAME, then sources this file. Sets BINARY and
# INSTALLED_VERSION (empty: not known). Progress goes to stderr only — the
# CLI's stdout is data.

# Called che-ntucool-mcp until December 2026; GitHub redirects the old name.
# Never create a repository with that name: earlier launchers download from it.
REPO="PsychQuant/che-ntucool"
INSTALL_DIR="$HOME/bin"
BINARY="$INSTALL_DIR/$BINARY_NAME"
VERSION_FILE="$INSTALL_DIR/.${BINARY_NAME}.version"
# The last try to install a version: one line, "<version> <epoch seconds>".
# hooks/session-start.sh reads it too.
ATTEMPT_FILE="$INSTALL_DIR/.${BINARY_NAME}.attempt"
RETRY_AFTER=3600   # seconds

# write_state <file> <line>: puts a new file in place of whatever is there (a
# read-only file, a symlink), so that a state file can always be updated.
write_state() { { rm -f "$1" && echo "$2" > "$1"; } 2>/dev/null; }

if [[ -d "$BINARY" ]]; then
    echo "$BINARY_NAME: ERROR — $BINARY is a directory, not a file; remove or rename it" >&2
    exit 1
fi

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

# 0.5.0 and later need macOS 15; 0.4.0 is the last version for older systems.
OS_MAJOR=$(sw_vers -productVersion 2>/dev/null | cut -d. -f1 || true)
if [[ "$OS_MAJOR" =~ ^[0-9]+$ ]] && (( OS_MAJOR < 15 )); then DESIRED_VERSION="0.4.0"; fi

INSTALLED_VERSION=""
[[ -f "$VERSION_FILE" ]] && INSTALLED_VERSION=$(tr -d '[:space:]' < "$VERSION_FILE" 2>/dev/null || true)
# It goes into messages and the runtime JSON: anything else is no version.
[[ "$INSTALLED_VERSION" =~ ^[0-9A-Za-z._+%-]+$ ]] || INSTALLED_VERSION=""

HAVE_BINARY=false
[[ -f "$BINARY" && -x "$BINARY" ]] && HAVE_BINARY=true

REASON=""
if ! $HAVE_BINARY; then
    REASON="binary not installed"
elif [[ -n "$DESIRED_VERSION" && "$INSTALLED_VERSION" != "$DESIRED_VERSION" ]]; then
    REASON="plugin wants v${DESIRED_VERSION}, installed is v${INSTALLED_VERSION:-unknown}"

    # Tried less than an hour ago, or being tried by another start right now:
    # run what is there, without the network. A record of another version, from
    # the future, or not in the form above holds nothing back.
    TRIED_VERSION="" TRIED_AT=""
    [[ -f "$ATTEMPT_FILE" ]] && { read -r TRIED_VERSION TRIED_AT < "$ATTEMPT_FILE"; } 2>/dev/null
    if [[ "$TRIED_VERSION" == "$DESIRED_VERSION" && "$TRIED_AT" =~ ^[1-9][0-9]{0,10}$ ]]; then
        AGE=$(($(date +%s) - TRIED_AT))
        if [[ $AGE -ge 0 && $AGE -lt $RETRY_AFTER ]]; then
            echo "$BINARY_NAME: $REASON — last tried $((AGE / 60)) min ago, using the installed one; next try in $(((RETRY_AFTER - AGE + 59) / 60)) min" >&2
            REASON=""
        fi
    fi
fi

if [[ -n "$REASON" ]]; then
    echo "$BINARY_NAME: $REASON — looking for a release at $REPO..." >&2
    mkdir -p "$INSTALL_DIR"

    # Recorded before the first request, so that a run that is killed half way
    # counts as a try too.
    [[ -n "$DESIRED_VERSION" ]] && write_state "$ATTEMPT_FILE" "$DESIRED_VERSION $(date +%s)"

    # What killed runs left behind (there is no trap, see below): this
    # wrapper's own downloads older than 30 minutes, and the shared
    # <binary>.tmp of versions before #2. No download takes that long (curl
    # gives up after 300 s), and it is less than RETRY_AFTER, so the next try
    # finds them. -H: ~/bin itself may be a symlink.
    find -H "$INSTALL_DIR" -maxdepth 1 -type f \
        \( -name ".${BINARY_NAME}.download.*" -o -name "${BINARY_NAME}.tmp" \) \
        -mmin +30 -exec rm -f {} + 2>/dev/null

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

    RELEASE_VERSION=$(echo "$URL" | sed -nE 's|.*/releases/download/v?([^/]+)/.*|\1|p')

    if [[ -z "$URL" ]]; then
        if $HAVE_BINARY; then
            echo "$BINARY_NAME: WARNING — no download URL found, keeping existing binary" >&2
        else
            echo "$BINARY_NAME: ERROR — no download URL found at $REPO. Install manually: https://github.com/$REPO/releases" >&2
            exit 1
        fi
    elif $HAVE_BINARY && [[ -n "$RELEASE_VERSION" && "$RELEASE_VERSION" == "$INSTALLED_VERSION" ]]; then
        echo "$BINARY_NAME: WARNING — v$DESIRED_VERSION is not available; the latest release, v$RELEASE_VERSION, is already installed" >&2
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
        # its file below; the file of a run that was killed is removed by a
        # later run, above. --no-remote-time: the file's date must be today's
        # for that, whatever ~/.curlrc says.
        FAILURE=""
        if ! TMP_BINARY=$(mktemp "${INSTALL_DIR}/.${BINARY_NAME}.download.XXXXXX" 2>/dev/null) || [[ -z "$TMP_BINARY" ]]; then
            TMP_BINARY=""
            FAILURE="could not create a temporary file in $INSTALL_DIR"
        fi
        if [[ -z "$FAILURE" ]]; then
            curl -fsL --no-remote-time --max-time 300 "$URL" -o "$TMP_BINARY" 2>/dev/null \
                || FAILURE="download failed (curl exit $?)"
        fi
        if [[ -z "$FAILURE" ]]; then
            SHA_RC=0
            SHA_BODY=$(curl -fsL --max-time 30 "${URL}.sha256" 2>/dev/null) || SHA_RC=$?
            EXPECTED_SHA=$(printf '%s\n' "$SHA_BODY" \
                | grep -oE '^[0-9a-fA-F]{64}' | head -1 | tr 'A-F' 'a-f')
            if [[ $SHA_RC -ne 0 ]]; then
                FAILURE="could not fetch the published SHA-256 from ${URL}.sha256 (curl exit $SHA_RC)"
            elif [[ -z "$EXPECTED_SHA" ]]; then
                FAILURE="no SHA-256 in the answer from ${URL}.sha256"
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
            INSTALLED_VERSION="${RELEASE_VERSION:-${DESIRED_VERSION:-unknown}}"
            write_state "$VERSION_FILE" "$INSTALLED_VERSION" \
                && [[ "$INSTALLED_VERSION" == "$DESIRED_VERSION" ]] && rm -f "$ATTEMPT_FILE" 2>/dev/null
            echo "$BINARY_NAME: installed v$INSTALLED_VERSION (SHA-256 verified)" >&2
        elif $HAVE_BINARY; then
            echo "$BINARY_NAME: WARNING — $FAILURE, keeping existing binary" >&2
        else
            echo "$BINARY_NAME: ERROR — $FAILURE. Install manually: https://github.com/$REPO/releases" >&2
            exit 1
        fi
    fi
fi
