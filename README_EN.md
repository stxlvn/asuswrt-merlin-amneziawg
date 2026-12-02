# AmneziaWG for Asuswrt-Merlin

[[русский]](README.md) [[english]](README_EN.md)

DPI-obfuscated WireGuard VPN client with web UI for ASUS routers running [Asuswrt-Merlin](https://www.asuswrt-merlin.net/) firmware. Provides per-device policy routing and GeoIP/GeoSite selective routing using [AmneziaWG](https://github.com/amnezia-vpn/amneziawg-go) protocol.

Fully userspace implementation -- no kernel module required, works on any kernel version.

<details>
    <summary>Supported devices</summary>

ARM64 and ARM32 routers running Asuswrt-Merlin (`384.15` or later, `3006.x`) with Entware installed, for example:

- GT-AX11000
- GT-AXE11000
- GT-AX6000
- RT-AX86U
- RT-AX86U Pro
- RT-AX88U
- RT-AX88U Pro
- RT-AX58U
- RT-AX56U
- TUF-AX5400

- RT-AC68U, RT-AC66U (ARM32)

Other ARM Merlin routers should also work.

</details>

## Features

- **AmneziaWG 2.0 protocol** -- WireGuard with DPI obfuscation (Jc, Jmin, Jmax, S1-S4, H1-H4, I1-I5)
- **AmneziaWG 3.0 protocol** -- header protection, content padding, randomized handshake timings (HeaderProtectionKey, ContentPaddingAddition, RekeyAfterTime, etc.), optional -- only set if your server supports it
- **AmneziaWG 3.1 protocol** -- RandomTrailers and DisableCookies, also optional
- **Userspace daemon** -- based on [amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go), no kernel module needed
- **Web UI** -- ROG-styled addon page integrated into router admin panel (VPN > AmneziaWG)
- **Config import** -- upload a `.conf` file exported from the Amnezia VPN client (2.0, 3.0 and 3.1, MTU included)
- **Per-device routing** -- assign VPN policy per device: `VPN All`, `VPN Geo`, `Direct`
- **Several servers** -- up to 7 extra servers alongside the main one: a server per device and per list section, a backup server with automatic failover
- **GeoIP service routing** -- IP ranges for Telegram, Discord, Meta, Cloudflare, etc. via [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains)
- **GeoSite domain routing** -- domain lists via [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains) + dnsmasq ipset
- **Custom domains & IPs** -- manual domain and CIDR entries
- **DNS interception** -- forces DNS through dnsmasq, blocks DoH/DoT for reliable geo routing
- **DNS over HTTPS for the whole network** -- the router's and every device's DNS goes out over HTTPS (the firmware only has DoT), with a secondary server and a fall back to plain DNS while DoH is unreachable; works without a VPN server too
- **MSS clamping** -- automatic TCP MSS fix for tunnel traffic
- **Auto-update** -- daily cron for geo list refresh
- **IPv6 leak guard** -- IPv6 does not bypass the tunnel for VPN-policy devices
- **Watchdog** -- restarts on a missing handshake, not on a single lost ping
- **Verified install** -- one `curl | sh` command, package SHA-256 checked

## Requirements

- [Asuswrt-Merlin firmware](https://www.asuswrt-merlin.net/download) (`384.15` or later, `3006.x`)
- [Entware](https://github.com/Entware/Entware/wiki/Install-on-Asus-stock-firmware) installed (use [amtm](https://diversion.ch/amtm.html) to install)
- SSH access to the router
- AmneziaWG server (self-hosted) -- for quick server setup: [amneziawg-installer](https://github.com/bivlked/amneziawg-installer)

## Installation

### Quick install (one command)

SSH into the router and run:

```shell
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh
```

The installer:
- checks for Asuswrt-Merlin with addon support and Entware;
- turns on "JFFS custom scripts and configs" if it is off (the web UI buttons need it);
- detects the router architecture and downloads the package from the latest release;
- **checks the package's SHA-256** against the one published with the release before `opkg` sees it;
- on an update, stops the tunnel and starts it again afterwards.

Options (after `sh -s --`):

```shell
# a specific version
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh -s -- --version 2.0.0
# reinstall the same version
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh -s -- --force
# install a package you downloaded yourself
sh install.sh --ipk /tmp/amneziawg_2.0.0-1_aarch64-3.10.ipk
```

The old `install-online.sh` link keeps working and runs `install.sh`.

### Updating

The **"Update to vX.Y.Z"** button in the web UI (shown when a new release is out), or the same install command.
Settings, downloaded geo lists and the tunnel state are kept.

### From an .ipk by hand

```shell
scp amneziawg_2.0.0-1_aarch64-3.10.ipk admin@<router-ip>:/tmp/
ssh admin@<router-ip>
opkg install /tmp/amneziawg_2.0.0-1_aarch64-3.10.ipk
```

| Package | Routers |
|---------|---------|
| `aarch64-3.10` | GT-AX11000, GT-AX6000, RT-AX86U, RT-AX88U and other ARM64 |
| `armv7-3.2` | RT-AX56U, RT-AX58U and other ARM32 HND |
| `armv7-2.6` | RT-AC68U, RT-AC66U and other older ARM32 |

### Post-installation

1. Log out and log back in to the router web UI
2. Navigate to **VPN > AmneziaWG**
3. Click **Import Config** and upload your `.conf` file from the Amnezia VPN client
4. Click **Apply**, then **Start**

## Usage

### Quick start

1. Export a config from the Amnezia VPN client (`.conf` file)
2. In the router UI: **VPN > AmneziaWG > Import Config** -- upload the file
3. Click **Apply**, then **Start**. If the tunnel is running and the keys, address or obfuscation values changed, Apply restarts it
4. Add devices under **Device Rules** with the policy you want

The tunnel counts as working when there is a fresh handshake with the server. If a start from the UI/CLI gets none
within 60 seconds, the tunnel is stopped again so "VPN (all)" devices are not left without internet.
At boot the tunnel comes up in the background once the WAN is up (untick "Autostart" to disable).
The watchdog (every 5 minutes) restarts the tunnel only when there has been no handshake for 3 minutes or the daemon died.

### Routing policies

| Policy | Description |
|--------|-------------|
| **VPN (all)** | All device traffic goes through VPN |
| **VPN (geo)** | Only traffic to the selected GeoIP/GeoSite destinations goes through VPN |
| **Direct** | Device bypasses VPN entirely |

A device rule always wins over the default policy. Devices added from the DHCP list are matched by MAC,
so the rule survives a new IP lease; MAC rules also cover IPv6 (see below).

### GeoIP service lists

Services whose IP ranges go through VPN (list: [itdoginfo/allow-domains/Subnets/IPv4](https://github.com/itdoginfo/allow-domains/tree/main/Subnets/IPv4)):

```
cloudflare,cloudfront,digitalocean,discord,google_meet,hetzner,meta,ovh,roblox,telegram,twitter
```

IP-based: no DNS needed, ideal for Telegram and other apps that connect by IP.
Only the **selected** services are used (before 2.0.0 every downloaded list was applied whatever was selected).

### GeoSite service lists

Names for domain-based routing via dnsmasq. Besides per-service lists ([Services](https://github.com/itdoginfo/allow-domains/tree/main/Services)), domain categories ([Categories](https://github.com/itdoginfo/allow-domains/tree/main/Categories)) and country bundles are available:

```
cloudflare,cloudfront,digitalocean,discord,google_ai,google_meet,google_play,hdrezka,hetzner,meta,ovh,roblox,telegram,tiktok,twitter,youtube
```

Categories:

```
anime,block,geoblock,hodca,news,porn
```

Countries (curated lists from itdoginfo — [Russia](https://github.com/itdoginfo/allow-domains/tree/main/Russia)/[Ukraine](https://github.com/itdoginfo/allow-domains/tree/main/Ukraine)):

| Name | Description |
|------|--------------|
| `ru_inside` | Resources blocked in Russia (for users inside Russia) |
| `ru_outside` | Russian resources unavailable abroad (for users outside Russia) |
| `ua_inside` | Resources blocked in Ukraine |

Only selected lists are downloaded; missing ones are fetched automatically after Apply.
Devices must use the router as their DNS server. For iPhones: **Settings > Wi-Fi > (i) > DNS > Manual > router IP only**.

### Importing from AmneziaVPN

"Import config" takes `.conf` and `.vpn` files, and the field next to it takes a `vpn://` link from AmneziaVPN's
"Share" (tab "Connection", connection format "For the AmneziaVPN app"; "AmneziaWG native format" gives a `.conf`, also
fine): it is decoded in the browser and fills the form, AmneziaWG 2.0/3.x parameters included. "Share full access to the
server and VPN" links are refused: they carry the server's login and password. An Amnezia Premium/Free subscription
key is not a config: in the app open the subscription, "Configuration files - for router setup", download the `.conf` for the country you want
and import it. The app gives a server-specific `vpn://` link only for your own server; for a subscription it is the `.conf` only.

### List modes

- **Through the VPN** -- for "VPN (geo)" devices: their traffic to these domains and addresses is tunnelled.
- **Always direct** -- exceptions that bypass the VPN for every device, "VPN (all)" included (banks, services that
  need your real IP). Active while anything goes through the VPN.
- **Block** -- for every device while the tunnel runs: domains get NXDOMAIN, addresses are rejected.

Each mode takes allow-domains services, own domains and IPs, **list URLs** and **router files** (full path, read on
every apply). Text lists of domains and IPv4 are understood: one per line, hosts files, dnsmasq lines, v2fly rules
(`domain:`, `full:`), Clash (`DOMAIN`, `DOMAIN-SUFFIX`, `IP-CIDR`, YAML `payload:`), AdGuard/Adblock
(`||example.com^`) and sing-box source JSON rule sets (`domain`, `domain_suffix`, `ip_cidr`). Keyword and regex rules
are skipped (dnsmasq cannot do them). Binary `.srs` (sing-box), `.mrs` (mihomo) and v2ray `geosite.dat`/`geoip.dat`
cannot be read on the router: such a list is refused with an error in the log. A domain
in several modes: block beats direct, direct beats VPN. Lists update on a schedule (1 h / 3 h / 12 h / 1 day /
3 days), optionally through the tunnel.

Besides the three built-in sections you can add **your own** ("+ Add section"): a name, a mode and the same lists.
Each section's lists are edited in a dialog; the page shows a one-line summary.

### Several servers

The main server is the "Configuration" form. Under "Servers" you can add up to 7 more (`.conf`, a `.vpn` file or a
`vpn://` link; the config is edited as `.conf` text). All of them run at the same time, each with its own interface
(`awg1`...`awg7`), routing table and mark. A server is chosen:

- for a "VPN (all)" device -- in the "Server" column of the device rules ("default" = the server in the "Server for
  "VPN (all)"" row, which also applies to the default policy);
- for a "Through the VPN" section (the built-in one and your own) -- in the section's dialog, so different sections
  can leave through different countries. A domain in two VPN sections takes the main server's section first, then
  the servers in order.

**Backup server.** When a server has a backup and is not working (no handshake or no data), its traffic goes through
the backup until it works again; checked every minute, other servers' connections are not touched. Without a backup
the traffic waits for the watchdog to restart the server; if the server cannot be started at all, its devices go
direct. Saving restarts only a new or changed server, the watchdog only
the broken one.

### Devices and connections

A table under the status shows, per device, its name, local IP, MAC, open connections through the VPN and direct,
and VPN traffic; "Where" lists the addresses it reaches through the tunnel (top 15 by connections). The data comes
from the router's connection table (a connection goes through the VPN when its reply returns to the tunnel address),
so it shows addresses and ports, not domains.

### Custom entries

- **Custom domains** -- e.g. `example.com` (subdomains included)
- **Custom IPs** -- e.g. `8.8.8.8` or `1.1.1.0/24`

### DNS over HTTPS (DoH)

The **DoH** checkbox encrypts the DNS of the whole network, not only of the tunnel: dnsmasq keeps serving the
devices (and the domain routing), but its upstreams become local `https-dns-proxy` instances, one per DoH server
(primary and secondary). The package is installed from Entware the first time DoH is switched on.

- The switch is done by the `/jffs/scripts/dnsmasq.postconf` hook: it replaces `servers-file=` with the addon's file,
  so neither the ISP's DNS nor the firmware's DoT (stubby, `127.0.1.1`) is used, even if DoT is switched on in the GUI.
  Needs "Enable JFFS custom scripts and configs".
- DNS is switched only after the clock is synced (NTP): TLS cannot be verified before that.
- Every 2 minutes the addon sends a real DoH query to the servers (their names are resolved through the bootstrap DNS,
  not through dnsmasq itself). Two misses in a row: back to plain DNS for now; DoH comes back when they answer again.
- Devices that DNS Director or a router VPN client points at other DNS servers bypass dnsmasq and therefore DoH.

#### DoH only, no VPN

A VPN server is optional. With the private key, the peer public key and the server address empty, the settings are
saved without them, DoH (or DoT) covers the whole network and the tunnel is not started, neither at boot nor by hand.
"Apply to the network outside the VPN too" is then checked and greyed out. The save popup shows the result: DoH
active, waiting for the clock (NTP), servers not answering yet, or DoH failed (the save then ends with an error, and
saving again retries).

#### If DoH does not come up

The reason is in the save popup and in `/tmp/amneziawg/amneziawg.log`:

- `cannot install https-dns-proxy: ...` -- opkg could not install the package. The message carries opkg's error
  lines, the full output is in `/tmp/amneziawg/opkg.log` (for example a failed download from the Entware server, or
  no space left on the Entware partition). After a temporary failure, just save again.
- `dnsmasq did not take the encrypted DNS servers (...)` -- dnsmasq came back without the addon's servers. The
  reason is in brackets: custom scripts are off (Administration > System > "Enable JFFS custom scripts and
  configs"), the addon's line is missing in `/jffs/scripts/dnsmasq.postconf` (the addon adds it back itself), or that
  hook never reaches it, e.g. an earlier `exit`.

### Encrypted DNS scope and DoT

Protocol: **DoH** (through `https-dns-proxy`) or **DoT** (an own stubby on 127.0.0.1:5153, the firmware's or
Entware's; a server is `IP#name` or a name). Without "apply to the network outside the VPN" only the VPN part is
encrypted: domains of the VPN lists get the local proxy as their server, and "VPN (all)" devices a separate dnsmasq
on port 5355 on top of the proxies (their DNS queries are redirected there while the tunnel runs).

### DNS interception

While the tunnel runs (and always with encrypted DNS for the whole network), every device's plain DNS is redirected
to the router, DoT/DoQ and DNS over IPv6 are refused,
and the router answers NXDOMAIN for well-known DoH servers, Firefox's canary and iCloud Private Relay, so devices need
no DNS settings. The exception is a browser with "Secure DNS" manually set to an obscure server.

### Link check

"Connected" means a fresh handshake and data really passing (an HTTP request at the start and every 5 minutes, the
rx counter every minute). "Handshake OK, no traffic" usually means S3/S4 or H3/H4 differ from the server or the
server runs another AmneziaWG version; the version the config is written for is shown in the status.

### IPv6

The tunnel is IPv4-only. So that IPv6 does not bypass it, when IPv6 is enabled on the router the router refuses IPv6
connections wherever IPv4 would have gone into the tunnel ("VPN (all)" by default or by MAC, and addresses of GeoSite
domains for "VPN (geo)"). Clients fall back to IPv4 and go through the VPN.

## Building from source

Only Docker (with BuildKit) and GNU tar (`brew install gnu-tar` on macOS) are needed:

```shell
./build.sh
```

Builds `amneziawg-go` (aarch64, armv7, armv5) and a static `awg` (aarch64, arm, musl) in Docker, then packages
`output/amneziawg_<version>-1_<arch>.ipk` and `output/SHA256SUMS`. AmneziaWG versions are pinned in the `Dockerfile`
(tag + commit hash), the musl toolchains (github.com/cross-tools/musl-cross) are checked by SHA-256. No kernel or firmware sources are needed.

The package version is `AWG_VERSION` in `addon/amneziawg.sh`. Release: push tag `vX.Y.Z`; GitHub Actions builds the
packages and creates a draft release with `SHA256SUMS`.

### Tests

```shell
python3 tests/test_backend.py     # backend against a simulated iptables/ipset/ip/awg
python3 tests/test_installer.py   # installer against stubbed opkg/curl/nvram
python3 tests/check_page.py       # web page JavaScript syntax
node tests/page_logic.js          # page config import, save and settings migration
python3 tests/webui/server.py     # the page in a browser: http://127.0.0.1:8088/ (httpd + router simulator)
```

`tests/webui/server.py` serves the real page the way Merlin's httpd does, takes its forms (`start_apply.htm`,
`amng_custom`) and runs the real backend on the same router simulator the tests use, cron included. Scenarios are
switched with `POST /__sim/env` (e.g. `SIM_HS_AGE=500`: the server stopped answering).

CI runs them under `dash` and under `busybox sh` with busybox applets (as on the router), plus `shellcheck`.

## CLI usage

```shell
/jffs/addons/amneziawg/amneziawg.sh start      # start
/jffs/addons/amneziawg/amneziawg.sh stop       # stop
/jffs/addons/amneziawg/amneziawg.sh restart    # restart
/jffs/addons/amneziawg/amneziawg.sh status     # status (JSON)
/jffs/addons/amneziawg/amneziawg.sh update_geo # re-download the selected geo lists
/jffs/addons/amneziawg/amneziawg.sh update     # update to the latest release
awg show                                       # tunnel state
cat /tmp/amneziawg/amneziawg.log               # addon log
cat /tmp/amneziawg/opkg.log                    # opkg output of the https-dns-proxy / stubby install
```

## How to uninstall

```shell
curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh -s -- uninstall
```

Settings (`awg_*` keys in `custom_settings.txt`) are kept for a reinstall; add `--purge` to delete them too.

## Architecture

```
Internet <-- awg0 (tunnel) <-- mangle chain AWG (-i br+) <-- LAN devices
                                  |   exclusions: router, every connected subnet, multicast, DHCP/NTP, VPN server
                                  |   device rules (MAC/IP) -> RETURN
                                  |   default policy
                                  |
                         AWG_GEO: ipset awg_geo (GeoIP + custom IPs) / awg_dns (dnsmasq answers)
                                  |
                         fwmark 0x100/0x100 -> routing table 300 -> awg0
```

All rules live in the addon's own chains (`AWG`, `AWG_GEO`, `AWG_MSS`, `AWG_IN`, `AWG_FWD`, `AWG_NAT`, `AWG_DNS`, `AWG6`),
so stopping removes them completely. Nothing on the tunnel side can open a new connection to the router or into the LAN.

| Component | Role |
|-----------|------|
| **amneziawg-go** | Userspace WireGuard daemon with AmneziaWG extensions |
| **awg** | CLI tool for tunnel management |
| **amneziawg.sh** | Backend: lifecycle, firewall, routing, geo lists, DNS interception, watchdog |
| **amneziawg_page.asp** | Web UI addon page for Merlin |
| **install.sh** | Install, update and uninstall |

## FAQ

**Q: Telegram doesn't work through VPN?**

A: Add `telegram` to the GeoIP lists. Telegram connects by IP, not DNS -- domain lists alone won't work.

**Q: Sites don't open on iPhone with the VPN (geo) policy?**

A: iPhone uses encrypted DNS (DoH) which bypasses the router's dnsmasq. Set DNS manually: Settings > Wi-Fi > (i) > DNS > Manual > router IP only.

**Q: Status says "No connection to the server"?**

A: The interface is up but there has been no handshake for over 3 minutes. Check the endpoint, keys and obfuscation values (they must match the server) and the log. The watchdog keeps retrying.

**Q: How to add a custom service by IP?**

A: Add CIDR ranges in Custom IPs, e.g. `149.154.160.0/20,91.108.4.0/22` for Telegram.

## Credits

- [AmneziaWG](https://github.com/amnezia-vpn) -- protocol and implementations
- [itdoginfo/allow-domains](https://github.com/itdoginfo/allow-domains) -- domain and IP range lists per service
- [Asuswrt-Merlin](https://www.asuswrt-merlin.net/) -- router firmware
- [DanielLavrushin/asuswrt-merlin-xrayui](https://github.com/DanielLavrushin/asuswrt-merlin-xrayui) -- routing architecture reference

## Author

**Vadim Paramonov ([r0otx](https://github.com/r0otx))** -- original author and developer of this project.

This repository is a fork/continuation, maintained by [stxlvn](https://github.com/stxlvn) (AmneziaWG 3.0 support, geo list source switch, and other changes).

## Disclaimer

This project is a technical tool for network security and privacy. The author is not responsible for any use of this software that violates the laws of any jurisdiction. Users are solely responsible for compliance with applicable legislation.

## License

MIT License
