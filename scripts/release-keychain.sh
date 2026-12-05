#!/bin/bash
#
# Sourced by build-app.sh, make-dmg.sh, notarize.sh, make-appcast.sh and
# release-doctor.sh; not run directly.
#
# The login keychain is locked in an SSH session, so a release cut over SSH
# could neither sign nor notarize. Tack's setup-release-keychain.sh, run once
# at the Mac, copies the Developer ID identity and the notarytool profile into
# a keychain of their own, with a random password kept in a file only this
# user can read, and exports Sparkle's update-signing key to a file. Zones
# signs with the same Developer ID, notarizes with the same "tack" profile and
# signs its appcast with the same Sparkle key, so it reads that same keychain
# and those same files: there is nothing to set up for Zones itself. Each
# release unlocks the keychain and points codesign, security and notarytool at
# it. Without one, everything reads the login keychain, exactly as before.

# Every script that sources this one already sets pipefail; set here as well so
# a pipeline in this file never hides a failure whoever sources it.
set -o pipefail

RELEASE_KEYCHAIN="${ZONES_RELEASE_KEYCHAIN:-$HOME/Library/Keychains/tack-release.keychain-db}"
RELEASE_KEYCHAIN_PASSWORD_FILE="${ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE:-$HOME/.config/tack-release/keychain-password}"
# The setup lives in the Tack repository; Zones has no setup of its own.
RELEASE_KEYCHAIN_SETUP="Tack's scripts/setup-release-keychain.sh (sean-rowe/Tack) at the Mac"
# Sparkle's update-signing (EdDSA) key, as a file: Sparkle otherwise reads it
# from the login keychain, which an SSH session cannot open.
RELEASE_SPARKLE_KEY_FILE="${ZONES_RELEASE_SPARKLE_KEY_FILE:-$HOME/.config/tack-release/sparkle-ed-key}"

# --keychain <path> for codesign and notarytool; empty when there is no
# release keychain.
RELEASE_KEYCHAIN_ARGS=()
# The keychain alone, for security's commands, which take it as an operand.
RELEASE_KEYCHAINS=()

# Prints the user's keychain search list, one path per line, first first.
user_keychains() {
    security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/'
}

# Prints the command that puts the release keychain first on the user's
# search list, ahead of every other keychain already on it.
release_keychain_first_command() {
    local keychain command="security list-keychains -d user -s \"$RELEASE_KEYCHAIN\""

    while read -r keychain; do
        if [[ -n "$keychain" && "$keychain" != "$RELEASE_KEYCHAIN" ]]; then
            command+=" \"$keychain\""
        fi
    done < <(user_keychains)

    printf '%s\n' "$command"
}

# Unlocks the release keychain when one is set up and fills
# RELEASE_KEYCHAIN_ARGS and RELEASE_KEYCHAINS to point at it. With no release
# keychain both stay empty.
#
# Returns 0 when there is no release keychain or it is now unlocked, and 1,
# saying why on standard error, when it exists but cannot be unlocked or is
# not first on the search list: a release must not quietly fall back to the
# login keychain it cannot read. The order matters because codesign, run over
# SSH, fails with errSecInternalComponent while the locked login keychain
# comes first, even when told which keychain to sign from.
unlock_release_keychain() {
    RELEASE_KEYCHAIN_ARGS=()
    RELEASE_KEYCHAINS=()

    if [[ ! -f "$RELEASE_KEYCHAIN" ]]; then
        return 0
    fi

    if [[ ! -r "$RELEASE_KEYCHAIN_PASSWORD_FILE" ]]; then
        echo "the release keychain $RELEASE_KEYCHAIN has no readable password file at" \
             "$RELEASE_KEYCHAIN_PASSWORD_FILE; delete the keychain and run $RELEASE_KEYCHAIN_SETUP again" >&2

        return 1
    fi

    if ! security unlock-keychain -p "$(< "$RELEASE_KEYCHAIN_PASSWORD_FILE")" "$RELEASE_KEYCHAIN" >/dev/null 2>&1; then
        echo "could not unlock the release keychain $RELEASE_KEYCHAIN with the password in" \
             "$RELEASE_KEYCHAIN_PASSWORD_FILE; delete the keychain and run $RELEASE_KEYCHAIN_SETUP again" >&2

        return 1
    fi

    if [[ "$(user_keychains | head -1)" != "$RELEASE_KEYCHAIN" ]]; then
        echo "the release keychain $RELEASE_KEYCHAIN must come first on the keychain search list," \
             "or codesign cannot sign over SSH; put it first with:" >&2
        echo "  $(release_keychain_first_command)" >&2

        return 1
    fi

    RELEASE_KEYCHAIN_ARGS=(--keychain "$RELEASE_KEYCHAIN")
    RELEASE_KEYCHAINS=("$RELEASE_KEYCHAIN")
}

# Prints the --keychain option a printed notarytool command needs so that
# following it stores the profile where the release reads it: empty when no
# release keychain is in use.
release_keychain_flag() {
    if (( ${#RELEASE_KEYCHAIN_ARGS[@]} )); then
        printf ' --keychain "%s"' "$RELEASE_KEYCHAIN"
    fi
}
