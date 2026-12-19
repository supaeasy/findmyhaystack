#!/bin/sh
# Signs an APK with a private key: sign-apk.sh app.apk
#
# The key in app/debug.store is public, so anybody could sign a fake update with it. Here it only vouches for the
# new key: Android 9 and newer accept the update and from then on only the new key. Older phones keep the old one.
#
#   APK_KEYSTORE           the keystore with the private key, Base64
#   APK_KEYSTORE_PASSWORD  its password
#   APKSIGNER              default: the newest one in ANDROID_HOME
set -eu
apk=$1
old="$(dirname "$0")/app/debug.store"
apksigner=${APKSIGNER:-$(ls -d "$ANDROID_HOME"/build-tools/*/apksigner | sort -V | tail -1)}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf %s "$APK_KEYSTORE" | base64 -d > "$tmp/new.store"

"$apksigner" rotate --out "$tmp/lineage" \
  --old-signer --ks "$old" --ks-pass pass:android \
  --new-signer --ks "$tmp/new.store" --ks-pass env:APK_KEYSTORE_PASSWORD
"$apksigner" sign --lineage "$tmp/lineage" --rotation-min-sdk-version 28 \
  --ks "$old" --ks-pass pass:android \
  --next-signer --ks "$tmp/new.store" --ks-pass env:APK_KEYSTORE_PASSWORD "$apk"
"$apksigner" verify --min-sdk-version 28 --print-certs "$apk"
