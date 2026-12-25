#!/bin/bash
# Tests for plugin/lib/ensure-binary.sh: the downloaded binary is installed only
# when it matches the <asset>.sha256 published next to it (#2), and a version
# that cannot be installed is not tried again at every start (#8).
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

# Fake curl. Like the real one, an HTTP error is exit 22 with no output when -f
# is given, and the error page with exit 0 when it is not.
# FAKE_SHA256 says what <asset>.sha256 answers:
#   hash-only  → the format scripts/release.sh writes
#   shasum     → "<hash>  <file>", the default shasum output
#   bad        → a well-formed hash of other content
#   missing    → HTTP 404
#   garbage    → HTTP 200 with something that is not a digest
#   fail       → the request fails or times out (curl exit 28, no body)
# FAKE_ASSET_MODE says how the asset download goes:
#   ok (default) → the whole file at once
#   slow         → the first 8 bytes, then creates $FAKE_MARK.started and
#                  waits until $FAKE_GO exists, then the rest
#   fail         → a few bytes, then curl exit 28 (timed out)
#   http500      → HTTP 500
# FAKE_SHA_DELAY, when set, is slept before <asset>.sha256 answers.
# The releases there are: v$FAKE_VERSION (FAKE_TAG=no: it does not exist) and
# the latest one, v${FAKE_LATEST:-$FAKE_VERSION}. FAKE_NO_ASSET=1: neither has
# the wanted file. FAKE_OFFLINE=1: every request fails (curl exit 6).
# FAKE_REMOTE_TIME=1: `remote-time` is set in ~/.curlrc.
cat > "$WORK/tools/curl" <<'EOF'
#!/bin/bash
out="" url="" fail_on_http_error=false remote_time="${FAKE_REMOTE_TIME:-}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) out="$2"; shift ;;
        --max-time) shift ;;
        --no-remote-time) remote_time="" ;;
        --*) ;;
        -*f*) fail_on_http_error=true ;;
        -*) ;;
        *) url="$1" ;;
    esac
    shift
done
echo "$url" >> "$FAKE_CURL_LOG"
[[ -n "${FAKE_OFFLINE:-}" ]] && exit 6
emit() { if [[ -n "$out" ]]; then cat > "$out"; else cat; fi; }
http_error() { $fail_on_http_error && exit 22; printf '%s' "$1" | emit; exit 0; }
release() {
    if [[ -n "${FAKE_NO_ASSET:-}" ]]; then echo '{"assets":[]}' | emit; return; fi
    printf '{"assets":[{"browser_download_url": "https://github.com/PsychQuant/che-ntucool-mcp/releases/download/v%s/%s"}]}\n' \
        "$1" "$FAKE_ASSET" | emit
}
case "$url" in
    https://api.github.com/*/releases/tags/v"$FAKE_VERSION")
        [[ "${FAKE_TAG:-yes}" == yes ]] || http_error '{"message":"Not Found"}'
        release "$FAKE_VERSION" ;;
    https://api.github.com/*/releases/latest)
        release "${FAKE_LATEST:-$FAKE_VERSION}" ;;
    *.sha256)
        [[ -n "${FAKE_SHA_DELAY:-}" ]] && sleep "$FAKE_SHA_DELAY"
        case "$FAKE_SHA256" in
            hash-only) echo "$FAKE_GOOD_SUM" | emit ;;
            shasum)    echo "$FAKE_GOOD_SUM  $FAKE_ASSET" | emit ;;
            bad)       echo "0000000000000000000000000000000000000000000000000000000000000000" | emit ;;
            missing)   http_error 'Not Found' ;;
            garbage)   echo '<html>log in to this network</html>' | emit ;;
            fail)      exit 28 ;;
        esac ;;
    */releases/download/*)
        case "${FAKE_ASSET_MODE:-ok}" in
            ok)   emit < "$FAKE_ASSET_FILE" ;;
            slow) {
                # One open file for the whole download, as in curl: a second
                # run that truncates a shared name shows.
                head -c 8 "$FAKE_ASSET_FILE"
                : > "$FAKE_MARK.started"
                n=0; while [[ ! -e "$FAKE_GO" && $n -lt 300 ]]; do sleep 0.1; n=$((n + 1)); done
                tail -c +9 "$FAKE_ASSET_FILE"
            } > "$out" ;;
            fail) head -c 8 "$FAKE_ASSET_FILE" | emit; exit 28 ;;
            http500) http_error '<html>500</html>' ;;
        esac
        [[ -n "$remote_time" && -n "$out" ]] && touch -t 202001010000 "$out"
        exit 0 ;;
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
# The other FAKE_* variables pass through from the caller. ERR_FD: where stderr
# goes (default: stdout). RUN_EXEC=exec: replace the calling (sub)shell, so that
# its PID is the wrapper's.
run_wrapper() {
    HOME="$H" PATH="${4:+$4:}$WORK/tools:/usr/bin:/bin" \
        FAKE_CURL_LOG="$WORK/curl.log" FAKE_VERSION="$VERSION" FAKE_ASSET="$2" \
        FAKE_ASSET_FILE="$WORK/fixtures/asset" FAKE_GOOD_SUM="$GOOD_SUM" FAKE_SHA256="$3" \
        ${RUN_EXEC:-} bash "$WORK/plugin/bin/$1" --probe 2>&"${ERR_FD:-1}"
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

# Files in $H/bin other than the binary, its version and attempt files and the
# MCP wrapper's runtime file: a temporary download left behind.
leftovers() {
    local f out=""
    for f in "$H/bin"/* "$H/bin"/.[!.]*; do
        [[ -e "$f" || -L "$f" ]] || continue
        case "${f##*/}" in "$1"|".$1.version"|".$1.attempt"|".$1.runtime.json") ;; *) out+="${f##*/} " ;; esac
    done
    printf '%s' "$out"
}

expect_installed() {
    local name="$1" asset="$2"
    if [[ $RC -eq 0 && "$OUT" == *"new binary --probe"* \
          && "$(sha256 "$H/bin/$asset")" == "$GOOD_SUM" \
          && "$(cat "$H/bin/.$asset.version" 2>/dev/null)" == "$VERSION" \
          && ! -e "$H/bin/.$asset.attempt" \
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
    [[ "$(cat "$H/bin/.$asset.attempt" 2>/dev/null)" == "$VERSION "* ]] || { ok=false; why+=" attempt not recorded;"; }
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

    # No answer with a checksum: an HTTP error and a request that fails say so
    # with curl's exit code; an answer that is not a checksum is told apart.
    run_case "missing-$existing" "$CLI" che-ntucool missing "$existing"
    expect_refused "missing checksum, existing binary: $existing → refused" che-ntucool "$existing" \
        "could not fetch the published SHA-256" "no SHA-256 in the answer"
    [[ "$OUT" == *"curl exit 22"* ]] || fail "missing checksum, existing binary: $existing: names curl's exit code" "$OUT"

    run_case "shafail-$existing" "$CLI" che-ntucool fail "$existing"
    expect_refused "checksum request fails, existing binary: $existing → refused" che-ntucool "$existing" \
        "could not fetch the published SHA-256" "no SHA-256 in the answer"

    run_case "garbage-$existing" "$CLI" che-ntucool garbage "$existing"
    expect_refused "checksum answer is something else, existing binary: $existing → refused" che-ntucool "$existing" \
        "no SHA-256 in the answer" "could not fetch"

    # The asset download itself fails part way.
    FAKE_ASSET_MODE=fail run_case "dlfail-$existing" "$CLI" che-ntucool hash-only "$existing"
    expect_refused "asset download fails, existing binary: $existing → refused" che-ntucool "$existing" \
        "download failed" "SHA-256"

    # An HTTP error is a failed download, not a checksum that does not match.
    FAKE_ASSET_MODE=http500 run_case "http500-$existing" "$CLI" che-ntucool hash-only "$existing"
    expect_refused "asset download is an HTTP error, existing binary: $existing → refused" che-ntucool "$existing" \
        "download failed (curl exit 22)" "SHA-256"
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

# minutes_ago <n>: a time for touch -t.
minutes_ago() { date -v-"$1"M +%Y%m%d%H%M 2>/dev/null || date -d "$1 minutes ago" +%Y%m%d%H%M; }
words_sorted() { printf '%s' "$1" | tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' ' | sed 's/ $//'; }

# A run that was killed leaves its download behind (no trap, by design). The
# next run that looks for a release removes this wrapper's own leftovers older
# than 30 minutes, and the <binary>.tmp of versions before #2. It keeps
# younger ones (a run still going) and anything else in ~/bin.
new_home stale che-ntucool yes
mkdir -p "$H/bin/.che-ntucool.download.DIR"
while read -r age f; do
    echo x > "$H/bin/$f"; touch -t "$(minutes_ago "$age")" "$H/bin/$f"
done <<'EOF'
120 .che-ntucool.download.OLD1
32 .che-ntucool.download.OLD2
120 che-ntucool.tmp
28 .che-ntucool.download.28MIN
10 .che-ntucool.download.10MIN
0 .che-ntucool.download.FRESH
120 .che-ntucool.download.DIR/.che-ntucool.download.INSIDE
120 .CheNtucoolMCP.download.OTHER
120 CheNtucoolMCP.tmp
120 .che-ntucool.OLD4
120 other-tool
EOF
ln -s other-tool "$H/bin/.che-ntucool.download.LINK"
touch -h -t "$(minutes_ago 120)" "$H/bin/.che-ntucool.download.LINK"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
got=$(words_sorted "$(leftovers che-ntucool)")
want=$(words_sorted ".che-ntucool.download.28MIN .che-ntucool.download.10MIN .che-ntucool.download.FRESH \
    .che-ntucool.download.DIR .che-ntucool.download.LINK .CheNtucoolMCP.download.OTHER CheNtucoolMCP.tmp \
    .che-ntucool.OLD4 other-tool")
if [[ $RC -eq 0 && "$OUT" == *"new binary --probe"* && "$got" == "$want" \
      && -e "$H/bin/.che-ntucool.download.DIR/.che-ntucool.download.INSIDE" ]]; then
    pass "own downloads older than 30 min removed; younger and unrelated files kept"
else
    fail "own downloads older than 30 min removed; younger and unrelated files kept" \
        "rc=$RC kept=[$got] want=[$want] out=$(echo "$OUT" | tr '\n' '|')"
fi

# ~/bin is a symlink to a directory: the clean-up works there too.
new_home symlink-bin che-ntucool yes
mv "$H/bin" "$H/real-bin"; ln -s real-bin "$H/bin"
echo x > "$H/bin/.che-ntucool.download.OLD"; touch -t "$(minutes_ago 120)" "$H/bin/.che-ntucool.download.OLD"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
expect_installed "bin in the home directory is a symlink → installed, old download removed" che-ntucool

# `remote-time` in ~/.curlrc would give a fresh download the date of the
# release, and the clean-up of another run would take it for an old one.
FAKE_REMOTE_TIME=1 run_case remote-time "$CLI" che-ntucool hash-only no
if [[ $RC -eq 0 && -n "$(find "$H/bin/che-ntucool" -mmin -30)" ]]; then
    pass "remote-time in ~/.curlrc: the download keeps today's date"
else
    fail "remote-time in ~/.curlrc: the download keeps today's date" "rc=$RC $(ls -l "$H/bin/che-ntucool")"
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

# The same when nothing would be downloaded: the version matches.
new_home dir-same che-ntucool no
mkdir -p "$H/bin/che-ntucool"; echo "$VERSION" > "$H/bin/.che-ntucool.version"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
if [[ $RC -eq 1 && "$OUT" == *ERROR*"is a directory"* && ! -s "$WORK/curl.log" ]]; then
    pass "target is a directory, version matches → refused"
else
    fail "target is a directory, version matches → refused" "rc=$RC out=$(echo "$OUT" | tr '\n' '|')"
fi

# ---- A version that cannot be installed is not tried at every start (#8) -------

downloads() { grep -c "/releases/download/.*/$1\$" "$WORK/curl.log"; }
requests() { grep -c . "$WORK/curl.log"; }
record() { echo "$1" > "$H/bin/.che-ntucool.attempt"; }
seconds_ago() { echo $(($(date +%s) - $1)); }

# three_starts <old|new>: starts the CLI three times in $H; WHY collects every
# start that did not run that binary.
three_starts() {
    local i; WHY=""
    for i in 1 2 3; do
        OUT=$(run_wrapper "$CLI" che-ntucool "${2:-hash-only}"); RC=$?
        [[ $RC -eq 0 && "$OUT" == *"$1 binary --probe"* ]] || WHY+=" start $i: rc=$RC out=$(echo "$OUT" | tr '\n' '|');"
    done
}
# expect_net <name> <downloads> <requests> <version file>
expect_net() {
    [[ "$(downloads che-ntucool)" -eq "$2" ]] || WHY+=" $(downloads che-ntucool) downloads (want $2);"
    [[ "$(requests)" -eq "$3" ]] || WHY+=" $(requests) requests (want $3);"
    [[ "$(cat "$H/bin/.che-ntucool.version" 2>/dev/null)" == "$4" ]] || WHY+=" version file: $(cat "$H/bin/.che-ntucool.version");"
    [[ -z "$(leftovers che-ntucool)" ]] || WHY+=" left behind: $(leftovers che-ntucool);"
    if [[ -z "$WHY" ]]; then pass "$1"; else fail "$1" "$WHY"; fi
}

new_home bad3 che-ntucool yes
three_starts old bad
expect_net "bad checksum, 3 starts → downloaded once" 1 3 0.0.1

new_home noasset3 che-ntucool yes
FAKE_NO_ASSET=1 three_starts old
expect_net "release without this binary, 3 starts → looked up once" 0 2 0.0.1

new_home offline3 che-ntucool yes
FAKE_OFFLINE=1 three_starts old
expect_net "no network, 3 starts → tried once" 0 2 0.0.1

new_home fallback3 che-ntucool no
FAKE_TAG=no FAKE_LATEST=0.0.2 three_starts new
expect_net "wanted version not released, nothing installed, 3 starts → latest release downloaded once" 1 4 0.0.2

new_home same3 che-ntucool yes
FAKE_TAG=no FAKE_LATEST=0.0.1 three_starts old
expect_net "wanted version not released, latest already installed, 3 starts → not downloaded, looked up once" 0 2 0.0.1
[[ "$OUT" == *"v$VERSION"*"v0.0.1"* || "$OUT" == *"v0.0.1"*"v$VERSION"* ]] \
    || fail "a start that waits names the version in use and the wanted one" "$OUT"
OUT=$(ERR_FD=9 run_wrapper "$CLI" che-ntucool hash-only 9>/dev/null)
if [[ "$OUT" == "old binary --probe" ]]; then pass "a start that waits writes nothing of its own to stdout"
else fail "a start that waits writes nothing of its own to stdout" "$OUT"; fi

# An hour after the last try the same release is looked up, not downloaded.
: > "$WORK/curl.log"; record "$VERSION $(seconds_ago 3601)"
FAKE_TAG=no FAKE_LATEST=0.0.1 three_starts old
expect_net "an hour later, still not released → looked up again, not downloaded" 0 2 0.0.1

# The wanted version is released meanwhile: installed by the first start an
# hour after the last try, not before.
: > "$WORK/curl.log"; record "$VERSION $(seconds_ago 3500)"
three_starts old
expect_net "released meanwhile, less than an hour since the last try → not yet" 0 0 0.0.1
record "$VERSION $(seconds_ago 3601)"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
expect_installed "released meanwhile, an hour since the last try → installed, record removed" che-ntucool

# What must not hold back a try: a record of another version (plugin.json moved
# on), one that says nothing usable, one from the future (the clock was wrong).
while IFS='|' read -r what text; do
    new_home "record" che-ntucool yes
    record "$text"
    OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
    expect_installed "attempt record $what → tried" che-ntucool
done <<EOF
of another version|0.0.9 $(seconds_ago 60)
empty|
without a time|$VERSION
with a time that is no number|$VERSION soon
with a time that starts with 0|$VERSION 0$(seconds_ago 60)
with an absurdly long time|$VERSION 99999999999999999999
from the future|$VERSION $(seconds_ago -7200)
EOF
new_home record-unreadable che-ntucool yes
record "$VERSION $(seconds_ago 60)"; chmod 000 "$H/bin/.che-ntucool.attempt"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
if [[ "$OUT" == *"new binary --probe"* && "$OUT" != *"ermission denied"* ]]; then
    pass "attempt record that cannot be read → tried, no shell error shown"
else
    fail "attempt record that cannot be read → tried, no shell error shown" "$OUT"
fi

# State files that cannot be written in place: read-only ones, and a symlink,
# whose target is not the wrapper's to write.
new_home version-readonly che-ntucool yes
chmod 444 "$H/bin/.che-ntucool.version"
three_starts new
expect_net "read-only version file, 3 starts → downloaded once" 1 3 "$VERSION"
new_home record-readonly che-ntucool yes
record "$VERSION $(seconds_ago 3601)"; chmod 444 "$H/bin/.che-ntucool.attempt"
three_starts old bad
expect_net "read-only attempt record, bad checksum, 3 starts → downloaded once" 1 3 0.0.1
new_home record-symlink che-ntucool yes
echo mine > "$H/notes"; ln -s ../notes "$H/bin/.che-ntucool.attempt"
OUT=$(run_wrapper "$CLI" che-ntucool bad)
if [[ "$(cat "$H/notes")" == mine ]]; then pass "attempt record is a symlink → its target is not written"
else fail "attempt record is a symlink → its target is not written" "$(cat "$H/notes")"; fi

# A named pipe there must not hold the start.
new_home record-pipe che-ntucool yes
mkfifo "$H/bin/.che-ntucool.attempt"
RUN_EXEC="exec" run_wrapper "$CLI" che-ntucool hash-only > "$WORK/pipe.out" &
PID=$!
n=0; while kill -0 $PID 2>/dev/null && [[ $n -lt 300 ]]; do sleep 0.1; n=$((n + 1)); done
kill -KILL $PID 2>/dev/null; wait $PID 2>/dev/null
if grep -q "new binary --probe" "$WORK/pipe.out"; then pass "attempt record is a named pipe → the start does not hang"
else fail "attempt record is a named pipe → the start does not hang" "$(tr '\n' '|' < "$WORK/pipe.out")"; fi

# With no binary to run there is nothing to wait with.
new_home fresh-nobinary che-ntucool no
mkdir -p "$H/bin"; record "$VERSION $(seconds_ago 60)"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only); RC=$?
expect_installed "tried a minute ago, no binary → tried again" che-ntucool

# A run stopped in the middle of a download: it ends by the signal, at once
# (no trap), and counts as a try, so the next start does not begin again.
new_home term che-ntucool yes
GO="$WORK/term.go"; rm -f "$GO" "$WORK/term.started"
FAKE_ASSET_MODE=slow FAKE_MARK="$WORK/term" FAKE_GO="$GO" RUN_EXEC=exec \
    run_wrapper "$CLI" che-ntucool hash-only > "$WORK/term.out" &
PID=$!
WHY=""
waits_for "$WORK/term.started" || WHY+=" the download never started;"
BEFORE=$(date +%s)
kill -TERM $PID; wait $PID 2>/dev/null; RC=$?
TOOK=$(($(date +%s) - BEFORE))
[[ $RC -eq 143 ]] || WHY+=" rc=$RC (want 143);"
[[ $TOOK -lt 15 ]] || WHY+=" took ${TOOK}s, waited for the download;"
OUT=$(run_wrapper "$CLI" che-ntucool hash-only)
: > "$GO"
[[ "$OUT" == *"old binary --probe"* ]] || WHY+=" next start: $(echo "$OUT" | tr '\n' '|');"
[[ "$(downloads che-ntucool)" -eq 1 ]] || WHY+=" $(downloads che-ntucool) downloads (want 1);"
if [[ -z "$WHY" ]]; then pass "SIGTERM during a download → ends at once; the next start runs the existing binary"
else fail "SIGTERM during a download → ends at once; the next start runs the existing binary" "$WHY"; fi

# The MCP wrapper shares the same code path.
run_case mcp-good che-ntucool-mcp-wrapper.sh CheNtucoolMCP hash-only no
expect_installed "MCP wrapper, good checksum → installed" CheNtucoolMCP
run_case mcp-bad che-ntucool-mcp-wrapper.sh CheNtucoolMCP bad yes
expect_refused "MCP wrapper, bad checksum, existing binary → refused" CheNtucoolMCP yes \
    "does not match its published SHA-256"

# The runtime file names the version that runs, not the one the plugin wants (#9).
spawned() { sed -nE 's/.*"version_at_spawn":"([^"]*)".*/\1/p' "$H/bin/.CheNtucoolMCP.runtime.json"; }
expect_spawned() {
    if [[ "$(spawned)" == "$2" ]]; then pass "$1"; else fail "$1" "version_at_spawn=$(spawned) (want $2)"; fi
}
expect_spawned "runtime file after a refused download → the version kept" 0.0.1
run_case mcp-runtime-new che-ntucool-mcp-wrapper.sh CheNtucoolMCP hash-only no
expect_spawned "runtime file after an install → the version installed" "$VERSION"
FAKE_TAG=no FAKE_LATEST=0.0.2 run_case mcp-runtime-latest che-ntucool-mcp-wrapper.sh CheNtucoolMCP hash-only no
expect_spawned "runtime file after installing the latest release instead → that version" 0.0.2
new_home mcp-runtime-unknown CheNtucoolMCP yes
rm "$H/bin/.CheNtucoolMCP.version"
OUT=$(run_wrapper che-ntucool-mcp-wrapper.sh CheNtucoolMCP bad)
expect_spawned "runtime file for a binary without a version file → unknown" unknown
new_home mcp-runtime-odd CheNtucoolMCP yes
echo '0.0.1","pid":1,"x":"y' > "$H/bin/.CheNtucoolMCP.version"
OUT=$(run_wrapper che-ntucool-mcp-wrapper.sh CheNtucoolMCP bad)
expect_spawned "runtime file for a version file that holds no version → unknown" unknown

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
