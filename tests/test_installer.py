#!/usr/bin/env python3
"""Tests for install.sh (the curl | sh installer) with stubbed opkg/curl/nvram.

curl is served from a dict of URL -> file; nothing touches the network.
"""
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
INSTALLER = os.path.join(ROOT, "install.sh")
SHELL = shlex.split(os.environ.get("AWG_TEST_SHELL") or (shutil.which("sh") or "sh"))
REPO = "stxlvn/asuswrt-merlin-amneziawg"
ARCHES = ["aarch64-3.10", "armv7-3.2", "armv7-2.6"]


def fwd(p):
    return p.replace("\\", "/")


def url_key(url):
    return re.sub(r"[^A-Za-z0-9]", "_", url)


class Box:
    def __init__(self, arch="aarch64-3.10", installed=None, running=False, jffs="1", uid=0):
        self.t = tempfile.mkdtemp(prefix="awginst-")
        self.r = fwd(self.t)
        self.fix = os.path.join(self.t, "fixtures")
        for d in ("opt/bin", "usr/sbin", "tmp", "jffs/addons/amneziawg", "fixtures", "proc/self"):
            os.makedirs(os.path.join(self.t, d), exist_ok=True)
        open(os.path.join(self.t, "usr/sbin/helper.sh"), "w").close()
        self.log = os.path.join(self.t, "calls.log")
        if installed:
            self._write("installed", installed)
            self._addon(installed)
        if running:
            self._write("running", "1")
        # Merlin's BusyBox has no `id`: the installer must not need it
        self.stub("id", 'echo "id $*" >> "$R/calls.log"; echo "sh: id: not found" >&2; exit 127')
        self._write("proc/self/status", "Name:\tsh\nUid:\t%d\t%d\t%d\t%d\n" % (uid, uid, uid, uid))
        self.stub("nvram", '''
            echo "nvram $*" >> "$R/calls.log"
            case "$1:$2" in
                get:rc_support) echo "am_addons wireguard" ;;
                get:jffs2_scripts) echo "%s" ;;
            esac''' % jffs)
        self.stub("opkg", '''
            echo "opkg $*" >> "$R/calls.log"
            case "$1" in
                print-architecture) printf 'arch all 1\\narch noarch 1\\narch %s 10\\n' ;;
                list-installed) [ -f "$R/installed" ] && echo "amneziawg - $(cat "$R/installed")-1" ;;
                install)
                    for a; do f=$a; done
                    v=$(basename "$f" | sed 's/^amneziawg_\\([^-_]*\\)-.*/\\1/')
                    printf '%%s' "$v" > "$R/installed"
                    mkdir -p "$R/jffs/addons/amneziawg"
                    cat > "$R/jffs/addons/amneziawg/amneziawg.sh" <<EOF
#!/bin/sh
echo "addon \\$*" >> "$R/calls.log"
case "\\$1" in
    version) echo "$v" ;;
    stop) rm -f "$R/running" ;;
    start) touch "$R/running" ;;
esac
EOF
                    chmod 755 "$R/jffs/addons/amneziawg/amneziawg.sh" ;;
                remove) rm -f "$R/installed" ;;
            esac''' % arch)
        self.stub("ip", '[ "$1 $2 $3" = "link show awg0" ] && [ -f "$R/running" ]')
        self.stub("curl", '''
            out=""; url=""
            while [ $# -gt 0 ]; do
                case "$1" in -o) out=$2; shift ;; http*) url=$1 ;; esac
                shift
            done
            echo "curl $url" >> "$R/calls.log"
            key=$(printf '%s' "$url" | sed 's/[^A-Za-z0-9]/_/g')
            [ -f "$R/fixtures/$key" ] || exit 22
            cp "$R/fixtures/$key" "$out"''')

    def _write(self, rel, text):
        with open(os.path.join(self.t, rel), "w", newline="\n") as f:
            f.write(text)

    def _addon(self, v):
        self._write("jffs/addons/amneziawg/amneziawg.sh",
                    '#!/bin/sh\necho "addon $*" >> "%s/calls.log"\n[ "$1" = version ] && echo %s\n'
                    '[ "$1" = stop ] && rm -f "%s/running"\n[ "$1" = start ] && touch "%s/running"\nexit 0\n'
                    % (self.r, v, self.r, self.r))
        os.chmod(os.path.join(self.t, "jffs/addons/amneziawg/amneziawg.sh"), 0o755)

    def stub(self, name, body):
        path = os.path.join(self.t, "opt/bin", name)
        with open(path, "w", newline="\n") as f:
            f.write('#!/bin/sh\nR="%s"\n' % self.r + "\n".join(x[12:] if x.startswith(" " * 12) else x
                                                               for x in body.strip("\n").split("\n")) + "\n")
        os.chmod(path, 0o755)

    def serve(self, url, data):
        with open(os.path.join(self.fix, url_key(url)), "wb") as f:
            f.write(data)

    def release(self, version, api=True, sums=True, digests=True, tamper=None):
        assets = []
        sums_lines = []
        for a in ARCHES:
            name = "amneziawg_%s-1_%s.ipk" % (version, a)
            data = ("fake ipk %s %s" % (version, a)).encode()
            url = "https://github.com/%s/releases/download/v%s/%s" % (REPO, version, name)
            digest = hashlib.sha256(data).hexdigest()
            served = data if tamper != a else b"tampered"
            self.serve(url, served)
            self.serve("https://github.com/%s/releases/latest/download/%s" % (REPO, name), served)
            assets.append({"name": name, "uploader": {"login": "x"}, "size": len(data),
                           "digest": ("sha256:" + digest) if digests else None,
                           "browser_download_url": url})
            # binary-mode marker on one line: the installer must accept both forms
            sums_lines.append(("%s *%s" if a == "aarch64-3.10" else "%s  %s") % (digest, name))
        if api:
            body = json.dumps({"tag_name": "v" + version, "name": "Release, with a comma", "assets": assets},
                              indent=2).encode()
            self.serve("https://api.github.com/repos/%s/releases/latest" % REPO, body)
            self.serve("https://api.github.com/repos/%s/releases/tags/v%s" % (REPO, version), body)
        if sums:
            s = ("\n".join(sums_lines) + "\n").encode()
            self.serve("https://github.com/%s/releases/latest/download/SHA256SUMS" % REPO, s)
            self.serve("https://github.com/%s/releases/download/v%s/SHA256SUMS" % (REPO, version), s)

    def run(self, *args):
        env = dict(os.environ, AWG_INSTALL_ROOT=self.r)
        env["PATH"] = os.path.join(self.t, "opt", "bin") + os.pathsep + env.get("PATH", "")
        return subprocess.run(SHELL + [fwd(INSTALLER)] + list(args), env=env, capture_output=True,
                              text=True, timeout=300)

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as f:
            return f.read().splitlines()

    def installed(self):
        p = os.path.join(self.t, "installed")
        if not os.path.exists(p):
            return None
        with open(p) as f:
            return f.read()

    def running(self):
        return os.path.exists(os.path.join(self.t, "running"))


class TestInstaller(unittest.TestCase):
    def box(self, **kw):
        b = Box(**kw)
        self.addCleanup(shutil.rmtree, b.t, True)
        return b

    def test_fresh_install_latest_verified(self):
        b = self.box(arch="armv7-3.2")
        b.release("1.7.0")
        r = b.run()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("SHA-256 verified", r.stdout)
        self.assertEqual(b.installed(), "1.7.0")
        installs = [c for c in b.calls() if c.startswith("opkg install")]
        self.assertEqual(len(installs), 1)
        self.assertIn("amneziawg_1.7.0-1_armv7-3.2.ipk", installs[0])
        self.assertIn("addon install_page", b.calls())
        self.assertFalse(os.path.exists(os.path.join(b.t, "tmp", ".awg_no_autostart")))
        self.assertEqual([d for d in os.listdir(os.path.join(b.t, "tmp"))], [])  # temp dir cleaned

    def test_tampered_download_refused(self):
        b = self.box()
        b.release("1.7.0", tamper="aarch64-3.10")
        r = b.run()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("SHA-256 mismatch", r.stderr)
        self.assertFalse([c for c in b.calls() if c.startswith("opkg install")])

    def test_sha256sums_fallback_without_api(self):
        b = self.box()
        b.release("1.7.0", api=False)
        r = b.run()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(b.installed(), "1.7.0")

    def test_old_release_digest_from_api(self):
        # v1.6.0 has no SHA256SUMS asset: the API digest is used
        b = self.box()
        b.release("1.6.0", sums=False)
        r = b.run()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("SHA-256 verified", r.stdout)

    def test_no_checksum_refused_unless_no_verify(self):
        b = self.box()
        b.release("1.6.0", sums=False, digests=False)
        r = b.run()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("no SHA-256", r.stderr)
        r = b.run("--no-verify")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_same_version_skipped_and_force(self):
        b = self.box(installed="1.7.0")
        b.release("1.7.0")
        r = b.run()
        self.assertEqual(r.returncode, 0)
        self.assertIn("already installed", r.stdout)
        self.assertFalse([c for c in b.calls() if c.startswith("opkg install")])
        r = b.run("--force")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue([c for c in b.calls() if c.startswith("opkg install --force-reinstall")])

    def test_upgrade_restarts_running_tunnel(self):
        b = self.box(installed="1.6.0", running=True)
        b.release("1.7.0")
        r = b.run("--upgrade")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        calls = b.calls()
        stop = calls.index("addon stop")
        install = [i for i, c in enumerate(calls) if c.startswith("opkg install")][0]
        start = calls.index("addon start")
        self.assertTrue(stop < install < start, calls)
        self.assertTrue(b.running())
        self.assertEqual(b.installed(), "1.7.0")

    def test_specific_version(self):
        b = self.box()
        b.release("1.6.0")
        r = b.run("--version", "v1.6.0")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue([c for c in b.calls() if "releases/tags/v1.6.0" in c])

    def test_enables_jffs_scripts(self):
        b = self.box(jffs="0")
        b.release("1.7.0")
        r = b.run()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("nvram set jffs2_scripts=1", b.calls())
        self.assertIn("nvram commit", b.calls())

    def test_root_check_without_id(self):
        b = self.box(uid=1000)
        b.release("2.0.0")
        r = b.run()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("root", r.stderr)
        self.assertFalse([c for c in b.calls() if c.startswith("id")])
        b = self.box(uid=0)
        b.release("2.0.0")
        r = b.run()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertFalse([c for c in b.calls() if c.startswith("id")])

    def test_uninstall(self):
        b = self.box(installed="1.7.0")
        r = b.run("uninstall", "--purge")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("addon uninstall purge", b.calls())
        self.assertIn("opkg remove amneziawg", b.calls())
        self.assertIsNone(b.installed())


if __name__ == "__main__":
    unittest.main(verbosity=2)
