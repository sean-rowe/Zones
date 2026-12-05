#!/bin/bash
# Tests make-appcast.sh from a fake checkout. A stand-in generate_appcast
# writes the feed in $FEED_FILE and, as the real one does, moves the files in
# $RETIRE into build/old_updates even when the feed still names them.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FAILURES=0
NEW_VERSION="1.2.0"
OLDER_VERSION="1.1.0"
NEW_DMG="Zones-$NEW_VERSION.dmg"
NEW_DELTA="Zones120-110.delta"
LISTED_RETIRED_DELTA="Zones100-90.delta"
UNLISTED_RETIRED_DELTA="Zones95-90.delta"
RETIRED_DIR="build/old_updates"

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
CHECKOUT="$WORK/checkout"
mkdir -p "$CHECKOUT/scripts" "$CHECKOUT/.build/artifacts/sparkle/bin" "$CHECKOUT/packaging/release-notes"
cp "$REPO_ROOT/scripts/make-appcast.sh" "$REPO_ROOT/scripts/release-keychain.sh" "$CHECKOUT/scripts/"

cat > "$CHECKOUT/.build/artifacts/sparkle/bin/generate_appcast" <<'SH'
#!/bin/bash
cp "$FEED_FILE" appcast.xml
mkdir -p build/old_updates

for file in $RETIRE; do
    mv "build/$file" build/old_updates/
done
SH
chmod +x "$CHECKOUT/.build/artifacts/sparkle/bin/generate_appcast"

# Writes a feed whose newest item is $NEW_VERSION and whose older item still lists
# a delta from a build older than any item, plus whatever names follow.
write_feed() {
    {
        echo '<rss><channel>'
        echo "<item><title>$NEW_VERSION</title><enclosure url=\"https://zones.pinyridgelabs.com/$NEW_DMG\"/>"
        echo "<sparkle:deltas><enclosure url=\"https://zones.pinyridgelabs.com/$NEW_DELTA\"/></sparkle:deltas></item>"
        echo "<item><title>$OLDER_VERSION</title><sparkle:deltas>"

        for name in "$LISTED_RETIRED_DELTA" "$@"; do
            echo "<enclosure url=\"https://zones.pinyridgelabs.com/$name\"/>"
        done

        echo '</sparkle:deltas></item></channel></rss>'
    } > "$WORK/feed.xml"
}

# Puts a fresh build/ in the checkout: the new image and delta, and two old
# deltas, each holding its own name so a copy can be told from an empty file.
reset_build() {
    rm -rf "$CHECKOUT/build" "$CHECKOUT/appcast.xml"
    mkdir -p "$CHECKOUT/build"

    for name in "$NEW_DMG" "$NEW_DELTA" "$LISTED_RETIRED_DELTA" "$UNLISTED_RETIRED_DELTA"; do
        echo "$name" > "$CHECKOUT/build/$name"
    done
}

# Runs make-appcast.sh in the checkout and prints its exit status.
make_appcast() {
    (cd "$CHECKOUT" && env -u ZONES_RELEASE_SPARKLE_KEY_FILE \
        FEED_FILE="$WORK/feed.xml" RETIRE="$LISTED_RETIRED_DELTA $UNLISTED_RETIRED_DELTA" \
        ZONES_RELEASE_SPARKLE_KEY_FILE="$WORK/no-key" \
        ./scripts/make-appcast.sh > "$WORK/out" 2> "$WORK/stderr")
    echo "$?"
}

# Case 1: generate_appcast retires a delta the feed still lists — it is put
# back in build/, unchanged, and one the feed no longer lists stays retired.
write_feed
reset_build
check "make-appcast succeeds" "$(make_appcast)" "0"
check "a retired file the feed lists is back in build/" \
    "$(cat "$CHECKOUT/build/$LISTED_RETIRED_DELTA" 2>/dev/null)" "$LISTED_RETIRED_DELTA"
check "a retired file the feed no longer lists stays out of build/" \
    "$([[ -e "$CHECKOUT/build/$UNLISTED_RETIRED_DELTA" ]] && echo yes || echo no)" "no"
check "the retired copy is kept in $RETIRED_DIR" \
    "$([[ -e "$CHECKOUT/$RETIRED_DIR/$LISTED_RETIRED_DELTA" ]] && echo yes || echo no)" "yes"

# Case 2: the feed names a file that is in neither folder — stop, naming it,
# and print no publish command.
MISSING_DELTA="Zones100-85.delta"
write_feed "$MISSING_DELTA"
reset_build
check "a feed file in neither folder stops make-appcast" "$(make_appcast)" "1"
check "the error names the missing file" "$(grep -c "$MISSING_DELTA" "$WORK/stderr")" "1"
check "no publish command is printed" "$(grep -c "publish-release.sh" "$WORK/out")" "0"

echo
if (( FAILURES )); then
    echo "$FAILURES failure(s)"
    exit 1
fi
echo "all passed"
