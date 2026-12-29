#!/usr/bin/env bash
# unpack       writes the permanent signing key from the repository's secrets to
#              a temporary file, and points the build at it.
# check <apk>  fails unless the APK carries that key's certificate.
set -euo pipefail
key="$RUNNER_TEMP/cacophony.p12"

fingerprint() {
  keytool -list -v -keystore "$key" -storetype PKCS12 -storepass:env KEYSTORE_PASSWORD -alias cacophony |
    sed -nE 's/^[[:space:]]*SHA256: ([0-9A-F:]+)$/\1/p' | head -1 | tr -d ':' | tr 'A-F' 'a-f'
}

case "$1" in
  unpack)
    if [ -z "${KEYSTORE_BASE64:-}" ]; then
      echo "::notice::No signing key secret, so this build uses a throwaway key"
      exit 0
    fi
    [ -n "${KEYSTORE_PASSWORD:-}" ] || { echo "::error::ANDROID_KEYSTORE_PASSWORD is missing"; exit 1; }
    (umask 077; printf %s "$KEYSTORE_BASE64" | tr -d '[:space:]' | base64 -d > "$key") ||
      { echo "::error::ANDROID_KEYSTORE_BASE64 is not valid base64"; exit 1; }
    print=$(fingerprint) || print=
    [ -n "$print" ] || { echo "::error::Can't open the key: wrong password, or no entry named cacophony"; exit 1; }
    echo "Signing key fingerprint: $print"
    echo "CACOPHONY_KEYSTORE=$key" >> "$GITHUB_ENV"
    ;;
  check)
    [ -f "$key" ] || { echo "Signed with a throwaway key"; exit 0; }
    signer=$(find "$ANDROID_HOME/build-tools" -name apksigner | sort -V | tail -1)
    actual=$("$signer" verify --print-certs "$2" | sed -nE 's/.*certificate SHA-256 digest: ([0-9a-f]+)$/\1/p' | sort -u)
    expected=$(fingerprint)
    [ "$actual" = "$expected" ] || { echo "::error::APK signed by '$actual', expected '$expected'"; exit 1; }
    echo "Signed with the permanent key: $actual"
    ;;
esac
