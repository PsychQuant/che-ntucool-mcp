#!/bin/bash
#
# Tests scripts/release.sh up to its confirmation question, in a throwaway
# repository with stand-ins for swift, lipo, codesign, security and gh. Nothing
# is compiled, signed, pushed to GitHub or published.
#
# Usage: scripts/test-release.sh

set -u
# Inherited from a git hook or `git rebase -x`, GIT_DIR would send the commits
# below into the repository this runs in.
unset $(git rev-parse --local-env-vars)

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-release.XXXXXX")" || exit 1
trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; sed 's/^/       /' "$WORK/out"; }
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
says() { grep -qF -- "$1" "$WORK/out"; }
silent_about() { ! grep -qF -- "$1" "$WORK/out"; }
never_called() { ! grep -qE "^($1)( |\$)" "$WORK/calls"; }
no_tag() { [ -z "$(git -C "$REPO" tag)$(git -C "$WORK/origin.git" tag)" ]; }

# ---- A repository that passes release.sh's sanity checks for v9.8.7 ----------

REPO="$WORK/repo"
export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null; mkdir -p "$HOME" "$REPO/scripts" "$REPO/mcpb" "$WORK/bin"
unset DEVELOPER_ID NOTARY_PROFILE SKIP_CODESIGN REQUIRE_CODESIGN
cp "$HERE/release.sh" "$REPO/scripts/"
printf '#!/bin/bash\necho "sign-and-notarize $*" >> "%s/calls"\n' "$WORK" > "$REPO/scripts/sign-and-notarize.sh"
# build-paths.sh writes down what it is asked, and answers $REMOVE_RC and $PATHS_RC
printf '#!/bin/bash\necho "build-paths $*" >> "%s/calls"\n[ "$1" = remove ] && exit "$REMOVE_RC"\nexit "$PATHS_RC"\n' "$WORK" > "$REPO/scripts/build-paths.sh"
chmod +x "$REPO/scripts/"*.sh
echo "// stand-in" > "$REPO/Package.swift"
printf '# Changelog\n\n## [9.8.7]\n\n- something\n' > "$REPO/CHANGELOG.md"
echo '{"version": "9.8.7"}' > "$REPO/mcpb/manifest.json"
echo ".build/" > "$REPO/.gitignore"
git init -q --bare "$WORK/origin.git"
(
    cd "$REPO" && git init -q -b main && git add -A \
        && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m init \
        && git remote add origin "$WORK/origin.git" && git push -q origin main
) || { echo "could not set up the test repository"; exit 1; }

# ---- Stand-ins ---------------------------------------------------------------

# `swift build` writes binaries that report $MCP_SAYS and $CLI_SAYS.
cat > "$WORK/bin/swift" <<'FAKE'
#!/bin/bash
echo "swift $*" >> "$WORK/calls"
out=".build/fake"
case " $* " in *" --show-bin-path "*) echo "$out"; exit 0 ;; esac
mkdir -p "$out"
printf '#!/bin/bash\n%s\n' "$MCP_SAYS" > "$out/CheNtucoolMCP"
printf '#!/bin/bash\n%s\n' "$CLI_SAYS" > "$out/che-ntucool"
chmod +x "$out/CheNtucoolMCP" "$out/che-ntucool"
FAKE
cat > "$WORK/bin/lipo" <<'FAKE'
#!/bin/bash
[ "$1" = -archs ] && { echo "x86_64 arm64"; exit 0; }
[ "$1" = -create ] && { cp "$2" "$5"; exit 0; }
exit 1
FAKE
# `otool -arch all -l <file>` prints $LOADS, for the CLI $LOADS_CLI when it is set
cat > "$WORK/bin/otool" <<'FAKE'
#!/bin/bash
case "${@: -1}" in */che-ntucool) LOADS="${LOADS_CLI-$LOADS}" ;; esac
printf '%s\n' "$LOADS"
FAKE
for tool in codesign security gh; do
    printf '#!/bin/bash\necho "%s $*" >> "%s/calls"\n' "$tool" "$WORK" > "$WORK/bin/$tool"
done
chmod +x "$WORK/bin/"*
export WORK PATH="$WORK/bin:$PATH"

# loads <minos> [<load command> <library>]...: what otool shows for one architecture
loads() {
    printf '      cmd LC_BUILD_VERSION\n  cmdsize 32\n platform 1\n    minos %s\n      sdk 27.0\n' "$1"; shift
    while [ $# -gt 0 ]; do
        printf '          cmd %s\n      cmdsize 56\n         name %s (offset 24)\n' "$1" "$2"; shift 2
    done
}
SYSTEM="LC_LOAD_DYLIB /usr/lib/swift/libswiftCore.dylib LC_LOAD_DYLIB /System/Library/Frameworks/Security.framework/Versions/A/Security"
SPAN=@rpath/libswiftCompatibilitySpan.dylib
export REMOVE_RC=0 PATHS_RC=0 LOADS="$(loads 15.0 $SYSTEM; loads 15.0 $SYSTEM)"

# release <answer> <what CheNtucoolMCP runs> <what che-ntucool runs>
release() {
    : > "$WORK/calls"; rm -rf "$REPO/.build"
    # a run that went too far must not make the next one stop at "tag exists"
    git -C "$REPO" tag -d v9.8.7 >/dev/null 2>&1; git -C "$WORK/origin.git" tag -d v9.8.7 >/dev/null 2>&1
    ( cd "$REPO" && printf '%s' "$1" | MCP_SAYS="$2" CLI_SAYS="$3" ./scripts/release.sh v9.8.7 ) > "$WORK/out" 2>&1
    RC=$?
}
stopped_before_signing() {
    [ "$RC" -ne 0 ] && silent_about "About to release" && never_called 'codesign|sign-and-notarize|gh' && no_tag
}

# ---- Tests -------------------------------------------------------------------

release n 'echo 9.8.7' 'echo 9.8.7'
check "both report the version being released: goes on to the question" says "About to release v9.8.7"
check "answering n publishes nothing" eval '[ "$RC" -eq 0 ] && never_called "codesign|sign-and-notarize|gh" && no_tag'

release y 'echo 9.8.6' 'echo 9.8.7'
check "the server reports another version: stops before signing" stopped_before_signing
check "... and says which binary, what it reports and where to change it" \
    eval "says \"CheNtucoolMCP reports '9.8.6'\" && says Sources/CheNtucoolCore/Version.swift"

release y 'echo 9.8.7' 'echo 9.8.70'
check "the CLI reports another version: stops before signing" stopped_before_signing
check "... and names the CLI" says "che-ntucool reports '9.8.70'"

release y 'echo 9.8.7' 'echo "Unknown option --version" >&2; exit 64'
check "a binary without --version: stops before signing" stopped_before_signing
check "... and shows its own error, not advice about the version" \
    eval 'says "Unknown option --version" && says "exit 64" && silent_about Version.swift'

release y 'echo 9.8.7; exit 3' 'echo 9.8.7'
check "the right version but a failing exit code: stops before signing" stopped_before_signing

release n 'echo 9.8.7' 'echo 9.8.7'
paths_calls() {
    local b c
    for b in CheNtucoolMCP che-ntucool; do for c in remove check; do echo "build-paths $c .build/dist/$b"; done; done
}
check "both binaries: paths are taken out, then looked for" [ "$(grep ^build-paths "$WORK/calls")" = "$(paths_calls)" ]

PATHS_RC=1 release y 'echo 9.8.7' 'echo 9.8.7'
check "a path of the build machine is left: stops before signing" stopped_before_signing

REMOVE_RC=2 release y 'echo 9.8.7' 'echo 9.8.7'
check "the paths cannot be taken out: stops before signing" stopped_before_signing

LOADS="$(loads 15.0 $SYSTEM; loads 15.0 $SYSTEM LC_LOAD_DYLIB $SPAN)" release y 'echo 9.8.7' 'echo 9.8.7'
check "a required library that is not part of macOS: stops before signing" stopped_before_signing
check "... and names it" says "$SPAN"

LOADS_CLI="$(loads 15.0 $SYSTEM; loads 15.0 $SYSTEM LC_LOAD_DYLIB $SPAN)" release y 'echo 9.8.7' 'echo 9.8.7'
check "only the CLI requires it: stops before signing" stopped_before_signing

LOADS="$(loads 15.0 $SYSTEM; loads 15.0 $SYSTEM LC_LOAD_WEAK_DYLIB $SPAN)" release n 'echo 9.8.7' 'echo 9.8.7'
check "the same library, optional: goes on" says "About to release v9.8.7"

LOADS="$(loads 15.0 $SYSTEM; loads 16.0 $SYSTEM)" release y 'echo 9.8.7' 'echo 9.8.7'
check "one architecture needs another macOS than 15.0: stops before signing" stopped_before_signing
check "... and says which" says "16.0"

LOADS="$(loads 15.0 $SYSTEM)" release y 'echo 9.8.7' 'echo 9.8.7'
check "one architecture does not say which macOS it needs: stops before signing" stopped_before_signing

LOADS="" release y 'echo 9.8.7' 'echo 9.8.7'
check "nothing can be read about it: stops before signing" stopped_before_signing

release n 'cat; echo 9.8.7' 'echo 9.8.7'
check "the answer to the question is not fed to the binaries" says "About to release v9.8.7"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
