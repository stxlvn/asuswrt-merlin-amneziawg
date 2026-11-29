# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

AmneziaWG userspace VPN client + web UI addon for Asuswrt-Merlin (aarch64 and ARM32 routers). Provides
DPI-obfuscated WireGuard VPN with per-device policy routing and GeoIP/GeoSite selective routing.
All documentation and UI text is in Russian (README.md) with an English mirror (README_EN.md).

**Target:** aarch64 (GT-AX11000, RT-AX86U, RT-AX88U, etc.) and ARM32 (RT-AC68U and newer HND routers),
Asuswrt-Merlin `384.15`+ / `3006.x`, with Entware installed. Fully userspace -- runs on any kernel
version, no kernel module or module rebuild required per firmware update.

Supports both **AmneziaWG 2.0** (Jc/Jmin/Jmax/S1-S4/H1-H4/I1-I5 obfuscation) and **AmneziaWG 3.0**
(HeaderProtectionKey/ContentPaddingAddition/RekeyAfterTime/RekeyTimeout/RejectAfterTime/
KeepaliveTimeout/MaxHandshakeAttempts) and **3.1** (RandomTrailers/DisableCookies) -- the 3.x fields are
optional and only emitted into the generated config if the corresponding settings are non-empty, so a
2.0-only server config keeps working unchanged.

## Build

Everything is built by one multi-stage `Dockerfile`; `./build.sh` runs it and then `./build-ipk.sh`:

```bash
./build.sh   # -> output/amneziawg_<ver>-1_{aarch64-3.10,armv7-3.2,armv7-2.6}.ipk + output/SHA256SUMS
```

- `amneziawg-go`: pure Go, cross-compiled for arm64, arm GOARM=7 (armv7-3.2) and arm GOARM=5 (armv7-2.6),
  with `PreallocatedBuffersPerPool` patched from 0 to 1024 (see the load-crash section below).
- `awg` (amneziawg-tools CLI): static musl binaries from the `aarch64-unknown-linux-musl` and
  `arm-unknown-linux-musleabi` (soft-float) toolchains of github.com/cross-tools/musl-cross, pinned by
  SHA-256. (musl.cc does not answer GitHub Actions runners, the first 2.0.0 release build died on it.) awg needs no kernel headers or router
  toolchain; a static musl binary runs on every Merlin userland. (Up to 1.6.0 the aarch64 awg was built with
  the Broadcom HND toolchain against a Merlin kernel tree, and ARM32 had a separate Dockerfile.arm32.)
- Version pins are ONLY in the `Dockerfile`: `AWG_GO_REF`/`AWG_GO_COMMIT` and `AWG_TOOLS_REF`/`AWG_TOOLS_COMMIT`
  (tag + full commit SHA, checked after clone). Bump both repos together.
- The package version is `AWG_VERSION` in `addon/amneziawg.sh` (single source: `build-ipk.sh` reads it,
  the release workflow checks that the tag matches it).
- `.github/workflows/ci.yml`: Docker build only (the owner's choice, 2026-11-29): shellcheck, the page checks and the
  test suites below are run locally before a push, neither in CI nor in the release workflow.
  `.github/workflows/release.yml`: on tag `vX.Y.Z` builds and creates a DRAFT release with the ipks,
  `SHA256SUMS` and `install.sh`.

The AWG 3.x UAPI keys (`header_protection_key`, `content_padding_addition`, `rekey_after_time`,
`random_trailers`, `disable_cookies`, ...) must exist in `device/uapi.go` of the `amneziawg-go` build: an old
daemon paired with a new `awg` fails `setconf` with `IPC error -22: invalid UAPI device key`. awg parses
Jc/Jmin/Jmax/S1-S4 as uint16, H1-H4 as uint32 ranges, the 3.0 timing/padding fields as uint16 ranges and
RandomTrailers/DisableCookies as on/off/0/1 (`true`/`false` is rejected; the backend normalises it).
amneziawg-go v3.1.20261116+ rejects Jmin > Jmax.

## Tests

```bash
python3 tests/test_backend.py    # amneziawg.sh against tests/sim.py (stateful iptables/ipset/ip/awg/cru stubs)
python3 tests/test_installer.py  # install.sh against stubbed opkg/curl/nvram (no network)
python3 tests/check_portability.py # constructs Merlin's ash lacks (command -v, id, ...)
python3 tests/check_page.py      # node --check on the page's inline JS
node tests/page_logic.js         # page logic under a DOM stub (import, save, I1-I5 migration)
AWG_TEST_SHELL="busybox sh" python3 tests/test_backend.py   # closest to the router
python3 tests/webui/server.py    # web UI simulator: real page + real backend on tests/sim.py, http://127.0.0.1:8088/
```

`tests/webui/server.py` emulates Merlin's httpd for the page (get_custom_settings/nvram_get, POST start_apply.htm ->
amng_custom merge + backgrounded service event + stock `parent.showLoading(action_wait, "waiting")`), crond for the
backend's `cru` entries (`--cron-speed`), and has `/__sim/state`, `POST /__sim/env?K=V`, `POST /__sim/run?cmd=...`.
Stock Merlin scripts are small stand-ins in `tests/webui/stock/`. It found the bare-`wait` hang in pre_resolve that
the backend tests missed (their preresolve list was empty): drive real UI flows there before shipping page changes.

The firmware's `service <event>` only queues the event for rc and returns at once, so `dnsmasq.conf` is rewritten
after `service restart_dnsmasq` has returned: anything that checks the active conf after a restart must `wait_for` it
(2.1.1's `doh_activate` checked at once and fell back to plain DNS on a real router). The simulator's `service` is synchronous unless
`SIM_SERVICE_DELAY=<n>` is set: then the conf is rewritten during the backend's n-th `sleep` call after it (sleep is
instant in the sim, so a wall-clock delay would race the backend's wait loops on a fast machine; it did on the
release runner). On Windows run the tests with
`AWG_TEST_SHELL='"C:/Program Files/Git/usr/bin/dash.exe"'` (a bare path with a space is split by shlex).

The backend takes every path from the environment (`ADDON_DIR`, `AWG_DIR`, `SETTINGS`, `WWW_DIR`, `RUN_DIR`,
`SYS_ROOT` for /proc, /dev, /etc and /tmp files, ...) so tests run it against a fake root; `AWG_SOURCE_ONLY=1`
sources it without running `main`. The simulator is strict where the real tools are (jump to a missing chain,
deleting a referenced chain, destroying an ipset a rule still uses), so teardown-order bugs fail the tests.

### The traceless load-crash (root-caused, fixed in v1.5.0)

Field symptom: tunnel dies under sustained high throughput (e.g. speedtest goes from a few Mbit/s
with the tunnel active to the raw ISP line rate, meaning traffic silently fell through to direct
routing -- the tunnel had already died). No trace anywhere available to this addon: no dmesg entry,
no OOM-killer log line, memory looks fine at rest, no crash in `amneziawg.sh`'s own logs. The
watchdog cron auto-recovers the interface within a few minutes, which is why this shipped for
several releases before being root-caused.

Actual cause, confirmed by reproducing it live: `amneziawg-go` is a Go binary, and under sustained
throughput its heap grows past what the 32-bit ARM (`armv7`) process's virtual address space can
satisfy. The failure is `fatal error: runtime: out of memory` from the *Go runtime itself* (an
`mmap` failure growing the heap) -- not a Linux OOM kill, which is why it never appears in `dmesg`.
It's invisible to every kernel-level diagnostic (dynamic_debug, `/sys/module/wireguard/parameters/`,
`dmesg`) because nothing at the kernel level is involved; the process just silently dies mid-packet
and the interface it owned disappears with it.

Two contributing factors, both now fixed:
- `PreallocatedBuffersPerPool = 0` in `device/queueconstants_default.go` is upstream's own literal
  comment: "Disable and allow for infinite memory growth". Under sustained high packet rate this is
  exactly what happens. Build with this bumped to `1024` (as already noted above) -- this bounds the
  pool instead of letting it grow unbounded, which is the more fundamental fix.
- `GOMEMLIMIT`/`GOGC=20` (aggressive GC pacing) was previously only applied on routers with
  `MemTotal` under ~300MB, on the theory that larger-RAM routers didn't need it. This was wrong --
  reproduced live on a 512MB router with the limit unset. The limit now always applies, scaled to
  actual `MemTotal` (`do_start()` in `amneziawg.sh`), because the failure is about 32-bit virtual
  address space fragmentation under load, not physical RAM headroom.

A secondary, independently-confirmed issue on the same router: it has a vanilla in-kernel
`wireguard` module loaded (stock WireGuard 1.0.x, e.g. from Merlin's own native WireGuard client
feature or a prior install) -- this is *not* an AmneziaWG-aware kernel module (there is no such
thing shipped by Asuswrt-Merlin; a real AmneziaWG kernel module is a separate out-of-tree build from
`amneziawg-linux-kernel-module`, not present here). `amneziawg-go`'s kernel-support probe looks for
a link type named `wireguard`, finds the vanilla module, and can be misled into delegating the
interface to it -- silently dropping all Jc/Jmin/Jmax/S1-S4/H1-H4/I1-I5/3.0-field obfuscation, since
stock WireGuard's UAPI doesn't know those keys. Confirmed via `awg setconf` failing outright (`IPC
error: invalid UAPI device key`) when the userspace daemon is bypassed and the interface is created
directly against the kernel module (`ip link add type wireguard`). `do_start()` now blacklists and
unloads this module every start, and `postinst` does the same at install time, to force pure
userspace operation unconditionally.

## Architecture

### Router-side components

**`addon/amneziawg.sh`** -- backend (runs on the router):
- Lifecycle: `start` (manual: waits up to 60 s for a handshake, rolls back on failure), `boot` (from the Entware
  init script: waits for a default route, starts in the background, no rollback, honours `awg_autostart`), `stop`,
  `restart`, `watchdog` (cron every 5 min; restarts only when the daemon/interface is gone or there has been no
  handshake for 180 s, never on a lost ping alone), `wan_event` (starts a wanted tunnel when the WAN connects),
  `firewall_restart`.
- Settings: all `awg_*` keys of Merlin's `custom_settings.txt` are read with ONE awk call into `S_<key>` vars
  (`setting <key>`). I1-I5 are stored base64, one key per field (`awg_i1_b64`..`awg_i5_b64`); `awg_initdata`
  (<= 1.6.0, all five in one blob) is only read while no per-field key is set. base64 is decoded in awk.
- `gen_config` writes `awg0.conf` + `awg0.env` (IPv4 addresses, MTU) and sets `CONFIG_CHANGED`; Apply restarts a
  running tunnel only when that changed, otherwise it just re-applies routing.
- Firewall: own chains only -- mangle `AWG` (hooked `PREROUTING -i br+`), `AWG_GEO`, `AWG_MSS`; filter `AWG_IN`
  (`INPUT -i awg0`: established only), `AWG_FWD` (QUIC reject, DoT/DoH rejects BEFORE `-o awg0 ACCEPT`, new
  connections from awg0 dropped); nat `AWG_NAT` (MASQUERADE), `AWG_DNS` (REDIRECT 53); ip6tables `AWG6`.
  Every device rule ends with its own RETURN (MARK does not stop a chain). Marks are `0x100/0x100`.
- List modes (`MODES="vpn direct block"`, keys via `mode_key`: VPN keeps the old keys awg_geoip_services,
  awg_geosite_services, awg_geo_custom_*, plus awg_geo_urls/files; others awg_<mode>_<geoip|geosite|domains|ips|
  urls|files>). Sources per mode: `mode_net_files` / `mode_dom_files` (allow-domains caches, `$GEO_DIR/remote/<md5>`
  .dom/.cidr from list URLs via `list_plain` + `list_split`, router files prepared in `$RUN_DIR/local`, own entries).
  dnsmasq_build tags every domain with its mode and keeps the strongest (block > direct > vpn): vpn -> `ipset=` awg_dns
  (+ `server=` to the DoH proxies in VPN scope), direct -> `ipset=` awg_ddns, block -> `address=/.../` (NXDOMAIN).
- ipsets: `awg_geo` (VPN addresses), `awg_dgeo` (direct addresses), `awg_bgeo` (blocked addresses) -- rebuilt by
  `net_set_rebuild` (restore into a temp set + swap); `awg_dns`/`awg_dns6`, `awg_ddns`/`awg_ddns6` (filled by dnsmasq,
  kept across re-applies, destroyed on stop). Direct = RETURN in mangle AWG before every device rule (and in AWG6);
  block = filter AWG_BLK (FORWARD -i br+) REJECT. Direct only when some VPN policy is used, block always.
- User sections: `awg_sections="c1,c2"` ("none" = none: an empty value might not reach custom_settings.txt) and
  `awg_sec_<id>_name|mode|geoip|geosite|domains|ips|urls|files`. `mode_sections <mode>` = the built-in section +
  the user's of that mode; `mode_services` / `mode_values` union their fields. The page edits every section in a
  dialog (`list_modal_<id>`, user ones built in JS by `sectionModalHtml`).
- vpn:// import is page-only (`importVpnLink`): strip `vpn://`, base64url (Qt skips any other char), skip the 4-byte
  qCompress size hint (subscription keys carry a fake 0x000000ff), zlib via `DecompressionStream('deflate')`, else
  the raw bytes are the JSON. The .conf is rebuilt from containers[].awg.last_config fields (client_priv_key,
  client_ip, server_pub_key, psk_key, cascade_* or hostName/port, mtu, AWG keys), like the Amnezia client does.
  Refuse "full access" (userName/password/port) and subscription keys (auth_data/api_config): their gateway API is
  private (unpublished RSA key, captchas) -- do not build a client for it.
- Connection stats: `conns_write` (status_refresh every minute, service event `awgconns` on demand) parses
  /proc/net/nf_conntrack (or ip_conntrack, or `conntrack -L`): LAN source, VPN = reply dst is the awg0 address;
  names from awg_clients, dnsmasq.leases, MACs from /proc/net/arp -> `/www/user/awg_conns.htm`.
- List schedule: `geo_cron_set` (awg_geo_update_interval off|1h|3h|12h|1d|3d; old awg_geo_autoupdate=1 = 1d);
  `awg_lists_via_vpn=1` makes `fetch` try `curl --interface awg0` first.
- dnsmasq: the include is built in one awk pass; full restart only when it changed, SIGHUP when only the set is
  new, nothing otherwise. At most 300 domains are pre-resolved.
- Web UI ops: the page sends `awg<action>_<token>`; the backend writes `$RUN_DIR/op` and the status JSON `op`
  field; the page waits for `op.id == token`.
- DoH (whole network, independent of the tunnel): `https-dns-proxy` (Entware, installed on first enable; Entware's
  own `S09https-dns-proxy` autostart is chmod -x'ed because its stop is `killall`) on 127.0.0.1:5153/5154, one per
  resolver URL, each in a respawn loop keyed by a generation id in `$RUN_DIR/doh.wanted`. While
  `$RUN_DIR/doh.active` exists, `dnsmasq.postconf` (synchronous hook) swaps `servers-file=` for
  `$RUN_DIR/doh.servers` and drops bare `server=<ip>` lines; the firmware's DoT/ISP servers live in
  /tmp/resolv.dnsmasq, which dnsmasq then never reads. Switch only after `ntp_ready=1`; health check (cron
  `awg_doh`, 2 min) = RFC 8484 GET with `curl --resolve` from the bootstrap servers (never through dnsmasq), two
  misses = fallback to plain DNS. States in `$RUN_DIR/doh.state` -> status `doh_state`.
- Encrypted DNS scope: `awg_doh_all=1` = the postconf swap above (state `active`); otherwise (`active_vpn`,
  flag `$RUN_DIR/doh.vpn`) dnsmasq_build adds `server=/<VPN domains>/127.0.0.1#5153[,5154]` and fw_apply runs a
  second dnsmasq (`vpn_dns_start`, port 5355, servers-file = the proxies, conf-file = our include) for "VPN (all)"
  devices, whose port-53 traffic AWG_DNS redirects to 5355 (only once it started; INPUT accept in AWG_LDNS).
  DoT (`awg_dns_proto=dot`): own stubby (firmware `/usr/sbin/stubby` or Entware) from `$RUN_DIR/stubby.yml` on
  127.0.0.1:5153, stopped by its recorded pid (never `killall stubby`: that is also the firmware's DoT);
  reachability = `openssl s_client` to IP:853 under `run_timeout`.
- Link verdict (status `link`): `down` = no handshake within `hs_limit` (RekeyAfterTime hi + 60 s), `nodata` =
  handshakes but data does not pass (`data_probe`: `curl --interface awg0 $DATA_PROBE_URL`, only when AllowedIPs
  covers the internet; at start (manual start rolls back), in the watchdog, plus rx growth > 4 KiB/min in
  status_refresh), `up` otherwise. `config_protocol` = the AmneziaWG version the config needs (no negotiation).
- DNS interception is its own subsystem (`dns_intercept_apply`, chains nat AWG_DNS, filter AWG_DNSF (hooked first
  in FORWARD) and AWG_LDNS, ip6 AWG_DNS6), not in FW_CHAINS: on while `$RUN_DIR/dns_enforce`=1 (tunnel up with a
  VPN policy, written by fw_apply) or while `doh.active` (whole-network encrypted DNS, tunnel or not); re-applied by
  tunnel_down, DoH (de)activation and firewall_restart. Guard lines `address=/<DoH names, use-application-dns.net,
  mask.icloud.com>/` (NXDOMAIN) come from our include (tunnel) and from dnsmasq.postconf (whole network).
- Tunnels: t0 = the main one (keys `awg_*`, `awg0`, table 300, mark 0x100, the single-tunnel paths); t1..t7 =
  extra servers (`awg_tunnels="t1,t2"`, "none" = none; keys `awg_tN_<same field>`, `awg<N>`, policy table 300+N,
  own table 400+N, mark (N+1)<<8, mask 0xf00). `tun_select <id>` points IFACE/CONF/RT_*/MARK/DATA_FILE/TSET_* and
  `tset <field>` at one tunnel; always `tun_select t0` again after a loop. Marked traffic looks up the policy table,
  traffic from a tunnel address its own table (so probes/pings leave through the right interface). Choice: device
  rule 5th field (awg_clients), `awg_default_tunnel`, `awg_geo_tunnel` (built-in VPN section), `awg_sec_<id>_tunnel`;
  each running tunnel has its own ipsets (`awg_geo[_tN]`, `awg_dns[_tN]`, dnsmasq tag `vpn:tN`, t0 first wins).
  Failover (`failover_check`, status_refresh/watchdog): `awg_backup`/`awg_tN_backup`; while a tunnel is not
  healthy and its backup is, its policy table routes via the backup (`$RUN_DIR/failover_tN`). Extra tunnels never
  roll the main one back; saveconf/watchdog restart only the extra tunnel that changed or broke. Status `tunnels[]`.
  The page edits extra servers as .conf text (`confToFields` / `tunnelConfFromSettings`), selects `.tun_select`.
- Status: `/www/user/awg_status.htm`, JSON from one awk program with proper escaping, written atomically.
- Log: `/tmp/amneziawg/amneziawg.log` (+ syslog tag `amneziawg`); daemon stderr in `/tmp/amneziawg/daemon.log`
  (`LOG_LEVEL=error`, so a Go runtime crash is no longer lost to /dev/null).

**`addon/amneziawg_page.asp`** -- web UI (ROG-styled ASP). One `runOp()` drives every action and Merlin's own
loading popup (`popup.js` `showLoading()` without seconds = no countdown, closed by `hideLoading()` or the reload
when the op ends). `window.showLoading` is replaced by a no-op because `start_apply.htm` (loaded into
`hidden_frame` by every submit) calls `parent.showLoading(action_wait, "waiting")` after a settings save, which
counts down and then sits on "Done" until a reload; there is no own modal any more. Field lists are
the `CONFIG_FIELDS` / `CONF_IFACE_KEYS` / `CONF_PEER_KEYS` constants; `parseConfig()` imports 2.0/3.0/3.1 + MTU.

**`install.sh`** -- curl | sh installer/updater/uninstaller. Picks the asset for the router's opkg arch, verifies
SHA-256 (GitHub API asset digest, or the release's `SHA256SUMS`), stops/starts a running tunnel around
`opkg install`. The backend's `update` command downloads and runs it from a /tmp copy of itself.
**`install-online.sh`** -- shim for old links.

### Key paths on router
- `/opt/amneziawg/` -- `amneziawg-go`, `awg`, generated `awg0.conf`, `awg0.env`, `dnsmasq_awg.conf`, `geo/`
- `/opt/amneziawg/geo/geoip/<svc>.cidr`, `/opt/amneziawg/geo/services/<svc>.txt` -- downloaded lists (selected
  ones only), already filtered to valid CIDRs / domains
- `/jffs/addons/amneziawg/` -- addon script + ASP page
- `/tmp/amneziawg/` -- lock, op file, log, `wanted` flag (tunnel should be up), counters
- `/jffs/configs/dnsmasq.conf.add` -- `conf-file=` include line
- `/jffs/addons/custom_settings.txt` -- Merlin settings store (keys prefixed `awg_`)

### Routing model
Three policies per device: `vpn_all`, `vpn_geo`, `direct`, matched by MAC (preferred) or IP; the default policy
applies to everyone else. Per tunnel N: route tables 300+N and 400+N (`default dev awgN`), `ip rule fwmark
<(N+1)<<8>/0xf00 lookup 300+N prio 98`, `ip rule from <awgN addr> lookup 400+N prio 100` (<= 2.0.x: mask 0x100,
`from` also into 300; rules_del removes both).

### GeoIP/GeoSite source
Lists come from [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains) (plain text, one entry per
line). GeoIP (`GEOIP_SERVICES`) only pulls `Subnets/IPv4/<svc>.lst`. GeoSite (`GEOSITE_SERVICES`) is a flat
namespace across three directory shapes, resolved by `geosite_path()`:
- per-service domain lists -- `Services/<svc>.lst` (default case)
- domain categories (`anime block geoblock hodca news porn`) -- `Categories/<name>.lst`
- country bundles (`ru_inside ru_outside ua_inside`) -- `Russia/inside-raw.lst`, `Russia/outside-raw.lst`,
  `Ukraine/inside-raw.lst`
Names must match files present upstream; the web page keeps the same two lists (`geoIpList`, `geoSiteList`).

## Shell scripting notes

All router-side scripts must be POSIX sh (busybox ash): no bashisms, no `local` (the backend uses `_`-prefixed
globals), no arrays, no `sort -s`, no `tr` character classes (busybox `tr` corrupted them once). Prefer one awk
pass over per-line forks: the router CPU is slow. Never `kill` a pid read from `pidof` (use `killall`), never
call `nvram get` unguarded on a repeating path (`nvram_get_safe`), and remember that `$$` is the parent's pid
inside `( ... ) &` (use `mypid`).
