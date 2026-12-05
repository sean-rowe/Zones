#!/bin/bash
# Tests publish-release.sh against a stand-in glab-local that records every
# call, so no network is touched and nothing is published.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FAILURES=0
VERSION="1.2.0"
NEWER_VERSION="1.2.1"
OLD_DMG="Zones-1.1.0.dmg"
NEW_DMG="Zones-$VERSION.dmg"
DELTA="Zones120-110.delta"
PACKAGE_PATH="packages/generic/zones/$VERSION"

check() {
    if [[ "$2" == "$3" ]]; then
        echo "  ok: $1"
    else
        echo "  FAIL: $1 — expected '$3', got '$2'"
        FAILURES=$((FAILURES + 1))
    fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/release/build" "$WORK/release/scripts"
# The script publishes from the checkout it lives in, so the fake checkout
# gets a copy.
cp "$REPO_ROOT/scripts/publish-release.sh" "$WORK/release/scripts/"
LOG="$WORK/glab.log"

# Answers the tag lookup by $TAG_MODE and the release lookup by $RELEASE_MODE
# (present or missing), fails an upload when $UPLOAD_MODE is "broken", and
# accepts everything else.
cat > "$WORK/bin/glab-local" <<'SH'
#!/bin/bash
echo "$*" >> "$GLAB_LOG"

case "$*" in
    *"/repository/tags/"*)
        [[ "$TAG_MODE" == "present" ]] || { echo "404 Tag Not Found" >&2; exit 1; } ;;
    *"--method PUT"*"/packages/generic/"*)
        [[ "$UPLOAD_MODE" != "broken" ]] || { echo "500" >&2; exit 1; }
        echo '{"message":"201 Created"}' ;;
    *"/releases/v"*)
        [[ "$RELEASE_MODE" == "present" ]] || { echo "404 Not Found" >&2; exit 1; }
        echo '{"tag_name":"v1.2.0"}' ;;
    *"/releases"*)
        prev=""

        for arg in "$@"; do
            [[ "$prev" == "--input" ]] && cp "$arg" "$GLAB_RELEASE_BODY"
            prev="$arg"
        done ;;
esac
SH
chmod +x "$WORK/bin/glab-local"

# jq, which fails when $JQ_MODE is "broken", as if it were not installed.
REAL_JQ="$(command -v jq)"
cat > "$WORK/bin/jq" <<SH
#!/bin/bash
[[ "\${JQ_MODE:-ok}" != "broken" ]] || exit 127
exec "$REAL_JQ" "\$@"
SH
chmod +x "$WORK/bin/jq"

export GLAB_LOG="$LOG"
export GLAB_RELEASE_BODY="$WORK/release-body.json"

# Writes a feed whose newest item is $1, pointing at both DMGs and a delta.
# Its description quotes a url="..." that is not an enclosure and must not be
# treated as a file to publish.
write_feed() {
    cat > "$WORK/release/appcast.xml" <<XML
<rss><channel>
<item><sparkle:shortVersionString>$1</sparkle:shortVersionString>
<description><![CDATA[<a data-url="https://zones.pinyridgelabs.com/not-a-file.zip">x</a>]]></description>
<enclosure url="https://zones.pinyridgelabs.com/Zones-$1.dmg"/>
<sparkle:deltas><enclosure url="https://zones.pinyridgelabs.com/$DELTA"/></sparkle:deltas>
</item>
<item><enclosure url="https://zones.pinyridgelabs.com/$OLD_DMG"/></item>
</channel></rss>
XML
}

# Runs the script from the release checkout and prints its exit status.
publish() {
    : > "$LOG"
    rm -f "$GLAB_RELEASE_BODY"
    # env -u: a ZONES_GITLAB_* setting in the caller's shell must not point the
    # script at a real GitLab.
    (cd "$WORK/release" && env -u ZONES_GITLAB_CLI -u ZONES_GITLAB_PROJECT -u ZONES_GITLAB_URL \
        PATH="$WORK/bin:$PATH" TAG_MODE="${TAG_MODE:-present}" \
        UPLOAD_MODE="${UPLOAD_MODE:-ok}" RELEASE_MODE="${RELEASE_MODE:-missing}" \
        JQ_MODE="${JQ_MODE:-ok}" \
        "$WORK/release/scripts/publish-release.sh" "$@" >/dev/null 2>"$WORK/stderr")
    echo "$?"
}

uploads() {
    grep -c -- "--method PUT" "$LOG"
}

write_feed "$VERSION"
touch "$WORK/release/build/$NEW_DMG" "$WORK/release/build/$OLD_DMG" "$WORK/release/build/$DELTA"

# Case 1: no version, or a malformed one — refused before any call.
check "a missing --version is refused" "$(publish)" "1"
check "a malformed version is refused" "$(publish --version 1.0)" "1"
check "a refused version makes no GitLab call" "$(wc -l < "$LOG" | tr -d ' ')" "0"

# Case 2: a file the feed points at is missing — nothing is uploaded.
rm "$WORK/release/build/$DELTA"
check "a missing feed file is refused" "$(publish --version "$VERSION")" "1"
check "a missing feed file uploads nothing" "$(uploads)" "0"
check "the error names the missing file" "$(grep -c "$DELTA" "$WORK/stderr")" "1"
touch "$WORK/release/build/$DELTA"

# Case 3: the feed's newest item is another version — nothing is uploaded.
write_feed "$NEWER_VERSION"
touch "$WORK/release/build/Zones-$NEWER_VERSION.dmg"
check "a feed for another version is refused" "$(publish --version "$VERSION")" "1"
check "a feed for another version uploads nothing" "$(uploads)" "0"
rm "$WORK/release/build/Zones-$NEWER_VERSION.dmg"
write_feed "$VERSION"

# Case 4: the tag is not on GitLab — nothing is uploaded.
check "a tag missing from GitLab is refused" "$(TAG_MODE=missing publish --version "$VERSION")" "1"
check "a missing tag uploads nothing" "$(uploads)" "0"

# Case 5: a complete release — the feed and every file it names are uploaded,
# and the release links each one.
check "a complete release is published" "$(publish --version "$VERSION")" "0"
check "the feed and its three files are uploaded" "$(uploads)" "4"

for file in appcast.xml "$NEW_DMG" "$OLD_DMG" "$DELTA"; do
    check "$file is uploaded under zones/$VERSION" \
        "$(grep -c -- "--method PUT projects/sean-rowe%2FZones/$PACKAGE_PATH/$file " "$LOG")" "1"
done

check "the release is created for tag v$VERSION" \
    "$(jq -r '.tag_name' "$GLAB_RELEASE_BODY")" "v$VERSION"
check "the release links all four files" \
    "$(jq -r '[.assets.links[].name] | sort | join(" ")' "$GLAB_RELEASE_BODY")" \
    "$OLD_DMG $NEW_DMG $DELTA appcast.xml"
check "each link points at its package file" \
    "$(jq -r --arg p "/api/v4/projects/sean-rowe%2FZones/$PACKAGE_PATH/" \
        '[.assets.links[] | select(. as $l | $l.url | endswith($p + $l.name))] | length' "$GLAB_RELEASE_BODY")" "4"

# Case 6: an upload fails — the release is not created.
check "a failed upload stops the publish" "$(UPLOAD_MODE=broken publish --version "$VERSION")" "1"
check "a failed upload creates no release" \
    "$([[ -f "$GLAB_RELEASE_BODY" ]] && echo yes || echo no)" "no"

# Case 7: the release already exists on GitLab — its files are left alone.
check "an existing release is refused" "$(RELEASE_MODE=present publish --version "$VERSION")" "1"
check "an existing release uploads nothing" "$(uploads)" "0"
check "the error names the existing release" "$(grep -c "v$VERSION already exists" "$WORK/stderr")" "1"

# Case 8: the release body cannot be built (no jq) — nothing is uploaded.
check "an unbuildable release body stops the publish" "$(JQ_MODE=broken publish --version "$VERSION")" "1"
check "an unbuildable release body uploads nothing" "$(uploads)" "0"

# Case 9: the feed links release notes as Sparkle writes them, an element.
# The notes are published like any other file the feed names.
NOTES="Zones-$VERSION.html"
sed -i.bak "s#</channel>#<item><sparkle:releaseNotesLink>https://zones.pinyridgelabs.com/$NOTES</sparkle:releaseNotesLink></item></channel>#" \
    "$WORK/release/appcast.xml"
check "linked release notes missing from build/ are refused" "$(publish --version "$VERSION")" "1"
touch "$WORK/release/build/$NOTES"
check "a feed with linked release notes is published" "$(publish --version "$VERSION")" "0"
check "the linked release notes are uploaded" \
    "$(grep -c -- "--method PUT projects/sean-rowe%2FZones/$PACKAGE_PATH/$NOTES " "$LOG")" "1"

# Case 10: GitHub is retired, so no release script may still tell anyone to
# publish there.
check "no release script prints a gh release command" \
    "$(grep -l "gh release" "$REPO_ROOT"/scripts/*.sh | wc -l | tr -d ' ')" "0"

echo
if (( FAILURES )); then
    echo "$FAILURES failure(s)"
    exit 1
fi
echo "all passed"
