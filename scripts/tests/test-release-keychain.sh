#!/bin/bash
# Tests release-keychain.sh, release-doctor.sh and make-appcast.sh without
# macOS: a stand-in `security` records how it was called, prints the search
# list in $SEARCH_LIST, and succeeds or fails on $UNLOCK_MODE. Zones has no
# setup of its own: it reads the keychain and files Tack's
# setup-release-keychain.sh made, so its errors name that script.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FAILURES=0
SECRET="keychain-secret-$RANDOM"
SETUP_SCRIPT="setup-release-keychain.sh"
SETUP_REPO="sean-rowe/Tack"
DEVELOPER_ID_HASH="0123456789ABCDEF0123456789ABCDEF01234567"
DEVELOPMENT_HASH="1111111111111111111111111111111111111111"
TLS_HASH="2222222222222222222222222222222222222222"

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
mkdir -p "$WORK/bin"
LOG="$WORK/security.log"

# find-identity behaves as macOS does: with -p codesigning it lists only the
# identities that can sign code; without a policy it lists every identity,
# such as a TLS one that cannot.
cat > "$WORK/bin/security" <<'SH'
#!/bin/bash
echo "$*" >> "$SECURITY_LOG"

if [[ "$1" == "find-identity" ]]; then
    echo "  1) $DEVELOPER_ID_HASH \"Developer ID Application: Test (TEAM123456)\""
    echo "  2) $DEVELOPMENT_HASH \"Apple Development: Test (TEAM123456)\""

    if [[ "$*" != *"-p codesigning"* ]]; then
        echo "  3) $TLS_HASH \"localhost\""
    fi

    exit 0
fi

if [[ "$1" == "list-keychains" && "$*" != *" -s "* ]]; then
    for keychain in $SEARCH_LIST; do
        echo "    \"$keychain\""
    done

    exit 0
fi

[[ "$UNLOCK_MODE" == "ok" ]]
SH
chmod +x "$WORK/bin/security"

# notarytool finds a stored profile only when $NOTARY_MODE is "stored";
# everything else xcrun is asked succeeds.
cat > "$WORK/bin/xcrun" <<'SH'
#!/bin/bash
[[ "$1 $2" != "notarytool history" || "${NOTARY_MODE:-missing}" == "stored" ]]
SH
chmod +x "$WORK/bin/xcrun"

export SECURITY_LOG="$LOG" DEVELOPER_ID_HASH DEVELOPMENT_HASH TLS_HASH
export ZONES_RELEASE_KEYCHAIN="$WORK/tack-release.keychain-db"
export ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE="$WORK/keychain-password"
LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# The release keychain first, as setup leaves it.
export SEARCH_LIST="$ZONES_RELEASE_KEYCHAIN $LOGIN_KEYCHAIN"

# Runs unlock_release_keychain in a fresh shell and prints its status, the
# keychain arguments it left, and everything it wrote to standard error.
run_unlock() {
    : > "$LOG"
    PATH="$WORK/bin:$PATH" UNLOCK_MODE="$1" bash -c '
        source "$1/scripts/release-keychain.sh"
        unlock_release_keychain 2> "$2/stderr"
        status=$?
        echo "$status|${RELEASE_KEYCHAIN_ARGS[*]-}|${RELEASE_KEYCHAINS[*]-}"
    ' _ "$REPO_ROOT" "$WORK"
}

# Case 0: with no overrides, Zones reads the keychain, password file and
# Sparkle key that Tack's setup made: they already hold everything Zones signs
# and notarizes with, so Zones needs no keychain of its own.
defaults="$(HOME="$WORK/home" env -u ZONES_RELEASE_KEYCHAIN -u ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE \
    -u ZONES_RELEASE_SPARKLE_KEY_FILE bash -c '
        source "$1/scripts/release-keychain.sh"
        echo "$RELEASE_KEYCHAIN|$RELEASE_KEYCHAIN_PASSWORD_FILE|$RELEASE_SPARKLE_KEY_FILE"
    ' _ "$REPO_ROOT")"
check "Zones defaults to Tack's release keychain and files" "$defaults" \
    "$WORK/home/Library/Keychains/tack-release.keychain-db|$WORK/home/.config/tack-release/keychain-password|$WORK/home/.config/tack-release/sparkle-ed-key"

# Case 1: no release keychain — the login keychain is used as before.
result="$(run_unlock ok)"
check "no release keychain succeeds with no keychain arguments" "$result" "0||"
check "no release keychain is never unlocked" "$(grep -c unlock-keychain "$LOG")" "0"

# Case 2: keychain and password file present — it is unlocked and pointed at.
touch "$ZONES_RELEASE_KEYCHAIN"
printf '%s\n' "$SECRET" > "$ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE"
result="$(run_unlock ok)"
check "a release keychain is unlocked and passed on" "$result" \
    "0|--keychain $ZONES_RELEASE_KEYCHAIN|$ZONES_RELEASE_KEYCHAIN"
check "the unlock names the release keychain" \
    "$(grep -c "unlock-keychain -p $SECRET $ZONES_RELEASE_KEYCHAIN" "$LOG")" "1"
check "the password is not printed" "$(cat "$WORK/stderr")$result" \
    "0|--keychain $ZONES_RELEASE_KEYCHAIN|$ZONES_RELEASE_KEYCHAIN"

# Case 3: the unlock fails — stop, rather than fall back to a locked login
# keychain, and name the setup script.
result="$(run_unlock fail)"
check "a failed unlock returns 1 with no keychain arguments" "$result" "1||"
check "a failed unlock names Tack's setup script" \
    "$(grep "$SETUP_SCRIPT" "$WORK/stderr" | grep -c "$SETUP_REPO")" "1"
check "a failed unlock does not print the password" \
    "$(grep -c "$SECRET" "$WORK/stderr")" "0"

# Case 4: the keychain exists but its password file is gone.
rm "$ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE"
result="$(run_unlock ok)"
check "a missing password file returns 1" "$result" "1||"
check "a missing password file names Tack's setup script" \
    "$(grep "$SETUP_SCRIPT" "$WORK/stderr" | grep -c "$SETUP_REPO")" "1"

# Case 5: the release keychain is not first on the search list. Over SSH,
# codesign then fails with errSecInternalComponent, so stop before signing and
# print the command that puts it back first.
printf '%s\n' "$SECRET" > "$ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE"
result="$(SEARCH_LIST="$LOGIN_KEYCHAIN $ZONES_RELEASE_KEYCHAIN" run_unlock ok)"
check "a release keychain behind the login keychain returns 1" "$result" "1||"
check "the error gives the command that puts it first" \
    "$(grep -c -- "list-keychains -d user -s \"$ZONES_RELEASE_KEYCHAIN\" \"$LOGIN_KEYCHAIN\"" "$WORK/stderr")" "1"
result="$(SEARCH_LIST="$LOGIN_KEYCHAIN" run_unlock ok)"
check "a release keychain off the search list returns 1" "$result" "1||"
rm "$ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE"

# The doctor, with a release keychain whose notary profile is missing: the
# command it prints must store the profile in the release keychain, or
# following it changes nothing. Without the Sparkle key file the appcast
# cannot be signed over SSH, so that is a gap too.
SPARKLE_KEY_NAME="sparkle-ed-key"
export ZONES_RELEASE_SPARKLE_KEY_FILE="$WORK/$SPARKLE_KEY_NAME"
printf '%s\n' "$SECRET" > "$ZONES_RELEASE_KEYCHAIN_PASSWORD_FILE"
doctor_out="$(PATH="$WORK/bin:$PATH" UNLOCK_MODE=ok "$REPO_ROOT/scripts/release-doctor.sh" 2>&1)"
check "the doctor's store-credentials command names the release keychain" \
    "$(grep -c -- "--keychain \"$ZONES_RELEASE_KEYCHAIN\"" <<< "$doctor_out")" "1"
check "the doctor reports a missing Sparkle key file" \
    "$(grep "✗" <<< "$doctor_out" | grep -c "$SPARKLE_KEY_NAME")" "1"
touch "$ZONES_RELEASE_SPARKLE_KEY_FILE"
doctor_out="$(PATH="$WORK/bin:$PATH" UNLOCK_MODE=ok "$REPO_ROOT/scripts/release-doctor.sh" 2>&1)"
check "the doctor accepts a present Sparkle key file" \
    "$(grep "✓" <<< "$doctor_out" | grep -c "$SPARKLE_KEY_NAME")" "1"
check "the doctor never prints the keychain password" "$(grep -c "$SECRET" <<< "$doctor_out")" "0"

# The doctor, when the release keychain cannot be unlocked: the identity and
# notarytool checks would read the login keychain instead and could pass on a
# machine that cannot release, so they are skipped.
: > "$LOG"
doctor_out="$(PATH="$WORK/bin:$PATH" UNLOCK_MODE=fail NOTARY_MODE=stored \
    "$REPO_ROOT/scripts/release-doctor.sh" 2>&1)"
check "a failed unlock is reported as a gap" "$(grep "✗" <<< "$doctor_out" | grep -c "unlocked")" "1"
check "a failed unlock skips the identity lookup" "$(grep -c "^find-identity" "$LOG")" "0"
check "a failed unlock reports no identity or notary profile as present" \
    "$(grep "✓" <<< "$doctor_out" | grep -cE "Developer ID|notarytool credentials")" "0"

# The doctor with no release keychain: the login keychain is used as before,
# its empty keychain arguments expand cleanly under set -u, and no Sparkle key
# file is asked for.
doctor_out="$(PATH="$WORK/bin:$PATH" UNLOCK_MODE=ok NOTARY_MODE=stored \
    ZONES_RELEASE_KEYCHAIN="$WORK/no-such.keychain-db" "$REPO_ROOT/scripts/release-doctor.sh" 2>&1)"
check "the doctor passes with no release keychain" "$?" "0"
check "the doctor with no release keychain has no unbound variables" \
    "$(grep -c "unbound variable" <<< "$doctor_out")" "0"
check "the doctor with no release keychain asks for no Sparkle key file" \
    "$(grep -c "$SPARKLE_KEY_NAME" <<< "$doctor_out")" "0"
check "the doctor with no release keychain points at Tack's setup script" \
    "$(grep "✓" <<< "$doctor_out" | grep "$SETUP_SCRIPT" | grep -c "$SETUP_REPO")" "1"

# make-appcast signs with the Sparkle key file when there is one, and leaves
# generate_appcast to read the login keychain when there is not. The stand-in
# generate_appcast records its arguments and stops the run there.
APPCAST_CHECKOUT="$WORK/appcast-checkout"
APPCAST_ARGS="$WORK/appcast-args"
mkdir -p "$APPCAST_CHECKOUT/scripts" "$APPCAST_CHECKOUT/build" "$APPCAST_CHECKOUT/.build/artifacts/sparkle/bin"
cp "$REPO_ROOT/scripts/make-appcast.sh" "$REPO_ROOT/scripts/release-keychain.sh" "$APPCAST_CHECKOUT/scripts/"
touch "$APPCAST_CHECKOUT/build/Zones-1.0.0.dmg"
cat > "$APPCAST_CHECKOUT/.build/artifacts/sparkle/bin/generate_appcast" <<SH
#!/bin/bash
echo "\$*" > "$APPCAST_ARGS"
exit 1
SH
chmod +x "$APPCAST_CHECKOUT/.build/artifacts/sparkle/bin/generate_appcast"
"$APPCAST_CHECKOUT/scripts/make-appcast.sh" >/dev/null 2>&1
check "make-appcast passes the Sparkle key file" \
    "$(grep -c -- "--ed-key-file $ZONES_RELEASE_SPARKLE_KEY_FILE" "$APPCAST_ARGS")" "1"
rm "$ZONES_RELEASE_SPARKLE_KEY_FILE"
"$APPCAST_CHECKOUT/scripts/make-appcast.sh" >/dev/null 2>&1
check "make-appcast without a key file passes none" "$(grep -c -- "--ed-key-file" "$APPCAST_ARGS")" "0"

# Every release script must still parse, including the ones that source this.
for script in "$REPO_ROOT"/scripts/*.sh; do
    bash -n "$script" 2>/dev/null
    check "$(basename "$script") parses" "$?" "0"
done

echo
if (( FAILURES )); then
    echo "$FAILURES failure(s)"
    exit 1
fi
echo "all passed"
