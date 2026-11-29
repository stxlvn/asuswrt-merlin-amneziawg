#!/usr/bin/env python3
"""Browser checks of the web page against tests/webui/server.py (the real backend on the
simulated router, Merlin's httpd behaviour around it). These are the UI flows that broke in
2.0.x and that no non-browser test saw: the status badge, the save popup, DoH.

    python3 -m venv .venv && .venv/bin/pip install playwright==1.48.0
    .venv/bin/python -m playwright install chromium
    .venv/bin/python tests/webui/test_webui.py

Exits 0 with a note when Playwright is not installed (CI installs it).
"""
import base64
import json
import os
import socket
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("webui: Playwright is not installed, skipped")
    sys.exit(0)


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def wait_until(fn, timeout, what):
    end = time.time() + timeout
    last = None
    while time.time() < end:
        try:
            last = fn()
            if last:
                return last
        except Exception as e:  # page navigating, server busy
            last = e
        time.sleep(0.3)
    raise AssertionError("timed out (%ss) waiting for %s; last: %r" % (timeout, what, last))


class Server:
    def __init__(self):
        self.port = free_port()
        self.url = "http://127.0.0.1:%d" % self.port
        self.proc = subprocess.Popen([sys.executable, os.path.join(HERE, "server.py"), "--port", str(self.port),
                                      "--started", "--cron-speed", "20"],
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        wait_until(lambda: self.get("/user3.asp")[:15], 120, "the simulator to answer")

    def get(self, path):
        with urllib.request.urlopen(self.url + path, timeout=10) as r:
            return r.read().decode("utf-8")

    def post(self, path):
        req = urllib.request.Request(self.url + path, data=b"", method="POST")
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.read().decode("utf-8")

    def status(self):
        return json.loads(self.get("/user/awg_status.htm"))

    def stop(self):
        self.proc.terminate()
        try:
            out, _ = self.proc.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            out = ""
        return out


def main():
    srv = Server()
    checks = 0
    try:
        with sync_playwright() as p:
            browser = p.chromium.launch()
            page = browser.new_page()
            page.on("dialog", lambda d: d.accept())   # the page's confirm() before save/start
            page.goto(srv.url + "/user3.asp")
            # text_content, not inner_text: the badge is CSS text-transform: uppercase
            badge = lambda: page.locator("#awg_badge").text_content()

            # 1. A working tunnel stays "connected" past the old 3-minute mark (the status file
            #    is refreshed by cron; 2.0.1 compared the browser clock with a stale file).
            wait_until(lambda: "Подключено" in badge(), 30, "Подключено")
            wait_until(lambda: sum(1 for r in json.loads(srv.get("/__sim/state"))["runs"]
                                   if r[1] == "status_refresh") >= 4, 60, "4 cron minutes")
            page.reload()
            wait_until(lambda: "Подключено" in badge(), 20, "Подключено after 4 cron minutes")
            checks += 1

            # 2. Server stops answering -> "no connection"; back -> "connected".
            srv.post("/__sim/env?SIM_HS_AGE=500&SIM_PING_RC=1")
            wait_until(lambda: "Нет связи" in badge(), 60, "Нет связи с сервером")
            srv.post("/__sim/env?SIM_HS_AGE=&SIM_PING_RC=")
            wait_until(lambda: "Подключено" in badge(), 60, "Подключено again")
            checks += 1

            # 3. Save with DoH on while GeoSite domains are applied (pre-resolve has work: the
            #    bare `wait` hang). Only the stock popup, opened by the page itself without the
            #    15 s countdown start_apply.htm asks for; it closes by reloading when the op ends.
            wait_until(lambda: srv.status()["geo_domains"] > 0, 120, "GeoSite domains applied")
            page.check("#awg_doh")
            page.click("#btn_apply")
            wait_until(lambda: page.evaluate("document.getElementById('Loading').style.visibility") == "visible",
                       20, "the loading popup")
            title = page.locator("#proceeding_main_txt").text_content()
            assert title == "Сохранение настроек", title
            assert page.locator(".awg-modal-overlay").count() == 0, "own modal is back"
            seen = []

            def reloaded():
                calls = page.evaluate("window.awgSimLoadingCalls || null")
                if calls is not None:
                    seen.append(calls)
                    return False
                return page.evaluate("document.readyState") == "complete"
            wait_until(reloaded, 240, "the page to reload after the save")
            assert seen and all(c == [[None, None]] for c in seen), "stock popup calls: %r" % seen[-1:]
            checks += 1

            # 4. After the reload: DoH working for the VPN part (the default scope), op done,
            #    still connected.
            wait_until(lambda: page.locator("#doh_state").text_content().startswith("Работает для VPN"), 30, "DoH working")
            s = srv.status()
            assert (s["op"]["name"], s["op"]["state"], s["doh_state"]) == ("save", "done", "active_vpn"), s
            wait_until(lambda: "Подключено" in badge(), 30, "Подключено after save")
            checks += 1

            # 5. A second server added in its dialog, chosen for "VPN (all)": saved, started
            #    alone next to the main one, its status in the servers table.
            key = lambda n: base64.b64encode(bytes([n]) * 32).decode()
            page.click("input[value='+ Добавить сервер']")
            page.fill("#tun_modal_name", "Германия")
            page.fill("#tun_modal_conf", "[Interface]\nPrivateKey = %s\nAddress = 10.9.0.2/32\nJc = 4\n\n"
                      "[Peer]\nPublicKey = %s\nEndpoint = de.example.com:51821\nAllowedIPs = 0.0.0.0/0\n" % (key(5), key(6)))
            page.click("#tunnel_modal input[value='Готово']")
            assert page.locator("#tunnel_modal").is_hidden()
            assert "de.example.com:51821" in page.locator("#awg_tunnel_rows").text_content()
            assert page.locator("#default_tunnel").is_visible()
            page.select_option("#default_policy", "vpn_all")
            page.select_option("#default_tunnel", "t1")
            page.click("#btn_apply")
            wait_until(reloaded, 240, "the page to reload after saving the second server")
            sim = json.loads(srv.get("/__sim/state"))
            st, cs = sim["state"], sim["settings"]
            assert (cs.get("awg_tunnels"), cs.get("awg_t1_name"), cs.get("awg_default_tunnel")) == ("t1", "Германия", "t1"), cs
            assert "awg1" in st["links"] and "awg0" in st["links"], st["links"]
            assert {"fwmark": "0x200/0xf00", "lookup": "301", "prio": "98"} in st["rules"], st["rules"]
            wait_until(lambda: "Подключено" in (page.locator("#tun_st_t1").text_content() or ""), 60, "the second server connected")
            assert page.locator("#default_tunnel").input_value() == "t1"
            if os.environ.get("AWG_WEBUI_SHOT"):
                page.locator("#awg_tunnels_table").scroll_into_view_if_needed()
                page.screenshot(path=os.environ["AWG_WEBUI_SHOT"], full_page=True)
            checks += 1
            browser.close()
    except Exception:
        print(srv.stop()[-3000:])
        raise
    srv.stop()
    print("webui: %d browser checks passed" % checks)


if __name__ == "__main__":
    main()
