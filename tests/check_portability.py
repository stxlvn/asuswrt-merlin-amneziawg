#!/usr/bin/env python3
"""Reject shell constructs that Asuswrt-Merlin's BusyBox ash does not have.

shellcheck -s sh and the dash/busybox test runs do not catch these, because
the CI machines have the applets/builtins the router lacks. Each rule below
was a real failure on a router (or a known busybox gap):
  - `id`: no applet on Merlin ("sh: id: not found", RT-AX58U, 3004.388.12)
  - `command -v`: builtin missing, every lookup fails ("curl not found", same router)
  - awk `^`/`**` and math functions: BusyBox awk built without math support
    rejects the whole program ("Math support is not compiled in")
  - `which`, `local`, `[[`, `source`, `sort -s`, tr classes, `echo -e`, `$'..'`
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROUTER_SCRIPTS = ["addon/amneziawg.sh", "install.sh", "install-online.sh"]
RULES = [
    (r"\bcommand\s+-v\b", "`command -v` does not work in Merlin's ash: use have()"),
    (r"(^|[;&|(`$]\s*|\s)id(\s|$)", "no `id` applet on Merlin: read Uid from /proc/self/status"),
    (r"\bwhich\s", "`which` is not guaranteed: use have()"),
    (r"^\s*local\s", "no `local` in router scripts"),
    (r"\[\[", "bash `[[ ]]`"),
    (r"^\s*source\s", "`source`: use `.`"),
    (r"\bsort\s+(-\w*\s+)*-s\b", "`sort -s` is not in busybox sort"),
    (r"\btr\s+(-\w+\s+)?['\"]?\[:", "busybox tr character classes corrupted data before"),
    (r"\becho\s+-e\b", "`echo -e`: use printf"),
    (r"(^|\s)\$'[^']*\\", "bash $'...' strings"),
    (r"[\w)\]]\s*(\^|\*\*)\s*[\w(]|\b(sqrt|exp|log|sin|cos|atan2)\(", "awk power/math needs math support BusyBox may lack"),
]

bad = 0
for rel in ROUTER_SCRIPTS:
    path = os.path.join(ROOT, rel)
    with open(path, "rb") as fb:
        if b"\r" in fb.read():
            print("%s: contains CR bytes (CRLF breaks sh on the router)" % rel)
            bad += 1
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            code = line.split("#", 1)[0] if not line.lstrip().startswith("#") else ""
            # skip text inside single-quoted awk/sed programs is not attempted;
            # keep router scripts free of these words outside comments instead
            for pat, why in RULES:
                if code and re.search(pat, code):
                    print("%s:%d: %s\n    %s" % (rel, n, why, line.rstrip()))
                    bad += 1
print("portability: %s" % ("OK" if not bad else "%d problem(s)" % bad))
sys.exit(1 if bad else 0)
