#!/bin/zsh
# Makes a code-signing identity on this Mac, named "Wingsuit Local Signing", so that every build of Wingsuit is
# signed the same way. macOS then keeps Wingsuit's permissions (Screen Recording, Accessibility, Microphone,
# Speech Recognition) when Wingsuit is updated, instead of asking for them again after every build.
#
# Run it once:   ./Scripts/make-signing-identity.sh
# It stays on this Mac: the certificate is self-signed and lives in your login keychain. The first build signed
# with it may ask, in a macOS dialog, to let codesign use the key: choose Always Allow. Permissions must then be
# granted one last time for the newly signed Wingsuit.
#
# macOS treats anything signed with this identity as Wingsuit, with Wingsuit's permissions, so keep it to
# yourself. To remove it, delete "Wingsuit Local Signing" (with its key) in Keychain Access, or run
#   security delete-identity -c "Wingsuit Local Signing" ~/Library/Keychains/login.keychain-db
# Builds are then signed for this Mac only again.
set -euo pipefail

name="Wingsuit Local Signing"
keychain="$HOME/Library/Keychains/login.keychain-db"

fail() { print -r -- "$1" >&2; exit 1; }

# Reads the whole list before looking: a reader that stops at the first match can leave security
# writing into a closed pipe, and pipefail would then turn "found" into "not found".
has_identity() {
  local identities
  identities="$(security find-identity -p codesigning 2>/dev/null || true)"
  [[ "$identities" == *"\"$name\""* ]]
}

[[ $EUID -ne 0 ]] || fail "Run this as yourself, without sudo: the identity goes in your own login keychain."

if has_identity; then
  echo "“$name” is already on this Mac."
  exit 0
fi

[[ -f "$keychain" ]] || fail "Couldn’t find your login keychain at $keychain."

umask 077
work="$(mktemp -d)"
# The private key sits in here unencrypted for a moment, so the folder goes however the script ends.
# zsh skips the EXIT trap when it is interrupted, so Control-C and the like leave through it.
trap '/bin/rm -rf -- "${work:?}"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

cat > "$work/openssl.cnf" <<CONFIG
[req]
distinguished_name = subject
x509_extensions = codesigning
prompt = no
[subject]
CN = $name
[codesigning]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CONFIG

# /usr/bin/openssl is Apple's LibreSSL, whose bundles security can import. (OpenSSL 3, such as Homebrew's,
# makes bundles it can't read without -legacy.)
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/openssl.cnf" \
  -keyout "$work/key.pem" -out "$work/certificate.pem" 2>"$work/openssl.log" \
  || { cat "$work/openssl.log" >&2; fail "Couldn’t make the certificate."; }
# A throwaway password: security refuses to import a bundle without one. The bundle is deleted at the end.
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
  -out "$work/identity.p12" -passout pass:wingsuit-import
security import "$work/identity.p12" -k "$keychain" -P wingsuit-import -T /usr/bin/codesign >/dev/null

has_identity || fail "“$name” was imported, but macOS doesn’t list it for code signing."
echo "Made “$name”. Build Wingsuit again: from now on, every build is signed with it."
echo "Install that build and grant Wingsuit’s permissions one last time."
