#!/bin/bash
# SPDX-License-Identifier: MIT
# Flash the boot ROM to a One ROM (https://onerom.org) with its `onerom` CLI.
# usage: ONEROM_SERIAL=<serial> ./flash.sh <label> [image]
#   image defaults to out/mkecd-64k.bin and is flashed as a 27512 (64 KB).
#   The serial can also go in ./flash.local as ONEROM_SERIAL=... (git-ignored).
#   Always give the serial, so the wrong One ROM is never flashed when
#   several are connected (`onerom scan` lists them).
# Under WSL, One ROMs that are shared but not attached through usbipd-win get
# attached automatically; the unit re-enumerates into its bootloader and back
# while flashing.
set -u
cd "$(dirname "$0")"
[ -f flash.local ] && . ./flash.local
SERIAL=${ONEROM_SERIAL:?set ONEROM_SERIAL (or put it in flash.local)}
LABEL=${1:?usage: flash.sh <label> [image]}
IMG=$(realpath "${2:-out/mkecd-64k.bin}")
ONEROM_VERSION=${ONEROM_VERSION:-0.8.1}
[ "$(stat -c %s "$IMG")" = 65536 ] || { echo "image must be 64 KB"; exit 1; }
U="/mnt/c/Program Files/usbipd-win/usbipd.exe"
attach() {   # WSL only: attach every shared but unattached One ROM (run mode or bootloader)
    [ -x "$U" ] || { sleep 3; return; }
    "$U" list 2>/dev/null | awk '/1209:f54[02]/ && /Shared/ && !/Attached/ {print $1}' |
        while read -r b; do "$U" attach --wsl --busid "$b" >/dev/null 2>&1; done
    sleep 3
}
for try in 1 2 3 4; do
    onerom scan 2>/dev/null | grep -q "$SERIAL" || attach
    out=$(onerom program -s "$SERIAL" --version "$ONEROM_VERSION" \
        --slot "file=$IMG,type=27512,label=$LABEL" --plugin usb --plugin rgb --verify --yes 2>&1)
    echo "$out" | tail -3
    if echo "$out" | grep -q "Verification passed"; then
        for i in 1 2 3 4 5; do
            attach
            if onerom inspect slots -s "$SERIAL" 2>/dev/null | grep -q "Image source: $LABEL"; then
                echo "OK: $SERIAL slot 0 = $LABEL"; exit 0
            fi
        done
        echo "programmed and verified, but couldn't read the label back"; exit 0
    fi
    attach
done
echo "flash failed"; exit 1
