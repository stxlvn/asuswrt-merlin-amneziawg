#!/usr/bin/env python3
"""Syntax-check the JavaScript embedded in addon/amneziawg_page.asp with node.

The page is an ASP template: <% ... %> server tags are replaced by a JSON
placeholder before the check.
"""
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAGE = os.path.join(ROOT, "addon", "amneziawg_page.asp")

with open(PAGE, encoding="utf-8") as f:
    html = f.read()
scripts = re.findall(r"<script>\n(.*?)</script>", html, re.S)
if not scripts:
    sys.exit("no inline <script> found")
rc = 0
for i, js in enumerate(scripts):
    js = re.sub(r"<%.*?%>", "{}", js)
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as tmp:
        tmp.write(js)
    r = subprocess.run(["node", "--check", tmp.name], capture_output=True, text=True)
    os.unlink(tmp.name)
    if r.returncode:
        print(r.stderr)
        rc = 1
print("page JS: %d script block(s), %s" % (len(scripts), "OK" if rc == 0 else "FAILED"))
sys.exit(rc)
