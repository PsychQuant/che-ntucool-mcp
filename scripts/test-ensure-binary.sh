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
#   fail       → the request fails or times out (curl exit 28, no body)
# FAKE_ASSET_MODE says how the asset download goes:
#   ok (default) → the whole file at once
#   slow         → the first 8 bytes, then creates $FAKE_MARK.started and
#                  waits until $FAKE_GO exists, then the rest
#   fail         → a few bytes, then curl exit 28 (timed out)
# FAKE_SHA_DELAY, when set, is slept before <asset>.sha256 answers.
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
        [[ -n "${FAKE_SHA_DELAY:-}" ]] && sleep "$FAKE_SHA_DELAY"
        case "$FAKE_SHA256" in
            hash-only) echo "$FAKE_GOOD_SUM" | emit ;;
            shasum)    echo "$FAKE_GOOD_SUM  $FAKE_ASSET" | emit ;;
            bad)       echo "0000000000000000000000000000000000000000000000000000000000000000" | emit ;;
            missing)   printf 'Not Found' | emit ;;
            fail)      exit 28 ;;
        esac ;;
    */releases/download/*)
        case "${FAKE_ASSET_MODE:-ok}" in
            ok)   emit < "$FAKE_ASSET_FILE" ;;
            slow) {
                head -c 8 "$FAKE_ASSET_FILE"
                : > "$FAKE_MARK.started"
                n=0; while [[ ! -e "$FAKE_GO" && $n -lt 300 ]]; do sleep 0.1; n=$((n + 1)); done
                tail -c +9 "$FAKE_ASSET_FILE"
            } | emit ;;
            fail) head -c 8 "$FAKE_ASSET_FILE" | emit; exit 28 ;;
        esac ;;
    *) echo "fake curl: unexpected URL $url" >&2; exit 22 ;;
esac
EOF
chmod +x "$WORK/tools/curl"
# The MCP wrapper asks the keychain; answer "no token" without macOS.
printf '#!/bin/sh\nexit 44\n' > "$WORK/tools/security"
chmod +x "$WORK/tools/security"

# ---- Runner -------------------------------------------------------------------

# new_home <name> <asset> <existing: yes|no>: sets H, a fresh HOME.
new_home() {
    H="$WORK/home-$1"
    rm -rf "$H"; mkdir -p "$H"
    if [[ "$3" == yes ]]; then
        mkdir -p "$H/bin"
        printf '#!/bin/sh\necho "old binary $*"\n' > "$H/bin/$2"
        chmod +x "$H/bin/$2"
        echo "0.0.1" > "$H/bin/.$2.version"     # stale: forces a download
    fi
    : > "$WORK/curl.log"
}

# run_wrapper <wrapper> <asset> <sha256 mode> [extra PATH dir]: runs in $H.
# FAKE_ASSET_MODE, FAKE_MARK, FAKE_GO and FAKE_SHA_DELAY pass through from the caller.
run_wrapper() {
    HOME="$H" PATH="${4:+$4:}$WORK/tools:/usr/bin:/bin" \
        FAKE_CURL_LOG="$WORK/curl.log" FAKE_VERSION="$VERSION" FAKE_ASSET="$2" \
        FAKE_ASSET_FILE="$WORK/fixtures/asset" FAKE_GOOD_SUM="$GOOD_SUM" FAKE_SHA256="$3" \
        bash "$WORK/plugin/bin/$1" --probe 2>&1
}

# run_case <name> <wrapper> <asset> <sha256 mode> <existing: yes|no> [extra PATH dir]
# Leaves OUT, RC, H (the HOME used) for the checks.
run_case() {
    new_home "$1" "$3" "$5"
    OUT=$(run_wrapper "$2" "$3" "$4" "${6:-}")
    RC=$?
}

# fake_tool <dir> <name>: a <name> on PATH that always fails.
fake_tool() {
    mkdir -p "$WORK/$1"
    printf '#!/bin/sh\nexit 1\n' > "$WORK/$1/$2"
    chmod +x "$WORK/$1/$2"
}

# Files in $H/bin other than the binary, its version file and the MCP
# wrapper's runtime file: a temporary download left behind.
leftovers() {
    local f out=""
    for f in "$H/bin"/* "$H/bin"/.[!.]*; do
        [[ -e "$f" || -L "$f" ]] || continue
        case "${f##*/}" in "$1"|".$1.version"|".$1.runtime.json") ;; *) out+="${f##*/} " ;; esac
    done
    printf '%s' "$out"
}

expect_installed() {
    local name="$1" asset="$2"
    if [[ $RC -eq 0 && "$OUT" == *"new binary --probe"* \
          && "$(sha256 "$H/bin/$asset")" == "$GOOD_SUM" \
          && "$(cat "$H/bin/.$asset.version" 2>/dev/null)" == "$VERSION" \
          && -z "$(leftovers "$asset")" ]]; then
        pass "$name"
    else
        fail "$name" "rc=$RC out=$(echo "$OUT" | tr '\n' '|')"
    fi
    if ! grep -qx "https://github.com/PsychQuant/che-ntucool-mcp/releases/download/v$VERSION/$asset.sha256" "$WORK/curl.log"; then
        fail "$name: fetched <asset>.sha256" "$(tr '\n' ' ' < "$WORK/curl.log")"
    fi
}

# expect_refused <name> <asset> <existing> <text in the message> [text that must not be there]
# The texts tell the refusal reasons apart.
expect_refused() {
    local name="$1" asset="$2" existing="$3" text="$4" absent="${5:-}" ok=true why=""
    [[ "$OUT" == *"$text"* ]] || { ok=false; why+=" message lacks '$text';"; }
    [[ -z "$absent" || "$OUT" != *"$absent"* ]] || { ok=false; why+=" message has '$absent';"; }
    [[ "$OUT" != *"new binary"* ]] || { ok=false; why+=" the downloaded binary ran;"; }
    [[ -z "$(leftovers "$asset")" ]] || { ok=false; why+=" left behind: $(leftovers "$asset");"; }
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
    expect_refused "bad checksum, existing binary: $existing → refused" che-ntucool "$existing" \
        "does not match its published SHA-256"

    run_case "missing-$existing" "$CLI" che-ntucool missing "$existing"
    expect_refused "missing checksum, existing binary: $existing → refused" che-ntucool "$existing" \
        "no SHA-256 in the answer" "request failed"

    # The .sha256 request fails: say so, not that no checksum is published.
    run_case "shafail-$existing" "$CLI" che-ntucool fail "$existing"
    expect_refused "checksum request fails, existing binary: $existing → refused" che-ntucool "$existing" \
        "could not fetch the published SHA-256" "no SHA-256 in the answer"

    # The asset download itself fails part way.
    FAKE_ASSET_MODE=fail run_case "dlfail-$existing" "$CLI" che-ntucool hash-only "$existing"
    expect_refused "asset download fails, existing binary: $existing → refused" che-ntucool "$existing" \
        "download failed" "SHA-256"
done

run_case shasum-format "$CLI" che-ntucool shasum no
expect_installed "checksum file in shasum's '<hash>  <file>' format → installed" che-ntucool

# shasum cannot run: no way to check, so refuse.
mkdir -p "$WORK/noshasum"
printf '#!/bin/sh\nexit 2\n' > "$WORK/noshasum/shasum"
chmod +x "$WORK/noshasum/shasum"
for existing in no yes; do
    run_case "noshasum-$existing" "$CLI" che-ntucool hash-only "$existing" "$WORK/noshasum"
    expect_refused "shasum fails, existing binary: $existing → refused" che-ntucool "$existing" "shasum failed"
done

# chmod or mv fails after a good checksum: not installed, version not recorded,
# never reported as verified.
fake_tool nochmod chmod
fake_tool nomv mv
for existing in no yes; do
    run_case "nochmod-$existing" "$CLI" che-ntucool hash-only "$existing" "$WORK/nochmod"
    expect_refused "chmod fails, existing binary: $existing → refused" che-ntucool "$existing" \
        "chmod failed" "verified)"
    run_case "nomv-$existing" "$CLI" che-ntucool hash-only "$existing" "$WORK/nomv"
    expect_refused "mv fails, existing binary: $existing → refused" che-ntucool "$existing" \
        "mv failed" "verified)"
done

# waits_for <file>: up to 30 s for <file> to exist.
waits_for() {
    local n=0
    while [[ ! -e "$1" && $n -lt 300 ]]; do sleep 0.1; n=$((n + 1)); done
    [[ -e "$1" ]]
}

# Two wrappers overlapping on a first install (row 1 of the PR #5 review): both
# have a partial download on disk at the same time. B starts only once A's
# download has begun, and neither finishes until B's has begun too (marker
# files, not timing). With a shared temporary file one run hashes or installs
# the other's bytes; each must install the good binary.
new_home overlap che-ntucool no
GO="$WORK/overlap.go"; rm -f "$GO" "$WORK/overlap-a.started" "$WORK/overlap-b.started"
FAKE_ASSET_MODE=slow FAKE_MARK="$WORK/overlap-a" FAKE_GO="$GO" FAKE_SHA_DELAY=0.5 \
    run_wrapper "$CLI" che-ntucool hash-only > "$WORK/overlap-a.out" &
PID_A=$!
OVERLAP=yes
waits_for "$WORK/overlap-a.started" || OVERLAP="A never started its download"
FAKE_ASSET_MODE=slow FAKE_MARK="$WORK/overlap-b" FAKE_GO="$GO" FAKE_SHA_DELAY=0.5 \
    run_wrapper "$CLI" che-ntucool hash-only > "$WORK/overlap-b.out" &
PID_B=$!
waits_for "$WORK/overlap-b.started" || OVERLAP="B never started its download"
: > "$GO"
wait $PID_A; RC_A=$?
wait $PID_B; RC_B=$?
OUT_A=$(cat "$WORK/overlap-a.out"); OUT_B=$(cat "$WORK/overlap-b.out")
DOWNLOADS=$(grep -c "/releases/download/v$VERSION/che-ntucool\$" "$WORK/curl.log")
if [[ "$OVERLAP" == yes && "$DOWNLOADS" -eq 2 \
      && $RC_A -eq 0 && $RC_B -eq 0 \
      && "$OUT_A" == *"new binary --probe"* && "$OUT_B" == *"new binary --probe"* \
      && "$OUT_A" == *"(SHA-256 verified)"* && "$OUT_B" == *"(SHA-256 verified)"* \
      && "$OUT_A$OUT_B" != *WARNING* && "$OUT_A$OUT_B" != *ERROR* \
      && "$(sha256 "$H/bin/che-ntucool")" == "$GOOD_SUM" \
      && "$(cat "$H/bin/.che-ntucool.version" 2>/dev/null)" == "$VERSION" \
      && -z "$(leftovers che-ntucool)" ]]; then
    pass "two overlapping first installs → both download and install the verified binary"
else
    fail "two overlapping first installs → both download and install the verified binary" \
        "overlap=$OVERLAP downloads=$DOWNLOADS A rc=$RC_A out=$(echo "$OUT_A" | tr '\n' '|') B rc=$RC_B out=$(echo "$OUT_B" | tr '\n' '|') left=$(leftovers che-ntucool)"
fi

# A run that was killed leaves its download behind (no trap, by design). The
# next download removes this wrapper's own leftovers older than 60 minutes and
# keeps a fresh one (a run still going) and anything else in ~/bin.
new_home stale che-ntucool yes
OLD=$(date -v-2H +%Y%m%d%H%M 2>/dev/null || date -d '2 hours ago' +%Y%m%d%H%M)
for f in .che-ntucool.download.OLD1 .che-ntucool.download.OLD2 \
         .CheNtucoolMCP.download.OLD3 .che-ntucool.OLD4 other-tool; do
    echo x > "$H/bin/$f"; touch -t "$OLD" "$H/bin/$f"
done
echo x > "$H/bin/.che-ntucool.download.FRESH"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
LEFT=$(leftovers che-ntucool)
want=".CheNtucoolMCP.download.OLD3 .che-ntucool.OLD4 .che-ntucool.download.FRESH other-tool"
words_sorted() { printf '%s' "$1" | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ' | sed 's/ $//'; }
got=$(words_sorted "$LEFT")
want=$(words_sorted "$want")
if [[ $RC -eq 0 && "$OUT" == *"new binary --probe"* && "$got" == "$want" ]]; then
    pass "own downloads older than 60 min removed; fresh and unrelated files kept"
else
    fail "own downloads older than 60 min removed; fresh and unrelated files kept" \
        "rc=$RC kept=[$got] want=[$want] out=$(echo "$OUT" | tr '\n' '|')"
fi

# ~/bin/<name> is a directory: refuse, never move the download into it.
new_home dir che-ntucool no
mkdir -p "$H/bin/che-ntucool"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
if [[ $RC -eq 1 && "$OUT" == *ERROR*"is a directory"* && "$OUT" != *"verified)"* \
      && -z "$(find "$H/bin/che-ntucool" -mindepth 1)" && ! -e "$H/bin/.che-ntucool.version" \
      && -z "$(leftovers che-ntucool)" ]]; then
    pass "target is a directory → refused, nothing installed or recorded"
else
    fail "target is a directory → refused, nothing installed or recorded" \
        "rc=$RC in-dir=$(find "$H/bin/che-ntucool" -mindepth 1 | tr '\n' ' ') left=$(leftovers che-ntucool) out=$(echo "$OUT" | tr '\n' '|')"
fi

# The MCP wrapper shares the same code path.
run_case mcp-good che-ntucool-mcp-wrapper.sh CheNtucoolMCP hash-only no
expect_installed "MCP wrapper, good checksum → installed" CheNtucoolMCP
run_case mcp-bad che-ntucool-mcp-wrapper.sh CheNtucoolMCP bad yes
expect_refused "MCP wrapper, bad checksum, existing binary → refused" CheNtucoolMCP yes \
    "does not match its published SHA-256"

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
