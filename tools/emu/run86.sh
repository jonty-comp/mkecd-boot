#!/bin/bash
# SPDX-License-Identifier: MIT
# Run 86Box headless (Qt's VNC platform, port 5991) and grab screenshots.
# usage: run86.sh <vmdir> <outdir> <seconds> <name> [<seconds> <name> ...]
#   <name> = a PNG name to grab, or key:<hex X keysym> to send a key (86Box ignores VNC keys today).
# Needs: 86Box AppImage extracted in ~/opt/86box/squashfs-root, ROM set in ~/opt/86box/roms.
H=$(cd "$(dirname "$0")" && pwd)
V=$1; O=$2; shift 2
mkdir -p "$O"
QT_QPA_PLATFORM=vnc:size=1024x768:port=5991 ~/opt/86box/squashfs-root/AppRun -P "$V" -R ~/opt/86box/roms -N -L "$O/86box.log" > "$O/86box.out" 2>&1 &
BP=$!
while [ $# -ge 2 ]; do
  python3 -c "import time; time.sleep($1)"
  case $2 in
    key:*) python3 -I "$H/vncshot.py" 127.0.0.1 5991 - ${2#key:} ;;
    *) python3 -I "$H/vncshot.py" 127.0.0.1 5991 "$O/$2.png" || echo "grab $2 failed" ;;
  esac
  shift 2
done
kill $BP; python3 -c 'import time; time.sleep(1)'; kill -9 $BP 2>/dev/null
true
