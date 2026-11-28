#!/bin/sh
# Kept so that old links keep working. The installer is install.sh now:
#   curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh
set -e
TMP="/tmp/amneziawg-install.sh.$$"
trap 'rm -f "$TMP"' EXIT
curl -fsSL --retry 3 --connect-timeout 15 \
    https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh -o "$TMP"
sh "$TMP" "$@"
