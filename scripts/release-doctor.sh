#!/bin/bash
#
# Is this machine ready to cut a notarized release?
#
#   ./scripts/release-doctor.sh
#
# Reports every gap at once instead of letting the pipeline die mid-way, and
# says exactly how to close each one. Exit 0 when a notarized release can be
# cut from here; exit 1 when anything is missing.
#
set -uo pipefail   # deliberately not -e: the job is to keep going and report

PROFILE="${NOTARY_PROFILE:-tack}"
missing=0
# Cleared when a release keychain exists but cannot be used.
keychain_usable=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=release-keychain.sh
source "$REPO_ROOT/scripts/release-keychain.sh"

say_ok()   { printf '  ✓ %s\n' "$1"; }
say_gap()  { printf '  ✗ %s\n' "$1"; missing=$((missing + 1)); }

echo "Zones release doctor"
echo "===================="

# ---- Xcode command line tools ------------------------------------------------
if xcrun --find notarytool >/dev/null 2>&1; then
    say_ok "Xcode command line tools with notarytool"
else
    say_gap "notarytool not found — install Xcode or the Command Line Tools (xcode-select --install)"
fi

# ---- Release keychain ---------------------------------------------------------
# Optional: without it a release runs only where the login keychain is
# unlocked, in a logged-in Terminal. With it, over SSH too.
if [[ ! -f "$RELEASE_KEYCHAIN" ]]; then
    say_ok "No release keychain; using the login keychain (run $RELEASE_KEYCHAIN_SETUP to release over SSH)"
elif unlock_release_keychain; then
    say_ok "Release keychain unlocked: $RELEASE_KEYCHAIN"
else
    say_gap "The release keychain is not unlocked and first on the search list (see above)"
    keychain_usable=0
fi

# Checks the Developer ID identity and the notarytool profile, in the release
# keychain when there is one, and says how to get whichever is missing.
check_identity_and_notary() {
    # ---- Developer ID Application identity ----------------------------------
    # Distribution outside the App Store needs this exact certificate type; an
    # Apple Development certificate signs builds that only run on enrolled
    # machines.
    DEV_ID="$(security find-identity -v -p codesigning "${RELEASE_KEYCHAINS[@]+"${RELEASE_KEYCHAINS[@]}"}" 2>/dev/null \
        | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)"/\1/' || true)"

    if [[ -n "$DEV_ID" ]]; then
        say_ok "Developer ID Application identity: $DEV_ID"
    else
        say_gap "No Developer ID Application certificate installed"
        cat <<'EOF'
      Create one (requires a paid Apple Developer membership):
        Xcode > Settings > Accounts > (your team) > Manage Certificates
        > + > Developer ID Application
      or on the web: developer.apple.com > Certificates > + > Developer ID Application.
EOF
    fi

    # ---- Team ID, for guidance below ----------------------------------------
    # Prefer the team of the Developer ID identity itself; with several teams'
    # certificates installed, the first identity is not necessarily the one
    # that will sign releases.
    TEAM_ID="$(security find-identity -v -p codesigning "${RELEASE_KEYCHAINS[@]+"${RELEASE_KEYCHAINS[@]}"}" 2>/dev/null \
        | grep "Developer ID Application" \
        | sed -nE 's/.*\(([A-Z0-9]{10})\)".*/\1/p' | head -1 || true)"

    if [[ -z "$TEAM_ID" ]]; then
        TEAM_ID="$(security find-identity -v -p codesigning "${RELEASE_KEYCHAINS[@]+"${RELEASE_KEYCHAINS[@]}"}" 2>/dev/null \
            | sed -nE 's/.*\(([A-Z0-9]{10})\)".*/\1/p' | head -1 || true)"
    fi

    TEAM_ID="${TEAM_ID:-<your team id>}"

    # ---- Notarytool credentials ---------------------------------------------
    if xcrun notarytool history --keychain-profile "$PROFILE" "${RELEASE_KEYCHAIN_ARGS[@]+"${RELEASE_KEYCHAIN_ARGS[@]}"}" >/dev/null 2>&1; then
        say_ok "notarytool credentials stored under profile \"$PROFILE\""
    else
        say_gap "No notarytool credentials under profile \"$PROFILE\""
        cat <<EOF
      Store them once (interactive; the password is an app-specific password
      from appleid.apple.com > Sign-In and Security):
        xcrun notarytool store-credentials "$PROFILE"$(release_keychain_flag) \\
            --apple-id "<your Apple ID>" \\
            --team-id "$TEAM_ID" \\
            --password "<app-specific password>"
EOF
    fi
}

# Without a usable release keychain these checks would read the login keychain
# instead, and could pass on a Mac that cannot release over SSH.
if (( keychain_usable )); then
    check_identity_and_notary
else
    say_gap "Developer ID identity and notarytool profile not checked until the release keychain can be used"
fi

# ---- Sparkle update-signing key --------------------------------------------
# Only needed beside a release keychain: without one, generate_appcast reads
# the key from the login keychain as it always has.
if [[ -f "$RELEASE_KEYCHAIN" ]]; then
    if [[ -r "$RELEASE_SPARKLE_KEY_FILE" ]]; then
        say_ok "Sparkle update-signing key file: $RELEASE_SPARKLE_KEY_FILE"
    else
        say_gap "No Sparkle update-signing key file at $RELEASE_SPARKLE_KEY_FILE; the appcast cannot be signed over SSH"
        cat <<EOF
      Export it once, in Terminal at this Mac (it reads the login keychain):
        .build/artifacts/sparkle/Sparkle/bin/generate_keys -x "$RELEASE_SPARKLE_KEY_FILE"
        chmod 600 "$RELEASE_SPARKLE_KEY_FILE"
EOF
    fi
fi

echo
if [[ "$missing" -eq 0 ]]; then
    echo "Ready: ./scripts/release.sh --version <X.Y.Z> will produce a notarized DMG."
    exit 0
else
    echo "$missing gap(s) above must be closed before a notarized release."
    exit 1
fi
