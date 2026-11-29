#!/usr/bin/env python3
"""Merlin web UI simulator: the real page, served the way httpd serves it, driving the real
backend (addon/amneziawg.sh) on the simulated router of tests/sim.py.

    python3 tests/webui/server.py [--port 8088] [--empty] [--started] [--cron-speed 10]
    open http://127.0.0.1:8088/

What it emulates (firmware behaviour from RMerl/asuswrt-merlin.ng, branch 3004.388):
- GET /userN.asp: addon/amneziawg_page.asp with <% get_custom_settings(); %> (all of
  custom_settings.txt as one JSON object) and <% nvram_get("x"); %> filled in. The page is read
  from the repo on every request, so edits show up on reload.
- POST /start_apply.htm (the page's form, target hidden_frame): amng_custom is merged into
  custom_settings.txt (httpd/web.c -> write_custom_settings; an empty value removes the key here,
  which is an ASSUMPTION, see below), then action_script "start_<event>" runs the backend's
  service-event hook in the background, and the answer is a start_apply.htm that, like the real
  one, calls parent.showLoading(action_wait, "waiting") when settings were committed and does not
  redirect (current_page is empty).
- GET /user/<file>: the files the backend writes into www/user (awg_status.htm, ...).
- GET /appGet.cgi?hook=get_clientlist(): a small fake client list.
- crond: the backend's `cru` entries (state.json "cron") run on their schedule, sped up by
  --cron-speed (1 = real time).
- Stock scripts and styles: small stand-ins in tests/webui/stock/ (show_menu, showLoading,
  hideLoading and the #Loading markup); everything else the page includes is empty.

Simulator controls (for scenarios and automated checks):
- GET  /__sim/state          state.json of the simulated router + settings + recent backend runs
- POST /__sim/env?K=V&...    extra environment for later backend runs, e.g. SIM_HS_AGE=500
                             (server stops answering), SIM_DOH_FAIL=1, SIM_NVRAM_ntp_ready=0;
                             an empty value removes the key
- POST /__sim/run?cmd=status run one backend command now (cron jobs too: watchdog, doh_check, ...)

Unknown, so not relied on by the page: whether httpd keeps a custom setting whose new value is
empty (custom_settings.txt "key " line) or removes it.
"""
import argparse
import atexit
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = os.path.dirname(HERE)
ROOT = os.path.dirname(TESTS)
sys.path.insert(0, TESTS)
import test_backend as tb  # noqa: E402  (Router, BASE, SCRIPT, SHELL)

PAGE = os.path.join(ROOT, "addon", "amneziawg_page.asp")
STOCK = os.path.join(HERE, "stock")
STOCK_FILES = {
    "/state.js": "state.js", "/popup.js": "popup.js",
    "/index_style.css": "index_style.css", "/form_style.css": None,
    "/general.js": None, "/help.js": None, "/validator.js": None,
    "/js/jquery.js": None, "/js/httpApi.js": None,
}
NVRAM = {"productid": "RT-AX58U", "lan_ipaddr": "192.168.50.1", "firmver": "3004.388.12"}
CLIENTS = {
    "AA:BB:CC:00:00:01": {"ip": "192.168.50.10", "name": "iPhone", "isOnline": "1"},
    "AA:BB:CC:00:00:02": {"ip": "192.168.50.11", "name": "PS5", "isOnline": "1"},
    "AA:BB:CC:00:00:03": {"ip": "192.168.50.12", "name": "old-laptop", "isOnline": "0"},
}
CRON_RE = re.compile(r"^(\S+) \S+ \S+ \S+ \S+ \S*amneziawg\.sh (\S+)")


class Sim:
    def __init__(self, settings, cron_speed):
        self.r = tb.Router(settings, {})
        atexit.register(self.r.cleanup)
        # like the firmware: every dnsmasq restart rebuilds dnsmasq.conf and runs dnsmasq.postconf
        self.extra = {"SIM_DNSMASQ_REGEN": "1"}
        self.cron_speed = max(cron_speed, 0.01)
        self.runs = []          # (time, command, rc) of recent backend runs
        self.lock = threading.Lock()

    def run(self, *args, background=False):
        env = self.r.env(self.extra)
        cmd = tb.SHELL + [tb.fwd(tb.SCRIPT)] + list(args)

        def go():
            p = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=900)
            with self.lock:
                self.runs = (self.runs + [(time.strftime("%H:%M:%S"), " ".join(args), p.returncode)])[-30:]
        if background:
            threading.Thread(target=go, daemon=True).start()
        else:
            go()

    # custom_settings.txt <-> dict
    def settings(self):
        d = {}
        if os.path.exists(self.r.p["SETTINGS"]):
            for line in open(self.r.p["SETTINGS"], encoding="utf-8"):
                line = line.rstrip("\n")
                if line:
                    k, _, v = line.partition(" ")
                    d[k] = v
        return d

    def write_settings(self, new):
        d = self.settings()
        for k, v in new.items():
            if v == "" or v is None:
                d.pop(k, None)      # ASSUMPTION (unknown on the real httpd)
            else:
                d[k] = str(v)
        with open(self.r.p["SETTINGS"], "w", newline="\n", encoding="utf-8") as f:
            for k, v in d.items():
                f.write("%s %s\n" % (k, v))

    def cron_loop(self):
        minute = 0
        while True:
            time.sleep(60 / self.cron_speed)
            minute += 1
            st = self.r.state() or {}
            for name, line in sorted((st.get("cron") or {}).items()):
                m = CRON_RE.match(line)
                if not m:
                    continue
                every = 1
                if m.group(1).startswith("*/"):
                    every = int(m.group(1)[2:])
                elif m.group(1) != "*":
                    continue        # fixed-time jobs (geo update at 04:00) are not run
                if minute % every == 0:
                    self.run(m.group(2), background=True)


def render_page(sim):
    html = open(PAGE, encoding="utf-8").read()
    html = html.replace("<% get_custom_settings(); %>", json.dumps(sim.settings(), ensure_ascii=False))
    html = re.sub(r'<% nvram_get\("([^"]+)"\); %>', lambda m: NVRAM.get(m.group(1), ""), html)
    return re.sub(r"<%.*?%>", "", html)


START_APPLY = """<html><head><script>
var page_modified = %d, restart_time = %d;
function initial(){
    // start_apply.htm, branch 3004.388: page_modified -> parent.showLoading(restart_time, "waiting");
    // current_page is empty for addon pages, so there is no redirect afterwards.
    if(page_modified == 1) parent.showLoading(restart_time, "waiting");
}
</script></head><body onload="initial();"></body></html>"""


def make_handler(sim):
    class H(BaseHTTPRequestHandler):
        def log_message(self, fmt, *a):
            pass

        def send(self, code, body, ctype="text/html; charset=utf-8"):
            data = body.encode("utf-8") if isinstance(body, str) else body
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            u = urllib.parse.urlparse(self.path)
            path = u.path
            if path == "/":
                self.send_response(302)
                self.send_header("Location", "/user3.asp")
                self.end_headers()
            elif re.match(r"^/user\d+\.asp$", path):
                self.send(200, render_page(sim))
            elif path.startswith("/user/"):
                f = os.path.join(sim.r.p["WWW_DIR"], os.path.basename(path))
                if os.path.isfile(f):
                    self.send(200, open(f, "rb").read(), "text/html; charset=utf-8")
                else:
                    self.send(404, "not found")
            elif path in STOCK_FILES:
                name = STOCK_FILES[path]
                ctype = "text/css" if path.endswith(".css") else "application/javascript"
                self.send(200, open(os.path.join(STOCK, name), "rb").read() if name else b"", ctype)
            elif path == "/appGet.cgi":
                self.send(200, json.dumps({"get_clientlist": CLIENTS}), "application/json")
            elif path == "/__sim/state":
                with sim.lock:
                    runs = list(sim.runs)
                self.send(200, json.dumps({"state": sim.r.state(), "settings": sim.settings(),
                                           "env": sim.extra, "runs": runs}, ensure_ascii=False, indent=1),
                          "application/json; charset=utf-8")
            else:
                self.send(404, "not found")

        def do_POST(self):
            u = urllib.parse.urlparse(self.path)
            q = dict(urllib.parse.parse_qsl(u.query, keep_blank_values=True))
            n = int(self.headers.get("Content-Length") or 0)
            form = dict(urllib.parse.parse_qsl(self.rfile.read(n).decode("utf-8"), keep_blank_values=True))
            if u.path == "/start_apply.htm":
                modified = 0
                if form.get("amng_custom"):
                    sim.write_settings(json.loads(form["amng_custom"]))
                    modified = 1
                act = form.get("action_script", "")
                if act.startswith("start_"):
                    sim.run("service_event", "start", act[len("start_"):], background=True)
                self.send(200, START_APPLY % (modified, int(form.get("action_wait") or 0)))
            elif u.path == "/__sim/env":
                for k, v in q.items():
                    if v == "":
                        sim.extra.pop(k, None)
                    else:
                        sim.extra[k] = v
                self.send(200, json.dumps(sim.extra), "application/json")
            elif u.path == "/__sim/run":
                sim.run(*q.get("cmd", "status").split())
                self.send(200, json.dumps(sim.runs[-1:]), "application/json")
            else:
                self.send(404, "not found")
    return H


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--port", type=int, default=8088)
    ap.add_argument("--empty", action="store_true", help="start with no tunnel config")
    ap.add_argument("--started", action="store_true", help="start the tunnel before serving")
    ap.add_argument("--cron-speed", type=float, default=1.0, help="10 = a cron minute every 6 s")
    a = ap.parse_args()
    settings = {} if a.empty else dict(tb.BASE, awg_default_policy="vpn_geo", awg_geosite_services="youtube")
    sim = Sim(settings, a.cron_speed)
    sim.r.fn("hooks_install")
    if a.started:
        sim.run("start")
    threading.Thread(target=sim.cron_loop, daemon=True).start()
    srv = ThreadingHTTPServer(("127.0.0.1", a.port), make_handler(sim))
    print("web UI simulator: http://127.0.0.1:%d/  (fake router root: %s)" % (a.port, sim.r.t), flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
