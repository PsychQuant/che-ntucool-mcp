#!/bin/bash
# Keep the paths of the build machine out of a released binary. Copied unchanged from
# PsychQuant/che-things-mcp (issue 53 there).
#
# `swift build -c release` leaves absolute paths in two places: the debug entries of the symbol table
# (the source and object files, for a debugger) and the runtime search paths (LC_RPATH) of the Swift
# toolchains. They show the account name and the folders of whoever built the binary.
#
# Usage:
#   scripts/build-paths.sh remove <path/to/binary>   take both out, then sign ad-hoc
#   scripts/build-paths.sh check  <path/to/binary>   look for what is left
#
# Exit codes: 0 done, or nothing found; 1 `check` found a path; 2 it could not be done.
#
# `remove` changes the file, so it has to run before the real signature. The names of functions stay, so
# a crash report still shows them. The script needs only the Xcode command line tools and knows nothing
# about this project: it can be copied to another repository, into a folder that stands directly in the
# project folder.

set -euo pipefail
export LC_ALL=C
unset CDPATH

fail() { echo "Error: $*" >&2; exit 2; }

[[ $# -eq 2 ]] || fail "usage: $0 remove|check <path/to/binary>"
COMMAND="$1"
BINARY="$2"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || fail "could not find the project folder"
REAL_PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd -P)" || fail "could not find the project folder"   # another one behind a link
[[ -f "$BINARY" ]] || fail "binary not found at $BINARY"
ARCHS="$(lipo -archs "$BINARY" 2>/dev/null)" || fail "$BINARY is not a Mach-O binary"

# The search paths in the file $1 that a user's machine cannot have: all but those in /usr/lib and those
# that are relative to the binary (@loader_path, @executable_path). `-arch all`, because otool shows only
# one architecture when the file holds exactly the one of this Mac.
foreign_search_paths() {
    local commands
    commands="$(otool -arch all -l "$1" 2>&1)" || return 1
    # otool ends with 0 for a file that is cut off, and says so in its output.
    [[ "$commands" != *"past end of file"* && "$commands" != *"truncated or malformed"* ]] || return 1
    sed -nE '/cmd LC_RPATH$/,/ path /s/^ *path (.*) \(offset [0-9]+\)$/\1/p' <<< "$commands" \
        | awk '!/^@/ && !/^\/usr\/lib(\/|$)/ && !seen[$0]++'
}

# Everything printable that begins with one of the folders below, read from the raw bytes: `strings`
# leaves out the symbol table.
left_paths() {
    local folder status
    for folder in /Users/ /var/folders/ "${HOME:-}" "$PROJECT_DIR" "$REAL_PROJECT_DIR"; do
        [[ "$folder" == /?* ]] || continue
        folder="$(sed 's/[][\.*^$+?(){}|]/\\&/g' <<< "$folder")"
        status=0
        grep -aoE "${folder}[ -~]*" "$BINARY" || status=$?
        [[ $status -le 1 ]] || return 1
    done
}

case "$COMMAND" in
remove)
    # The new file takes the place of the old one, so a link would lose its target.
    [[ ! -L "$BINARY" ]] || fail "$BINARY is a link; give the file itself"
    WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/build-paths.XXXXXXXX")" || fail "could not make a folder for temporary files"
    trap 'rm -rf "$WORKDIR"' EXIT
    mkdir "$WORKDIR/slices" "$WORKDIR/whole" || fail "could not make a folder for temporary files"
    # One architecture after the other: their search paths can differ, and install_name_tool refuses a
    # path that one of them does not have.
    for arch in $ARCHS; do
        slice="$WORKDIR/slices/$arch"
        if [[ "$ARCHS" == *" "* ]]; then
            lipo -thin "$arch" "$BINARY" -output "$slice" || fail "could not read $arch of $BINARY"
        else
            cp "$BINARY" "$slice" || fail "could not copy $BINARY"
        fi
        strip -S "$slice" || fail "strip could not change $arch of $BINARY"
        # One at a time, because the same path can stand there twice.
        while true; do
            PATHS="$(foreign_search_paths "$slice")" || fail "could not read the search paths of $arch"
            [[ -n "$PATHS" ]] || break
            path="${PATHS%%$'\n'*}"
            install_name_tool -delete_rpath "$path" "$slice" || fail "could not take out the search path $path"
        done
    done
    RESULT="$WORKDIR/whole/$(basename "$BINARY")"
    if [[ "$ARCHS" == *" "* ]]; then
        lipo -create "$WORKDIR/slices"/* -output "$RESULT" || fail "could not put $BINARY together again"
    else
        mv "$WORKDIR/slices/$ARCHS" "$RESULT" || fail "could not put $BINARY together again"
    fi
    chmod "$(stat -f %Lp "$BINARY")" "$RESULT" || fail "could not set the permissions of $BINARY"
    # The changes break the signature of the linker, and arm64 does not run a binary without a valid one.
    codesign --force --sign - "$RESULT" || fail "could not sign $BINARY ad-hoc"
    # Only now, so that a failure before this step leaves the binary as it was. mv gives it a new inode: the kernel kills a
    # binary that was changed in place while its old signature is cached.
    mv -f "$RESULT" "$BINARY" || fail "could not replace $BINARY"
    ;;
check)
    TEXTS="$(left_paths)" || fail "could not read $BINARY"
    PATHS="$(foreign_search_paths "$BINARY")" || fail "could not read the search paths of $BINARY"
    FOUND="$(printf '%s\n%s\n' "$TEXTS" "$PATHS" | awk 'NF && !seen[$0]++')"
    if [[ -n "$FOUND" ]]; then
        echo "Error: $BINARY holds paths of this machine ($(wc -l <<< "$FOUND" | tr -d ' ') different). The first ones:" >&2
        sed -n '1,5s/^/         /p' <<< "$FOUND" >&2
        echo "       It must not be signed or published like this. \`$0 remove\` takes out debug entries and" >&2
        echo "       search paths; a path that is still there after it comes from the code or a dependency" >&2
        echo "       (for example #filePath)." >&2
        exit 1
    fi
    echo "  ✓ no path of the build machine in $(basename "$BINARY")"
    ;;
*)
    fail "usage: $0 remove|check <path/to/binary>"
    ;;
esac
