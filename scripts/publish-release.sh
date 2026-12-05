#!/bin/bash
#
# Publishes a release's files on the local GitLab, where zones-web's deploy
# fetches them:
#
#   ./scripts/publish-release.sh --version 1.2.0
#
# Run it after release.sh, from a checkout holding that release's appcast.xml
# and build/ output, on a machine with glab-local (GitLab's CLI, signed in),
# once the tag v<version> is on GitLab. It uploads appcast.xml and every file
# the feed points at to the project's generic package registry under
# zones/<version>/, then creates the GitLab release v<version> with a link to
# each. Every file the feed names is published, not only this version's: the
# site serves exactly what the newest release carries, and an enclosure with
# no file behind it breaks updates for whoever needs that delta.
#
# GitHub Releases used to carry these files. GitHub is retired here.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="${ZONES_GITLAB_PROJECT:-sean-rowe/Zones}"
GITLAB_CLI="${ZONES_GITLAB_CLI:-glab-local}"
GITLAB_URL="${ZONES_GITLAB_URL:-http://office:8929}"
PACKAGE_NAME="zones"
FEED="appcast.xml"
BUILD_DIR="build"
VERSION_REGEX='^[0-9]+\.[0-9]+\.[0-9]+$'
# The feed's files: each <enclosure>'s url attribute (DMGs and deltas), and
# the text of any <sparkle:releaseNotesLink> element. Anything else that looks
# like a URL, such as a link inside a description, is not a file to publish.
ENCLOSURE_URL_REGEX='<enclosure[^>]*[[:space:]]url="[^"]*"'
NOTES_LINK_REGEX='<sparkle:releaseNotesLink[^>]*>[^<]*<'
DMG_REGEX='^Zones-[0-9.]+\.dmg$'

VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            VERSION="${2:-}"
            shift $(( $# > 1 ? 2 : 1 )) ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

if [[ ! "$VERSION" =~ $VERSION_REGEX ]]; then
    echo "publish-release.sh requires --version X.Y.Z" >&2
    exit 1
fi

# The file names the feed points at, enclosures in feed order (newest item
# first), then linked release notes.
feed_files() {
    {
        grep -oE "$ENCLOSURE_URL_REGEX" "$FEED" | sed -E 's/.*[[:space:]]url="//; s/"$//' || true
        grep -oE "$NOTES_LINK_REGEX" "$FEED" | sed -E 's/^<[^>]*>//; s/<$//' || true
    } | sed -E 's#.*/##' | awk '!seen[$0]++'
}

# Stops unless every file the feed names exists in build/ and the feed's newest
# DMG is this version's, so a stale feed is never published under a new tag.
check_release_files() {
    local file newest_dmg=""

    if [[ ! -s "$FEED" ]]; then
        echo "no $FEED here; run release.sh first" >&2

        return 1
    fi

    while read -r file; do
        if [[ ! -f "$BUILD_DIR/$file" ]]; then
            echo "$FEED points at $file, but $BUILD_DIR/$file does not exist" >&2

            return 1
        fi

        if [[ -z "$newest_dmg" && "$file" =~ $DMG_REGEX ]]; then
            newest_dmg="$file"
        fi
    done < <(feed_files)

    if [[ "$newest_dmg" != "Zones-$VERSION.dmg" ]]; then
        echo "$FEED's newest image is ${newest_dmg:-none}, not Zones-$VERSION.dmg" >&2

        return 1
    fi
}

# Uploads one file to the generic package registry under zones/<version>/.
upload() {
    local project="$1" name="$2" path="$3"

    echo "    $name"
    "$GITLAB_CLI" api --method PUT "projects/$project/packages/generic/$PACKAGE_NAME/$VERSION/$name" \
        --input "$path" >/dev/null
}

# Writes the release body: tag v<version>, one package link per file.
release_body() {
    local project="$1"
    shift

    printf '%s\n' "$@" | jq -R . | jq -s \
        --arg tag "v$VERSION" --arg name "$VERSION" \
        --arg base "$GITLAB_URL/api/v4/projects/$project/packages/generic/$PACKAGE_NAME/$VERSION/" \
        '{tag_name: $tag, name: $name,
          assets: {links: map({name: ., url: ($base + .), link_type: "package"})}}'
}

cd "$REPO_ROOT"
project="${PROJECT//\//%2F}"
check_release_files

if ! "$GITLAB_CLI" api "projects/$project/repository/tags/v$VERSION" >/dev/null; then
    echo "tag v$VERSION is not on GitLab; push it first" >&2
    exit 1
fi

# A second run for a published version would overwrite its files in the
# registry before GitLab refused the release, so it stops here instead. A run
# interrupted before the release was created can simply be run again.
if "$GITLAB_CLI" api "projects/$project/releases/v$VERSION" >/dev/null 2>&1; then
    echo "release v$VERSION already exists on GitLab; publish a new version instead" >&2
    exit 1
fi

files=("$FEED")

while read -r file; do
    files+=("$file")
done < <(feed_files)

# The release body is built before anything is uploaded, so a missing jq
# stops the run with the registry untouched.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if ! release_body "$project" "${files[@]}" > "$work/release.json"; then
    echo "could not build the release body; is jq installed?" >&2
    exit 1
fi

echo "==> uploading ${#files[@]} files to $PROJECT's package registry ($PACKAGE_NAME/$VERSION)"
upload "$project" "$FEED" "$FEED"

for file in "${files[@]:1}"; do
    upload "$project" "$file" "$BUILD_DIR/$file"
done

echo "==> creating release v$VERSION"
"$GITLAB_CLI" api --method POST "projects/$project/releases" \
    --header "Content-Type: application/json" --input "$work/release.json" >/dev/null

echo
echo "published v$VERSION: $GITLAB_URL/$PROJECT/-/releases/v$VERSION"
echo "then deploy the site from the zones-web repository."
