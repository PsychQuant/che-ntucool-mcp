#!/bin/bash
# Tests for plugin/lib/ensure-binary.sh: the downloaded binary is installed only
# when it matches the <asset>.sha256 published next to it (#2).
#
# Runs the real wrappers from a copy of plugin/ in a temporary HOME. A fake
# `curl` first on PATH serves fixture files, so nothing is downloaded and the
# real ~/bin is never touched.
#
# Run: bash scripts/test-ensure-binary.sh
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "ok   - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }

sha256() { shasum -a 256 "$1" | awk '{print $1}'; }

# ---- Fixtures -----------------------------------------------------------------

mkdir -p "$WORK/plugin" "$WORK/tools" "$WORK/fixtures"
cp -R "$REPO_ROOT/plugin/.claude-plugin" "$REPO_ROOT/plugin/bin" "$REPO_ROOT/plugin/lib" "$WORK/plugin/"
VERSION=$(grep -oE '"binary_version":[[:space:]]*"[^"]+"' "$WORK/plugin/.claude-plugin/plugin.json" | cut -d'"' -f4)

# The release asset: a script standing in for the binary.
printf '#!/bin/sh\necho "new binary $*"\n' > "$WORK/fixtures/asset"
GOOD_SUM=$(sha256 "$WORK/fixtures/asset")

# Fake curl. FAKE_SHA256 says what <asset>.sha256 answers:
#   hash-only  → the format scripts/release.sh writes
#   shasum     → "<hash>  <file>", the default shasum output
#   bad        → a well-formed hash of other content
#   missing    → GitHub's 404 page body ("Not Found"); curl -sL still exits 0
cat > "$WORK/tools/curl" <<'EOF'
#!/bin/bash
out="" url=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) out="$2"; shift ;;
        --max-time) shift ;;
        -*) ;;
        *) url="$1" ;;
    esac
    shift
done
echo "$url" >> "$FAKE_CURL_LOG"
emit() { if [[ -n "$out" ]]; then cat > "$out"; else cat; fi; }
case "$url" in
    https://api.github.com/*)
        printf '{"assets":[{"browser_download_url": "https://github.com/PsychQuant/che-ntucool-mcp/releases/download/v%s/%s"}]}\n' \
            "$FAKE_VERSION" "$FAKE_ASSET" | emit ;;
    *.sha256)
        case "$FAKE_SHA256" in
            hash-only) echo "$FAKE_GOOD_SUM" | emit ;;
            shasum)    echo "$FAKE_GOOD_SUM  $FAKE_ASSET" | emit ;;
            bad)       echo "0000000000000000000000000000000000000000000000000000000000000000" | emit ;;
            missing)   printf 'Not Found' | emit ;;
        esac ;;
    */releases/download/*)
        emit < "$FAKE_ASSET_FILE" ;;
    *) echo "fake curl: unexpected URL $url" >&2; exit 22 ;;
esac
EOF
chmod +x "$WORK/tools/curl"
# The MCP wrapper asks the keychain; answer "no token" without macOS.
printf '#!/bin/sh\nexit 44\n' > "$WORK/tools/security"
chmod +x "$WORK/tools/security"

# ---- Runner -------------------------------------------------------------------

# run_case <name> <wrapper> <asset> <sha256 mode> <existing: yes|no> [extra PATH dir]
# Leaves OUT, RC, H (the HOME used) for the checks.
run_case() {
    local name="$1" wrapper="$2" asset="$3" mode="$4" existing="$5" extra="${6:-}"
    H="$WORK/home-$name"
    rm -rf "$H"; mkdir -p "$H"
    if [[ "$existing" == yes ]]; then
        mkdir -p "$H/bin"
        printf '#!/bin/sh\necho "old binary $*"\n' > "$H/bin/$asset"
        chmod +x "$H/bin/$asset"
        echo "0.0.1" > "$H/bin/.$asset.version"     # stale: forces a download
    fi
    : > "$WORK/curl.log"
    OUT=$(HOME="$H" PATH="${extra:+$extra:}$WORK/tools:/usr/bin:/bin" \
        FAKE_CURL_LOG="$WORK/curl.log" FAKE_VERSION="$VERSION" FAKE_ASSET="$asset" \
        FAKE_ASSET_FILE="$WORK/fixtures/asset" FAKE_GOOD_SUM="$GOOD_SUM" FAKE_SHA256="$mode" \
        bash "$WORK/plugin/bin/$wrapper" --probe 2>&1)
    RC=$?
}

expect_installed() {
    local name="$1" asset="$2"
    if [[ $RC -eq 0 && "$OUT" == *"new binary --probe"* \
          && "$(sha256 "$H/bin/$asset")" == "$GOOD_SUM" \
          && "$(cat "$H/bin/.$asset.version" 2>/dev/null)" == "$VERSION" \
          && ! -e "$H/bin/$asset.tmp" ]]; then
        pass "$name"
    else
        fail "$name" "rc=$RC out=$(echo "$OUT" | tr '\n' '|')"
    fi
    if ! grep -qx "https://github.com/PsychQuant/che-ntucool-mcp/releases/download/v$VERSION/$asset.sha256" "$WORK/curl.log"; then
        fail "$name: fetched <asset>.sha256" "$(tr '\n' ' ' < "$WORK/curl.log")"
    fi
}

# expect_refused <name> <asset> <existing> <text in the message>
expect_refused() {
    local name="$1" asset="$2" existing="$3" text="$4" ok=true why=""
    [[ "$OUT" == *"$text"* ]] || { ok=false; why+=" message lacks '$text';"; }
    [[ "$OUT" != *"new binary"* ]] || { ok=false; why+=" the downloaded binary ran;"; }
    [[ ! -e "$H/bin/$asset.tmp" ]] || { ok=false; why+=" .tmp left behind;"; }
    if [[ "$existing" == yes ]]; then
        [[ $RC -eq 0 ]] || { ok=false; why+=" rc=$RC (want 0);"; }
        [[ "$OUT" == *"old binary --probe"* ]] || { ok=false; why+=" old binary did not run;"; }
        [[ "$OUT" == *WARNING*"keeping existing binary"* ]] || { ok=false; why+=" no WARNING;"; }
        [[ "$(cat "$H/bin/.$asset.version")" == "0.0.1" ]] || { ok=false; why+=" version file changed;"; }
        grep -q 'old binary' "$H/bin/$asset" || { ok=false; why+=" old binary replaced;"; }
    else
        [[ $RC -eq 1 ]] || { ok=false; why+=" rc=$RC (want 1);"; }
        [[ "$OUT" == *ERROR* ]] || { ok=false; why+=" no ERROR;"; }
        [[ ! -e "$H/bin/$asset" ]] || { ok=false; why+=" binary installed;"; }
        [[ ! -e "$H/bin/.$asset.version" ]] || { ok=false; why+=" version file written;"; }
    fi
    if $ok; then pass "$name"; else fail "$name" "$why out=$(echo "$OUT" | tr '\n' '|')"; fi
}

# ---- Cases --------------------------------------------------------------------

CLI=che-ntucool
for existing in no yes; do
    run_case "good-$existing" "$CLI" che-ntucool hash-only "$existing"
    expect_installed "good checksum, existing binary: $existing → installed" che-ntucool

    run_case "bad-$existing" "$CLI" che-ntucool bad "$existing"
    expect_refused "bad checksum, existing binary: $existing → refused" che-ntucool "$existing" "SHA-256"

    run_case "missing-$existing" "$CLI" che-ntucool missing "$existing"
    expect_refused "missing checksum, existing binary: $existing → refused" che-ntucool "$existing" "SHA-256"
done

run_case shasum-format "$CLI" che-ntucool shasum no
expect_installed "checksum file in shasum's '<hash>  <file>' format → installed" che-ntucool

# shasum cannot run: no way to check, so refuse.
mkdir -p "$WORK/noshasum"
printf '#!/bin/sh\nexit 2\n' > "$WORK/noshasum/shasum"
chmod +x "$WORK/noshasum/shasum"
for existing in no yes; do
    run_case "noshasum-$existing" "$CLI" che-ntucool hash-only "$existing" "$WORK/noshasum"
    expect_refused "shasum fails, existing binary: $existing → refused" che-ntucool "$existing" "SHA-256"
done

# The MCP wrapper shares the same code path.
run_case mcp-good che-ntucool-mcp-wrapper.sh CheNtucoolMCP hash-only no
expect_installed "MCP wrapper, good checksum → installed" CheNtucoolMCP
run_case mcp-bad che-ntucool-mcp-wrapper.sh CheNtucoolMCP bad yes
expect_refused "MCP wrapper, bad checksum, existing binary → refused" CheNtucoolMCP yes "SHA-256"

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
