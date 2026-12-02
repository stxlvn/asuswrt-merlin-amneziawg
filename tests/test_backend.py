#!/usr/bin/env python3
"""Tests for addon/amneziawg.sh against simulated router commands (tests/sim.py).

Run:   python3 tests/test_backend.py            (uses `sh` from PATH)
       AWG_TEST_SHELL="busybox sh" python3 tests/test_backend.py
CI runs it under dash and under busybox ash (with busybox awk/sed/grep
first on PATH), which is what the router actually has.
"""
import base64
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPT = os.environ.get("AWG_TEST_SCRIPT") or os.path.join(ROOT, "addon", "amneziawg.sh")
SHELL = shlex.split(os.environ.get("AWG_TEST_SHELL") or (shutil.which("sh") or "sh"))
WIN = os.name == "nt"

STUBS = ["iptables", "ip6tables", "ipset", "ip", "nvram", "cru", "logger", "service", "pidof",
         "killall", "lsmod", "rmmod", "modprobe", "mknod", "mount", "umount", "ping", "nslookup",
         "curl", "conntrack", "sleep", "netstat", "opkg", "dnsmasq", "openssl"]

KEY_A = base64.b64encode(bytes(range(32))).decode()
KEY_B = base64.b64encode(bytes(range(1, 33))).decode()
KEY_C = base64.b64encode(bytes(range(2, 34))).decode()
KEY_D = base64.b64encode(bytes(range(3, 35))).decode()


def fwd(p):
    return p.replace("\\", "/")


def posix(p):
    p = fwd(p)
    if WIN and len(p) > 1 and p[1] == ":":
        return "/" + p[0].lower() + p[2:]
    return p


def b64(s):
    return base64.b64encode(s.encode()).decode()


class Router:
    """A fake router file system + stub commands for one test."""

    def __init__(self, settings=None, nvram=None):
        self.t = tempfile.mkdtemp(prefix="awgtest-")
        j = lambda *p: fwd(os.path.join(self.t, *p))
        self.p = {
            "ADDON_DIR": j("jffs", "addons", "amneziawg"),
            "AWG_DIR": j("opt", "amneziawg"),
            "SETTINGS": j("jffs", "addons", "custom_settings.txt"),
            "WWW_DIR": j("www", "user"),
            "RUN_DIR": j("tmp", "amneziawg"),
            "JFFS_SCRIPTS": j("jffs", "scripts"),
            "DNSMASQ_INCLUDE": j("jffs", "configs", "dnsmasq.conf.add"),
            "DNSMASQ_ACTIVE_CONF": j("tmp", "etc", "dnsmasq.conf"),
            "HELPER_SH": j("usr", "sbin", "helper.sh"),
            "MENU_TREE": j("www", "require", "modules", "menuTree.js"),
            "SYS_ROOT": j("sys"),
            "OPT_DIR": j("opt"),
            "GEO_BASE_URL": "https://raw.githubusercontent.com/itdoginfo/allow-domains/main",
            "VERIFY_TIMEOUT": "3",
        }
        for k in ("ADDON_DIR", "AWG_DIR", "WWW_DIR", "JFFS_SCRIPTS", "RUN_DIR"):
            os.makedirs(self.p[k], exist_ok=True)
        for d in ("jffs/configs", "tmp/etc", "usr/sbin", "www/require/modules",
                  "sys/proc/sys/net/ipv4/conf/all", "sys/tmp", "sim", "bin"):
            os.makedirs(os.path.join(self.t, d), exist_ok=True)
        self.write("sys/proc/sys/net/ipv4/conf/all/rp_filter", "1\n")
        self.write("sys/proc/meminfo", "MemTotal:         512000 kB\n")
        self.write("sys/proc/mounts", "")
        self.write("www/require/modules/menuTree.js",
                   '{url: "Advanced_VPN_OpenVPN.asp", tabName: "OpenVPN"},\n{url: "Other.asp", tabName: "X"},\n')
        self.write("usr/sbin/helper.sh", textwrap.dedent("""\
            am_get_webui_page(){ am_webui_page="user3.asp"; }
            """))
        self.sim = j("sim")
        bindir = os.path.join(self.t, "bin")
        for name in STUBS:
            self._stub(os.path.join(bindir, name), name)
        self._stub(os.path.join(self.p["AWG_DIR"], "awg"), "awg")
        self._stub(os.path.join(self.p["AWG_DIR"], "amneziawg-go"), "amneziawg-go")
        self.bindir = bindir
        self.nvram = nvram or {}
        self.set_settings(settings or {})

    def _stub(self, path, name):
        with open(path, "w", newline="\n") as f:
            f.write('#!/bin/sh\nexec "$SIM_PYTHON" -I "$SIM_PY" %s "$@"\n' % name)
        os.chmod(path, 0o755)

    def write(self, rel, text):
        path = os.path.join(self.t, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", newline="\n", encoding="utf-8") as f:
            f.write(text)

    def read(self, path):
        with open(path, encoding="utf-8") as f:
            return f.read()

    def set_settings(self, d):
        with open(self.p["SETTINGS"], "w", newline="\n", encoding="utf-8") as f:
            f.write("other_addon_key 1\n")
            for k, v in d.items():
                f.write("%s %s\n" % (k, v))

    def env(self, extra=None):
        e = dict(os.environ)
        e.update(self.p)
        e["AWG_PATH_PREFIX"] = posix(self.bindir)
        e["PATH"] = self.bindir + os.pathsep + e.get("PATH", "")
        e["SIM_DIR"] = self.sim
        e["SIM_PY"] = fwd(os.path.join(HERE, "sim.py"))
        e["SIM_PYTHON"] = fwd(sys.executable)
        e["SIM_FIXTURES"] = fwd(os.path.join(HERE, "fixtures"))
        e["SIM_BINDIR"] = fwd(self.bindir)
        e["SIM_SCRIPT"] = fwd(SCRIPT)
        e["SIM_SHELL"] = json.dumps(SHELL)
        for k, v in self.nvram.items():
            e["SIM_NVRAM_" + k] = v
        e.update(extra or {})
        return e

    def run(self, *args, extra=None, check=True):
        r = subprocess.run(SHELL + [fwd(SCRIPT)] + list(args), env=self.env(extra),
                           capture_output=True, text=True, timeout=600)
        if check and r.returncode != 0:
            raise AssertionError("amneziawg.sh %s -> %d\nstdout:%s\nstderr:%s\nlog:%s" % (
                args, r.returncode, r.stdout, r.stderr, self.log()))
        return r

    def fn(self, code, extra=None, stdin=None):
        """Run shell code with the script sourced (main is not executed)."""
        e = self.env(dict(extra or {}, AWG_SOURCE_ONLY="1"))
        r = subprocess.run(SHELL + ["-c", '. "$0"; ' + code, fwd(SCRIPT)], env=e, input=stdin,
                           capture_output=True, text=True, timeout=600)
        return r

    def state(self):
        path = os.path.join(self.sim, "state.json")
        if not os.path.exists(path):
            return None
        with open(path, encoding="utf-8") as f:
            return json.load(f)

    def calls(self):
        path = os.path.join(self.sim, "calls.log")
        return self.read(path).splitlines() if os.path.exists(path) else []

    def reset_calls(self):
        path = os.path.join(self.sim, "calls.log")
        if os.path.exists(path):
            os.remove(path)

    def log(self):
        path = os.path.join(self.p["RUN_DIR"], "amneziawg.log")
        return self.read(path) if os.path.exists(path) else ""

    def status(self):
        return json.loads(self.read(os.path.join(self.p["WWW_DIR"], "awg_status.htm")))

    def conf(self):
        return self.read(os.path.join(self.p["AWG_DIR"], "awg0.conf"))

    def cleanup(self):
        shutil.rmtree(self.t, ignore_errors=True)


BASE = {
    "awg_privatekey": KEY_A,
    "awg_peer_pubkey": KEY_B,
    "awg_peer_endpoint": "198.51.100.7:51820",
    "awg_address": "10.8.1.2/32",
    "awg_peer_allowedips": "0.0.0.0/0",
    "awg_peer_keepalive": "25",
}


class Base(unittest.TestCase):
    def router(self, settings=None, nvram=None):
        r = Router(settings, nvram)
        self.addCleanup(r.cleanup)
        return r


class TestHelpers(Base):
    def test_settings_parsing_keeps_values_verbatim(self):
        r = self.router({"awg_a": "it's a \"quoted\" value \\ with $HOME and `x`",
                         "awg_b": "", "awg_c": "x y  z"})
        res = r.fn('printf "[%s]" "$(setting awg_a)"; printf "[%s]" "$(setting awg_b)"; '
                   'printf "[%s]" "$(setting awg_c)"; printf "[%s]" "$(setting awg_missing)"')
        self.assertEqual(res.stdout, "[it's a \"quoted\" value \\ with $HOME and `x`][][x y  z][]", res.stderr)

    def test_b64_decode_matches_python(self):
        r = self.router()
        for sample in ["I1 = <b 0x1234abcd><r 10><c><t>\nI2 = <r 64>\n", "a", "ab", "abc",
                       "x" * 3000, "~!@#$%^&*()_+{}|:\"<>?"]:
            res = r.fn("b64_decode", stdin=b64(sample))
            self.assertEqual(res.stdout, sample, res.stderr)

    def test_validators(self):
        r = self.router()
        cases = [
            ("is_ipv4 192.168.1.1", 0), ("is_ipv4 256.1.1.1", 1), ("is_ipv4 1.2.3", 1),
            ("is_ipv4 1.2.3.4.", 1), ("is_ipv4 1..2.3", 1), ("is_cidr4 10.0.0.0/8", 0),
            ("is_cidr4 10.0.0.0/33", 1), ("is_mac AA:bb:cc:00:11:22", 0), ("is_mac AA:bb:cc:00:11", 1),
            ("is_range 5-8", 0), ("is_range 8-5", 1), ("is_range 4294967295", 0),
            ("is_range 4294967296", 1), ("is_range 70000 65535", 1), ("is_uint 012", 0),
            ("is_wgkey %s" % KEY_A, 0), ("is_wgkey abc=", 1), ("norm_bool true", 0), ("norm_bool maybe", 1),
        ]
        for code, want in cases:
            self.assertEqual(r.fn(code).returncode, want, code)

    def test_endpoint_host(self):
        r = self.router()
        self.assertEqual(r.fn("endpoint_host vpn.example.com:51820").stdout, "vpn.example.com")
        self.assertEqual(r.fn("endpoint_host '[2001:db8::1]:51820'").stdout, "2001:db8::1")

    def test_clients_rules_keeps_last_device_and_puts_direct_first(self):
        r = self.router({"awg_clients": "192.168.50.10,TV,vpn_all,;192.168.50.11,Phone,direct,AA:BB:CC:DD:EE:01;"
                                        "bad,X,vpn_all,;192.168.50.12,PC,vpn_geo,"})
        res = r.fn("clients_rules")
        self.assertEqual(res.stdout.splitlines(), [
            "direct mac AA:BB:CC:DD:EE:01 t0 Phone",
            "vpn_all ip 192.168.50.10 t0 TV",
            "vpn_geo ip 192.168.50.12 t0 PC",
        ], res.stderr)


class TestConfig(Base):
    def test_full_config_with_awg_3_1_fields(self):
        s = dict(BASE)
        s.update({
            "awg_listenport": "51820", "awg_jc": "4", "awg_jmin": "40", "awg_jmax": "70",
            "awg_s1": "20", "awg_s2": "30", "awg_s3": "15", "awg_s4": "18",
            "awg_h1": "1-100", "awg_h2": "200", "awg_h3": "300", "awg_h4": "400-500",
            "awg_i1_b64": b64("<b 0xdeadbeef><r 16>"), "awg_i3_b64": b64("<t>"),
            "awg_header_protection_key": KEY_C, "awg_content_padding": "44-61",
            "awg_rekey_after": "104-121", "awg_random_trailers": "true", "awg_disable_cookies": "0",
            "awg_peer_psk": KEY_D, "awg_peer_allowedips": "0.0.0.0/0,::/0",
            "awg_address": "10.8.1.2/32,fd42::2/128", "awg_mtu": "1376",
        })
        r = self.router(s)
        res = r.fn("gen_config")
        self.assertEqual(res.returncode, 0, res.stderr + r.log())
        conf = r.conf()
        for line in ["PrivateKey = " + KEY_A, "ListenPort = 51820", "Jc = 4", "Jmin = 40", "S3 = 15",
                     "H1 = 1-100", "H4 = 400-500", "I1 = <b 0xdeadbeef><r 16>", "I3 = <t>",
                     "HeaderProtectionKey = " + KEY_C, "ContentPaddingAddition = 44-61",
                     "RekeyAfterTime = 104-121", "RandomTrailers = on", "DisableCookies = off",
                     "PublicKey = " + KEY_B, "PresharedKey = " + KEY_D,
                     "Endpoint = 198.51.100.7:51820", "AllowedIPs = 0.0.0.0/0, ::/0",
                     "PersistentKeepalive = 25"]:
            self.assertIn(line + "\n", conf)
        self.assertNotIn("I2 =", conf)
        self.assertIn("S1 = 20", conf)
        envf = r.read(os.path.join(r.p["AWG_DIR"], "awg0.env"))
        self.assertIn('ADDRESS="10.8.1.2/32"', envf)
        self.assertIn('MTU="1376"', envf)

    def test_small_s_values_clamped_with_header_protection(self):
        s = dict(BASE, awg_s1="5", awg_s4="0", awg_header_protection_key=KEY_C)
        r = self.router(s)
        self.assertEqual(r.fn("gen_config").returncode, 0)
        self.assertIn("S1 = 12\n", r.conf())
        self.assertIn("S4 = 12\n", r.conf())

    def test_rejects_bad_values(self):
        bad = [
            {"awg_jmin": "80", "awg_jmax": "70"},
            {"awg_s1": "70000"},
            {"awg_h1": "9-1"},
            {"awg_random_trailers": "maybe"},
            {"awg_peer_endpoint": "no-port"},
            {"awg_peer_endpoint": "evil;rm -rf:51820"},
            {"awg_privatekey": "short="},
            {"awg_mtu": "100"},
            {"awg_peer_allowedips": "0.0.0.0/0;reboot"},
            {"awg_privatekey": ""},
        ]
        for extra in bad:
            r = self.router(dict(BASE, **extra))
            self.assertEqual(r.fn("gen_config").returncode, 1, extra)

    def test_persistent_keepalive_forms(self):
        # awg 3.x parses PersistentKeepalive as a uint16 "lo-hi" range; seen on a
        # real RT-AX58U config: "25-35" (2.0.0 rejected it and refused to save)
        for val, line in (("25-35", "PersistentKeepalive = 25-35"), ("25", "PersistentKeepalive = 25"),
                          (" 10 - 20 ", "PersistentKeepalive = 10-20")):
            r = self.router(dict(BASE, awg_peer_keepalive=val))
            self.assertEqual(r.fn("gen_config").returncode, 0, r.log())
            self.assertIn(line + "\n", r.conf())
        for val in ("off", "OFF", "0"):
            r = self.router(dict(BASE, awg_peer_keepalive=val))
            self.assertEqual(r.fn("gen_config").returncode, 0, val)
            self.assertNotIn("PersistentKeepalive", r.conf())
        for bad in ("35-25", "70000", "x", "1-70000"):
            r = self.router(dict(BASE, awg_peer_keepalive=bad))
            self.assertEqual(r.fn("gen_config").returncode, 1, bad)

    def test_legacy_initdata_blob(self):
        blob = b64("I1 = <b 0x01>\nI2 = <r 8>\r\nI3 = <c>\n")
        r = self.router(dict(BASE, awg_initdata=blob))
        self.assertEqual(r.fn("gen_config").returncode, 0)
        self.assertIn("I1 = <b 0x01>\nI2 = <r 8>\nI3 = <c>\n", r.conf())
        # Once the new per-field keys exist, the blob is ignored entirely.
        r = self.router(dict(BASE, awg_initdata=blob, awg_i2_b64=b64("<r 9>")))
        self.assertEqual(r.fn("gen_config").returncode, 0)
        self.assertIn("I2 = <r 9>\n", r.conf())
        self.assertNotIn("I1 =", r.conf())

    def test_config_changed_flag(self):
        r = self.router(BASE)
        res = r.fn('gen_config >/dev/null; echo "$CONFIG_CHANGED"; gen_config >/dev/null; echo "$CONFIG_CHANGED"')
        self.assertEqual(res.stdout.split(), ["1", "0"], res.stderr)


def chain(st, table, name, fam="ipt"):
    return st[fam][table].get(name)


class TestTunnel(Base):
    def started(self, settings=None, nvram=None, extra=None):
        r = self.router(dict(BASE, **(settings or {})), nvram)
        r.run("start", extra=extra)
        return r

    def test_start_builds_everything_and_stop_removes_it(self):
        r = self.started({"awg_default_policy": "vpn_all"})
        st = r.state()
        self.assertIn("awg0", st["links"])
        self.assertEqual(st["links"]["awg0"]["mtu"], 1280)
        self.assertEqual(st["links"]["awg0"]["addrs"], ["10.8.1.2/32"])
        self.assertTrue(st["links"]["awg0"]["up"])
        self.assertEqual(st["daemon_env"]["LOG_LEVEL"], "error")
        self.assertEqual(st["daemon_env"]["GOMEMLIMIT"], "200MiB")
        self.assertIn("default dev awg0", st["routes"]["300"])
        self.assertIn({"fwmark": "0x100/0xf00", "lookup": "300", "prio": "98"}, st["rules"])
        self.assertIn({"from": "10.8.1.2", "lookup": "400", "prio": "100"}, st["rules"])
        self.assertIn("-i awg+ -j AWG_IN", st["ipt"]["filter"]["INPUT"])
        self.assertIn("-j AWG_FWD", st["ipt"]["filter"]["FORWARD"])
        self.assertIn("-i br+ -j AWG", st["ipt"]["mangle"]["PREROUTING"])
        self.assertIn("-o awg+ -j AWG_NAT", st["ipt"]["nat"]["POSTROUTING"])
        self.assertEqual(chain(st, "nat", "AWG_NAT"), ["-j MASQUERADE"])
        self.assertIn("awg_watchdog", st["cron"])
        self.assertEqual(r.read(os.path.join(r.p["SYS_ROOT"], "proc/sys/net/ipv4/conf/all/rp_filter")).strip(), "2")
        s = r.status()
        self.assertTrue(s["running"])
        self.assertEqual(s["public_key"], "LOCALPUB=")
        self.assertEqual(s["peers"][0]["endpoint"], "198.51.100.7:51820")
        self.assertEqual(s["peers"][0]["transfer_tx"], "2.0 MiB")
        self.assertIn("Tunnel verified", r.log())

        r.run("stop")
        st = r.state()
        self.assertEqual(st["links"], {})
        for fam in ("ipt", "ip6t"):
            for table, chains in st[fam].items():
                for name, rules in chains.items():
                    self.assertFalse(name.startswith("AWG"), (fam, table, name))
                    for rule in rules:
                        self.assertNotIn("AWG", rule)
                        self.assertNotIn("awg0", rule)
        self.assertEqual(st["sets"], {})
        self.assertEqual(st["rules"], [])
        self.assertEqual(st["cron"], {})
        self.assertEqual(r.read(os.path.join(r.p["SYS_ROOT"], "proc/sys/net/ipv4/conf/all/rp_filter")).strip(), "1")
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "wanted")))
        self.assertFalse(r.status()["running"])

    def test_policy_rule_order(self):
        r = self.started({
            "awg_default_policy": "vpn_all",
            "awg_clients": "192.168.50.20,Phone,vpn_geo,AA:BB:CC:DD:EE:01;192.168.50.21,TV,direct,;"
                           "192.168.50.22,PC,vpn_all,",
            "awg_geoip_services": "telegram",
        })
        awg = chain(r.state(), "mangle", "AWG")
        mark = "-j MARK --set-xmark 0x100/0xf00"
        # Exclusions first: router itself, every connected subnet except the
        # tunnel's own (WAN-side, LAN, guest bridge), multicast, DHCP/NTP,
        # the VPN server.
        self.assertEqual(awg[:7], [
            "-m addrtype --dst-type LOCAL -j RETURN",
            "-d 10.0.0.0/24 -j RETURN",
            "-d 192.168.50.0/24 -j RETURN",
            "-d 192.168.101.0/24 -j RETURN",
            "-d 224.0.0.0/4 -j RETURN",
            "-p udp -m multiport --dports 67,68,123 -j RETURN",
            "-d 198.51.100.7 -j RETURN",
        ])
        tail = [x for x in awg if "addrtype" not in x and not x.startswith("-d ") and "multiport" not in x]
        self.assertEqual(tail, [
            "-s 192.168.50.21 -j RETURN",
            "-m mac --mac-source AA:BB:CC:DD:EE:01 -j AWG_GEO",
            "-m mac --mac-source AA:BB:CC:DD:EE:01 -j RETURN",
            "-s 192.168.50.22 " + mark,
            "-s 192.168.50.22 -j RETURN",
            mark,
        ])
        self.assertIn("-d 198.51.100.7 -j RETURN", awg)
        geo = chain(r.state(), "mangle", "AWG_GEO")
        self.assertEqual(geo, ["-m set --match-set awg_geo dst " + mark, "-m set --match-set awg_dns dst " + mark])

    def test_filter_chain_order_and_dns(self):
        r = self.started({"awg_default_policy": "vpn_all"})
        fwd_rules = chain(r.state(), "filter", "AWG_FWD")
        # the DoT/DoQ/DoH rejects live in AWG_DNSF, hooked into FORWARD before AWG_FWD
        # (it ends with "-o awg+ -j ACCEPT")
        fwd = r.state()["ipt"]["filter"]["FORWARD"]
        self.assertLess(fwd.index("-i br+ -j AWG_DNSF"), fwd.index("-j AWG_FWD"), fwd)
        dnsf = chain(r.state(), "filter", "AWG_DNSF")
        self.assertIn("-p tcp --dport 853 -j REJECT", dnsf)
        self.assertIn("-d 1.1.1.1 -p tcp --dport 443 -j REJECT", dnsf)
        self.assertEqual(fwd_rules[0], "-o awg+ -p udp --dport 443 -j REJECT")
        self.assertIn("-i awg+ -j DROP", fwd_rules)
        self.assertEqual(chain(r.state(), "filter", "AWG_IN"),
                         ["-m state --state RELATED,ESTABLISHED -j ACCEPT", "-j DROP"])
        self.assertEqual(chain(r.state(), "nat", "AWG_DNS"), [
            "-p udp --dport 53 -j REDIRECT --to-ports 53", "-p tcp --dport 53 -j REDIRECT --to-ports 53"])

    def test_dns_bypass_guard(self):
        # vpn_all only, no domain lists: the include still carries the guard
        r = self.started({"awg_default_policy": "vpn_all"})
        inc = r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf"))
        self.assertIn("address=/use-application-dns.net/\n", inc)          # Firefox DoH canary
        self.assertIn("address=/mask.icloud.com/mask-h2.icloud.com/\n", inc)  # iCloud Private Relay
        self.assertRegex(inc, r"address=/dns\.google/[^\n]*/cloudflare-dns\.com/")
        self.assertNotIn("ipset=", inc)
        self.assertIn("conf-file=", r.read(r.p["DNSMASQ_INCLUDE"]))
        self.assertIn("-p udp --dport 853 -j REJECT", chain(r.state(), "filter", "AWG_DNSF"))   # DoQ
        r.run("stop")
        self.assertFalse(os.path.exists(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf")))

    def test_direct_default_has_no_dns_enforcement(self):
        r = self.started({"awg_default_policy": "direct"})
        # nothing to intercept for: the interception chains do not exist at all
        self.assertIsNone(chain(r.state(), "nat", "AWG_DNS"))
        self.assertIsNone(chain(r.state(), "filter", "AWG_DNSF"))
        self.assertFalse(any("853" in x for x in chain(r.state(), "filter", "AWG_FWD")))

    def include(self, r):
        return r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf"))

    def test_direct_mode_beats_vpn_all(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_all", awg_direct_geosite="news",
                             awg_direct_domains="bank.example.ru", awg_direct_ips="203.0.113.0/24"))
        r.run("update_geo")
        r.run("start")
        mangle = chain(r.state(), "mangle", "AWG")
        ret_ip = mangle.index("-m set --match-set awg_dgeo dst -j RETURN")
        ret_dns = mangle.index("-m set --match-set awg_ddns dst -j RETURN")
        mark = mangle.index("-j MARK --set-xmark 0x100/0xf00")          # the vpn_all default
        self.assertLess(max(ret_ip, ret_dns), mark, mangle)
        self.assertEqual(r.state()["sets"]["awg_dgeo"]["entries"], ["203.0.113.0/24"])
        inc = self.include(r)
        self.assertRegex(inc, r"ipset=/bank\.example\.ru/news\.example/awg_ddns\n")
        self.assertEqual(r.status()["direct_entries"], 3)
        r.run("stop")
        self.assertNotIn("awg_dgeo", r.state()["sets"])

    def test_direct_lists_unused_without_vpn_policy(self):
        r = self.started({"awg_default_policy": "direct", "awg_direct_domains": "bank.example.ru"})
        self.assertNotIn("-m set --match-set awg_dgeo dst -j RETURN", chain(r.state(), "mangle", "AWG"))
        self.assertEqual(r.status()["direct_entries"], 0)

    def test_block_mode(self):
        r = self.started({"awg_default_policy": "direct", "awg_block_domains": "ads.example.com, tracker.example.net",
                          "awg_block_ips": "198.18.5.0/24"})
        st = r.state()
        self.assertEqual(chain(st, "filter", "AWG_BLK"), ["-m set --match-set awg_bgeo dst -j REJECT"])
        self.assertIn("-i br+ -j AWG_BLK", st["ipt"]["filter"]["FORWARD"])
        self.assertEqual(st["sets"]["awg_bgeo"]["entries"], ["198.18.5.0/24"])
        self.assertIn("address=/ads.example.com/tracker.example.net/\n", self.include(r))
        self.assertEqual(r.status()["block_entries"], 3)
        r.run("stop")
        self.assertNotIn("AWG_BLK", r.state()["ipt"]["filter"])

    def test_mode_precedence(self):
        r = self.started({"awg_default_policy": "vpn_geo",
                          "awg_geo_custom_domains": "both.example.com, vpn-only.example.com, vpndirect.example.com",
                          "awg_direct_domains": "vpndirect.example.com",
                          "awg_block_domains": "both.example.com"})
        inc = self.include(r)
        self.assertIn("ipset=/vpn-only.example.com/awg_dns\n", inc)
        self.assertIn("ipset=/vpndirect.example.com/awg_ddns\n", inc)
        self.assertIn("address=/both.example.com/\n", inc)
        self.assertNotRegex(inc, r"ipset=/[^\n]*both\.example\.com")

    def test_user_sections_join_their_modes(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_geo", awg_geo_custom_domains="builtin-vpn.example.com",
                             awg_sections="c1,c2,c9,bogus",
                             awg_sec_c1_name="Банки", awg_sec_c1_mode="direct", awg_sec_c1_domains="bank.example.ru",
                             awg_sec_c2_name="Реклама", awg_sec_c2_mode="block", awg_sec_c2_domains="ads.example.com",
                             awg_sec_c2_ips="198.18.7.0/24",
                             awg_sec_c9_name="Новости", awg_sec_c9_mode="vpn", awg_sec_c9_geosite="news",
                             awg_sec_c5_mode="block", awg_sec_c5_domains="deleted.example.com"))   # not listed
        r.run("update_geo")
        r.run("start")
        inc = self.include(r)
        self.assertRegex(inc, r"ipset=/builtin-vpn\.example\.com/news\.example/awg_dns\n")
        self.assertIn("ipset=/bank.example.ru/awg_ddns\n", inc)
        self.assertIn("address=/ads.example.com/\n", inc)
        self.assertNotIn("deleted.example.com", inc)
        self.assertEqual(r.state()["sets"]["awg_bgeo"]["entries"], ["198.18.7.0/24"])
        self.assertIn("-m set --match-set awg_ddns dst -j RETURN", chain(r.state(), "mangle", "AWG"))

    def test_remote_list_any_format(self):
        url = "https://lists.example.org/x/main/custom/mixed.lst"   # sim: served from tests/fixtures/custom
        r = self.router(dict(BASE, awg_default_policy="direct", awg_block_urls=url))
        r.run("update_geo")
        r.run("start")
        inc = self.include(r)
        blocked = [d for line in inc.splitlines() if line.startswith("address=") for d in line.split("/")[1:-1]]
        for d in ["plain.example.com", "spaced.example.com", "hosts-entry.example.net", "hosts-local.example.net",
                  "dnsmasq-a.example.org", "dnsmasq-b.example.org", "ipset-entry.example.org", "full-prefix.example.io",
                  "domain-prefix.example.io", "clash.example.io", "wildcard.example.io",
                  "adblock-rule.example.com", "adblock-opts.example.com", "clash-domain.example.io",
                  "yaml-suffix.example.io", "yaml-plus.example.io"]:
            self.assertIn(d, blocked)
        for junk in ["localhost", "not", "1.2.3.400", "somelist", "1.1.1.1", "exception.example.com",
                     "keyword-skipped.example.com", "category-ads", "clashkeyword", "payload:"]:
            self.assertNotIn(junk, blocked)
        self.assertFalse([d for d in blocked if "regexp" in d], blocked)
        self.assertEqual(sorted(r.state()["sets"]["awg_bgeo"]["entries"]),
                         ["192.0.2.0/24", "192.0.2.128/25", "198.51.100.0/24", "203.0.113.7"])

    def test_singbox_source_json_and_binary_rule_sets(self):
        base = "https://lists.example.org/x/main/custom/"
        r = self.router(dict(BASE, awg_default_policy="direct",
                             awg_block_urls=base + "singbox.json," + base + "binary.srs"))
        r.run("update_geo", check=False)
        self.assertIn("binary.srs is a binary rule set (sing-box .srs", r.log())
        r.run("start")
        inc = self.include(r)
        self.assertIn("address=/json-domain.example.com/json-suffix.example.com/json-suffix2.example.com/\n", inc)
        self.assertNotIn("jsonkeyword", inc)                      # domain_keyword is not a domain rule
        self.assertEqual(r.state()["sets"]["awg_bgeo"]["entries"], ["203.0.113.64/26"])

    def test_local_file_list(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_all"))
        r.write("jffs/lists/direct.txt", "local-direct.example.com\n100.64.0.0/10\n")
        r.set_settings(dict(BASE, awg_default_policy="vpn_all",
                            awg_direct_files=posix(os.path.join(r.t, "jffs", "lists", "direct.txt")) + ",/nonexistent/list"))
        r.run("start")
        self.assertIn("ipset=/local-direct.example.com/awg_ddns\n", self.include(r))
        self.assertEqual(r.state()["sets"]["awg_dgeo"]["entries"], ["100.64.0.0/10"])
        self.assertIn("list file /nonexistent/list not found", r.log())

    def test_update_interval(self):
        for settings, want in [({"awg_geo_update_interval": "3h"}, "13 */3 * * *"),
                               ({"awg_geo_autoupdate": "1"}, "0 4 * * *"),        # older setting
                               ({"awg_geo_update_interval": "off", "awg_geo_autoupdate": "1"}, None)]:
            r = self.started(dict(settings, awg_default_policy="vpn_geo"))
            line = r.state()["cron"].get("awg_geo_update")
            if want is None:
                self.assertIsNone(line, settings)
            else:
                self.assertTrue(line.startswith(want + " "), (settings, line))

    def test_lists_through_the_tunnel(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_geo", awg_geosite_services="youtube", awg_lists_via_vpn="1"))
        r.write("opt/amneziawg/geo/services/youtube.txt", "youtube.com\n")   # cached: no background download
        r.run("start")
        r.reset_calls()
        r.run("update_geo")
        dl = [c for c in r.calls() if c.startswith("curl") and "youtube" in c]
        self.assertIn("--interface awg0", dl[0])

    def test_geoip_selection_is_honoured(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_geo", awg_geoip_services="telegram"))
        geoip = os.path.join(r.p["AWG_DIR"], "geo", "geoip")
        os.makedirs(geoip)
        r.write(os.path.join(geoip, "telegram.cidr"), "91.108.4.0/22\n149.154.160.0/20\n")
        r.write(os.path.join(geoip, "discord.cidr"), "162.159.128.0/19\n")
        r.set_settings(dict(BASE, awg_default_policy="vpn_geo", awg_geoip_services="telegram",
                            awg_geo_custom_ips="8.8.8.8, 1.1.1.0/24,nonsense"))
        r.run("start")
        entries = r.state()["sets"]["awg_geo"]["entries"]
        self.assertEqual(sorted(entries), sorted(["91.108.4.0/22", "149.154.160.0/20", "8.8.8.8", "1.1.1.0/24"]))
        self.assertNotIn("awg_geo.tmp", r.state()["sets"])
        self.assertEqual(r.status()["geo_cidrs"], 4)

    def test_missing_geo_lists_downloaded_and_filtered(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_geo", awg_geoip_services="telegram",
                             awg_geosite_services="youtube,ru_inside"))
        r.run("update_geo")
        cidr = r.read(os.path.join(r.p["AWG_DIR"], "geo", "geoip", "telegram.cidr"))
        self.assertEqual(cidr.split(), ["91.108.4.0/22", "91.108.8.0/22", "149.154.160.0/20"])
        yt = r.read(os.path.join(r.p["AWG_DIR"], "geo", "services", "youtube.txt")).split()
        self.assertIn("googlevideo.com", yt)
        self.assertIn("ytimg.com", yt)
        self.assertNotIn("bad", yt)
        self.assertFalse(os.path.exists(os.path.join(r.p["AWG_DIR"], "geo", "geoip", "discord.cidr")))
        downloads = [c for c in r.calls() if c.startswith("curl")]
        self.assertEqual(len(downloads), 3)

    def test_dnsmasq_conf_and_no_restart_when_unchanged(self):
        r = self.router(dict(BASE, awg_default_policy="vpn_geo", awg_geosite_services="youtube,ru_inside",
                             awg_geo_custom_domains="my.example.org, YOUTUBE.com,bad_domain!"))
        r.run("update_geo")
        r.run("start")
        conf = r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf")).splitlines()
        lines = [x for x in conf if x.startswith("ipset=")]
        domains = [d for x in lines for d in x.split("/")[1:-1]]
        self.assertEqual(len(domains), len(set(domains)))
        self.assertEqual(domains[0], "my.example.org")
        self.assertIn("rutracker.org", domains)
        self.assertTrue(all(x.endswith("/awg_dns") for x in lines))
        self.assertTrue(all(len(x.split("/")) - 2 <= 20 for x in lines))
        self.assertIn("conf-file=", r.read(r.p["DNSMASQ_INCLUDE"]))
        self.assertEqual(r.status()["geo_domains"], len(domains))
        r.reset_calls()
        r.run("firewall_restart")
        self.assertFalse([c for c in r.calls() if "restart_dnsmasq" in c], r.calls())
        r.run("stop")
        self.assertNotIn("conf-file=", r.read(r.p["DNSMASQ_INCLUDE"]))

    def test_ipv6_guard(self):
        r = self.started({"awg_default_policy": "vpn_geo",
                          "awg_clients": "192.168.50.20,Phone,vpn_all,AA:BB:CC:DD:EE:01;"
                                         "192.168.50.21,TV,direct,AA:BB:CC:DD:EE:02"},
                         nvram={"ipv6_service": "dhcp6"})
        st = r.state()
        self.assertIn("-i br+ -j AWG6", st["ip6t"]["filter"]["FORWARD"])
        rej = "-j REJECT --reject-with icmp6-adm-prohibited"
        self.assertEqual(st["ip6t"]["filter"]["AWG6"], [
            "-o br+ -j RETURN",
            "-m mac --mac-source AA:BB:CC:DD:EE:02 -j RETURN",
            "-m mac --mac-source AA:BB:CC:DD:EE:01 " + rej,
            "-m set --match-set awg_dns6 dst " + rej,
        ])
        # DNS cannot be redirected over IPv6: refused, devices fall back to IPv4
        self.assertEqual(st["ip6t"]["filter"]["AWG_DNS6"], [
            "-p udp --dport 53 " + rej, "-p tcp --dport 53 " + rej,
            "-p tcp --dport 853 " + rej, "-p udp --dport 853 " + rej])
        self.assertEqual(st["ip6t"]["filter"]["FORWARD"][0], "-i br+ -j AWG_DNS6")
        r.run("stop")
        st = r.state()
        self.assertNotIn("AWG6", st["ip6t"]["filter"])
        self.assertEqual(st["sets"], {})

    def test_status_json_survives_hostile_text(self):
        r = self.started({"awg_clients": 'x,Back\\slash "q",vpn_all,'})
        logf = os.path.join(r.p["RUN_DIR"], "amneziawg.log")
        with open(logf, "a", encoding="utf-8") as f:
            f.write('Nov 28 C:\\path "quoted"\ttab \x01 ctrl кириллица\n')
        r.run("status")
        s = r.status()
        self.assertIn('C:\\path "quoted"', s["log"])
        self.assertIn('Back\\slash "q"', s["clients"])

    def test_service_event_token(self):
        r = self.started()
        r.run("service_event", "start", "awgstop_Ab12x")
        op = r.status()["op"]
        self.assertEqual(op, {"id": "Ab12x", "name": "stop", "state": "done", "msg": ""})
        r.run("service_event", "start", "awgstart_q9", extra={"SIM_HS_AGE": "never", "SIM_PING_RC": "1"},
              check=False)
        op = r.status()["op"]
        self.assertEqual((op["id"], op["state"]), ("q9", "error"))
        self.assertFalse(r.status()["running"])  # manual start rolled back
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "wanted")))

    def test_status_link_is_decided_on_the_router(self):
        r = self.started()
        self.assertIn("awg_status", r.state()["cron"])          # refreshed every minute
        s = r.status()
        self.assertEqual(s["link"], "up")
        self.assertLessEqual(s["handshake_age"], 10)
        r.run("status_refresh", extra={"SIM_HS_AGE": "500"})     # server gone: no handshake comes
        self.assertEqual(r.status()["link"], "down")
        self.assertTrue([c for c in r.calls() if c.startswith("ping") and "awg0" in c])
        r.run("stop")
        self.assertNotIn("awg_status", r.state()["cron"])
        self.assertEqual(r.status()["link"], "")

    def test_connection_stats_per_device(self):
        r = self.started({"awg_default_policy": "vpn_geo",
                          "awg_clients": "192.168.50.11,PS5,direct,AA:BB:CC:00:00:11"})
        ct = [
            # device .10: two connections to the same address and one DNS query through the tunnel
            "ipv4     2 tcp      6 431999 ESTABLISHED src=192.168.50.10 dst=142.250.74.14 sport=50001 dport=443 packets=10 bytes=1000 "
            "src=142.250.74.14 dst=10.8.1.2 sport=443 dport=50001 packets=12 bytes=9000 [ASSURED] mark=0 use=1",
            "ipv4     2 tcp      6 431999 ESTABLISHED src=192.168.50.10 dst=142.250.74.14 sport=50002 dport=443 packets=1 bytes=100 "
            "src=142.250.74.14 dst=10.8.1.2 sport=443 dport=50002 packets=1 bytes=200 [ASSURED] mark=0 use=1",
            "ipv4     2 udp      17 29 src=192.168.50.10 dst=1.1.1.1 sport=40000 dport=53 src=1.1.1.1 dst=10.8.1.2 sport=53 dport=40000 mark=0 use=1",
            # device .11 direct (reply to the WAN address)
            "ipv4     2 tcp      6 300 ESTABLISHED src=192.168.50.11 dst=93.184.216.34 sport=50100 dport=80 "
            "src=93.184.216.34 dst=10.0.0.2 sport=80 dport=50100 [ASSURED] mark=0 use=1",
            # skipped: the router itself, LAN to LAN, IPv6
            "ipv4     2 tcp      6 300 ESTABLISHED src=192.168.50.1 dst=140.82.112.3 sport=40100 dport=443 "
            "src=140.82.112.3 dst=10.0.0.2 sport=443 dport=40100 [ASSURED] mark=0 use=1",
            "ipv4     2 tcp      6 300 ESTABLISHED src=192.168.50.10 dst=192.168.50.11 sport=40200 dport=8080 "
            "src=192.168.50.11 dst=192.168.50.10 sport=8080 dport=40200 [ASSURED] mark=0 use=1",
            "ipv6     10 tcp      6 300 ESTABLISHED src=fd00::10 dst=2606:4700::1111 sport=1 dport=443 src=2606:4700::1111 dst=fd00::10 sport=443 dport=1 mark=0 use=1",
        ]
        r.write("sys/proc/net/nf_conntrack", "\n".join(ct) + "\n")
        r.write("sys/var/lib/misc/dnsmasq.leases", "1795900000 aa:bb:cc:00:00:10 192.168.50.10 iphone-misha *\n")
        r.write("sys/proc/net/arp", "IP address       HW type     Flags       HW address            Mask     Device\n"
                                    "192.168.50.10    0x1         0x2         aa:bb:cc:00:00:10     *        br0\n"
                                    "192.168.50.11    0x1         0x2         aa:bb:cc:00:00:11     *        br0\n")
        r.run("status_refresh")
        c = json.loads(r.read(os.path.join(r.p["WWW_DIR"], "awg_conns.htm")))
        self.assertEqual(c["tunnel_addr"], "10.8.1.2")
        devs = {d["ip"]: d for d in c["devices"]}
        self.assertEqual(sorted(devs), ["192.168.50.10", "192.168.50.11"])
        d10, d11 = devs["192.168.50.10"], devs["192.168.50.11"]
        self.assertEqual((d10["name"], d10["mac"], d10["vpn"], d10["direct"], d10["vpn_bytes"]),
                         ("iphone-misha", "AA:BB:CC:00:00:10", 3, 0, 10300))
        self.assertEqual(d10["top"][0], {"dst": "142.250.74.14", "port": "443", "proto": "tcp", "n": 2, "bytes": 10300, "tunnel": "t0"})
        self.assertEqual(d10["top"][1]["dst"], "1.1.1.1")
        self.assertEqual((d11["name"], d11["vpn"], d11["direct"], d11["top"]), ("PS5", 0, 1, []))
        # on demand from the page, quietly (no operation in the status)
        os.remove(os.path.join(r.p["WWW_DIR"], "awg_conns.htm"))
        r.run("service_event", "start", "awgconns_x1")
        self.assertTrue(os.path.exists(os.path.join(r.p["WWW_DIR"], "awg_conns.htm")))

    def test_two_tunnels_devices_and_sections_choose(self):
        r = self.started({"awg_default_policy": "vpn_geo", "awg_geo_custom_domains": "main-list.example.com",
                          "awg_tunnels": "t1", "awg_t1_name": "Германия", "awg_t1_privatekey": KEY_C,
                          "awg_t1_peer_pubkey": KEY_D, "awg_t1_peer_endpoint": "203.0.113.9:51821",
                          "awg_t1_address": "10.9.0.2/32", "awg_t1_peer_allowedips": "0.0.0.0/0",
                          "awg_clients": "192.168.50.20,TV,vpn_all,AA:BB:CC:DD:EE:20,t1;192.168.50.21,PC,vpn_all,,",
                          "awg_sections": "c1", "awg_sec_c1_mode": "vpn", "awg_sec_c1_tunnel": "t1",
                          "awg_sec_c1_domains": "second-list.example.com"})
        st = r.state()
        self.assertIn("awg1", st["links"])
        self.assertIn("default dev awg1", st["routes"]["301"])
        self.assertIn("default dev awg1", st["routes"]["401"])
        self.assertIn({"fwmark": "0x200/0xf00", "lookup": "301", "prio": "98"}, st["rules"])
        self.assertIn({"from": "10.9.0.2", "lookup": "401", "prio": "100"}, st["rules"])
        self.assertIn({"fwmark": "0x100/0xf00", "lookup": "300", "prio": "98"}, st["rules"])
        mangle = chain(st, "mangle", "AWG")
        self.assertIn("-m mac --mac-source AA:BB:CC:DD:EE:20 -j MARK --set-xmark 0x200/0xf00", mangle)   # TV -> t1
        self.assertIn("-s 192.168.50.21 -j MARK --set-xmark 0x100/0xf00", mangle)                       # PC -> default
        self.assertIn("-d 198.51.100.7 -j RETURN", mangle)     # both servers stay outside the tunnels
        self.assertIn("-d 203.0.113.9 -j RETURN", mangle)
        geo = chain(st, "mangle", "AWG_GEO")
        self.assertEqual(geo[:2], ["-m set --match-set awg_geo dst -j MARK --set-xmark 0x100/0xf00",
                                   "-m set --match-set awg_geo dst -j RETURN"])
        self.assertIn("-m set --match-set awg_dns_t1 dst -j MARK --set-xmark 0x200/0xf00", geo)
        inc = r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf"))
        self.assertIn("ipset=/main-list.example.com/awg_dns\n", inc)
        self.assertIn("ipset=/second-list.example.com/awg_dns_t1\n", inc)
        self.assertIn("Tunnel 'Германия' (awg1) started", r.log())
        r.run("stop")
        st = r.state()
        self.assertEqual(st["links"], {})
        self.assertEqual(st["rules"], [])
        self.assertNotIn("awg_geo_t1", st["sets"])

    TWO = {"awg_tunnel_name": "Основной", "awg_tunnels": "t1", "awg_t1_name": "Резерв", "awg_t1_privatekey": KEY_C,
           "awg_t1_peer_pubkey": KEY_D, "awg_t1_peer_endpoint": "203.0.113.9:51821", "awg_t1_address": "10.9.0.2/32",
           "awg_t1_peer_allowedips": "0.0.0.0/0"}

    def test_failover_to_the_backup_tunnel_and_back(self):
        r = self.started(dict(self.TWO, awg_default_policy="vpn_all", awg_backup="t1"))
        dead = {"SIM_HS_AGE_awg0": "500", "SIM_PING_RC": "1"}
        r.run("status_refresh", extra=dead)
        self.assertEqual(r.state()["routes"]["300"], ["default dev awg1"])         # marked traffic -> backup
        self.assertEqual(r.state()["routes"]["400"], ["default dev awg0"])         # its own table stays
        self.assertIn("Failover: 'Основной' is not working, its traffic goes through 'Резерв'", r.log())
        tuns = {t["id"]: t for t in r.status()["tunnels"]}
        self.assertEqual((tuns["t0"]["link"], tuns["t0"]["via"], tuns["t0"]["backup"]), ("down", "t1", "t1"))
        self.assertEqual((tuns["t1"]["name"], tuns["t1"]["link"], tuns["t1"]["endpoint"]), ("Резерв", "up", "203.0.113.9:51821"))
        r.run("status_refresh", extra=dead)                                        # no repeated switching
        self.assertEqual(r.log().count("Failover: 'Основной' is not working"), 1)
        r.run("status_refresh")
        self.assertEqual(r.state()["routes"]["300"], ["default dev awg0"])
        self.assertIn("Failover: 'Основной' works again", r.log())
        self.assertEqual({t["id"]: t for t in r.status()["tunnels"]}["t0"]["via"], "")

    def test_no_backup_no_failover(self):
        r = self.started(dict(self.TWO, awg_default_policy="vpn_all"))
        r.run("status_refresh", extra={"SIM_HS_AGE_awg0": "500", "SIM_PING_RC": "1"})
        self.assertEqual(r.state()["routes"]["300"], ["default dev awg0"])
        self.assertNotIn("Failover", r.log())

    def test_watchdog_restarts_only_the_broken_extra_tunnel(self):
        r = self.started(dict(self.TWO, awg_default_policy="vpn_all"))
        r.reset_calls()
        r.run("watchdog", extra={"SIM_HS_AGE_awg1": "500", "SIM_PING_RC": "1"})
        daemons = [c for c in r.calls() if c.startswith("amneziawg-go")]
        self.assertEqual(daemons, ["amneziawg-go awg1"], r.log())
        self.assertIn("tunnel 'Резерв' (awg1): no handshake", r.log())
        self.assertIn("awg0", r.state()["links"])

    def test_save_adds_changes_and_removes_extra_tunnels(self):
        r = self.started({"awg_default_policy": "vpn_all"})
        r.set_settings(dict(BASE, awg_default_policy="vpn_all", **self.TWO))
        r.reset_calls()
        r.run("service_event", "start", "awgsaveconf_a1")
        self.assertIn("awg1", r.state()["links"])
        self.assertEqual([c for c in r.calls() if c.startswith("amneziawg-go")], ["amneziawg-go awg1"])   # main untouched
        r.set_settings(dict(BASE, awg_default_policy="vpn_all", **dict(self.TWO, awg_t1_peer_endpoint="203.0.113.10:51821")))
        r.reset_calls()
        r.run("service_event", "start", "awgsaveconf_a2")
        self.assertEqual([c for c in r.calls() if c.startswith("amneziawg-go")], ["amneziawg-go awg1"])
        self.assertIn("Tunnel 'Резерв' changed, restarting it", r.log())
        r.set_settings(dict(BASE, awg_default_policy="vpn_all", awg_tunnels="none"))
        r.run("service_event", "start", "awgsaveconf_a3")
        self.assertNotIn("awg1", r.state()["links"])
        self.assertIn("awg0", r.state()["links"])
        self.assertIn("Tunnel awg1 removed", r.log())

    def test_extra_tunnel_that_fails_is_left_down(self):
        r = self.started({"awg_default_policy": "vpn_all", "awg_tunnels": "t1",
                          "awg_t1_privatekey": "broken", "awg_t1_peer_pubkey": KEY_D,
                          "awg_t1_peer_endpoint": "203.0.113.9:51821"})
        st = r.state()
        self.assertIn("awg0", st["links"])
        self.assertNotIn("awg1", st["links"])
        self.assertIn("did not start", r.log())
        self.assertTrue(r.status()["running"])

    def test_status_refresh_nudges_an_idle_tunnel(self):
        r = self.started()
        # idle, no keepalive: the last handshake is old, but the server answers
        r.run("status_refresh", extra={"SIM_HS_AGE": "500", "SIM_PING_HANDSHAKES": "1", "SIM_PING_RC": "1"})
        self.assertEqual(r.status()["link"], "up")

    def test_long_rekey_after_time_is_not_a_dead_tunnel(self):
        # AWG 3.0 RekeyAfterTime up to 300 s: a 250 s old handshake is normal
        r = self.started({"awg_rekey_after": "200-300"})
        r.run("status_refresh", extra={"SIM_HS_AGE": "250"})
        self.assertEqual(r.status()["link"], "up")
        r.reset_calls()
        r.run("watchdog", extra={"SIM_HS_AGE": "250", "SIM_PING_RC": "1"})   # ICMP filtered
        self.assertFalse([c for c in r.calls() if c.startswith("amneziawg-go")], r.log())

    def test_config_protocol_detection(self):
        cases = [
            ({}, ""),
            ({"awg_jc": "4", "awg_s1": "10", "awg_h1": "1"}, "1.0"),
            ({"awg_jc": "4", "awg_i1_b64": b64("<r 8>")}, "1.5"),
            ({"awg_jc": "4", "awg_s3": "20"}, "2.0"),
            ({"awg_jc": "4", "awg_h1": "100-200"}, "2.0"),
            ({"awg_s3": "20", "awg_rekey_after": "120-180"}, "3.0"),
            ({"awg_header_protection_key": KEY_C, "awg_random_trailers": "on"}, "3.1"),
        ]
        for settings, want in cases:
            r = self.router(dict(BASE, **settings))
            self.assertEqual(r.fn("config_protocol").stdout.strip(), want, settings)

    def test_manual_start_rolls_back_when_data_does_not_pass(self):
        # handshakes complete, data is dropped: e.g. a 2.0 config against a 1.x server
        r = self.router(dict(BASE, awg_jc="4", awg_s3="20", awg_s4="10"))
        res = r.run("start", extra={"SIM_DATA_FAIL": "1"}, check=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("no data passes through the tunnel", r.log())
        self.assertIn("this config is for AmneziaWG 2.0", r.log())
        self.assertFalse(r.status()["running"])

    def test_split_allowed_ips_cannot_be_probed(self):
        r = self.router(dict(BASE, awg_peer_allowedips="10.8.0.0/24"))
        r.run("start", extra={"SIM_DATA_FAIL": "1"})
        self.assertEqual(r.status()["link"], "up")
        self.assertNotIn("data passes", r.log())

    def test_watchdog_finds_and_clears_no_data(self):
        r = self.started({"awg_s3": "20"})
        self.assertIn("handshake with the server is fresh, data passes", r.log())
        self.assertEqual(r.status()["awg_protocol"], "2.0")
        r.write("tmp/amneziawg/data", "1 ok\n")                 # last verdict long ago
        r.reset_calls()
        r.run("watchdog", extra={"SIM_DATA_FAIL": "1"})
        self.assertEqual(r.status()["link"], "nodata")
        self.assertIn("WARNING: the server answers handshakes but no data passes", r.log())
        # a config mismatch is not fixed by restarting: no restart loop
        self.assertFalse([c for c in r.calls() if c.startswith("amneziawg-go")])
        r.run("watchdog")
        self.assertEqual(r.status()["link"], "up")
        self.assertIn("Data passes through the tunnel again", r.log())

    def test_rx_growth_counts_as_data(self):
        r = self.started()
        r.write("tmp/amneziawg/data", "1 fail\n")
        r.run("status_refresh", extra={"SIM_RX": "1000"})
        self.assertEqual(r.status()["link"], "nodata")
        r.run("status_refresh", extra={"SIM_RX": "3000"})       # handshakes only: not data
        self.assertEqual(r.status()["link"], "nodata")
        r.run("status_refresh", extra={"SIM_RX": "90000"})
        self.assertEqual(r.status()["link"], "up")

    def test_watchdog_keeps_healthy_tunnel(self):
        r = self.started()
        r.reset_calls()
        # Fresh handshake: a failing ping alone must not restart the tunnel.
        r.run("watchdog", extra={"SIM_PING_RC": "1"})
        self.assertFalse([c for c in r.calls() if c.startswith("amneziawg-go")])

    def test_watchdog_restarts_dead_tunnel(self):
        r = self.started()
        r.reset_calls()
        r.run("watchdog", extra={"SIM_HS_AGE": "900", "SIM_PING_RC": "1"})
        self.assertTrue([c for c in r.calls() if c.startswith("amneziawg-go")])
        self.assertIn("WATCHDOG: no handshake", r.log())
        self.assertIn("awg_watchdog", r.state()["cron"])

    def test_watchdog_survives_apply(self):
        # <= 1.6.0 deleted the watchdog cron on every firewall re-apply.
        r = self.started()
        r.run("service_event", "start", "awgsaveconf_t1")
        r.run("firewall_restart")
        self.assertIn("awg_watchdog", r.state()["cron"])

    def test_saveconf_restarts_only_on_change(self):
        r = self.started()
        r.reset_calls()
        r.run("service_event", "start", "awgsaveconf_t1")
        self.assertFalse([c for c in r.calls() if c.startswith("amneziawg-go")])
        r.set_settings(dict(BASE, awg_peer_endpoint="198.51.100.8:51820"))
        r.run("service_event", "start", "awgsaveconf_t2")
        self.assertTrue([c for c in r.calls() if c.startswith("amneziawg-go")])
        self.assertIn("Endpoint = 198.51.100.8:51820", r.state()["conf"])
        self.assertEqual(r.status()["op"]["state"], "done")

    def test_daemon_failure_reported(self):
        r = self.router(BASE)
        res = r.run("start", extra={"SIM_DAEMON_FAIL": "1"}, check=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("did not create awg0", r.log())
        self.assertIn("out of memory", r.log())

    def test_legacy_rules_removed_on_stop(self):
        r = self.started()
        st = r.state()
        st["ipt"]["filter"]["INPUT"].append("-i awg0 -j ACCEPT")
        st["ipt"]["filter"]["FORWARD"].append("-i awg0 -j ACCEPT")
        st["ipt"]["mangle"]["FORWARD"].append("-o awg0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu")
        st["ipt"]["nat"]["POSTROUTING"].append("-s 192.168.50.0/24 -o awg0 -j MASQUERADE")
        st["rules"].append({"from": "192.168.50.9", "lookup": "main", "prio": "97"})
        st["sets"]["awg_dst"] = {"type": "hash:net", "entries": []}
        with open(os.path.join(r.sim, "state.json"), "w") as f:
            json.dump(st, f)
        r.run("stop")
        st = r.state()
        flat = json.dumps(st["ipt"])
        self.assertNotIn("awg0", flat)
        self.assertEqual(st["rules"], [])
        self.assertEqual(st["sets"], {})


class TestInstall(Base):
    def test_install_page_hooks_idempotent_and_migrated(self):
        r = self.router()
        os.makedirs(r.p["ADDON_DIR"], exist_ok=True)
        shutil.copy(os.path.join(ROOT, "addon", "amneziawg_page.asp"), os.path.join(r.p["ADDON_DIR"], "amneziawg_page.asp"))
        shutil.copy(SCRIPT, os.path.join(r.p["ADDON_DIR"], "amneziawg.sh"))
        r.write("jffs/scripts/service-event", '#!/bin/sh\necho mine\necho "$2" | grep -q "^awg" && '
                '/jffs/addons/amneziawg/amneziawg.sh "service_event" "$1" "$2"\n')
        r.write("jffs/scripts/firewall-start", "#!/bin/sh\n/jffs/addons/amneziawg/amneziawg.sh firewall_restart  # AmneziaWG\n")
        r.write("sys/tmp/menuTree.js", '{url: "Advanced_VPN_OpenVPN.asp", tabName: "OpenVPN"},\n'
                                       '{url: "user9.asp", tabName: "OtherAddon"},\n'
                                       '{url: "user2.asp", tabName: "AmneziaWG"},\n')
        for _ in range(2):
            r.run("install_page")
        se = r.read(os.path.join(r.p["JFFS_SCRIPTS"], "service-event"))
        self.assertIn("echo mine", se)
        self.assertEqual(se.count("amneziawg.sh"), 1, se)
        self.assertIn('awg*) /jffs/addons/amneziawg/amneziawg.sh service_event "$1" "$2" &', se)
        for h in ("wan-event", "firewall-start", "services-start", "dnsmasq.postconf"):
            self.assertEqual(r.read(os.path.join(r.p["JFFS_SCRIPTS"], h)).count("amneziawg.sh"), 1, h)
        # What the web server serves is the content bind-mounted LAST, not the
        # current /tmp/menuTree.js (2.0.0 edited it after mounting: tab missing
        # in the UI on a real RT-AX58U).
        served = os.path.join(r.sim, "served_menuTree.js")
        for menu in (r.read(os.path.join(r.p["SYS_ROOT"], "tmp", "menuTree.js")), r.read(served)):
            self.assertIn("OtherAddon", menu)              # other addons' tabs survive
            self.assertEqual(menu.count('tabName: "AmneziaWG"'), 1)
            self.assertIn('{url: "user3.asp", tabName: "AmneziaWG"}', menu)
        self.assertTrue(os.path.exists(os.path.join(r.p["WWW_DIR"], "user3.asp")))
        r.run("uninstall")
        self.assertNotIn("amneziawg.sh", r.read(os.path.join(r.p["JFFS_SCRIPTS"], "service-event")))
        self.assertNotIn("AmneziaWG", r.read(os.path.join(r.p["SYS_ROOT"], "tmp", "menuTree.js")))
        self.assertNotIn("AmneziaWG", r.read(served))
        self.assertFalse(os.path.exists(r.p["ADDON_DIR"]))


# whole-network scope: the dnsmasq.postconf mechanics
DOH = dict(BASE, awg_doh="1", awg_doh_all="1", awg_doh_url="https://cloudflare-dns.com/dns-query",
           awg_doh_url2="https://dns.google/dns-query")
# VPN scope: domains of the VPN lists + "VPN (all)" devices only
DOH_VPN = dict(DOH, awg_doh_all="0", awg_default_policy="vpn_geo", awg_geosite_services="youtube",
               awg_clients="192.168.50.20,TV,vpn_all,AA:BB:CC:DD:EE:20")
# What the firmware writes into dnsmasq.conf besides our part: an upstream by
# address (from dnsmasq.conf.add) and a domain-specific one.
REGEN = {"SIM_DNSMASQ_REGEN": "1", "SIM_DNSMASQ_EXTRA": "server=8.8.4.4\nserver=/corp.lan/192.168.1.5\n"}


class TestDoH(Base):
    def doh_router(self, settings=None, nvram=None):
        r = self.router(DOH if settings is None else settings, nvram)
        r.fn("hooks_install")
        return r

    def active_conf(self, r):
        return r.read(r.p["DNSMASQ_ACTIVE_CONF"])

    def wait_proxies(self, r, ports):
        for _ in range(200):
            st = r.state() or {}
            if sorted(st.get("doh", {})) == sorted(ports):
                return st["doh"]
            time.sleep(0.05)
        self.fail("proxies %s not running: %s\n%s" % (ports, (r.state() or {}).get("doh"), r.log()))

    def save(self, r, tok="t1", extra=None):
        return r.run("service_event", "start", "awgsaveconf_" + tok, extra=dict(REGEN, **(extra or {})))

    def test_enable_installs_and_switches_dnsmasq_and_dot_is_ignored(self):
        r = self.doh_router(nvram={"dnspriv_enable": "1"})
        self.save(r)
        self.assertTrue(os.path.exists(os.path.join(r.bindir, "https-dns-proxy")), r.log())
        doh = self.wait_proxies(r, ["5153", "5154"])
        self.assertEqual(doh["5153"]["url"], "https://cloudflare-dns.com/dns-query")
        self.assertEqual(doh["5154"]["url"], "https://dns.google/dns-query")
        self.assertEqual(doh["5153"]["bootstrap"], "1.1.1.1,8.8.8.8,9.9.9.9")
        servers = r.p["RUN_DIR"] + "/doh.servers"
        self.assertEqual(r.read(servers), "server=127.0.0.1#5153\nserver=127.0.0.1#5154\n")
        conf = self.active_conf(r)
        self.assertIn("servers-file=" + servers + "\n", conf)
        self.assertNotIn("/tmp/resolv.dnsmasq", conf)        # ISP servers and DoT's 127.0.1.1 live there
        self.assertNotIn("server=8.8.4.4", conf)             # would get queries past DoH
        self.assertIn("server=/corp.lan/192.168.1.5", conf)  # domain-specific upstreams stay
        self.assertEqual(conf.count("no-resolv"), 1)
        s = r.status()
        self.assertEqual((s["doh_state"], s["dot_enabled"], s["op"]["state"]), ("active", True, "done"))
        self.assertIn("awg_doh", r.state()["cron"])
        self.assertIn("DNS-over-TLS is on too", r.log())
        # the reachability check never asks dnsmasq for the resolver's address
        probes = [c for c in r.calls() if c.startswith("curl") and "dns=" in c]
        self.assertTrue(probes and all("--resolve cloudflare-dns.com:443:104.16.248.249" in c
                                       or "--resolve dns.google:443:104.16.248.249" in c for c in probes), probes)
        if not WIN:   # Git for Windows cannot clear the x bit
            self.assertFalse(os.access(os.path.join(r.p["OPT_DIR"], "etc", "init.d", "S09https-dns-proxy"), os.X_OK))

    def test_save_with_domain_lists_does_not_hang(self):
        # pre_resolve used a bare `wait`, which also waited for the DoH respawn
        # loops started by the same save: found in tests/webui, the popup never closed.
        settings = dict(DOH, awg_default_policy="vpn_geo", awg_geosite_services="youtube")
        r = self.doh_router(settings)
        r.run("update_geo")
        r.run("start", extra=REGEN)
        self.assertTrue(os.path.getsize(os.path.join(r.p["RUN_DIR"], "preresolve.txt")) > 0)
        p = subprocess.run(SHELL + [fwd(SCRIPT), "service_event", "start", "awgsaveconf_h1"],
                           env=r.env(REGEN), capture_output=True, text=True, timeout=180)
        self.assertEqual(p.returncode, 0, r.log())
        self.assertEqual((r.status()["op"]["state"], r.status()["doh_state"]), ("done", "active"), r.log())

    def test_firmware_regeneration_keeps_doh(self):
        r = self.doh_router()
        self.save(r)
        self.wait_proxies(r, ["5153", "5154"])
        # e.g. DoT switched on in the GUI: the firmware rebuilds dnsmasq.conf
        subprocess.run(SHELL + ["-c", "service restart_dnsmasq"], env=r.env(REGEN), check=True)
        self.assertIn("servers-file=" + r.p["RUN_DIR"] + "/doh.servers", self.active_conf(r))

    def test_unchanged_save_leaves_proxies_alone(self):
        r = self.doh_router()
        self.save(r)
        self.wait_proxies(r, ["5153", "5154"])
        kills = r.state().get("doh_kills", 0)
        self.save(r, "t2")
        self.assertEqual(r.state().get("doh_kills", 0), kills)
        self.assertEqual(r.status()["doh_state"], "active")

    def test_waits_for_clock_then_check_switches(self):
        r = self.doh_router()
        self.save(r, extra={"SIM_NVRAM_ntp_ready": "0"})
        self.wait_proxies(r, ["5153", "5154"])
        self.assertEqual(r.status()["doh_state"], "time")
        self.assertNotIn("doh.servers", self.active_conf(r) if os.path.exists(r.p["DNSMASQ_ACTIVE_CONF"]) else "")
        r.run("doh_check", extra=REGEN)
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        self.assertIn("doh.servers", self.active_conf(r))

    def test_unreachable_resolvers_fall_back_and_recover(self):
        r = self.doh_router()
        self.save(r)
        self.wait_proxies(r, ["5153", "5154"])
        r.run("doh_check", extra=dict(REGEN, SIM_DOH_FAIL="1"))
        self.assertEqual(r.status()["doh_state"], "active")   # one miss is not enough
        r.run("doh_check", extra=dict(REGEN, SIM_DOH_FAIL="1"))
        self.assertEqual(r.status()["doh_state"], "fallback")
        conf = self.active_conf(r)
        self.assertIn("servers-file=/tmp/resolv.dnsmasq", conf)
        self.assertIn("server=8.8.4.4", conf)
        r.run("doh_check", extra=REGEN)
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        self.assertIn("doh.servers", self.active_conf(r))

    def test_one_dead_resolver_is_enough(self):
        r = self.doh_router()
        self.save(r, extra={"SIM_DOH_FAIL_HOSTS": "cloudflare-dns.com"})
        self.assertEqual(r.status()["doh_state"], "active", r.log())

    def test_no_answers_after_switch_reverts(self):
        r = self.doh_router()
        self.save(r, extra={"SIM_NSLOOKUP_FAIL": "1"})
        self.assertEqual(r.status()["doh_state"], "fallback")
        self.assertIn("servers-file=/tmp/resolv.dnsmasq", self.active_conf(r))
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "doh.active")))

    def test_custom_scripts_off_reverts(self):
        r = self.doh_router(nvram={"jffs2_scripts": "0"})
        self.save(r)
        self.assertEqual(r.status()["doh_state"], "error")
        self.assertIn("did not take the encrypted DNS servers", r.log())
        self.assertIn("Enable JFFS custom scripts", r.log())
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "doh.active")))

    def test_hook_that_never_reaches_our_line_reverts(self):
        r = self.doh_router()
        hook = os.path.join(r.p["JFFS_SCRIPTS"], "dnsmasq.postconf")
        text = r.read(hook)
        with open(hook, "w", newline="\n") as f:
            f.write(text.replace("#!/bin/sh\n", "#!/bin/sh\nexit 0\n", 1))
        self.save(r)
        self.assertEqual(r.status()["doh_state"], "error")
        self.assertIn("did not take the encrypted DNS servers", r.log())
        self.assertNotIn("Enable JFFS custom scripts", r.log())
        self.assertIn("dnsmasq.postconf", r.log())

    def test_install_failure_keeps_normal_dns(self):
        r = self.doh_router()
        self.save(r, extra={"SIM_OPKG_FAIL": "1"})
        self.assertEqual(r.status()["doh_state"], "error")
        self.assertIn("cannot install https-dns-proxy", r.log())
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "doh.active")))

    def test_install_failure_logs_opkg_errors_not_progress(self):
        # 2.1.1 on a router: "cannot install https-dns-proxy: Configuring zlib.
        # Configuring libopenssl." -- the last lines of opkg's output are its
        # progress; its errors are further up.
        r = self.doh_router()
        self.save(r, extra={"SIM_OPKG_FAIL": "download"})
        line = [l for l in r.log().splitlines() if "cannot install https-dns-proxy" in l][-1]
        self.assertIn("Failed to download", line)
        self.assertIn("Cannot install package https-dns-proxy", line)
        self.assertNotIn("Configuring", line)
        self.assertNotIn("Collected errors", line)
        self.assertIn("opkg.log", line)

    def test_activation_waits_for_the_async_dnsmasq_restart(self):
        # The firmware's `service restart_dnsmasq` returns before rc rewrites
        # dnsmasq.conf; 2.1.1 checked the old file at once and gave up.
        r = self.doh_router()
        self.save(r, extra={"SIM_SERVICE_DELAY": "3"})   # rc acts after 3 of the backend's `sleep 1`
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        self.assertIn("servers-file=" + r.p["RUN_DIR"] + "/doh.servers", self.active_conf(r))
        self.assertNotIn("did not take", r.log())

    def test_postconf_hook_missing_is_reinstalled(self):
        r = self.doh_router()
        hook = os.path.join(r.p["JFFS_SCRIPTS"], "dnsmasq.postconf")
        with open(hook, "w", newline="\n") as f:
            f.write("#!/bin/sh\n# another addon's hook\n")
        self.save(r)
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        text = r.read(hook)
        self.assertIn("another addon's hook", text)
        self.assertIn("dnsmasq_postconf", text)
        self.assertIn("dnsmasq.postconf hook was missing", r.log())

    def test_single_resolver_and_bad_url(self):
        r = self.doh_router(dict(DOH, awg_doh_url2="none", awg_doh_url="http://plain.example/dns-query",
                                 awg_doh_bootstrap="9.9.9.9, bad"))
        self.save(r)
        doh = self.wait_proxies(r, ["5153"])
        self.assertEqual(doh["5153"]["url"], "https://cloudflare-dns.com/dns-query")   # default replaces the bad one
        self.assertEqual(doh["5153"]["bootstrap"], "9.9.9.9")
        self.assertEqual(r.log().count("bad resolver URL skipped"), 1, r.log())   # "none" is not a bad URL

    # DoH-only (2.1.1): no server, DoH for the whole network
    DOH_ONLY = {"awg_doh": "1", "awg_doh_url": "https://cloudflare-dns.com/dns-query", "awg_doh_url2": "none"}

    def test_doh_only_save_says_what_happened(self):
        r = self.doh_router(self.DOH_ONLY)
        self.save(r)
        op = r.status()["op"]
        self.assertEqual((op["state"], r.status()["doh_state"]), ("done", "active"), r.log())
        self.assertIn("DoH active", op["msg"])
        self.assertFalse(os.path.exists(os.path.join(r.p["AWG_DIR"], "awg0.conf")))

    def test_doh_only_save_does_not_wait_for_a_private_key(self):
        # 2.1.1 waited 5 s for awg_privatekey on every save; a DoH-only setup has none.
        def sleeps(settings):
            r = self.router(settings)
            r.fn("settings_settle")
            return r.calls().count("sleep 1")
        self.assertEqual(sleeps(self.DOH_ONLY), 1)            # only the extra tick
        self.assertEqual(sleeps(dict(BASE, awg_doh="0")), 1)
        self.assertEqual(sleeps({"awg_autostart": "1"}), 6)   # nothing of a save yet: up to 5 s

    def test_doh_only_failure_fails_the_save_and_unchanged_save_retries(self):
        # 2.1.1 logged "DoH applied" after a failed install and an unchanged
        # second save did not try again.
        r = self.doh_router(self.DOH_ONLY)
        self.save(r, extra={"SIM_OPKG_FAIL": "1"})
        op = r.status()["op"]
        self.assertEqual((op["state"], r.status()["doh_state"]), ("error", "error"), r.log())
        self.assertIn("DoH failed", op["msg"])
        self.assertIn("cannot install https-dns-proxy", op["msg"])
        self.assertNotIn("DoH applied", r.log())
        self.save(r, "t2")
        op = r.status()["op"]
        self.assertEqual((op["state"], r.status()["doh_state"]), ("done", "active"), r.log())

    def test_unchanged_save_retries_a_failed_switch(self):
        # Proxies running, but the switch failed: a save with the same
        # settings used to return at once ("DoH applied") without trying.
        r = self.doh_router(self.DOH_ONLY)
        self.save(r, extra={"SIM_NVRAM_jffs2_scripts": "0"})
        self.assertEqual(r.status()["doh_state"], "error", r.log())
        self.assertTrue(os.path.exists(os.path.join(r.p["RUN_DIR"], "doh.wanted")))
        self.save(r, "t2")
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        self.assertEqual(r.status()["op"]["state"], "done")

    def test_disable_and_uninstall_restore_dns(self):
        r = self.doh_router()
        self.save(r)
        self.wait_proxies(r, ["5153", "5154"])
        r.set_settings(dict(DOH, awg_doh="0"))
        self.save(r, "t2")
        self.assertEqual(r.status()["doh_state"], "off")
        self.assertIn("servers-file=/tmp/resolv.dnsmasq", self.active_conf(r))
        self.assertEqual(r.state()["doh"], {})
        self.assertNotIn("awg_doh", r.state()["cron"])
        r.set_settings(DOH)
        self.save(r, "t3")
        self.wait_proxies(r, ["5153", "5154"])
        r.run("uninstall", extra=REGEN)
        self.assertIn("servers-file=/tmp/resolv.dnsmasq", self.active_conf(r))
        self.assertNotIn("amneziawg.sh", r.read(os.path.join(r.p["JFFS_SCRIPTS"], "dnsmasq.postconf")))
        self.assertEqual(r.state()["doh"], {})

    def vpn_scope_router(self, settings=None):
        r = self.doh_router(settings or DOH_VPN)
        r.run("update_geo")
        r.run("start", extra=REGEN)
        self.save(r)
        return r

    def test_vpn_scope_encrypts_vpn_domains_and_vpn_all_devices_only(self):
        r = self.vpn_scope_router()
        s = r.status()
        self.assertEqual(s["doh_state"], "active_vpn", r.log())
        # the rest of the network keeps the normal servers
        self.assertIn("servers-file=/tmp/resolv.dnsmasq", self.active_conf(r))
        inc = r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf"))
        self.assertRegex(inc, r"server=/[^\n]*youtube\.com[^\n]*/127\.0\.0\.1#5153\n")
        self.assertRegex(inc, r"server=/[^\n]*youtube\.com[^\n]*/127\.0\.0\.1#5154\n")
        # "VPN (all)" devices: own dnsmasq on the proxies, their DNS redirected to it
        conf2 = r.state()["dnsmasq2"]
        self.assertIn("servers-file=%s/doh.servers" % r.p["RUN_DIR"], conf2)
        self.assertIn("conf-file=%s/dnsmasq_awg.conf" % r.p["AWG_DIR"], conf2)
        self.assertIn("server=//127.0.0.1", conf2)
        nat = r.state()["ipt"]["nat"]["AWG_DNS"]
        self.assertIn("-m mac --mac-source AA:BB:CC:DD:EE:20 -p udp --dport 53 -j REDIRECT --to-ports 5355", nat)
        self.assertEqual(nat[-1], "-p tcp --dport 53 -j REDIRECT --to-ports 53")   # everyone else
        self.assertIn("-p udp --dport 5355 -j ACCEPT", r.state()["ipt"]["filter"]["AWG_LDNS"])
        # stop: second dnsmasq gone
        r.run("stop", extra=REGEN)
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "dnsmasq_vpn.pid")))

    def test_vpn_scope_fallback_drops_encrypted_parts(self):
        r = self.vpn_scope_router()
        for _ in range(2):
            r.run("doh_check", extra=dict(REGEN, SIM_DOH_FAIL="1"))
        self.assertEqual(r.status()["doh_state"], "fallback")
        inc = r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf"))
        self.assertNotIn("127.0.0.1#515", inc)
        self.assertNotIn("5355", " ".join(r.state()["ipt"]["nat"]["AWG_DNS"]))

    def test_vpn_dnsmasq_failure_keeps_dns_working(self):
        r = self.doh_router(DOH_VPN)
        r.run("update_geo")
        r.run("start", extra=REGEN)
        self.save(r, extra={"SIM_DNSMASQ_FAIL": "1"})
        self.assertIn("dnsmasq did not start", r.log())
        self.assertNotIn("5355", " ".join(r.state()["ipt"]["nat"]["AWG_DNS"]))   # no redirect into nothing

    def test_scope_switch_to_whole_network(self):
        r = self.vpn_scope_router()
        r.set_settings(dict(DOH_VPN, awg_doh_all="1"))
        self.save(r, "t2")
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        self.assertIn("doh.servers", self.active_conf(r))
        self.assertNotIn("127.0.0.1#515", r.read(os.path.join(r.p["AWG_DIR"], "dnsmasq_awg.conf")))
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "dnsmasq_vpn.pid")))

    def dot_router(self, settings):
        r = self.doh_router(dict(DOH, awg_dns_proto="dot", **settings))
        os.makedirs(os.path.join(r.p["SYS_ROOT"], "usr", "sbin"), exist_ok=True)
        r._stub(os.path.join(r.p["SYS_ROOT"], "usr", "sbin", "stubby"), "stubby")   # the firmware's stubby
        return r

    def test_dot_whole_network_with_firmware_stubby(self):
        r = self.dot_router({"awg_dot_server": "1.1.1.1#cloudflare-dns.com", "awg_dot_server2": "dns.google"})
        self.save(r)
        doh = self.wait_proxies(r, ["5153"])
        self.assertEqual(doh["5153"]["stubby"], [["1.1.1.1", "cloudflare-dns.com"], ["104.16.248.249", "dns.google"]])
        yml = r.read(os.path.join(r.p["RUN_DIR"], "stubby.yml"))
        self.assertIn("tls_authentication: GETDNS_AUTHENTICATION_REQUIRED", yml)
        self.assertIn("  - 127.0.0.1@5153", yml)
        self.assertEqual(r.read(r.p["RUN_DIR"] + "/doh.servers"), "server=127.0.0.1#5153\n")
        s = r.status()
        self.assertEqual((s["doh_state"], s["doh_proto"]), ("active", "dot"), r.log())
        self.assertFalse(os.path.exists(os.path.join(r.bindir, "https-dns-proxy")))   # nothing installed
        self.assertTrue([c for c in r.calls() if c.startswith("openssl s_client -connect 1.1.1.1:853")])

    def test_dot_unreachable_falls_back(self):
        r = self.dot_router({"awg_dot_server": "9.9.9.9#dns.quad9.net", "awg_dot_server2": "none"})
        self.save(r, extra={"SIM_DOT_FAIL": "1"})
        self.assertEqual(r.status()["doh_state"], "fallback")
        self.assertFalse(os.path.exists(os.path.join(r.p["RUN_DIR"], "doh.active")))   # dnsmasq never switched

    def test_whole_network_intercepts_dns_with_the_tunnel_stopped(self):
        r = self.doh_router()                      # tunnel never started
        self.save(r)
        self.assertEqual(r.status()["doh_state"], "active", r.log())
        st = r.state()
        self.assertIn("-i br+ -j AWG_DNS", st["ipt"]["nat"]["PREROUTING"])
        self.assertEqual(chain(st, "nat", "AWG_DNS"), [
            "-p udp --dport 53 -j REDIRECT --to-ports 53", "-p tcp --dport 53 -j REDIRECT --to-ports 53"])
        self.assertIn("-p tcp --dport 853 -j REJECT", chain(st, "filter", "AWG_DNSF"))
        conf = self.active_conf(r)
        self.assertIn("address=/use-application-dns.net/", conf)              # guard via postconf
        self.assertIn("address=/mask.icloud.com/mask-h2.icloud.com/", conf)
        # the firmware's firewall restart wipes our chains: they come back
        with open(os.path.join(r.sim, "state.json"), encoding="utf-8") as f:
            st = json.load(f)
        st["ipt"]["nat"]["PREROUTING"] = []
        st["ipt"]["nat"].pop("AWG_DNS", None)
        st["ipt"]["filter"]["FORWARD"] = []
        st["ipt"]["filter"].pop("AWG_DNSF", None)
        with open(os.path.join(r.sim, "state.json"), "w", encoding="utf-8") as f:
            json.dump(st, f)
        r.run("firewall_restart")
        self.assertIn("-i br+ -j AWG_DNS", r.state()["ipt"]["nat"]["PREROUTING"])
        self.assertIn("-i br+ -j AWG_DNSF", r.state()["ipt"]["filter"]["FORWARD"])
        # a tunnel start and stop leaves the interception in place
        r.run("start", extra=REGEN)
        r.run("stop", extra=REGEN)
        self.assertIn("-i br+ -j AWG_DNS", r.state()["ipt"]["nat"]["PREROUTING"])
        # encrypted DNS off: interception gone (no tunnel)
        r.set_settings(dict(DOH, awg_doh="0"))
        self.save(r, "t2")
        st = r.state()
        self.assertNotIn("AWG_DNS", st["ipt"]["nat"])
        self.assertNotIn("AWG_DNSF", st["ipt"]["filter"])
        self.assertNotIn("-i br+ -j AWG_DNS", st["ipt"]["nat"]["PREROUTING"])

    def test_vpn_scope_does_not_intercept_without_the_tunnel(self):
        r = self.doh_router(DOH_VPN)
        self.save(r)
        self.assertEqual(r.status()["doh_state"], "active_vpn", r.log())
        self.assertNotIn("AWG_DNS", r.state()["ipt"]["nat"])

    def test_postconf_edits_only_while_active(self):
        r = self.router()
        conf = os.path.join(r.t, "dnsmasq.conf")
        text = "resolv-file=/tmp/resolv.conf\nserver=1.1.1.1\nserver=2001:db8::1\nserver=/x.lan/10.0.0.1\naddress=/a/1.2.3.4\n"
        r.write("dnsmasq.conf", text)
        r.run("dnsmasq_postconf", fwd(conf))
        self.assertEqual(r.read(conf), text)
        r.write("tmp/amneziawg/doh.active", "")
        r.write("tmp/amneziawg/doh.servers", "server=127.0.0.1#5153\n")
        r.run("dnsmasq_postconf", fwd(conf))
        out = r.read(conf)
        self.assertTrue(out.startswith("server=/x.lan/10.0.0.1\naddress=/a/1.2.3.4\nno-resolv\nservers-file=%s\n"
                                       % (r.p["RUN_DIR"] + "/doh.servers")), out)
        self.assertIn("address=/use-application-dns.net/", out)


if __name__ == "__main__":
    sys.path.insert(0, HERE)
    unittest.main(verbosity=2)
