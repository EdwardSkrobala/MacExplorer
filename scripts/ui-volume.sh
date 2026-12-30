#!/bin/bash
# A small disk image in build/, for the UI checks that eject and rename volumes.
# Usage: ui-volume.sh create | detach | destroy
# Only ever detaches the device this image is attached as.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME=MXTest
IMAGE="$PWD/build/mxtest.dmg"

# The whole disk the image is attached as, or nothing.
device() {
    hdiutil info | awk -v image="$IMAGE" '
        /^image-path/ { ours = index($0, image) > 0 }
        ours && /^\/dev\/disk/ { print $1; exit }'
}

detach() {
    local dev
    dev=$(device)
    [ -z "$dev" ] && return 0
    hdiutil detach "$dev" -quiet || { sleep 2; hdiutil detach "$dev" -force -quiet; }
}

case "${1:-}" in
create)
    detach
    if [ -e "/Volumes/$NAME" ] || [ -e "/Volumes/MXRenamed" ]; then
        echo "a volume called $NAME or MXRenamed is already mounted" >&2
        exit 1
    fi
    mkdir -p build
    rm -f "$IMAGE"
    hdiutil create -size 8m -fs APFS -volname "$NAME" -quiet "$IMAGE"
    # Not -nobrowse: the sidebar leaves such volumes out.
    hdiutil attach "$IMAGE" -noautoopen -quiet
    mkdir "/Volumes/$NAME/Inside"
    ;;
detach) detach ;;
destroy)
    detach
    rm -f "$IMAGE"
    ;;
*)
    echo "usage: $0 create|detach|destroy" >&2
    exit 2
    ;;
esac
