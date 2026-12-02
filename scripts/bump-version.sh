#!/bin/sh
# bump-version.sh — update the SData version string in all tracked locations.
#
# Usage: bump-version.sh <new-version> <changelog-summary>
#
#   new-version        e.g. 0.3.4
#   changelog-summary  one-line description of changes for changelog entries
#
# The script updates ten locations across nine files, appends dated entries
# to sdata.spec and debian/changelog, then optionally builds, tests, commits,
# and tags.  All steps are confirmed before destructive actions.
#
# The confirmations need a terminal.  When stdin is not one (a pipe, a CI step,
# a tool that runs the script without a TTY) every prompt takes its default
# (N / skip) immediately instead of blocking forever: the files are updated
# and nothing is built, committed, tagged, or archived.  Piped answers
# (e.g. `echo y | bump-version.sh ...`) are therefore ignored.

set -e

# Where prompt answers come from; see the header note.
if [ -t 0 ]; then
    ANSWERS=/dev/stdin
else
    ANSWERS=/dev/null
    echo "Note: stdin is not a terminal; prompts below take their defaults (no build, commit, tag, or archive)." >&2
fi

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd)

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
if [ $# -lt 2 ]; then
    echo "Usage: $(basename "$0") <new-version> <changelog-summary>" >&2
    echo "  e.g. $(basename "$0") 0.3.4 \"Fix foo; add bar.\"" >&2
    exit 1
fi

NEW_VER="$1"
SUMMARY="$2"

# Validate version format (N.N.N)
case "$NEW_VER" in
    [0-9]*.[0-9]*.[0-9]*)  ;;
    *)
        echo "Error: version must be in N.N.N format (got '$NEW_VER')" >&2
        exit 1
        ;;
esac

MAJOR=$(echo "$NEW_VER" | cut -d. -f1)
MINOR=$(echo "$NEW_VER" | cut -d. -f2)
PATCH=$(echo "$NEW_VER" | cut -d. -f3)

# Detect current version from the canonical source (numeric constants)
OLD_MAJOR=$(grep 'Version_Major' "$ROOT/src/sdata-version.ads" \
            | grep -o '[0-9]*;' | tr -d ';')
OLD_MINOR=$(grep 'Version_Minor' "$ROOT/src/sdata-version.ads" \
            | grep -o '[0-9]*;' | tr -d ';')
OLD_PATCH=$(grep 'Version_Patch' "$ROOT/src/sdata-version.ads" \
            | grep -o '[0-9]*;' | tr -d ';')
OLD_VER="$OLD_MAJOR.$OLD_MINOR.$OLD_PATCH"

case "$OLD_VER" in
    [0-9]*.[0-9]*.[0-9]*)  ;;
    *)
        echo "Error: could not detect current version from sdata-version.ads (got '$OLD_VER')" >&2
        exit 1
        ;;
esac

if [ "$OLD_VER" = "$NEW_VER" ]; then
    echo "Error: new version ($NEW_VER) is the same as the current version" >&2
    exit 1
fi

TODAY=$(date +%Y-%m-%d)
RPM_DATE=$(date +"%a %b %d %Y")
DEB_DATE=$(date +"%a, %d %b %Y %H:%M:%S %z")
MAINTAINER="John L. Ries <john@theyarnbard.com>"

echo "Bumping $OLD_VER -> $NEW_VER"
echo "Summary: $SUMMARY"
echo ""

# ---------------------------------------------------------------------------
# Helper: in-place sed that works on both GNU and BSD sed.
# The tmp+rename pattern creates "$2.tmp" with default umask, which would
# silently drop the executable bit from scripts like slackware/sdata.SlackBuild.
# Detect +x on the original and reapply after the rename.
# ---------------------------------------------------------------------------
sedi() {
    if [ -x "$2" ]; then was_exec=1; else was_exec=0; fi
    sed "$1" "$2" > "$2.tmp" && mv "$2.tmp" "$2"
    [ "$was_exec" = 1 ] && chmod +x "$2"
    return 0
}

# ---------------------------------------------------------------------------
# 1. sdata-version.ads  (update the three numeric constants; Version_Str is derived)
# ---------------------------------------------------------------------------
FILE="$ROOT/src/sdata-version.ads"
sedi "s/Version_Major : constant Natural := [0-9]*/Version_Major : constant Natural := $MAJOR/" "$FILE"
sedi "s/Version_Minor : constant Natural := [0-9]*/Version_Minor : constant Natural := $MINOR/" "$FILE"
sedi "s/Version_Patch : constant Natural := [0-9]*/Version_Patch : constant Natural := $PATCH/" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 2. Makefile
# ---------------------------------------------------------------------------
FILE="$ROOT/Makefile"
sedi "s/^VERSION[[:space:]]*:=.*/VERSION          := $NEW_VER/" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 3. alire.toml
# ---------------------------------------------------------------------------
FILE="$ROOT/alire.toml"
sedi "s/^version = \"$OLD_VER\"/version = \"$NEW_VER\"/" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 4. slackware/sdata.SlackBuild
# ---------------------------------------------------------------------------
FILE="$ROOT/slackware/sdata.SlackBuild"
sedi "s/VERSION=\${VERSION:-$OLD_VER}/VERSION=\${VERSION:-$NEW_VER}/" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 5. slackware/sdata.info
# ---------------------------------------------------------------------------
FILE="$ROOT/slackware/sdata.info"
sedi "s/^VERSION=\"$OLD_VER\"/VERSION=\"$NEW_VER\"/" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 6. man/man1/sdata.1
# ---------------------------------------------------------------------------
FILE="$ROOT/man/man1/sdata.1"
sedi "s/\"sdata $OLD_VER\"/\"sdata $NEW_VER\"/" "$FILE"
sedi "s/\"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\" \"sdata /\"$TODAY\" \"sdata /" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 7. README.md  (version strings in example output and filenames)
# ---------------------------------------------------------------------------
FILE="$ROOT/README.md"
# Use a loop to avoid sed extended-regex portability issues with dots
OLD_ESC=$(echo "$OLD_VER" | sed 's/\./\\./g')
NEW_ESC="$NEW_VER"
sed "s/$OLD_ESC/$NEW_ESC/g" "$FILE" > "$FILE.tmp" && mv "$FILE.tmp" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 8. sdata.spec — version field + new changelog entry
# ---------------------------------------------------------------------------
FILE="$ROOT/sdata.spec"
sedi "s/^Version:[[:space:]]*.*/Version:        $NEW_VER/" "$FILE"
# Prepend new changelog entry after the %changelog line using a temp file
# to avoid shell escape issues with embedded newlines.
awk -v date="$RPM_DATE" -v maint="$MAINTAINER" \
    -v ver="$NEW_VER" -v summary="$SUMMARY" '
    /^%changelog/ { print; print "* " date " " maint " - " ver "-1"; print "- " summary; print ""; next }
    { print }
' "$FILE" > "$FILE.tmp" && mv "$FILE.tmp" "$FILE"
echo "  updated $FILE"

# ---------------------------------------------------------------------------
# 9. debian/changelog — prepend new entry
# ---------------------------------------------------------------------------
FILE="$ROOT/debian/changelog"
# Write new entry to a temp file then concatenate with existing changelog.
TMPENTRY=$(mktemp)
cat > "$TMPENTRY" <<DEBEOF
sdata ($NEW_VER-1) unstable; urgency=medium

  * $SUMMARY

 -- $MAINTAINER  $DEB_DATE

DEBEOF
cat "$TMPENTRY" "$FILE" > "$FILE.tmp" && mv "$FILE.tmp" "$FILE"
rm -f "$TMPENTRY"
echo "  updated $FILE"

echo ""

# ---------------------------------------------------------------------------
# Verify no old version strings remain in tracked files
# ---------------------------------------------------------------------------
REMAINING=$(grep -rl "$OLD_VER" \
    "$ROOT/src/sdata-version.ads" \
    "$ROOT/Makefile" \
    "$ROOT/alire.toml" \
    "$ROOT/slackware/sdata.SlackBuild" \
    "$ROOT/slackware/sdata.info" \
    "$ROOT/man/man1/sdata.1" \
    "$ROOT/README.md" \
    "$ROOT/sdata.spec" \
    "$ROOT/debian/changelog" \
    2>/dev/null) || true

if [ -n "$REMAINING" ]; then
    echo "Warning: old version string '$OLD_VER' still present in:"
    echo "$REMAINING" | sed 's/^/  /'
    echo "These may be legitimate historical entries (e.g. changelogs)."
    echo ""
fi

# ---------------------------------------------------------------------------
# Optional: build and test
# ---------------------------------------------------------------------------
printf 'Run make build and make check? [y/N] '
read -r RUN_TESTS < "$ANSWERS" || true
case "$RUN_TESTS" in
    [yY]*)
        cd "$ROOT"
        make build
        make check
        ;;
esac

echo ""

# ---------------------------------------------------------------------------
# Optional: commit and tag
# ---------------------------------------------------------------------------
printf 'Commit and tag v%s? [y/N] ' "$NEW_VER"
read -r DO_COMMIT < "$ANSWERS" || true
case "$DO_COMMIT" in
    [yY]*)
        cd "$ROOT"
        git add \
            src/sdata-version.ads \
            Makefile \
            alire.toml \
            slackware/sdata.SlackBuild \
            slackware/sdata.info \
            "man/man1/sdata.1" \
            README.md \
            sdata.spec \
            debian/changelog
        git commit -m "Bump version to $NEW_VER"
        git tag -a "v$NEW_VER" -m "Version $NEW_VER"
        echo "Tagged v$NEW_VER"

        # Post-tag bookkeeping.  Prompts only -- nothing here happens unless
        # you answer.  A shipped workstream left in .ssd/current.yml's
        # `active:` list misleads the next session (milestone 2026-09-19,
        # SK-2), so offer to archive it while the release is fresh.
        # .ssd/ is local and gitignored: silently skipped where it is absent.
        if [ -f "$ROOT/.ssd/current.yml" ] && command -v python3 >/dev/null 2>&1; then
            ACTIVE=$(python3 "$ROOT/scripts/ssd-archive.py" --list 2>/dev/null) || ACTIVE=""
            if [ -n "$ACTIVE" ]; then
                echo ""
                echo "Active SSD workstreams in .ssd/current.yml:"
                echo "$ACTIVE" | sed 's/^/  /'
                printf 'Archive one now (type its slug, Enter to skip)? '
                read -r ARCH_SLUG < "$ANSWERS" || true
                if [ -n "${ARCH_SLUG:-}" ]; then
                    printf 'One-line landing note (Enter for none): '
                    read -r ARCH_NOTE < "$ANSWERS" || true
                    if [ -n "${ARCH_NOTE:-}" ]; then
                        python3 "$ROOT/scripts/ssd-archive.py" "$ARCH_SLUG" --landed "$ARCH_NOTE" \
                            || echo "Archive failed; edit .ssd/current.yml by hand."
                    else
                        python3 "$ROOT/scripts/ssd-archive.py" "$ARCH_SLUG" \
                            || echo "Archive failed; edit .ssd/current.yml by hand."
                    fi
                fi
            fi
        fi

        # sdata-core's consumer-tests.yml validates against a pinned sdata tag
        # that only moves when someone remembers (milestone SK-3).  Say so when
        # the pin trails this release; do not edit another repo from here.
        PIN=$(sed -n 's/^[[:space:]]*ref:[[:space:]]*\(v[0-9][0-9.]*\).*/\1/p' \
              "$ROOT/../sdata-core/.github/workflows/consumer-tests.yml" 2>/dev/null | head -1)
        if [ -n "$PIN" ] && [ "$PIN" != "v$NEW_VER" ]; then
            echo ""
            echo "Reminder: sdata-core's consumer-tests.yml pins sdata $PIN; this release is v$NEW_VER."
            echo "  Bump that pin the next time sdata-core is released."
        fi
        ;;
esac
