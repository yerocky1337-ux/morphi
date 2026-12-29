#!/bin/bash
set -euo pipefail

if [[ $# != 2 || ! -f "$1" || "$1" != *.dmg || -z "$2" ]]; then
    echo "Usage: $0 signed.dmg keychain-profile" >&2
    exit 64
fi
dmg="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
result="$(mktemp -t nora-notary)"
trap 'rm -f "$result"' EXIT
xcrun notarytool submit "$dmg" --keychain-profile "$2" --wait --output-format plist > "$result"
if [[ "$(plutil -extract status raw -o - "$result")" != Accepted ]]; then
    plutil -p "$result" >&2
    exit 1
fi
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
