#!/usr/bin/env python3
"""Stateful stand-ins for the router commands amneziawg.sh calls.

Every stub in the generated bin/ directory execs this file with its own
name as argv[1]. State (iptables chains, ipsets, links, ip rules, cron)
lives in $SIM_DIR/state.json; every call is appended to $SIM_DIR/calls.log.
The simulation is strict where the real tools are strict and where the
backend relies on it: jumping to a missing chain, deleting a chain that is
still referenced, destroying an ipset that a rule still uses, -D of a rule
that does not exist -- all fail like the real thing.
"""
import json
import os
import sys
import time

SIM = os.environ["SIM_DIR"]
STATE = os.path.join(SIM, "state.json")
LOCK = os.path.join(SIM, "state.lock")
CALLS = os.path.join(SIM, "calls.log")
FIXTURES = os.environ.get("SIM_FIXTURES", "")

# The router's tools print LF; Python on Windows would print CRLF, and the
# backend's `[ "$(nvram_get_safe ntp_ready)" = 1 ]` then sees "1\r".
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(newline="\n")
    except (AttributeError, ValueError):
        pass

BUILTIN = {
    "filter": ["INPUT", "FORWARD", "OUTPUT"],
    "mangle": ["PREROUTING", "INPUT", "FORWARD", "OUTPUT", "POSTROUTING"],
    "nat": ["PREROUTING", "INPUT", "OUTPUT", "POSTROUTING"],
}


def fresh_state():
    def tables():
        return {t: {c: [] for c in cs} for t, cs in BUILTIN.items()}
    return {
        "ipt": tables(), "ip6t": tables(), "sets": {}, "links": {},
        "routes": {}, "rules": [], "cron": {}, "conf": "",
    }


class Locked:
    def __enter__(self):
        for _ in range(2000):
            try:
                self.fd = os.open(LOCK, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
                return self
            except FileExistsError:
                time.sleep(0.005)
        raise SystemExit("sim: state lock timeout")

    def __exit__(self, *a):
        os.close(self.fd)
        os.unlink(LOCK)


# On Windows a file that another process has open cannot be replaced (and a
# reader may catch it mid-replace): the background DoH proxy stubs poll the
# state, so both sides retry briefly instead of failing the command.
def load():
    for _ in range(300):
        if not os.path.exists(STATE):
            return fresh_state()
        try:
            with open(STATE, encoding="utf-8") as f:
                return json.load(f)
        except (PermissionError, ValueError):
            time.sleep(0.01)
    with open(STATE, encoding="utf-8") as f:
        return json.load(f)


def save(st):
    tmp = "%s.%d.tmp" % (STATE, os.getpid())
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(st, f, indent=1)
    for _ in range(300):
        try:
            os.replace(tmp, STATE)
            return
        except PermissionError:
            time.sleep(0.01)
    os.replace(tmp, STATE)


def env(name, default=""):
    return os.environ.get("SIM_" + name, default)


def out(s):
    sys.stdout.write(s)


# ---------------------------------------------------------------- iptables
def iptables(st, key, args):
    table = "filter"
    a = list(args)
    if a[:2] == ["-w", "5"]:
        a = a[2:]
    if "-t" in a:
        i = a.index("-t")
        table = a[i + 1]
        del a[i:i + 2]
    if a[:2] == ["-w", "5"]:
        a = a[2:]
    tabs = st[key]
    if table not in tabs:
        return 1
    chains = tabs[table]
    op = a[0]
    if op == "-L":
        return 0
    if op in ("-N", "-F", "-X"):
        ch = a[1]
        if op == "-N":
            if ch in chains:
                return 1
            chains[ch] = []
            return 0
        if ch not in chains:
            return 1
        if op == "-F":
            chains[ch] = []
            return 0
        if ch in BUILTIN[table]:
            return 1
        if chains[ch]:
            return 1  # chain not empty
        for rules in chains.values():
            for r in rules:
                if r.endswith("-j " + ch):
                    return 1  # still referenced
        del chains[ch]
        return 0
    ch = a[1]
    spec = " ".join(a[2:])
    if ch not in chains:
        return 1
    if op in ("-A", "-I"):
        if "-j" in a:
            tgt = a[a.index("-j") + 1]
            if tgt.isupper() and tgt not in ("ACCEPT", "DROP", "RETURN", "REJECT", "MARK",
                                              "MASQUERADE", "TCPMSS", "DNAT", "REDIRECT") and tgt not in chains:
                return 1
        if "--match-set" in a:
            if a[a.index("--match-set") + 1] not in st["sets"]:
                return 1
        if op == "-A":
            chains[ch].append(spec)
        else:
            chains[ch].insert(0, spec)
        return 0
    if op == "-C":
        return 0 if spec in chains[ch] else 1
    if op == "-D":
        if spec in chains[ch]:
            chains[ch].remove(spec)
            return 0
        return 1
    return 1


# ---------------------------------------------------------------- ipset
def ipset(st, args):
    sets = st["sets"]
    a = list(args)
    if not a:
        return 1
    op = a[0]
    if op == "create":
        name = a[1]
        if name in sets:
            sys.stderr.write("ipset v7: Set cannot be created: set with the same name already exists\n")
            return 1
        sets[name] = {"type": a[2], "entries": []}
        return 0
    if op == "list":
        name = a[1]
        if name not in sets:
            return 1
        out("Name: %s\nType: %s\nNumber of entries: %d\n" % (name, sets[name]["type"], len(sets[name]["entries"])))
        return 0
    if op == "restore":
        for line in sys.stdin.read().splitlines():
            p = line.split()
            if len(p) >= 3 and p[0] == "add":
                if p[1] not in sets:
                    return 1
                if p[2] not in sets[p[1]]["entries"]:
                    sets[p[1]]["entries"].append(p[2])
        return 0
    if op == "add":
        if a[1] not in sets:
            return 1
        sets[a[1]]["entries"].append(a[2])
        return 0
    if op == "flush":
        if a[1] not in sets:
            return 1
        sets[a[1]]["entries"] = []
        return 0
    if op == "swap":
        x, y = a[1], a[2]
        if x not in sets or y not in sets:
            return 1
        sets[x]["entries"], sets[y]["entries"] = sets[y]["entries"], sets[x]["entries"]
        return 0
    if op == "destroy":
        name = a[1]
        if name not in sets:
            return 1
        for fam in ("ipt", "ip6t"):
            for chains in st[fam].values():
                for rules in chains.values():
                    for r in rules:
                        if ("--match-set %s " % name) in r + " ":
                            sys.stderr.write("ipset: Set cannot be destroyed: it is in use by a kernel component\n")
                            return 1
        del sets[name]
        return 0
    return 1


# ---------------------------------------------------------------- ip
def parse_rule(tokens):
    r = {}
    i = 0
    while i < len(tokens):
        k = tokens[i]
        if k in ("from", "to", "fwmark", "lookup", "table", "prio", "priority", "pref"):
            v = tokens[i + 1]
            k = {"table": "lookup", "priority": "prio", "pref": "prio"}.get(k, k)
            r[k] = v
            i += 2
        else:
            i += 1
    return r


def ip(st, args):
    a = [x for x in args if x not in ("-4",)]
    links = st["links"]
    if a[:2] == ["link", "show"]:
        return 0 if a[2] in links else 1
    if a[:2] == ["link", "set"]:
        dev = a[2]
        if dev not in links:
            return 1
        if "mtu" in a:
            links[dev]["mtu"] = int(a[a.index("mtu") + 1])
        if "up" in a:
            links[dev]["up"] = True
        if "down" in a:
            links[dev]["up"] = False
        return 0
    if a[:2] == ["link", "del"]:
        if a[2] not in links:
            return 1
        del links[a[2]]
        return 0
    if a[:2] == ["addr", "show"]:
        dev = a[2]
        if dev == "br0":
            out("4: br0: <UP>\n    inet 192.168.50.1/24 brd 192.168.50.255 scope global br0\n")
            return 0
        if dev in links:
            for ad in links[dev].get("addrs", []):
                out("    inet %s scope global %s\n" % (ad, dev))
            return 0
        return 1
    if a[:2] == ["addr", "add"]:
        dev = a[a.index("dev") + 1]
        if dev not in links:
            return 1
        ad = a[2] if "/" in a[2] else a[2] + "/32"
        links[dev].setdefault("addrs", []).append(ad)
        return 0
    if a[:2] == ["route", "show"]:
        rest = a[2:]
        if rest == ["default"]:
            if env("NO_DEFAULT_ROUTE") != "1":
                out("default via 10.0.0.1 dev eth0\n")
            return 0
        if rest[:4] == ["table", "main", "scope", "link"]:
            out("10.0.0.0/24 dev eth0 proto kernel scope link src 10.0.0.2\n")
            out("192.168.50.0/24 dev br0 proto kernel scope link src 192.168.50.1\n")
            out("192.168.101.0/24 dev br52 proto kernel scope link src 192.168.101.1\n")
            for dev, l in links.items():
                for ad in l.get("addrs", []):
                    out("%s dev %s proto kernel scope link src %s\n" % (ad, dev, ad.split("/")[0]))
            return 0
        if rest[:2] == ["dev", "br0"]:
            out("192.168.50.0/24 proto kernel scope link src 192.168.50.1\n")
            return 0
        return 0
    if a[:2] == ["route", "replace"] or a[:2] == ["route", "add"]:
        table = a[a.index("table") + 1] if "table" in a else "main"
        st["routes"].setdefault(table, [])
        spec = " ".join(a[2:a.index("table")] if "table" in a else a[2:])
        if a[1] == "replace":   # replaces the route to the same destination
            st["routes"][table] = [x for x in st["routes"][table] if x.split()[0] != spec.split()[0]]
        if spec not in st["routes"][table]:
            st["routes"][table].append(spec)
        return 0
    if a[:3] == ["route", "flush", "table"]:
        st["routes"][a[3]] = []
        return 0
    if a[:2] == ["rule", "add"]:
        st["rules"].append(parse_rule(a[2:]))
        return 0
    if a[:2] == ["rule", "del"]:
        want = parse_rule(a[2:])
        for r in st["rules"]:
            ok = True
            for k, v in want.items():
                rv = r.get(k)
                if k == "fwmark":
                    wm, _, wmask = v.partition("/")
                    rm, _, rmask = (rv or "").partition("/")
                    if wm != rm or (wmask and wmask != rmask):
                        ok = False
                elif rv != v:
                    ok = False
            if ok:
                st["rules"].remove(r)
                return 0
        return 2
    if a[:2] == ["rule", "show"]:
        for r in sorted(st["rules"], key=lambda r: int(r.get("prio", 32000))):
            line = "%s:\tfrom %s" % (r.get("prio", "32000"), r.get("from", "all"))
            if "fwmark" in r:
                line += " fwmark " + r["fwmark"]
            line += " lookup " + r.get("lookup", "main")
            out(line + "\n")
        return 0
    return 0


# ---------------------------------------------------------------- awg
def conf_value(st, key, dev=None):
    text = st.get("confs", {}).get(dev, st["conf"]) if dev else st["conf"]
    for line in text.splitlines():
        if line.split("=")[0].strip() == key:
            return line.split("=", 1)[1].strip()
    return ""


def awg(st, args):
    if args[:1] == ["setconf"]:
        if env("SETCONF_FAIL") == "1":
            sys.stderr.write("IPC error -22: invalid UAPI device key\n")
            return 1
        if args[1] not in st["links"]:
            return 1
        with open(args[2], encoding="utf-8") as f:
            st["conf"] = f.read()
        st.setdefault("confs", {})[args[1]] = st["conf"]
        return 0
    if args[:1] == ["show"]:
        dev = args[1]
        if dev not in st["links"]:
            return 1
        what = args[2] if len(args) > 2 else ""
        pub = conf_value(st, "PublicKey", dev) or "(none)"
        ep = conf_value(st, "Endpoint", dev)
        host, _, port = ep.rpartition(":")
        if host and not host.replace(".", "").isdigit():
            host = "203.0.113.5"
        hs_age = env("HS_AGE_" + dev, env("HS_AGE", "5"))
        hs = 0 if hs_age == "never" else int(time.time()) - int(hs_age)
        hs = max(hs, st.get("hs_nudged", 0))
        if what == "latest-handshakes":
            out("%s\t%d\n" % (pub, hs))
        elif what == "transfer":
            out("%s\t%s\t%s\n" % (pub, env("RX", "1536"), env("TX", "2097152")))
        elif what == "endpoints":
            out("%s\t%s:%s\n" % (pub, host, port))
        elif what == "dump":
            out("PRIVKEY\tLOCALPUB=\t51820\t4\t40\t70\t0\t0\t0\t0\t1\t2\t3\t4\t(null)\t(null)\t(null)\t(null)\t(null)\t(none)\t0\t0\t0\t0\t0\t0\toff\toff\toff\n")
            out("%s\t(none)\t%s:%s\t0.0.0.0/0\t%d\t1536\t2097152\t25\n" % (pub, host, port, hs))
        return 0
    return 1


# ---------------------------------------------------------------- DoH / dnsmasq

def doh_proxy(args):
    """https-dns-proxy: 'listens' (state doh[port]) until killall, a new
    generation in doh.wanted, or the test's run dir is gone."""
    port = args[args.index("-p") + 1]
    wanted = os.path.join(os.environ["RUN_DIR"], "doh.wanted")
    with Locked():
        st = load()
        kills = st.get("doh_kills", 0)
        st.setdefault("doh", {})[port] = {"url": args[args.index("-r") + 1],
                                          "bootstrap": args[args.index("-b") + 1], "pid": os.getpid()}
        save(st)
    gen = open(wanted).read() if os.path.exists(wanted) else None
    for _ in range(600):
        time.sleep(0.1)
        if not os.path.exists(wanted) or open(wanted).read() != gen:
            break
        if load().get("doh_kills", 0) != kills:
            break
    with Locked():
        st = load()
        if st.get("doh", {}).get(port, {}).get("pid") == os.getpid():
            st["doh"].pop(port)
        save(st)
    return 0


def dnsmasq_regen():
    """Like the firmware: dnsmasq.conf = generated part + dnsmasq.conf.add,
    then /jffs/scripts/dnsmasq.postconf runs on it."""
    conf = os.environ["DNSMASQ_ACTIVE_CONF"]
    base = "pid-file=/var/run/dnsmasq.pid\nno-resolv\nservers-file=/tmp/resolv.dnsmasq\n" + env("DNSMASQ_EXTRA")
    inc = os.environ.get("DNSMASQ_INCLUDE", "")
    if inc and os.path.exists(inc):
        base += open(inc).read()
    with open(conf, "w", newline="\n") as f:
        f.write(base)
    hook = os.path.join(os.environ["JFFS_SCRIPTS"], "dnsmasq.postconf")
    # Custom scripts only run with Administration > System > JFFS custom scripts on.
    if os.path.exists(hook) and env("NVRAM_jffs2_scripts", "1") == "1":
        text = open(hook).read().replace("/jffs/addons/amneziawg/amneziawg.sh", env("SCRIPT"))
        tmp = os.path.join(SIM, "postconf.sh")
        with open(tmp, "w", newline="\n") as f:
            f.write(text)
        import subprocess
        subprocess.run(json.loads(env("SHELL", '["sh"]')) + [tmp, conf], stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
    with Locked():
        st = load()
        st["dnsmasq_restarts"] = st.get("dnsmasq_restarts", 0) + 1
        save(st)


def stubby(args):
    """stubby -C <conf>: 'listens' on the conf's 127.0.0.1@port until killed, a new
    generation in doh.wanted, or its pid file is gone."""
    conf = open(args[args.index("-C") + 1]).read()
    port = conf.split("127.0.0.1@", 1)[1].split()[0]
    ups = [l.split(":", 1)[1].strip() for l in conf.splitlines() if "address_data:" in l]
    names = [l.split(":", 1)[1].strip().strip('"') for l in conf.splitlines() if "tls_auth_name:" in l]
    run = os.environ["RUN_DIR"]
    wanted, pidf = os.path.join(run, "doh.wanted"), os.path.join(run, "stubby.pid")
    with Locked():
        st = load()
        kills = st.get("doh_kills", 0)
        st.setdefault("doh", {})[port] = {"stubby": list(zip(ups, names)), "pid": os.getpid()}
        save(st)
    gen = open(wanted).read() if os.path.exists(wanted) else None
    for _ in range(600):
        time.sleep(0.1)
        if not os.path.exists(wanted) or open(wanted).read() != gen or (
                _ > 20 and not os.path.exists(pidf)) or load().get("doh_kills", 0) != kills:
            break
    with Locked():
        st = load()
        if st.get("doh", {}).get(port, {}).get("pid") == os.getpid():
            st["doh"].pop(port)
        save(st)
    return 0


def dnsmasq(args):
    """A second dnsmasq (-C conf): daemonizes at once, like the real one."""
    if env("DNSMASQ_FAIL") == "1":
        sys.stderr.write("dnsmasq: failed to create listening socket for port 5355: Address in use\n")
        return 2
    conf = open(args[args.index("-C") + 1]).read()
    for line in conf.splitlines():
        if line.startswith("pid-file="):
            with open(line[len("pid-file="):], "w") as f:
                f.write("99999\n")
    with Locked():
        st = load()
        st["dnsmasq2"] = conf
        save(st)
    return 0


def opkg(args):
    if args[:1] == ["install"] and args[1:2] == ["https-dns-proxy"]:
        if env("OPKG_FAIL") == "1":
            sys.stderr.write("Collected errors: * Unknown package 'https-dns-proxy'.\n")
            return 255
        if env("OPKG_FAIL") == "download":
            # Like the real opkg with its output in a file: the errors (stderr,
            # unbuffered) land above the buffered progress lines (stdout), whose
            # last lines are the dependencies that did get configured.
            sys.stderr.write("Collected errors:\n * opkg_download: Failed to download "
                             "http://bin.entware.net/aarch64-k3.10/libcurl_8.23.0-1_aarch64-3.10.ipk, "
                             "wget returned 4.\n * opkg_install_cmd: Cannot install package https-dns-proxy.\n")
            sys.stderr.flush()
            out("Installing https-dns-proxy (2026.05.06-1) to root...\nInstalling zlib (2.3.3-2) to root...\n"
                "Installing libopenssl (3.5.9-3) to root...\nConfiguring zlib.\nConfiguring libopenssl.\n")
            return 255
        bindir = env("BINDIR")
        with open(os.path.join(bindir, "https-dns-proxy"), "w", newline="\n") as f:
            f.write('#!/bin/sh\nexec "$SIM_PYTHON" -I "$SIM_PY" https-dns-proxy "$@"\n')
        os.chmod(os.path.join(bindir, "https-dns-proxy"), 0o755)
        init = os.path.join(os.environ["OPT_DIR"], "etc", "init.d", "S09https-dns-proxy")
        os.makedirs(os.path.dirname(init), exist_ok=True)
        with open(init, "w", newline="\n") as f:
            f.write('#!/bin/sh\n[ "$1" = stop ] && killall https-dns-proxy\nexit 0\n')
        os.chmod(init, 0o755)
    return 0


def main():
    name = sys.argv[1]
    args = sys.argv[2:]
    with open(CALLS, "a", encoding="utf-8") as f:
        f.write(name + " " + " ".join(args) + "\n")

    if name == "sleep" and env("SERVICE_DELAY"):
        regen = False
        with Locked():
            st = load()
            n = st.get("regen_after_sleeps")
            if n is not None:
                if n <= 1:
                    del st["regen_after_sleeps"]
                    regen = True
                else:
                    st["regen_after_sleeps"] = n - 1
                save(st)
        if regen:
            dnsmasq_regen()   # takes the lock itself
        return 0
    if name in ("logger", "sleep", "modprobe", "rmmod", "conntrack"):
        return 0
    if name == "nslookup":
        # nslookup <host> <server>: a plain query to a bootstrap server gets
        # an answer; through dnsmasq (127.0.0.1) it follows SIM_NSLOOKUP_FAIL.
        if len(args) > 1 and args[1] != "127.0.0.1":
            if env("BOOTSTRAP_FAIL") == "1":
                return 1
            out("Server:\t\t%s\nAddress:\t%s#53\n\nName:\t%s\nAddress: 104.16.248.249\n" % (args[1], args[1], args[0]))
            return 0
        if args and args[0] != "localhost" and env("NSLOOKUP_FAIL") == "1":
            return 1
        return 0
    if name == "https-dns-proxy":
        return doh_proxy(args)
    if name == "netstat":
        for port in sorted(load().get("doh", {})):
            out("udp        0      0 127.0.0.1:%s          0.0.0.0:*\n" % port)
        return 0
    if name == "opkg":
        return opkg(args)
    if name == "stubby":
        return stubby(args)
    if name == "dnsmasq":
        return dnsmasq(args)
    if name == "openssl":
        # openssl s_client -connect ip:853 -servername name: TLS handshake with a DoT server
        target = args[args.index("-connect") + 1] if "-connect" in args else ""
        fail = env("DOT_FAIL") == "1" or any(h in target for h in env("DOT_FAIL_HOSTS").split() if h)
        return 1 if fail else 0
    if name == "lsmod":
        return 0
    if name == "mknod":
        open(args[0], "a").close()
        return 0
    # A bind mount serves the inode it was made with: snapshot the source at
    # mount time, so editing the source afterwards (sed -i = new inode) is not
    # visible until umount + mount -- exactly like on the router.
    if name == "mount":
        if args[:2] == ["-o", "bind"]:
            served = os.path.join(SIM, "served_" + os.path.basename(args[3]))
            with open(args[2], "rb") as fi, open(served, "wb") as fo:
                fo.write(fi.read())
        return 0
    if name == "umount":
        served = os.path.join(SIM, "served_" + os.path.basename(args[0]))
        if os.path.exists(served):
            os.remove(served)
            return 0
        return 1
    if name == "service":
        if args == ["restart_dnsmasq"] and env("DNSMASQ_REGEN") == "1":
            if env("SERVICE_DELAY"):
                # The firmware's `service` only queues the event for rc and
                # returns: dnsmasq.conf is rewritten later, here after
                # SIM_SERVICE_DELAY of the backend's `sleep` calls (sleep is
                # instant in the sim, so wall-clock delays would race the
                # backend's wait loops on a fast machine).
                with Locked():
                    st = load()
                    st["regen_after_sleeps"] = int(env("SERVICE_DELAY"))
                    save(st)
            else:
                dnsmasq_regen()
        return 0
    if name == "killall":
        if "amneziawg-go" in args:
            with Locked():
                st = load()
                st["daemon_dead"] = True
                save(st)
        if "https-dns-proxy" in args:
            with Locked():
                st = load()
                st["doh_kills"] = st.get("doh_kills", 0) + 1
                st["doh"] = {}
                save(st)
        if "-HUP" in args and "dnsmasq" in args:
            with Locked():
                st = load()
                st["dnsmasq_hups"] = st.get("dnsmasq_hups", 0) + 1
                save(st)
        return 0
    if name == "nvram":
        key = args[1] if len(args) > 1 else ""
        defaults = {"rc_support": "am_addons wireguard", "ipv6_service": "disabled",
                    "jffs2_scripts": "1", "rc_service": "", "ntp_ready": "1", "dnspriv_enable": "0"}
        v = os.environ.get("SIM_NVRAM_" + key, defaults.get(key, ""))
        out(v + "\n")
        return 0
    if name == "ping":
        # A packet into the tunnel makes WireGuard handshake (if the server
        # answers), whether or not the ICMP echo itself comes back.
        if env("PING_HANDSHAKES") == "1" and "awg0" in args:
            with Locked():
                st = load()
                st["hs_nudged"] = int(time.time())
                save(st)
        return int(env("PING_RC", "0"))
    if name == "pidof":
        if args[0] == "amneziawg-go":
            st = load()
            if "awg0" in st["links"] and not st.get("daemon_dead") and env("DAEMON_DEAD") != "1":
                out("4242\n")
                return 0
            return 1
        if args[0] == "dnsmasq":
            out("100\n")
            return 0
        return 1
    if name == "curl":
        outfile = args[args.index("-o") + 1] if "-o" in args else None
        url = [x for x in args if x.startswith("http")][-1]
        if "--interface" in args and env("DATA_FAIL") == "1":
            # handshakes work, data through the tunnel is dropped (wrong S3/S4, H3/H4)
            if outfile and outfile != "/dev/null":
                open(outfile, "w").close()
            if "-w" in args:
                out("000")
            return 0 if "-w" in args else 7
        if "dns=" in url:   # RFC 8484 probe of a DoH resolver
            fail = env("DOH_FAIL") == "1" or any(h in url for h in env("DOH_FAIL_HOSTS").split() if h)
            out("000" if fail else "200")
            return 0
        code = "404"
        rel = url.split("/main/", 1)[-1] if "/main/" in url else ""
        src = os.path.join(FIXTURES, rel) if rel else ""
        if src and os.path.isfile(src) and env("CURL_FAIL") != "1":
            code = "200"
            if outfile:
                with open(src, "rb") as fi, open(outfile, "wb") as fo:
                    fo.write(fi.read())
        elif outfile:
            open(outfile, "w").close()
        if "-w" in args:
            out(code)
        return 0 if code == "200" or "-w" in args else 22
    if name == "cru":
        with Locked():
            st = load()
            if args[0] == "a":
                st["cron"][args[1]] = " ".join(args[2:])
            elif args[0] == "d":
                st["cron"].pop(args[1], None)
            save(st)
        return 0
    if name == "amneziawg-go":
        if env("DAEMON_FAIL") == "1":
            sys.stderr.write("fatal error: runtime: out of memory\n")
            return 1
        with Locked():
            st = load()
            st["links"][args[0]] = {"up": False, "mtu": 1420, "addrs": []}
            st["daemon_dead"] = False
            st["daemon_env"] = {k: os.environ.get(k, "") for k in ("LOG_LEVEL", "GOMEMLIMIT", "GOGC")}
            save(st)
        return 0

    with Locked():
        st = load()
        if name == "iptables":
            rc = iptables(st, "ipt", args)
        elif name == "ip6tables":
            rc = iptables(st, "ip6t", args)
        elif name == "ipset":
            rc = ipset(st, args)
        elif name == "ip":
            rc = ip(st, args)
        elif name == "awg":
            rc = awg(st, args)
        else:
            sys.stderr.write("sim: unknown command %s\n" % name)
            rc = 127
        save(st)
    return rc


if __name__ == "__main__":
    sys.exit(main())
