#!/bin/bash
# Tests for plugin/hooks/session-start.sh: a running MCP server is stopped only
# when starting it again would run another binary (#9).
#
# The state files in ~/bin are written by the real MCP wrapper, in a temporary
# HOME and with a fake `curl` that has no network, so the two scripts are tested
# against each other. The server is a `sleep` under the server's name.
#
# Run: bash scripts/test-session-start.sh   (needs jq, as the hook does)
set -u

command -v jq >/dev/null 2>&1 || { echo "jq is needed: without it the hook does nothing"; exit 1; }

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
SERVER=""
trap '[[ -n "$SERVER" ]] && kill "$SERVER" 2>/dev/null; rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "ok   - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }

mkdir -p "$WORK/plugin" "$WORK/tools"
cp -R "$REPO_ROOT/plugin/.claude-plugin" "$REPO_ROOT/plugin/bin" "$REPO_ROOT/plugin/lib" \
    "$REPO_ROOT/plugin/hooks" "$WORK/plugin/"
WANTED=$(jq -r .binary_version "$WORK/plugin/.claude-plugin/plugin.json")
printf '#!/bin/sh\nexit 6\n' > "$WORK/tools/curl"
printf '#!/bin/sh\nexit 44\n' > "$WORK/tools/security"
chmod +x "$WORK/tools/curl" "$WORK/tools/security"

# start_server <installed version>: a fresh HOME with that version installed,
# started once by the real wrapper, which tries the wanted version and fails.
# The runtime file then points at a process that stays.
start_server() {
    H="$WORK/home"; B="$H/bin"
    rm -rf "$H"; mkdir -p "$B"
    printf '#!/bin/sh\nexit 0\n' > "$B/CheNtucoolMCP"; chmod +x "$B/CheNtucoolMCP"
    [[ -n "$1" ]] && echo "$1" > "$B/.CheNtucoolMCP.version"
    HOME="$H" PATH="$WORK/tools:/usr/bin:/bin" bash "$WORK/plugin/bin/che-ntucool-mcp-wrapper.sh" 2>/dev/null
    bash -c 'exec -a "$0" sleep 60' "${2:-$B/CheNtucoolMCP}" &
    SERVER=$!
    until ps -p "$SERVER" -o command= | grep -q ' 60$'; do sleep 0.1; done   # exec done
    jq --argjson pid "$SERVER" '.pid = $pid' "$B/.CheNtucoolMCP.runtime.json" > "$WORK/runtime" \
        && mv "$WORK/runtime" "$B/.CheNtucoolMCP.runtime.json"
}

# expect_server <name> <kept|stopped>: runs the hook and looks at the server.
expect_server() {
    local got=stopped out hook n=0
    HOME="$H" bash "$WORK/plugin/hooks/session-start.sh" > "$WORK/hook.out" 2>&1 &
    hook=$!   # a hook that hangs is ended after 30 s
    {
        while kill -0 $hook && [[ $n -lt 300 ]]; do sleep 0.1; n=$((n + 1)); done
        kill -KILL $hook; wait $hook
    } 2>/dev/null
    out=$(cat "$WORK/hook.out")
    kill -0 "$SERVER" 2>/dev/null && [[ "$(ps -p "$SERVER" -o stat=)" != Z* ]] && got=kept
    if [[ "$got" == "$2" ]]; then pass "$1 → $2"; else
        fail "$1 → $2" "server was $got; hook: $out; $(cd "$B" && head -9 .CheNtucoolMCP.version .CheNtucoolMCP.runtime.json)"; fi
    kill "$SERVER" 2>/dev/null; wait "$SERVER" 2>/dev/null; SERVER=""
}

start_server "$WANTED"
expect_server "runs the wanted version" kept

start_server 0.0.1
expect_server "wanted version was tried and cannot be installed" kept

start_server ""
expect_server "the same, for a binary without a version file" kept

start_server 0.0.1
echo "$WANTED" > "$B/.CheNtucoolMCP.version"
expect_server "wanted version is on disk by now" stopped

start_server 0.0.1
echo 0.0.2 > "$B/.CheNtucoolMCP.version"
expect_server "another version is on disk by now, not the wanted one" stopped

start_server 0.0.1
rm "$B/.CheNtucoolMCP.attempt"
expect_server "wanted version was never tried" stopped

start_server 0.0.1
echo "0.0.9 $(date +%s)" > "$B/.CheNtucoolMCP.attempt"
expect_server "plugin.json wants another version than the one tried" stopped

start_server 0.0.1
rm "$B/.CheNtucoolMCP.attempt"; mkfifo "$B/.CheNtucoolMCP.attempt"
expect_server "the attempt record is a named pipe" stopped

start_server 0.0.1 other-program
rm "$B/.CheNtucoolMCP.attempt"
expect_server "the recorded PID is another program by now" kept

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
