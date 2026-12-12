#!/bin/bash
# Compare code identity for WindowLayout's two supported architectures.
set -eo pipefail

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 previous.app candidate.app" >&2
    exit 1
fi
if [ ! -d "$1" ] || [ ! -d "$2" ]; then
    echo 'Both arguments must be existing app bundles.' >&2
    exit 1
fi
PREVIOUS=$(cd -- "$1" >/dev/null && pwd -P)
CANDIDATE=$(cd -- "$2" >/dev/null && pwd -P)
if [ "$PREVIOUS" = "$CANDIDATE" ]; then
    echo 'Select two separate app bundles for the update comparison.' >&2
    exit 1
fi

codesign --verify --all-architectures --deep --strict "$PREVIOUS"
codesign --verify --all-architectures --deep --strict "$CANDIDATE"
WORKDIR=$(mktemp -d /tmp/WindowLayoutContinuity.XXXXXX)
trap 'rm -rf "$WORKDIR"' EXIT

for ARCH in arm64 x86_64; do
    # Read each slice's own requirement. A universal binary can carry different
    # requirements per architecture, so the host's default display is inadequate.
    codesign --display --architecture "$ARCH" --requirements - "$PREVIOUS" \
        2>/dev/null | sed -nE 's/^#? ?designated => //p' > "$WORKDIR/previous.txt"
    codesign --display --architecture "$ARCH" --requirements - "$CANDIDATE" \
        2>/dev/null | sed -nE 's/^#? ?designated => //p' > "$WORKDIR/candidate.txt"
    if [ "$(wc -l < "$WORKDIR/previous.txt" | tr -d ' ')" != 1 ] \
        || [ "$(wc -l < "$WORKDIR/candidate.txt" | tr -d ' ')" != 1 ] \
        || ! grep -q '[^[:space:]]' "$WORKDIR/previous.txt" \
        || ! grep -q '[^[:space:]]' "$WORKDIR/candidate.txt"; then
        echo "Could not read one designated requirement per app for $ARCH." >&2
        exit 1
    fi
    codesign --verify --deep --strict --architecture "$ARCH" \
        -R "$WORKDIR/previous.txt" "$CANDIDATE"
    codesign --verify --deep --strict --architecture "$ARCH" \
        -R "$WORKDIR/candidate.txt" "$PREVIOUS"
    echo "Compatible code identity: $ARCH"
done
echo 'Static identity comparison passed. Accessibility consent still needs a live update test.'
