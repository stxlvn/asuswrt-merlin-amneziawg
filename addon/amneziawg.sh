#!/bin/sh
# =============================================================
# AmneziaWG addon backend for Asuswrt-Merlin
# Userspace amneziawg-go + awg, per-device policy routing, GeoIP/GeoSite.
#
# Runs under BusyBox ash: POSIX sh only (no arrays, no [[ ]], no bashisms).
# Every path below can be overridden from the environment; tests/ uses that
# to run this script against stubbed router commands.
# =============================================================

AWG_VERSION="2.1.3"
REPO="stxlvn/asuswrt-merlin-amneziawg"

: "${ADDON_DIR:=/jffs/addons/amneziawg}"
: "${AWG_DIR:=/opt/amneziawg}"
: "${SETTINGS:=/jffs/addons/custom_settings.txt}"
: "${WWW_DIR:=/www/user}"
: "${RUN_DIR:=/tmp/amneziawg}"
: "${JFFS_SCRIPTS:=/jffs/scripts}"
: "${DNSMASQ_INCLUDE:=/jffs/configs/dnsmasq.conf.add}"
: "${DNSMASQ_ACTIVE_CONF:=/tmp/etc/dnsmasq.conf}"
: "${HELPER_SH:=/usr/sbin/helper.sh}"
: "${MENU_TREE:=/www/require/modules/menuTree.js}"
: "${GEO_BASE_URL:=https://raw.githubusercontent.com/itdoginfo/allow-domains/main}"
: "${INSTALLER_URL:=https://raw.githubusercontent.com/$REPO/main/install.sh}"
: "${AWG_PATH_PREFIX:=/opt/bin:/opt/sbin}"
: "${SYS_ROOT:=}"                       # "" on the router; a fake root in tests/
: "${MENU_TREE_TMP:=$SYS_ROOT/tmp/menuTree.js}"
: "${VERIFY_TIMEOUT:=60}"                # seconds to wait for the first handshake
: "${OPT_DIR:=/opt}"                     # Entware root

# Entware binaries are not on PATH when called from httpd/cron/service-event.
export PATH="$AWG_PATH_PREFIX:$PATH"
# Byte semantics for awk/sort; also sidesteps busybox tr/locale surprises.
export LC_ALL=C

SELF="$ADDON_DIR/amneziawg.sh"
PAGE="$ADDON_DIR/amneziawg_page.asp"
IFACE="awg0"
CONF="$AWG_DIR/awg0.conf"
IFACE_ENV="$AWG_DIR/awg0.env"
AWG_GO="$AWG_DIR/amneziawg-go"
AWG_BIN="$AWG_DIR/awg"
GEO_DIR="$AWG_DIR/geo"
DNSMASQ_AWG_CONF="$AWG_DIR/dnsmasq_awg.conf"
STATUS_FILE="$WWW_DIR/awg_status.htm"
CONNS_FILE="$WWW_DIR/awg_conns.htm"      # per-device connection stats for the page
LOG_FILE="$RUN_DIR/amneziawg.log"
DAEMON_LOG="$RUN_DIR/daemon.log"
LOCK_DIR="$RUN_DIR/lock"
OP_FILE="$RUN_DIR/op"
WANTED_FLAG="$RUN_DIR/wanted"
COUNTS_FILE="$RUN_DIR/counts"
PRERESOLVE_LIST="$RUN_DIR/preresolve.txt"
RP_SAVE="$RUN_DIR/rp_filter_all"
DATA_FILE="$RUN_DIR/data"          # "<epoch> ok|fail": last verdict on data through the tunnel
RX_LAST="$RUN_DIR/rx_last"         # rx bytes at the last status refresh
: "${DATA_PROBE_URL:=http://1.1.1.1/cdn-cgi/trace}"   # any HTTP answer = data flows both ways
NO_AUTOSTART_FLAG="$SYS_ROOT/tmp/.awg_no_autostart"

RT_TABLE=300          # this tunnel's policy table: 300 + N (may point at the backup tunnel)
RT_OWN=400            # this tunnel's own table: 400 + N (always its own interface)
MARK="0x100"          # this tunnel's mark: (N + 1) << 8 for tunnel tN (tun_select)
MARK_MASK="0xf00"     # one mark value per tunnel, up to 15
PRIO_MARK=98
PRIO_SRC=100
MTU_DEFAULT=1280
PRERESOLVE_MAX=300

SET_GEO="awg_geo"     # GeoIP CIDRs + custom IPs, rebuilt on every apply
SET_DNS="awg_dns"     # IPv4 answers dnsmasq got for GeoSite/custom domains
SET_DNS6="awg_dns6"   # IPv6 answers for the same domains (IPv6 leak guard)
SET_DGEO="awg_dgeo"   # "always direct" addresses (lists, own entries)
SET_DDNS="awg_ddns"   # answers for "always direct" domains
SET_DDNS6="awg_ddns6"
SET_BGEO="awg_bgeo"   # blocked addresses (blocked domains get NXDOMAIN from dnsmasq)

DOH_IPS="8.8.8.8 8.8.4.4 1.1.1.1 1.0.0.1 9.9.9.9 149.112.112.112"
# Names of public DoH/DoT resolvers. While devices are redirected to the
# router's DNS they get NXDOMAIN for these, so browsers and phones fall back to
# the system DNS (which the router intercepts). The addon's own proxies find
# their servers through the bootstrap DNS, never through dnsmasq.
DOH_NAMES="dns.google dns.google.com cloudflare-dns.com one.one.one.one 1dot1dot1dot1.cloudflare-dns.com
dns.quad9.net dns9.quad9.net dns10.quad9.net dns11.quad9.net doh.opendns.com doh.familyshield.opendns.com
dns.adguard-dns.com dns.adguard.com unfiltered.adguard-dns.com family.adguard-dns.com dns.nextdns.io
doh.cleanbrowsing.org dns.mullvad.net doh.mullvad.net dns.controld.com freedns.controld.com doh.dns.sb
dns.alidns.com doh.pub dns.twnic.tw common.dot.dns.yandex.net dns.comss.one"

# DNS over HTTPS for the whole network (see the DoH section)
DOH_BIN="https-dns-proxy"
DOH_PORTS="5153 5154"                  # one local proxy per resolver URL
DOH_SERVERS="$RUN_DIR/doh.servers"     # dnsmasq servers-file while DoH is active
DOH_ACTIVE="$RUN_DIR/doh.active"       # dnsmasq should use the proxies (read by dnsmasq.postconf)
DOH_WANTED="$RUN_DIR/doh.wanted"       # generation id the respawn loops run under
DOH_STATE="$RUN_DIR/doh.state"         # off|install|time|starting|active|fallback|error
DOH_FAILS="$RUN_DIR/doh.fails"
DOH_CFG="$RUN_DIR/doh.cfg"             # settings the running proxies were started with
DOH_ENTWARE_INIT="$OPT_DIR/etc/init.d/S09https-dns-proxy"
DOH_VPN="$RUN_DIR/doh.vpn"             # encrypted DNS usable for the VPN part only (scope "VPN")
DOH_PROTO_FILE="$RUN_DIR/doh.proto"    # doh|dot the running proxies speak
STUBBY_CONF="$RUN_DIR/stubby.yml"
STUBBY_PID="$RUN_DIR/stubby.pid"
DOT_DEFAULT="1.1.1.1#cloudflare-dns.com"
# Second dnsmasq for "VPN (all)" devices while encrypted DNS is for the VPN
# only: dnsmasq cannot pick an upstream per client.
VPN_DNS_PORT=5355
VPN_DNS_CONF="$RUN_DIR/dnsmasq_vpn.conf"
VPN_DNS_PID="$RUN_DIR/dnsmasq_vpn.pid"
DNS_ENFORCE="$RUN_DIR/dns_enforce"     # 1 while the tunnel's routing needs every LAN DNS query
DOH_URL_DEFAULT="https://cloudflare-dns.com/dns-query"
DOH_BOOTSTRAP_DEFAULT="1.1.1.1,8.8.8.8,9.9.9.9"
# RFC 8484 section 4.1.1 example query (www.example.com A), for reachability checks
DOH_PROBE="AAABAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB"

# Names must match files that exist upstream in itdoginfo/allow-domains
# (see geosite_path). Mirrored as geoIpList/geoSiteList in the web page.
GEOIP_SERVICES="cloudflare cloudfront digitalocean discord google_meet hetzner meta ovh roblox telegram twitter"
GEOSITE_SERVICES="cloudflare cloudfront digitalocean discord google_ai google_meet google_play hdrezka hetzner meta ovh roblox telegram tiktok twitter youtube anime block geoblock hodca news porn ru_inside ru_outside ua_inside"

# =============================================================
# Tunnels: t0 is the main one (keys awg_*, awg0, table 300, mark 0x100, the
# paths of the single-tunnel versions); t1..t7 are extra servers (keys
# awg_tN_*, awgN, tables 300+N / 400+N, mark (N+1)<<8), listed in
# awg_tunnels="t1,t2" ("none" = no extra tunnels).
# =============================================================

TUN=t0
KP=awg_

tunnel_ids(){
    echo t0
    csv_words "$(setting awg_tunnels)" | tr ' ' '\n' | awk '/^t[1-7]$/ && !seen[$0]++'
}

# Point the per-tunnel globals at one tunnel.
tun_select(){ # tun_select <t0..t7>
    TUN=$1
    _tsn=${1#t}
    IFACE="awg$_tsn"
    CONF="$AWG_DIR/awg$_tsn.conf"
    IFACE_ENV="$AWG_DIR/awg$_tsn.env"
    RT_TABLE=$((300 + _tsn))
    RT_OWN=$((400 + _tsn))
    MARK=$(printf '0x%x' $(((_tsn + 1) * 256)))
    if [ "$_tsn" = 0 ]; then
        KP=awg_ _tsf=""
    else
        KP="awg_t${_tsn}_" _tsf="_t$_tsn"
    fi
    DATA_FILE="$RUN_DIR/data$_tsf"
    RX_LAST="$RUN_DIR/rx_last$_tsf"
    DAEMON_LOG="$RUN_DIR/daemon$_tsf.log"
    TSET_GEO="$SET_GEO$_tsf"
    TSET_DNS="$SET_DNS$_tsf"
    TSET_DNS6="$SET_DNS6$_tsf"
}

# A setting of the selected tunnel: tset privatekey = awg_privatekey (t0),
# awg_t2_privatekey (t2).
tset(){ setting "$KP$1"; }

tun_mark(){ printf '0x%x' $(((${1#t} + 1) * 256)); }   # tun_mark <id>
tun_up(){ ip link show "awg${1#t}" >/dev/null 2>&1; }   # tun_up <id>
# Extra tunnels configured? (single-tunnel setups keep the old behaviour)
have_extra_tunnels(){ [ "$(tunnel_ids | wc -l)" -gt 1 ]; }

# Tunnel for "VPN (all)" devices without their own choice.
default_tunnel(){
    _dtt=$(setting awg_default_tunnel)
    tunnel_ids | grep -qx "${_dtt:-t0}" && echo "${_dtt:-t0}" || echo t0
}

tun_name(){ # tun_name <id>
    if [ "$1" = t0 ]; then _tnm=$(setting awg_tunnel_name); else _tnm=$(setting "awg_$1_name"); fi
    echo "${_tnm:-$1}"
}

# =============================================================
# Logging
# =============================================================

log_msg(){
    logger -t amneziawg "$*" 2>/dev/null
    [ -d "$RUN_DIR" ] || mkdir -p "$RUN_DIR"
    printf '%s %s\n' "$(date '+%b %d %H:%M:%S')" "$*" >> "$LOG_FILE"
    [ -t 2 ] && printf '%s\n' "$*" >&2
    return 0
}

# Keep our own log small: it is read on every status refresh.
log_trim(){
    [ -f "$LOG_FILE" ] || return 0
    [ "$(wc -l < "$LOG_FILE")" -gt 400 ] || return 0
    tail -n 200 "$LOG_FILE" > "$LOG_FILE.tmp" && mv -f "$LOG_FILE.tmp" "$LOG_FILE"
}

# =============================================================
# Settings (Merlin custom_settings.txt, "key value" per line)
# =============================================================

# Read every awg_* key with ONE awk call into S_<key> shell variables,
# instead of one awk fork per key.
settings_load(){
    [ -n "$SETTINGS_LOADED" ] && return 0
    SETTINGS_LOADED=1
    [ -f "$SETTINGS" ] || return 0
    eval "$(awk 'BEGIN { q = sprintf("%c", 39); rep = q "\"" q "\"" q }
        $1 ~ /^awg_[A-Za-z0-9_]+$/ && !($1 in seen) {
            seen[$1] = 1
            v = $0; sub(/^[^ ]+ ?/, "", v); sub(/\r$/, "", v)
            gsub(q, rep, v)
            printf "S_%s=%s%s%s\n", $1, q, v, q
        }' "$SETTINGS")"
}

settings_reload(){
    for _v in $(set | sed -n 's/^\(S_awg_[A-Za-z0-9_]*\)=.*/\1/p'); do
        unset "$_v"
    done
    SETTINGS_LOADED=""
    settings_load
}

# setting <key>: print the value of awg_<key>-style key (empty if unset).
setting(){
    settings_load
    eval "printf '%s' \"\${S_$1:-}\""
}

# `nvram get` has no timeout of its own and has been seen to hang forever
# (the "envrams wedge"); never call it unguarded on a path that repeats.
nvram_get_safe(){
    mypid
    _nv_tmp="$RUN_DIR/.nvram.$MYPID.$1"
    [ -d "$RUN_DIR" ] || mkdir -p "$RUN_DIR"
    nvram get "$1" > "$_nv_tmp" 2>/dev/null &
    _nv_pid=$! _nv_wait=0
    while kill -0 "$_nv_pid" 2>/dev/null; do
        _nv_wait=$((_nv_wait + 1))
        if [ "$_nv_wait" -ge 5 ]; then
            kill -9 "$_nv_pid" 2>/dev/null
            rm -f "$_nv_tmp"
            return 1
        fi
        sleep 1
    done
    cat "$_nv_tmp" 2>/dev/null
    rm -f "$_nv_tmp"
}

# =============================================================
# Small helpers
# =============================================================

file_hash(){ md5sum "$1" 2>/dev/null | cut -d' ' -f1; }

# Merlin's ash has no working `command -v`: find programs by scanning PATH.
have(){
    _hv_ifs=$IFS
    IFS=:
    for _hv_d in $PATH; do
        if [ -n "$_hv_d" ] && [ -f "$_hv_d/$1" ] && [ -x "$_hv_d/$1" ]; then
            IFS=$_hv_ifs
            return 0
        fi
    done
    IFS=$_hv_ifs
    return 1
}

iface_exists(){ ip link show "$IFACE" >/dev/null 2>&1; }

iface_addr4(){
    ip -4 addr show "$IFACE" 2>/dev/null | awk '/inet /{ sub(/\/.*/, "", $2); print $2; exit }'
}

# "a, b,c" -> "a b c" with blanks and CRs removed
csv_words(){ printf '%s' "$1" | tr ',;\r\n' '    '; }

# Lowercased service name, or nothing if it has characters we never expect
# (keeps names out of paths/URLs unless they are plain [a-z0-9_-]).
svc_name(){
    printf '%s' "$1" | awk '{ s = tolower($0); gsub(/[ \t\r]/, "", s); if (s ~ /^[a-z0-9_-]+$/) print s }'
}

is_uint(){
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 10 ] && [ "$1" -le "${2:-4294967295}" ] 2>/dev/null
}

# N or N-M with N <= M <= max
is_range(){
    case "$1" in
        *-*) _ra=${1%%-*}; _rb=${1#*-} ;;
        *)   _ra=$1; _rb=$1 ;;
    esac
    is_uint "$_ra" "${2:-4294967295}" && is_uint "$_rb" "${2:-4294967295}" && [ "$_ra" -le "$_rb" ]
}

is_wgkey(){ printf '%s' "$1" | grep -qE '^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$'; }

is_ipv4(){
    case "$1" in ''|*[!0-9.]*|.*|*.|*..*) return 1 ;; esac
    _ip_old_ifs=$IFS; IFS=.
    # shellcheck disable=SC2086
    set -- $1
    IFS=$_ip_old_ifs
    [ $# -eq 4 ] || return 1
    for _o in "$@"; do is_uint "$_o" 255 || return 1; done
}

is_cidr4(){
    case "$1" in
        */*) is_ipv4 "${1%/*}" && is_uint "${1#*/}" 32 ;;
        *) is_ipv4 "$1" ;;
    esac
}

is_mac(){ printf '%s' "$1" | grep -qiE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$'; }

# on/off for awg's boolean keys (accepts the spellings config exports use)
norm_bool(){
    case "$1" in
        1|[Oo][Nn]|[Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]) echo on ;;
        0|[Oo][Ff][Ff]|[Ff][Aa][Ll][Ss][Ee]|[Nn][Oo]) echo off ;;
        *) return 1 ;;
    esac
}

endpoint_host(){
    case "$1" in
        \[*\]:*) _eh=${1#\[}; printf '%s' "${_eh%%\]*}" ;;
        *) printf '%s' "${1%:*}" ;;
    esac
}

# Standard base64 decoder in awk: no dependency on coreutils-base64,
# openssl or a busybox base64 applet (none of them is guaranteed on Merlin).
b64_decode(){
    awk 'BEGIN {
            a = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
            for (i = 0; i < 64; i++) val[substr(a, i + 1, 1)] = i
            p[0] = 1; for (i = 1; i <= 8; i++) p[i] = p[i - 1] * 2
        }
        { s = s $0 }
        END {
            n = length(s); buf = 0; bits = 0
            for (i = 1; i <= n; i++) {
                ch = substr(s, i, 1)
                if (!(ch in val)) continue
                buf = buf * 64 + val[ch]; bits += 6
                if (bits >= 8) {
                    bits -= 8
                    c = int(buf / p[bits]); buf -= c * p[bits]
                    printf "%c", c
                }
            }
        }'
}

wait_for(){ # wait_for <seconds> <command...>
    _wf_max=$1; shift
    _wf_i=0
    while [ "$_wf_i" -lt "$_wf_max" ]; do
        "$@" && return 0
        sleep 1
        _wf_i=$((_wf_i + 1))
    done
    "$@"
}

br0_has_ip(){ ip -4 addr show br0 2>/dev/null | grep -q "inet "; }
has_default_route(){ ip -4 route show default 2>/dev/null | grep -q .; }
dns_ready(){ nslookup localhost 127.0.0.1 >/dev/null 2>&1; }

# =============================================================
# Lock (one global lock for everything that touches the tunnel/firewall)
# =============================================================

LOCK_DEPTH=0

# $$ is the PARENT's pid inside a ( ... ) & subshell; read our own from
# /proc (the redirection is done by this shell itself, no fork).
mypid(){ read -r MYPID _mp_rest < /proc/self/stat 2>/dev/null || MYPID=$$; }

lock_busy(){
    [ -d "$LOCK_DIR" ] || return 1
    _lp=$(cat "$LOCK_DIR/pid" 2>/dev/null)
    [ -n "$_lp" ] && kill -0 "$_lp" 2>/dev/null
}

lock_acquire(){
    if [ "$LOCK_DEPTH" -gt 0 ]; then
        LOCK_DEPTH=$((LOCK_DEPTH + 1))
        return 0
    fi
    [ -d "$RUN_DIR" ] || mkdir -p "$RUN_DIR"
    _lt=0
    while ! mkdir "$LOCK_DIR" 2>/dev/null; do
        if ! lock_busy; then
            # Holder is dead, or it has just created the dir and not yet
            # written its pid: give it one second before calling it stale.
            if [ -f "$LOCK_DIR/pid" ] || [ "$_lt" -ge 1 ]; then
                rm -rf "$LOCK_DIR"
                continue
            fi
        fi
        _lt=$((_lt + 1))
        if [ "$_lt" -ge 60 ]; then
            log_msg "ERROR: another AmneziaWG operation is still running"
            return 1
        fi
        sleep 1
    done
    mypid
    echo "$MYPID" > "$LOCK_DIR/pid"
    LOCK_DEPTH=1
}

lock_release(){
    [ "$LOCK_DEPTH" -gt 1 ] && { LOCK_DEPTH=$((LOCK_DEPTH - 1)); return 0; }
    [ "$LOCK_DEPTH" -eq 1 ] && rm -rf "$LOCK_DIR"
    LOCK_DEPTH=0
}

on_exit(){
    [ "$LOCK_DEPTH" -gt 0 ] && rm -rf "$LOCK_DIR"
    [ -n "$GEO_LOCK_OWNED" ] && rm -f "$RUN_DIR/geo.lock"
}

# =============================================================
# Operation tracking for the web UI
# The page sends "awg<action>_<token>" and polls the status file until
# op.id == token and op.state != running. Matching log text (what older
# versions did) also matched lines left over from the previous run.
# =============================================================

OP_ID=""
OP_NAME=""

op_begin(){
    OP_ID=$(printf '%s' "$1" | tr -cd 'A-Za-z0-9')
    OP_NAME=$2
    [ -n "$OP_ID" ] || return 0
    printf '%s|%s|running|\n' "$OP_ID" "$OP_NAME" > "$OP_FILE"
    status_write
}

op_end(){ # op_end <rc> [message]
    [ -n "$OP_ID" ] || return 0
    _st="done"
    [ "$1" -eq 0 ] || _st="error"
    printf '%s|%s|%s|%s\n' "$OP_ID" "$OP_NAME" "$_st" "$(printf '%s' "$2" | tr '|\n' '/ ')" > "$OP_FILE"
    status_write
}

# =============================================================
# Config generation
# =============================================================

# I1-I5 are stored base64-encoded (one key per field, so each value stays
# under Merlin's per-value limit); <2.0.0 stored all five in awg_initdata.
initdata_field(){ # initdata_field <n>
    _b=$(tset "i$1_b64")
    if [ -n "$_b" ]; then
        printf '%s' "$_b" | b64_decode | tr -d '\r\n'
        return 0
    fi
    # The legacy blob only counts while no per-field key is set at all;
    # otherwise an I field cleared in the UI would come back from it.
    [ -n "$(tset i1_b64)$(tset i2_b64)$(tset i3_b64)$(tset i4_b64)$(tset i5_b64)" ] && return 0
    _legacy=$(tset initdata)
    [ -n "$_legacy" ] || return 0
    printf '%s' "$_legacy" | b64_decode | awk -v k="I$1" '
        { line = $0; sub(/\r$/, "", line) }
        line ~ "^" k "[ \t]*=" { sub(/^[^=]*=[ \t]*/, "", line); print line; exit }'
}

# Writes $CONF and $IFACE_ENV from settings. Sets CONFIG_CHANGED=1 when
# either differs from what was there before. Returns 1 on invalid settings.
CONFIG_CHANGED=0
gen_config(){
    CONFIG_CHANGED=0
    _v_jmin="" _v_jmax=""
    mkdir -p "$AWG_DIR"

    _privkey=$(tset privatekey)
    _pubkey=$(tset peer_pubkey)
    _psk=$(tset peer_psk)
    _endpoint=$(tset peer_endpoint)
    _allowed=$(tset peer_allowedips)
    _keepalive=$(tset peer_keepalive)
    _listen=$(tset listenport)
    _hpk=$(tset header_protection_key)
    _address=$(tset address)
    _mtu=$(tset mtu)

    if [ -z "$_privkey" ] || [ -z "$_pubkey" ] || [ -z "$_endpoint" ]; then
        log_msg "ERROR: private key, peer public key and endpoint are required"
        return 1
    fi
    is_wgkey "$_privkey" || { log_msg "ERROR: invalid private key"; return 1; }
    is_wgkey "$_pubkey" || { log_msg "ERROR: invalid peer public key"; return 1; }
    [ -z "$_psk" ] || is_wgkey "$_psk" || { log_msg "ERROR: invalid preshared key"; return 1; }
    [ -z "$_hpk" ] || is_wgkey "$_hpk" || { log_msg "ERROR: invalid HeaderProtectionKey"; return 1; }

    _ep_host=$(endpoint_host "$_endpoint")
    _ep_port=${_endpoint##*:}
    if [ -z "$_ep_host" ] || ! is_uint "$_ep_port" 65535 || [ "$_ep_port" -lt 1 ] ||
        printf '%s' "$_ep_host" | grep -q '[^A-Za-z0-9.:_-]'; then
        log_msg "ERROR: invalid endpoint '$_endpoint' (expected host:port)"
        return 1
    fi
    if [ -n "$_listen" ] && { ! is_uint "$_listen" 65535 || [ "$_listen" -lt 1 ]; }; then
        log_msg "ERROR: invalid listen port: $_listen"
        return 1
    fi
    # awg 3.x: seconds or a "lo-hi" range (uint16); "off" is no longer
    # accepted by awg, so treat it as "no keepalive" and leave the line out.
    _keepalive=$(printf '%s' "$_keepalive" | tr -d ' \r')
    case "$_keepalive" in [Oo][Ff][Ff]) _keepalive="" ;; esac
    [ -z "$_keepalive" ] || is_range "$_keepalive" 65535 || { log_msg "ERROR: invalid PersistentKeepalive: $_keepalive (seconds or min-max)"; return 1; }
    if [ -n "$_mtu" ] && { ! is_uint "$_mtu" 9000 || [ "$_mtu" -lt 576 ]; }; then
        log_msg "ERROR: invalid MTU: $_mtu (576-9000)"
        return 1
    fi

    _allowed_out=""
    for _a in $(csv_words "${_allowed:-0.0.0.0/0}"); do
        if printf '%s' "$_a" | grep -q '[^0-9A-Fa-f:./]'; then
            log_msg "ERROR: invalid AllowedIPs entry: $_a"
            return 1
        fi
        _allowed_out="${_allowed_out:+$_allowed_out, }$_a"
    done

    # Interface obfuscation fields: setting key, awg key, max value, kind
    _iface_lines=""
    for _spec in jc:Jc:65535:u jmin:Jmin:65535:u jmax:Jmax:65535:u \
        s1:S1:65535:u s2:S2:65535:u s3:S3:65535:u s4:S4:65535:u \
        h1:H1:4294967295:r h2:H2:4294967295:r h3:H3:4294967295:r h4:H4:4294967295:r \
        content_padding:ContentPaddingAddition:65535:r rekey_after:RekeyAfterTime:65535:r \
        rekey_timeout:RekeyTimeout:65535:r reject_after:RejectAfterTime:65535:r \
        keepalive_timeout:KeepaliveTimeout:65535:r max_handshake_attempts:MaxHandshakeAttempts:65535:r \
        random_trailers:RandomTrailers:0:b disable_cookies:DisableCookies:0:b; do
        _key=${_spec%%:*}; _rest=${_spec#*:}
        _name=${_rest%%:*}; _rest=${_rest#*:}
        _max=${_rest%%:*}; _kind=${_rest#*:}
        _val=$(tset "$_key" | tr -d ' \r')
        [ -n "$_val" ] || continue
        case "$_kind" in
            u) is_uint "$_val" "$_max" || { log_msg "ERROR: invalid $_name: $_val"; return 1; } ;;
            r) is_range "$_val" "$_max" || { log_msg "ERROR: invalid $_name: $_val"; return 1; } ;;
            b) _val=$(norm_bool "$_val") || { log_msg "ERROR: invalid $_name (use on/off)"; return 1; } ;;
        esac
        # HeaderProtectionKey needs every S1-S4 padding to be >= 12 bytes;
        # some providers ship 2.0-style S values together with a 3.0 key.
        case "$_name" in
            S1|S2|S3|S4)
                if [ -n "$_hpk" ] && [ "$_val" -lt 12 ]; then
                    log_msg "WARNING: $_name=$_val too small for HeaderProtectionKey, clamped to 12"
                    _val=12
                fi ;;
        esac
        eval "_v_$_key=\$_val"
        _iface_lines="$_iface_lines$_name = $_val
"
    done
    # amneziawg-go v3.1.20261116+ rejects Jmin > Jmax outright
    if [ -n "$_v_jmin" ] && [ -n "$_v_jmax" ] && [ "$_v_jmin" -gt "$_v_jmax" ]; then
        log_msg "ERROR: Jmin ($_v_jmin) must not be greater than Jmax ($_v_jmax)"
        return 1
    fi

    _addr_ok=""
    for _a in $(csv_words "$_address"); do
        if is_cidr4 "$_a"; then
            _addr_ok="${_addr_ok:+$_addr_ok }$_a"
        else
            log_msg "Address $_a skipped (only IPv4 tunnel addresses are used)"
        fi
    done

    {
        echo "[Interface]"
        echo "PrivateKey = $_privkey"
        [ -n "$_listen" ] && echo "ListenPort = $_listen"
        printf '%s' "$_iface_lines"
        for _n in 1 2 3 4 5; do
            _iv=$(initdata_field "$_n")
            [ -n "$_iv" ] && echo "I$_n = $_iv"
        done
        [ -n "$_hpk" ] && echo "HeaderProtectionKey = $_hpk"
        echo ""
        echo "[Peer]"
        echo "PublicKey = $_pubkey"
        [ -n "$_psk" ] && echo "PresharedKey = $_psk"
        echo "Endpoint = $_endpoint"
        echo "AllowedIPs = $_allowed_out"
        [ -n "$_keepalive" ] && [ "$_keepalive" != 0 ] && echo "PersistentKeepalive = $_keepalive"
    } > "$CONF.new"
    chmod 600 "$CONF.new"
    printf 'ADDRESS="%s"\nMTU="%s"\n' "$_addr_ok" "${_mtu:-$MTU_DEFAULT}" > "$IFACE_ENV.new"

    for _f in "$CONF" "$IFACE_ENV"; do
        if [ ! -f "$_f" ] || [ "$(file_hash "$_f")" != "$(file_hash "$_f.new")" ]; then
            CONFIG_CHANGED=1
        fi
        mv -f "$_f.new" "$_f"
    done
    rm -f "$AWG_DIR/awg0.addr" "$AWG_DIR/awg0.dns"   # pre-2.0.0 leftovers
    log_msg "Config saved"
    return 0
}

# =============================================================
# GeoIP / GeoSite lists (github.com/itdoginfo/allow-domains)
# =============================================================

geosite_path(){
    case "$1" in
        anime|block|geoblock|hodca|news|porn) echo "Categories/$1.lst" ;;
        ru_inside)  echo "Russia/inside-raw.lst" ;;
        ru_outside) echo "Russia/outside-raw.lst" ;;
        ua_inside)  echo "Ukraine/inside-raw.lst" ;;
        *) echo "Services/$1.lst" ;;
    esac
}

in_list(){ case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

geoip_file(){ echo "$GEO_DIR/geoip/$1.cidr"; }
geosite_file(){ echo "$GEO_DIR/services/$1.txt"; }

selected_services(){ # selected_services <setting key>
    for _s in $(csv_words "$(setting "$1")"); do
        svc_name "$_s"
    done | awk 'NF && !seen[$0]++'
}

# -------------------------------------------------------------
# List modes (the idea of podkop's sections, without a proxy engine):
#   vpn    -> tunnelled for "VPN (geo)" devices (and the vpn_geo default)
#   direct -> never tunnelled: exceptions, also for "VPN (all)" devices
#   block  -> refused: domains get NXDOMAIN, addresses are rejected
# Precedence block > direct > vpn. Every mode takes allow-domains services
# (GeoSite + GeoIP), own domains and addresses, list URLs and router files.
# -------------------------------------------------------------
MODES="vpn direct block"

mode_key(){ # mode_key <mode> <geoip|geosite|domains|ips|urls|files>
    case "$1:$2" in
        vpn:geoip)   echo awg_geoip_services ;;
        vpn:geosite) echo awg_geosite_services ;;
        vpn:domains) echo awg_geo_custom_domains ;;
        vpn:ips)     echo awg_geo_custom_ips ;;
        vpn:*)       echo "awg_geo_$2" ;;
        *)           echo "awg_$1_$2" ;;
    esac
}

# Sections: the three built-in ones (ids vpn/direct/block, the keys above)
# plus the user's own (awg_sections="c1,c2,...", each with awg_sec_<id>_name,
# awg_sec_<id>_mode and the same six fields). A mode's sources are the union
# of all its sections.
user_sections(){ csv_words "$(setting awg_sections)" | tr ' ' '\n' | awk '/^c[0-9]+$/ && !seen[$0]++'; }

section_mode(){ # section_mode <id>
    case "$1" in
        vpn|direct|block) echo "$1" ;;
        *)
            _sm=$(setting "awg_sec_$1_mode")
            case "$_sm" in vpn|direct|block) echo "$_sm" ;; *) echo vpn ;; esac ;;
    esac
}

section_key(){ # section_key <id> <field>
    case "$1" in
        vpn|direct|block) mode_key "$1" "$2" ;;
        *) echo "awg_sec_$1_$2" ;;
    esac
}

# The tunnel a VPN section sends its lists into (t0 when unset or unknown).
section_tunnel(){ # section_tunnel <id>
    if [ "$1" = vpn ]; then _stt=$(setting awg_geo_tunnel); else _stt=$(setting "awg_sec_$1_tunnel"); fi
    tunnel_ids | grep -qx "${_stt:-t0}" && echo "${_stt:-t0}" || echo t0
}

# mode_sections <mode> [tunnel]: the built-in section and the user's of that
# mode; for "vpn" with a tunnel only the sections that use that tunnel.
mode_sections(){
    for _sec in "$1" $(user_sections); do
        [ "$(section_mode "$_sec")" = "$1" ] || continue
        [ "$1" = vpn ] && [ -n "$2" ] && [ "$(section_tunnel "$_sec")" != "$2" ] && continue
        echo "$_sec"
    done
}

# Selected allow-domains services of every section of a mode.
mode_services(){ # mode_services <mode> <geoip|geosite> [tunnel]
    for _sec in $(mode_sections "$1" "$3"); do
        selected_services "$(section_key "$_sec" "$2")"
    done | awk '!seen[$0]++'
}

# Raw entries of a field over every section of a mode, one per line.
mode_values(){ # mode_values <mode> <domains|ips|urls|files> [tunnel]
    for _sec in $(mode_sections "$1" "$3"); do
        csv_words "$(setting "$(section_key "$_sec" "$2")")" | tr ' ' '\n'
    done | awk 'NF && !seen[$0]++'
}

mode_has_lists(){ # mode_has_lists <mode> [tunnel]
    for _sec in $(mode_sections "$1" "$2"); do
        for _mf in geoip geosite domains ips urls files; do
            [ -n "$(setting "$(section_key "$_sec" "$_mf")" | tr -d ' ,;\r')" ] && return 0
        done
    done
    return 1
}

mode_urls(){ mode_values "$1" urls "$2" | awk '/^https?:\/\/[^ ]+$/'; }
mode_files(){ mode_values "$1" files "$2" | awk '/^\//'; }

url_id(){ printf '%s' "$1" | md5sum | cut -d' ' -f1; }
remote_base(){ echo "$GEO_DIR/remote/$(url_id "$1")"; }

# Binary rule sets cannot be read on the router: sing-box .srs (starts with
# "SRS"), mihomo .mrs, v2ray geosite.dat / geoip.dat (protobuf). All carry
# NUL bytes, text lists never do.
list_is_binary(){ # list_is_binary <file>
    [ "$(head -c 3 "$1" 2>/dev/null)" = SRS ] && return 0
    _lbt=$(tr -d '\000' < "$1" | wc -c)
    _lba=$(wc -c < "$1")
    [ $((_lbt)) -ne $((_lba)) ]
}

# A text list -> one entry per line. Understood:
#  - one domain / IPv4 / CIDR per line, comments with # or //
#  - hosts files ("0.0.0.0 example.com")
#  - dnsmasq lines (server=/a/b/..., ipset=/a/..., address=/a/...)
#  - v2fly rules: domain:, full: (keyword:, regexp:, include: are skipped)
#  - Clash: DOMAIN / DOMAIN-SUFFIX / IP-CIDR lines, YAML "payload:" items,
#    "+." and "*." wildcards (DOMAIN-KEYWORD and the like are skipped)
#  - AdGuard / Adblock: ||example.com^ (comments ! and exceptions @@ skipped)
#  - sing-box rule sets in source (JSON) format: domain, domain_suffix, ip_cidr
# Keyword and regex rules cannot be expressed as dnsmasq ipset rules.
list_plain(){ # list_plain <file>
    if [ "$(tr -d ' \t\r\n' < "$1" | head -c 1)" = "{" ]; then
        # JSON: every string, remembering the key it belongs to
        awk 'BEGIN { RS = "\"" }
            NR % 2 == 0 { tok = $0; next }
            NR > 1 {
                if ($0 ~ /^[ \t\r\n]*:/) key = tok
                else if (key == "domain" || key == "domain_suffix" || key == "ip_cidr") print tok
            }' "$1"
        return 0
    fi
    awk -v q="'" '
        { sub(/\r$/, ""); sub(/^[ \t]+/, "") }
        /^(!|@@|\[|\/\/)/ { next }
        { sub(/[ \t]*#.*$/, ""); sub(/[ \t]+$/, "") }
        $0 == "" { next }
        /^- / { sub(/^- +/, ""); gsub("^[\"" q "]|[\"" q "]$", "") }
        /^(server|ipset|nftset|address|local)=\// { n = split($0, a, "/"); for (i = 2; i < n; i++) if (a[i] != "") print a[i]; next }
        /^(0\.0\.0\.0|127\.0\.0\.1)[ \t]+/ { print $2; next }
        /^\|\|/ { sub(/^\|\|/, ""); sub(/[\^$\/|].*$/, ""); print; next }
        /^(keyword|regexp|include):/ { next }
        /^(domain|full):/ { sub(/^[a-z]+:/, ""); print $1; next }
        /^[A-Z][A-Z0-9-]*,/ { n = split($0, a, ","); if (a[1] == "DOMAIN" || a[1] == "DOMAIN-SUFFIX" || a[1] == "IP-CIDR") print a[2]; next }
        { sub(/^[+*]\./, ""); print $1 }' "$1"
}

LIST_BINARY_MSG="is a binary rule set (sing-box .srs, mihomo .mrs or v2ray .dat): these cannot be read on the router, use a text list or a sing-box source .json"

# <base>.dom and <base>.cidr from a list file; 1 if it had no usable entry,
# 2 if it is a binary rule set.
list_split(){ # list_split <file> <base>
    list_is_binary "$1" && return 2
    list_plain "$1" > "$2.plain"
    filter_cidrs "$2.plain" > "$2.cidr.tmp"
    filter_domains "$2.plain" > "$2.dom.tmp"
    rm -f "$2.plain"
    if [ ! -s "$2.cidr.tmp" ] && [ ! -s "$2.dom.tmp" ]; then
        rm -f "$2.cidr.tmp" "$2.dom.tmp"
        return 1
    fi
    mv -f "$2.cidr.tmp" "$2.cidr"
    mv -f "$2.dom.tmp" "$2.dom"
}

remote_download_one(){ # remote_download_one <url>
    _rb=$(remote_base "$1")
    mkdir -p "${_rb%/*}"
    fetch "$1" "$_rb.dl" || return 1
    list_split "$_rb.dl" "$_rb"
    case $? in
        0) ;;
        2) rm -f "$_rb.dl"; log_msg "ERROR: list $1 $LIST_BINARY_MSG"; return 1 ;;
        *) rm -f "$_rb.dl"; log_msg "WARNING: list $1 downloaded but contained no domains or IPv4 addresses"; return 1 ;;
    esac
    rm -f "$_rb.dl"
    echo "$1" > "$_rb.url"
}

# Router files are read on every apply (no download, no schedule).
local_base(){ # local_base <path>: prints the prepared base, 1 if unreadable
    [ -r "$1" ] || { log_msg "WARNING: list file $1 not found"; return 1; }
    mkdir -p "$RUN_DIR/local"
    _lb="$RUN_DIR/local/$(url_id "$1")"
    list_split "$1" "$_lb"
    case $? in
        0) ;;
        2) log_msg "ERROR: list file $1 $LIST_BINARY_MSG"; : > "$_lb.dom"; : > "$_lb.cidr" ;;
        *) : > "$_lb.dom" ;;
    esac
    [ -f "$_lb.cidr" ] || : > "$_lb.cidr"
    echo "$_lb"
}

# Address sources of a mode (of one tunnel for "vpn"), one file per line.
mode_net_files(){ # mode_net_files <mode> [tunnel]
    for _s in $(mode_services "$1" geoip "$2"); do
        _f=$(geoip_file "$_s")
        if [ -s "$_f" ]; then echo "$_f"; else log_msg "WARNING: GeoIP list '$_s' is not downloaded yet"; fi
    done
    for _u in $(mode_urls "$1" "$2"); do
        _rb=$(remote_base "$_u")
        [ -s "$_rb.cidr" ] && echo "$_rb.cidr"
    done
    for _p in $(mode_files "$1" "$2"); do
        _lb=$(local_base "$_p") && [ -s "$_lb.cidr" ] && echo "$_lb.cidr"
    done
    mode_values "$1" ips "$2" > "$RUN_DIR/$1${2:+_$2}_ips"
    echo "$RUN_DIR/$1${2:+_$2}_ips"
}

# Domain sources of a mode, one file per line (own domains first).
mode_dom_files(){ # mode_dom_files <mode> [tunnel]
    mode_values "$1" domains "$2" > "$RUN_DIR/$1${2:+_$2}_domains"
    echo "$RUN_DIR/$1${2:+_$2}_domains"
    for _s in $(mode_services "$1" geosite "$2"); do
        _f=$(geosite_file "$_s")
        if [ -s "$_f" ]; then echo "$_f"; else log_msg "WARNING: GeoSite list '$_s' is not downloaded yet"; fi
    done
    for _u in $(mode_urls "$1" "$2"); do
        _rb=$(remote_base "$_u")
        [ -s "$_rb.dom" ] && echo "$_rb.dom"
    done
    for _p in $(mode_files "$1" "$2"); do
        _lb=$(local_base "$_p") && [ -s "$_lb.dom" ] && echo "$_lb.dom"
    done
}

# fetch <url> <out>: three direct attempts, then one through the tunnel (the
# ISP may throttle raw.githubusercontent.com itself). A fresh curl process
# per attempt matters more than the wait: failures here were anycast edges
# with a stale cache, and every new connection rolls a new edge.
fetch(){
    _f_url=$1 _f_out=$2 _f_try=0 _f_code=""
    # "download lists through the VPN": the tunnel first, direct as fallback
    if [ "$(setting awg_lists_via_vpn)" = 1 ] && iface_exists; then
        _f_code=$(curl -sL -o "$_f_out" -w '%{http_code}' -A "amneziawg-merlin/$AWG_VERSION" \
            --interface "$IFACE" --connect-timeout 10 --max-time 60 "$_f_url" 2>/dev/null)
        [ "$_f_code" = 200 ] && [ -s "$_f_out" ] && return 0
    fi
    while [ "$_f_try" -lt 3 ]; do
        _f_try=$((_f_try + 1))
        _f_code=$(curl -sL -o "$_f_out" -w '%{http_code}' -A "amneziawg-merlin/$AWG_VERSION" \
            --connect-timeout 10 --max-time 60 "$_f_url" 2>/dev/null)
        [ "$_f_code" = 200 ] && [ -s "$_f_out" ] && return 0
        [ "$_f_try" -lt 3 ] && sleep 2
    done
    if iface_exists; then
        _f_code=$(curl -sL -o "$_f_out" -w '%{http_code}' -A "amneziawg-merlin/$AWG_VERSION" \
            --interface "$IFACE" --connect-timeout 10 --max-time 60 "$_f_url" 2>/dev/null)
        if [ "$_f_code" = 200 ] && [ -s "$_f_out" ]; then
            log_msg "Downloaded through the tunnel (direct failed): $_f_url"
            return 0
        fi
    fi
    rm -f "$_f_out"
    log_msg "Download failed (http ${_f_code:-none}): $_f_url"
    return 1
}

# Keep only valid IPv4 CIDRs (an HTML block page with HTTP 200 must not
# poison the ipset).
filter_cidrs(){
    awk '{ gsub(/[ \t\r]/, "") }
        /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/ {
            n = split($0, o, /[.\/]/); ok = 1
            for (i = 1; i <= 4; i++) if (o[i] + 0 > 255) ok = 0
            if (n == 5 && o[5] + 0 > 32) ok = 0
            if (ok) print
        }' "$@"
}

# Keep only plausible domain names (v2fly-style ":@attr" suffixes stripped).
filter_domains(){
    awk '{ d = tolower($0); gsub(/[ \t\r]/, "", d); sub(/:@.*$/, "", d); sub(/^\.+/, "", d) }
        d != "" && d !~ /^#/ && d ~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/ && d !~ /^[0-9.]+$/ { print d }' "$@"
}

geo_download_one(){ # geo_download_one geoip|geosite <svc>
    if [ "$1" = geoip ]; then
        _url="$GEO_BASE_URL/Subnets/IPv4/$2.lst"
        _dst=$(geoip_file "$2")
    else
        _url="$GEO_BASE_URL/$(geosite_path "$2")"
        _dst=$(geosite_file "$2")
    fi
    mkdir -p "${_dst%/*}"
    fetch "$_url" "$_dst.dl" || return 1
    if [ "$1" = geoip ]; then filter_cidrs "$_dst.dl" > "$_dst.tmp"; else filter_domains "$_dst.dl" > "$_dst.tmp"; fi
    rm -f "$_dst.dl"
    if [ ! -s "$_dst.tmp" ]; then
        rm -f "$_dst.tmp"
        log_msg "WARNING: $1 list '$2' downloaded but contained no usable entries"
        return 1
    fi
    mv -f "$_dst.tmp" "$_dst"
}

# geo_update all|missing: download the lists that are currently selected
# (all of them, or only those not cached yet). Older versions downloaded the
# whole catalogue (36 files, 2-3 minutes) whatever was selected.
geo_update(){
    _mode=${1:-all}
    if [ -f "$RUN_DIR/geo.lock" ] && kill -0 "$(cat "$RUN_DIR/geo.lock" 2>/dev/null)" 2>/dev/null; then
        log_msg "Geo update already running, skipped"
        return 0
    fi
    mypid
    echo "$MYPID" > "$RUN_DIR/geo.lock"
    GEO_LOCK_OWNED=1

    _jobs=""
    for _md in $MODES; do
        for _s in $(mode_services "$_md" geoip); do
            in_list "geoip:$_s" "$_jobs" && continue
            [ "$_mode" = missing ] && [ -s "$(geoip_file "$_s")" ] && continue
            in_list "$_s" "$GEOIP_SERVICES" ||
                log_msg "Geo: '$_s' is not in the built-in GeoIP list, trying anyway (typo?)"
            _jobs="$_jobs geoip:$_s"
        done
        for _s in $(mode_services "$_md" geosite); do
            in_list "geosite:$_s" "$_jobs" && continue
            [ "$_mode" = missing ] && [ -s "$(geosite_file "$_s")" ] && continue
            in_list "$_s" "$GEOSITE_SERVICES" ||
                log_msg "Geo: '$_s' is not in the built-in GeoSite list, trying anyway (typo?)"
            _jobs="$_jobs geosite:$_s"
        done
        for _u in $(mode_urls "$_md"); do
            in_list "url:$_u" "$_jobs" && continue
            _rb=$(remote_base "$_u")
            [ "$_mode" = missing ] && { [ -s "$_rb.dom" ] || [ -s "$_rb.cidr" ]; } && continue
            _jobs="$_jobs url:$_u"
        done
    done

    _total=0 _ok=0
    if [ -n "$_jobs" ]; then
        # Warm the resolver: the first files of a batch used to fail on a
        # cold dnsmasq cache for raw.githubusercontent.com.
        _host=${GEO_BASE_URL#*://}; nslookup "${_host%%/*}" 127.0.0.1 >/dev/null 2>&1
        for _j in $_jobs; do
            _total=$((_total + 1))
            log_msg "Geo: downloading ${_j%%:*} ${_j#*:}"
            if [ "${_j%%:*}" = url ]; then
                remote_download_one "${_j#*:}" && _ok=$((_ok + 1))
            else
                geo_download_one "${_j%%:*}" "${_j#*:}" && _ok=$((_ok + 1))
            fi
            status_write
        done
        log_msg "Geo: $_ok/$_total lists downloaded"
    fi
    date +%s > "$GEO_DIR/.last_update" 2>/dev/null
    rm -f "$RUN_DIR/geo.lock"
    GEO_LOCK_OWNED=""
    [ "$_ok" -eq "$_total" ]
}

geo_cached_any(){
    for _f in "$GEO_DIR"/geoip/*.cidr "$GEO_DIR"/services/*.txt "$GEO_DIR"/remote/*.dom "$GEO_DIR"/remote/*.cidr; do
        [ -s "$_f" ] && return 0
    done
    return 1
}

# =============================================================
# ipsets
# =============================================================

run_ipset(){
    # Merlin's own ipset matches the running kernel; Entware's build has
    # segfaulted on some routers (glibc/kernel ABI mismatch).
    if [ -x "$SYS_ROOT/usr/sbin/ipset" ]; then
        "$SYS_ROOT/usr/sbin/ipset" "$@"
    else
        ipset "$@"
    fi
}

set_exists(){ run_ipset list "$1" -t >/dev/null 2>&1; }

set_count(){
    run_ipset list "$1" -t 2>/dev/null | awk '/^Number of entries/{ print $NF; exit }'
}

# Create the sets that do not exist yet. Sets that exist keep their content
# (dnsmasq-learned addresses survive a firewall re-apply). Sets SET_OK and
# SET6_OK.
sets_ensure(){
    SETS_CREATED=0
    if ! set_exists "$SET_GEO"; then
        run_ipset create "$SET_GEO" hash:net family inet hashsize 1024 maxelem 131072 2>/dev/null
    fi
    if ! set_exists "$SET_DNS"; then
        _err=$(run_ipset create "$SET_DNS" hash:ip family inet hashsize 1024 maxelem 65536 timeout 86400 2>&1)
        set_exists "$SET_DNS" && SETS_CREATED=1
    fi
    SET_OK=0
    if set_exists "$SET_GEO" && set_exists "$SET_DNS"; then
        SET_OK=1
    else
        log_msg "ERROR: ipset creation failed, geo routing disabled: ${_err:-no output}"
        case "$_err" in
            *LIBIPSET_*|*"version \`"*)
                log_msg "HINT: ipset/libipset mismatch -- try: opkg install --force-reinstall ipset libipset" ;;
        esac
    fi
    SET6_OK=0
    if [ "$IPV6_ON" = 1 ]; then
        set_exists "$SET_DNS6" ||
            run_ipset create "$SET_DNS6" hash:ip family inet6 hashsize 1024 maxelem 65536 timeout 86400 2>/dev/null
        set_exists "$SET_DDNS6" ||
            run_ipset create "$SET_DDNS6" hash:ip family inet6 hashsize 1024 maxelem 65536 timeout 86400 2>/dev/null
        set_exists "$SET_DNS6" && set_exists "$SET_DDNS6" && SET6_OK=1
    fi
    # the VPN sets of every extra tunnel that runs
    for _t in $(tunnel_ids); do
        [ "$_t" = t0 ] && continue
        tun_up "$_t" || continue
        tun_select "$_t"
        set_exists "$TSET_GEO" || run_ipset create "$TSET_GEO" hash:net family inet hashsize 1024 maxelem 131072 2>/dev/null
        set_exists "$TSET_DNS" ||
            run_ipset create "$TSET_DNS" hash:ip family inet hashsize 1024 maxelem 65536 timeout 86400 2>/dev/null
        [ "$IPV6_ON" = 1 ] && { set_exists "$TSET_DNS6" ||
            run_ipset create "$TSET_DNS6" hash:ip family inet6 hashsize 1024 maxelem 65536 timeout 86400 2>/dev/null; }
    done
    tun_select t0
    set_exists "$SET_DGEO" || run_ipset create "$SET_DGEO" hash:net family inet hashsize 1024 maxelem 131072 2>/dev/null
    set_exists "$SET_DDNS" ||
        run_ipset create "$SET_DDNS" hash:ip family inet hashsize 1024 maxelem 65536 timeout 86400 2>/dev/null
    set_exists "$SET_BGEO" || run_ipset create "$SET_BGEO" hash:net family inet hashsize 1024 maxelem 131072 2>/dev/null
    DSET_OK=0
    set_exists "$SET_DGEO" && set_exists "$SET_DDNS" && DSET_OK=1
    BSET_OK=0
    set_exists "$SET_BGEO" && BSET_OK=1
}

sets_destroy(){
    for _s in "$SET_GEO" "$SET_GEO.tmp" "$SET_DNS" "$SET_DNS6" "$SET_DGEO" "$SET_DGEO.tmp" "$SET_DDNS" "$SET_DDNS6" \
        "$SET_BGEO" "$SET_BGEO.tmp" awg_dst \
        awg_geo_t1 awg_geo_t2 awg_geo_t3 awg_geo_t4 awg_geo_t5 awg_geo_t6 awg_geo_t7 \
        awg_dns_t1 awg_dns_t2 awg_dns_t3 awg_dns_t4 awg_dns_t5 awg_dns_t6 awg_dns_t7 \
        awg_dns6_t1 awg_dns6_t2 awg_dns6_t3 awg_dns6_t4 awg_dns6_t5 awg_dns6_t6 awg_dns6_t7; do
        run_ipset destroy "$_s" 2>/dev/null
    done
}

# Rebuild a hash:net set from address files in one `ipset restore` into a
# temp set, then swap it in atomically. Prints the entry count.
net_set_rebuild(){ # net_set_rebuild <set> <file>...
    _nsr=$1
    shift
    run_ipset destroy "$_nsr.tmp" 2>/dev/null
    run_ipset create "$_nsr.tmp" hash:net family inet hashsize 1024 maxelem 131072 2>/dev/null || { echo 0; return 1; }
    filter_cidrs "$@" | awk -v s="$_nsr.tmp" '!seen[$0]++ { print "add " s " " $0 }' |
        run_ipset restore -! 2>/dev/null
    run_ipset swap "$_nsr.tmp" "$_nsr" && run_ipset destroy "$_nsr.tmp" 2>/dev/null
    _nsc=$(set_count "$_nsr")
    [ "${_nsc:-0}" -ge 131072 ] && log_msg "WARNING: ipset $_nsr is full, some ranges are missing"
    echo "${_nsc:-0}"
}

# =============================================================
# dnsmasq (domain -> ipset)
# =============================================================

# Build the dnsmasq include from the domain sources of every active mode with
# a single awk pass (older versions forked 4-5 processes per domain, minutes
# for ru_inside on a router CPU). A domain listed in several modes takes the
# strongest one (block > direct > vpn). Also writes the domains to
# pre-resolve. Sets DOMAIN_COUNT (vpn), DDOMAINS (direct), BDOMAINS (block).
dnsmasq_build(){ # dnsmasq_build <out> "<modes: vpn:tN direct block>" <dns guard 1|0>
    # tag -> its ipsets: vpn:tN -> that tunnel's awg_dns[_tN](+6), direct -> awg_ddns(+6)
    _dsets=$SET_DDNS
    [ "$SET6_OK" = 1 ] && _dsets="$SET_DDNS,$SET_DDNS6"
    _map="direct=$_dsets"
    for _md in $2; do
        case "$_md" in
            vpn:*)
                tun_select "${_md#vpn:}"
                _ts=$TSET_DNS
                [ "$SET6_OK" = 1 ] && _ts="$TSET_DNS,$TSET_DNS6"
                _map="$_map $_md=$_ts" ;;
        esac
    done
    tun_select t0
    # Encrypted DNS for the VPN part: these domains are asked through the
    # local DoH/DoT proxies, so the ISP neither sees them nor can answer
    # with a block-page address (which would then be routed into the tunnel).
    _srv=""
    [ -f "$DOH_VPN" ] && _srv=$(sed -n 's/^server=//p' "$DOH_SERVERS" 2>/dev/null | tr '\n' ' ')
    _counts=$(
        for _md in $2; do
            case "$_md" in
                vpn:*) _df=$(mode_dom_files vpn "${_md#vpn:}") ;;
                *)     _df=$(mode_dom_files "$_md") ;;
            esac
            for _f in $_df; do
                filter_domains "$_f" | awk -v md="$_md" '{ print md " " $0 }'
            done
        done | awk -v map="$_map" -v out="$1" -v pre="$PRERESOLVE_LIST" \
            -v premax="$PRERESOLVE_MAX" -v srv="$_srv" '
        # one line buffer per tag; the first tag listing a domain at the
        # strongest level wins (block > direct > vpn, tunnels in setting order)
        function flush(t,   i) {
            if (t == "block") print "address=" buf[t] "/" > out
            else {
                print "ipset=" buf[t] "/" sets[t] > out
                if (t ~ /^vpn/) for (i = 1; i <= ns; i++) print "server=" buf[t] "/" s[i] > out
            }
            buf[t] = ""; k[t] = 0
        }
        BEGIN {
            ns = split(srv, s, " ")
            nm = split(map, mp, " ")
            for (i = 1; i <= nm; i++) { e = index(mp[i], "="); sets[substr(mp[i], 1, e - 1)] = substr(mp[i], e + 1) }
        }
        {
            p = ($1 == "block") ? 3 : ($1 == "direct") ? 2 : 1
            if (!($2 in pr)) { ord[++n] = $2; pr[$2] = p; m[$2] = $1 }
            else if (p > pr[$2]) { pr[$2] = p; m[$2] = $1 }
        }
        END {
            print "# AmneziaWG domain routing, generated" > out
            for (i = 1; i <= n; i++) {
                d = ord[i]; t = m[d]
                if (!(t in seen)) { seen[t] = 1; tags[++ntag] = t }
                if (t ~ /^vpn/) { nv++; if (np < premax) { print d > pre; np++ } }
                else if (t == "direct") nd++
                else nb++
                buf[t] = buf[t] "/" d
                if (++k[t] == 20) flush(t)
            }
            for (i = 1; i <= ntag; i++) if (k[tags[i]]) flush(tags[i])
            for (i = 1; i <= n && np < premax; i++) if (m[ord[i]] == "direct") { print ord[i] > pre; np++ }
            if (!np) printf "" > pre
            print (nv + 0) " " (nd + 0) " " (nb + 0)
        }')
    # shellcheck disable=SC2086
    set -- "$1" "$2" "$3" $_counts
    DOMAIN_COUNT=${4:-0} DDOMAINS=${5:-0} BDOMAINS=${6:-0}
    [ "$3" = 1 ] && dns_guard_lines >> "$1"
    return 0
}

# Devices must not get around the router's DNS (it fills the domain ipsets):
# Firefox's DoH canary, iCloud Private Relay, public DoH/DoT resolver names.
dns_guard_lines(){
    echo "# DNS bypass guard"
    echo "address=/use-application-dns.net/"
    echo "address=/mask.icloud.com/mask-h2.icloud.com/"
    # shellcheck disable=SC2086
    printf '%s\n' $DOH_NAMES | awk '{ line = line "/" $0; if (++k == 10) { print "address=" line "/"; line = ""; k = 0 } }
        END { if (k) print "address=" line "/" }'
}

dnsmasq_include_has(){ grep -qF "conf-file=$DNSMASQ_AWG_CONF" "$DNSMASQ_INCLUDE" 2>/dev/null; }

dnsmasq_include_set(){ # 1|0
    if [ "$1" = 1 ]; then
        dnsmasq_include_has && return 1
        mkdir -p "${DNSMASQ_INCLUDE%/*}"
        echo "conf-file=$DNSMASQ_AWG_CONF" >> "$DNSMASQ_INCLUDE"
    else
        dnsmasq_include_has || return 1
        sed -i "\\|conf-file=$DNSMASQ_AWG_CONF|d" "$DNSMASQ_INCLUDE"
    fi
    return 0
}

# Waits for its own lookups only: a bare `wait` also waits for every other
# background child of this shell, e.g. the DoH respawn loops a save has just
# started, which never end (a save with DoH + GeoSite domains hung forever).
pre_resolve(){
    [ -s "$PRERESOLVE_LIST" ] || return 0
    _n=0 _pids=""
    while read -r _d; do
        nslookup "$_d" 127.0.0.1 >/dev/null 2>&1 &
        _pids="$_pids $!"
        _n=$((_n + 1))
        if [ $((_n % 10)) -eq 0 ]; then
            # shellcheck disable=SC2086
            wait $_pids
            _pids=""
        fi
    done < "$PRERESOLVE_LIST"
    # shellcheck disable=SC2086
    [ -z "$_pids" ] || wait $_pids
    log_msg "Pre-resolved $_n domains into the ipset"
}

# Merlin's own services can fire a concurrent restart_dnsmasq via
# rc_service; ours is silently dropped if it lands in the middle of that.
# Wait for rc_service to go idle, restart, check our include made it in.
# Ported from advocdiaboly/asuswrt-merlin-amneziawg@8e95d3c (Dmitry Fomin).
dnsmasq_restart_idle(){
    _i=0
    while [ -n "$(nvram_get_safe rc_service)" ] && [ "$_i" -lt 30 ]; do
        sleep 1
        _i=$((_i + 1))
    done
    service restart_dnsmasq >/dev/null 2>&1
    wait_for 10 dns_ready
    if [ -s "$DNSMASQ_AWG_CONF" ] && dnsmasq_include_has &&
        ! wait_for 10 grep -qF "conf-file=$DNSMASQ_AWG_CONF" "$DNSMASQ_ACTIVE_CONF"; then
        log_msg "WARNING: dnsmasq restart did not pick up the domain rules, retrying"
        service restart_dnsmasq >/dev/null 2>&1
        wait_for 10 dns_ready
    fi
    pre_resolve
}

# Apply the domain rules with the least disruption: a full dnsmasq restart
# only when its config changed; a SIGHUP (cache flush, no downtime) when the
# config is the same but the ipset is new and needs refilling; else nothing.
dnsmasq_sync(){ # dnsmasq_sync "<modes>" <dns guard 1|0>
    _changed=0
    DOMAIN_COUNT=0 DDOMAINS=0 BDOMAINS=0
    { [ -n "$1" ] || [ "$2" = 1 ]; } && dnsmasq_build "$DNSMASQ_AWG_CONF.new" "$1" "$2"
    if [ $((DOMAIN_COUNT + DDOMAINS + BDOMAINS)) -gt 0 ] || [ "$2" = 1 ]; then
        if [ "$(file_hash "$DNSMASQ_AWG_CONF")" != "$(file_hash "$DNSMASQ_AWG_CONF.new")" ]; then
            mv -f "$DNSMASQ_AWG_CONF.new" "$DNSMASQ_AWG_CONF"
            _changed=1
        else
            rm -f "$DNSMASQ_AWG_CONF.new"
        fi
        dnsmasq_include_set 1 && _changed=1
    else
        rm -f "$DNSMASQ_AWG_CONF.new" "$DNSMASQ_AWG_CONF"
        dnsmasq_include_set 0 && _changed=1
    fi
    if [ "$_changed" = 1 ]; then
        dnsmasq_restart_idle </dev/null >/dev/null 2>&1 &
    elif [ $((DOMAIN_COUNT + DDOMAINS)) -gt 0 ] && [ "$SETS_CREATED" = 1 ]; then
        killall -HUP dnsmasq 2>/dev/null
        pre_resolve </dev/null >/dev/null 2>&1 &
    fi
}

# =============================================================
# DNS over HTTPS for the whole network (https-dns-proxy from Entware)
#
# dnsmasq keeps serving the LAN (and the ipset= domain rules); only its
# upstream changes. While DoH is active, dnsmasq.postconf points
# servers-file= at $DOH_SERVERS (the local proxies) instead of
# /tmp/resolv.dnsmasq. That file is where the firmware puts the ISP servers
# and, with its own DNS-over-TLS on, stubby's 127.0.1.1, so neither is used.
# Every regeneration of dnsmasq.conf ends in dnsmasq.postconf, and a SIGHUP
# re-reads our file, so a firmware DNS change cannot switch DoH off.
# Independent of the tunnel: it runs with the tunnel stopped too.
# =============================================================

doh_enabled(){ [ "$(setting awg_doh)" = 1 ]; }
doh_state_set(){ printf '%s\n' "$1" > "$DOH_STATE"; }
is_doh_url(){ printf '%s' "$1" | grep -qE '^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[^ ]*)?$'; }
url_host(){ printf '%s' "$1" | sed 's|^https://||; s|[/:].*$||'; }

# Resolver URLs to run, primary first, one per line; the default one when
# none of the configured URLs is usable. Silent: doh_urls_check logs.
doh_urls(){
    for _du in "$(setting awg_doh_url)" "$(setting awg_doh_url2)"; do
        is_doh_url "$_du" && echo "$_du"
    done | awk '!seen[$0]++ { n++; print } END { if (!n) print "'"$DOH_URL_DEFAULT"'" }'
}

doh_urls_check(){
    # "none" = the page's explicit "no secondary server"
    for _du in "$(setting awg_doh_url)" "$(setting awg_doh_url2)"; do
        [ -z "$_du" ] || [ "$_du" = none ] || is_doh_url "$_du" || log_msg "WARNING: DoH: bad resolver URL skipped: $_du"
    done
}

# Plain DNS servers https-dns-proxy (and our checks) resolve the resolver's
# own name with, so DoH never depends on dnsmasq, i.e. on itself.
doh_bootstrap(){
    _dbs=""
    for _dip in $(csv_words "$(setting awg_doh_bootstrap)"); do
        is_ipv4 "$_dip" && _dbs="$_dbs${_dbs:+,}$_dip"
    done
    echo "${_dbs:-$DOH_BOOTSTRAP_DEFAULT}"
}

sdns_proto(){ [ "$(setting awg_dns_proto)" = dot ] && echo dot || echo doh; }
sdns_name(){ [ "$(sdns_proto)" = dot ] && echo DoT || echo DoH; }
# No server at all (DoH-only setup): there is no VPN part, so DoH covers the whole network.
server_configured(){ [ -n "$(setting awg_privatekey)$(setting awg_peer_pubkey)$(setting awg_peer_endpoint)" ]; }
doh_all(){ [ "$(setting awg_doh_all)" = 1 ] || ! server_configured; }   # scope: the whole network, not only the VPN part

# DoT servers: "IP#TLS-name" or a name (looked up through the bootstrap DNS).
is_dot_server(){ printf '%s' "$1" | grep -qE '^([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+#[A-Za-z0-9.-]+|[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+)$'; }
dot_servers(){
    for _ds in "$(setting awg_dot_server)" "$(setting awg_dot_server2)"; do
        _ds=$(printf '%s' "$_ds" | tr -d ' \r')
        is_dot_server "$_ds" && echo "$_ds"
    done | awk '!seen[$0]++ { n++; print } END { if (!n) print "'"$DOT_DEFAULT"'" }'
}

# The servers in use, for logs and the status page.
sdns_list(){ if [ "$(sdns_proto)" = dot ]; then dot_servers; else doh_urls; fi | tr '\n' ' '; }

doh_cfg(){
    printf '%s|%s|%s|%s|%s' "$(setting awg_doh)" "$(sdns_proto)" "$(sdns_list)" "$(doh_bootstrap)" \
        "$(doh_all && echo all || echo vpn)"
}

# The firmware's own stubby (it runs the stock DoT) or Entware's.
stubby_bin(){
    if [ -x "$SYS_ROOT/usr/sbin/stubby" ]; then echo "$SYS_ROOT/usr/sbin/stubby"
    elif have stubby; then echo stubby
    fi
}

# What went wrong in an opkg run, for the log. opkg's errors go to stderr,
# unbuffered, while its progress (stdout) is flushed at exit, so in the file
# the errors sit ABOVE the "Configuring <dependency>." lines: the tail of the
# file says nothing (2.1.1 logged "Configuring zlib. Configuring libopenssl.").
opkg_errors(){ # opkg_errors <log>
    # (progress lines are skipped: package names like libgpg-error match too)
    _oe=$(grep -iE 'error|cannot|fail|unknown package|no space|not enough|clash|mismatch|incompatible|wants to install|lock' "$1" 2>/dev/null |
        grep -vE '^(Configuring|Installing|Downloading|Upgrading|Removing|Updated) ' |
        grep -viE '^ *collected errors: *$' | sed 's/^ *\* *//' | tail -n 3 | tr '\n' ' ')
    [ -n "$_oe" ] || _oe=$(tail -n 2 "$1" 2>/dev/null | tr '\n' ' ')
    printf '%s(full log: %s)' "$_oe" "$1"
}

doh_install(){
    DOH_ERR=""
    if [ "$(sdns_proto)" = dot ]; then
        [ -n "$(stubby_bin)" ] && return 0
        have opkg || { DOH_ERR="DoT needs stubby (not in this firmware) or Entware"; log_msg "ERROR: $DOH_ERR"; return 1; }
        doh_state_set install
        status_write
        log_msg "DoT: installing stubby from Entware..."
        opkg install stubby > "$RUN_DIR/opkg.log" 2>&1 ||
            { opkg update >> "$RUN_DIR/opkg.log" 2>&1; opkg install stubby >> "$RUN_DIR/opkg.log" 2>&1; }
        [ -n "$(stubby_bin)" ] && return 0
        DOH_ERR="cannot install stubby: $(opkg_errors "$RUN_DIR/opkg.log")"
        log_msg "ERROR: DoT: $DOH_ERR"
        return 1
    fi
    have "$DOH_BIN" && return 0
    have opkg || { DOH_ERR="DoH needs Entware (opkg not found)"; log_msg "ERROR: $DOH_ERR"; return 1; }
    doh_state_set install
    status_write
    log_msg "DoH: installing $DOH_BIN from Entware..."
    if ! opkg install "$DOH_BIN" > "$RUN_DIR/opkg.log" 2>&1; then
        opkg update >> "$RUN_DIR/opkg.log" 2>&1
        opkg install "$DOH_BIN" >> "$RUN_DIR/opkg.log" 2>&1
    fi
    if ! have "$DOH_BIN"; then
        DOH_ERR="cannot install $DOH_BIN: $(opkg_errors "$RUN_DIR/opkg.log")"
        log_msg "ERROR: DoH: $DOH_ERR"
        return 1
    fi
    log_msg "DoH: $DOH_BIN installed"
}

# Entware's init script starts its own instance (Google on :5053) at every
# boot, and its "stop" is `killall https-dns-proxy`, which takes ours down too.
doh_entware_service_off(){
    [ -x "$DOH_ENTWARE_INIT" ] || return 0
    "$DOH_ENTWARE_INIT" stop >/dev/null 2>&1
    chmod -x "$DOH_ENTWARE_INIT"
    log_msg "DoH: autostart of Entware's own $DOH_BIN disabled (the addon runs it)"
}

# Respawn loop for one proxy. It stops by itself once $DOH_WANTED holds
# another generation (restart) or is gone (stop): no pids to kill.
doh_loop(){ # doh_loop <generation> <port> <url> <bootstrap>
    while :; do
        _dg=""
        read -r _dg 2>/dev/null < "$DOH_WANTED"
        [ "$_dg" = "$1" ] || break
        "$DOH_BIN" -a 127.0.0.1 -p "$2" -b "$4" -r "$3" -4 -l "$RUN_DIR/doh.$2.log" >/dev/null 2>&1
        sleep 3
    done
}

# Respawn loop for our stubby. Its pid is ours (recorded here): `killall
# stubby` would also take down the firmware's own DoT instance.
dot_loop(){ # dot_loop <generation> <stubby>
    while :; do
        _dg=""
        read -r _dg 2>/dev/null < "$DOH_WANTED"
        [ "$_dg" = "$1" ] || break
        "$2" -C "$STUBBY_CONF" >/dev/null 2>&1 &
        echo $! > "$STUBBY_PID"
        wait $!
        sleep 3
    done
}

doh_proxy_stop(){
    _dpp=$(cat "$DOH_PROTO_FILE" 2>/dev/null)
    rm -f "$DOH_WANTED" "$DOH_CFG" "$DOH_PROTO_FILE"
    if [ -f "$STUBBY_PID" ]; then
        kill "$(cat "$STUBBY_PID")" 2>/dev/null
        rm -f "$STUBBY_PID"
    fi
    [ "$_dpp" = dot ] || killall "$DOH_BIN" 2>/dev/null
    return 0
}

# CA bundle for stubby: the firmware's, else Entware's.
ca_file(){
    for _cf in "$SYS_ROOT/etc/ssl/certs/ca-certificates.crt" "$OPT_DIR/etc/ssl/certs/ca-certificates.crt"; do
        [ -s "$_cf" ] && { echo "$_cf"; return 0; }
    done
    echo /etc/ssl/certs/ca-certificates.crt
}

# "IP#name" -> "IP name"; "name" -> one line per bootstrap-resolved address.
dot_targets(){ # dot_targets <server>
    case "$1" in
        *#*) echo "${1%%#*} ${1#*#}" ;;
        *)
            for _db in $(csv_words "$(doh_bootstrap)"); do
                _dip=$(resolve_via "$1" "$_db")
                [ -n "$_dip" ] && { echo "$_dip $1"; return 0; }
            done
            log_msg "WARNING: DoT: cannot resolve $1 through the bootstrap DNS" ;;
    esac
}

# stubby.yml like the firmware writes for its own DoT (rc/services.c,
# start_stubby), but on our port, TLS only and authentication required.
stubby_conf_write(){
    {
        echo "# AmneziaWG DoT, generated"
        echo "resolution_type: GETDNS_RESOLUTION_STUB"
        echo "dns_transport_list:"
        echo "  - GETDNS_TRANSPORT_TLS"
        echo "tls_authentication: GETDNS_AUTHENTICATION_REQUIRED"
        echo "tls_query_padding_blocksize: 128"
        echo "tls_ca_file: \"$(ca_file)\""
        echo "appdata_dir: \"$RUN_DIR/stubby\""
        echo "edns_client_subnet_private: 1"
        echo "round_robin_upstreams: 0"
        echo "idle_timeout: 9000"
        echo "tls_connection_retries: 2"
        echo "tls_backoff_time: 300"
        echo "timeout: 3000"
        echo "listen_addresses:"
        echo "  - 127.0.0.1@$1"
        echo "upstream_recursive_servers:"
        for _dsv in $(dot_servers); do
            dot_targets "$_dsv"
        done | awk '!seen[$0]++ { printf "  - address_data: %s\n    tls_auth_name: \"%s\"\n", $1, $2; n++ }
            END { exit !n }'
    } > "$STUBBY_CONF.new" || { rm -f "$STUBBY_CONF.new"; return 1; }
    mkdir -p "$RUN_DIR/stubby"
    mv -f "$STUBBY_CONF.new" "$STUBBY_CONF"
}

# Start one proxy per resolver URL and write the matching servers file.
doh_proxy_start(){
    doh_proxy_stop
    mypid
    _dgen="$MYPID.$(date +%s)"
    # shellcheck disable=SC2086
    set -- $DOH_PORTS
    if [ "$(sdns_proto)" = dot ]; then
        # one stubby, primary and secondary as its upstreams (it fails over)
        stubby_conf_write "$1" || { log_msg "ERROR: DoT: no usable server"; return 1; }
        echo "$_dgen" > "$DOH_WANTED"
        echo dot > "$DOH_PROTO_FILE"
        ( dot_loop "$_dgen" "$(stubby_bin)" ) </dev/null >/dev/null 2>&1 &
        echo "server=127.0.0.1#$1" > "$DOH_SERVERS"
        doh_cfg > "$DOH_CFG"
        return 0
    fi
    doh_entware_service_off
    echo "$_dgen" > "$DOH_WANTED"
    echo doh > "$DOH_PROTO_FILE"
    _dbs=$(doh_bootstrap)
    : > "$DOH_SERVERS.new"
    _dn=0
    for _du in $(doh_urls); do
        [ $# -gt 0 ] || break
        ( doh_loop "$_dgen" "$1" "$_du" "$_dbs" ) </dev/null >/dev/null 2>&1 &
        echo "server=127.0.0.1#$1" >> "$DOH_SERVERS.new"
        _dn=$((_dn + 1))
        shift
    done
    mv -f "$DOH_SERVERS.new" "$DOH_SERVERS"
    doh_cfg > "$DOH_CFG"
    [ "$_dn" -gt 0 ]
}

# At least one proxy is listening (a proxy listens even while its resolver
# is unreachable: that is what doh_reachable is for).
doh_listening(){
    [ -s "$DOH_SERVERS" ] || return 1
    have netstat || { pidof "$DOH_BIN" >/dev/null 2>&1; return; }
    _dl_ports=$(sed -n 's/^server=127\.0\.0\.1#//p' "$DOH_SERVERS" | tr '\n' ' ')
    netstat -lnu 2>/dev/null | awk -v ports=" $_dl_ports" '
        { n = split($4, a, ":"); if (a[1] == "127.0.0.1" && index(ports, " " a[n] " ")) ok = 1 }
        END { exit !ok }'
}

# First IPv4 address of <host>, asked straight from <dns ip>. Handles both
# busybox nslookup output styles ("Address 1: ip name" and "Address: ip").
resolve_via(){ # resolve_via <host> <dns ip>
    nslookup "$1" "$2" 2>/dev/null | awk '
        /^Name:/ { n = 1; next }
        n && /^Address/ { for (i = 2; i <= NF; i++) if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) { print $i; exit } }'
}

# A real RFC 8484 query to <url>, answered with HTTP 200. The resolver's
# name is looked up through the bootstrap servers, not through dnsmasq:
# while DoH is broken dnsmasq is broken too, and the check must not depend
# on what it checks.
doh_url_ok(){ # doh_url_ok <url>
    _dh=$(url_host "$1")
    _dres=""
    if ! is_ipv4 "$_dh"; then
        _dip=""
        for _db in $(csv_words "$(doh_bootstrap)"); do
            _dip=$(resolve_via "$_dh" "$_db")
            [ -n "$_dip" ] && break
        done
        [ -n "$_dip" ] || return 1
        _dport=$(printf '%s' "$1" | sed -n 's|^https://[^/:]*:\([0-9]*\).*|\1|p')
        _dres="--resolve $_dh:${_dport:-443}:$_dip"
    fi
    case "$1" in
        *\?*) _dq="$1&dns=$DOH_PROBE" ;;
        *)    _dq="$1?dns=$DOH_PROBE" ;;
    esac
    # shellcheck disable=SC2086
    _dcode=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 10 \
        -H 'accept: application/dns-message' $_dres "$_dq" 2>/dev/null)
    [ "$_dcode" = 200 ]
}

# run_timeout <seconds> <cmd...>: the command's status, 124 when it had to be
# killed (busybox builds differ in whether they have `timeout`).
run_timeout(){
    _rts=$1
    shift
    "$@" </dev/null >/dev/null 2>&1 &
    _rtp=$!
    _rti=0
    while kill -0 "$_rtp" 2>/dev/null; do
        if [ "$_rti" -ge "$_rts" ]; then
            kill "$_rtp" 2>/dev/null
            wait "$_rtp" 2>/dev/null
            return 124
        fi
        sleep 1
        _rti=$((_rti + 1))
    done
    wait "$_rtp"
}

# A TLS handshake with the DoT server on 853 (address from the server spec or
# the bootstrap DNS, never from dnsmasq). Without openssl only the local
# stubby can be checked.
dot_server_ok(){ # dot_server_ok <server>
    have openssl || return 0
    _dt=$(dot_targets "$1" | head -n 1)
    [ -n "$_dt" ] || return 1
    run_timeout 8 openssl s_client -connect "${_dt%% *}:853" -servername "${_dt#* }"
}

doh_reachable(){
    if [ "$(sdns_proto)" = dot ]; then
        for _dsv in $(dot_servers); do
            dot_server_ok "$_dsv" && return 0
        done
        return 1
    fi
    for _du in $(doh_urls); do
        doh_url_ok "$_du" && return 0
    done
    return 1
}

doh_conf_applied(){ grep -qF "servers-file=$DOH_SERVERS" "$DNSMASQ_ACTIVE_CONF" 2>/dev/null; }
doh_conf_gone(){ ! doh_conf_applied; }

# Our line in /jffs/scripts/dnsmasq.postconf (another addon may rewrite that file).
postconf_hook_ok(){ grep -qF "amneziawg.sh dnsmasq_postconf" "$JFFS_SCRIPTS/dnsmasq.postconf" 2>/dev/null; }

# Why dnsmasq came up without the encrypted DNS servers, for the log.
doh_postconf_problem(){
    if [ "$(nvram_get_safe jffs2_scripts)" != 1 ]; then
        echo "custom scripts are off: Administration > System > 'Enable JFFS custom scripts and configs'"
    elif ! postconf_hook_ok; then
        echo "our line is missing in $JFFS_SCRIPTS/dnsmasq.postconf"
    else
        echo "$JFFS_SCRIPTS/dnsmasq.postconf stops before our line, or another script there rewrites servers-file="
    fi
}

doh_in_use(){ [ -f "$DOH_ACTIVE" ] || [ -f "$DOH_VPN" ]; }
doh_active_state(){ [ -f "$DOH_ACTIVE" ] && echo active || echo active_vpn; }

# Back to the plain DNS servers, both scopes. Lock must be held.
doh_deactivate(){
    if [ -f "$DOH_ACTIVE" ]; then
        rm -f "$DOH_ACTIVE"
        dnsmasq_restart_idle
        wait_for 10 doh_conf_gone   # `service` returns before rc has restarted dnsmasq
        dns_intercept_apply
        log_msg "$(sdns_name): dnsmasq is back on the normal DNS servers"
    fi
    if [ -f "$DOH_VPN" ]; then
        rm -f "$DOH_VPN"
        iface_exists && fw_apply   # drops the per-domain servers and the VPN dnsmasq
        log_msg "$(sdns_name): the VPN part is back on the normal DNS servers"
    fi
    return 0
}

# Scope "whole network": switch dnsmasq to the proxies, check names resolve.
doh_activate(){
    if ! postconf_hook_ok; then
        log_msg "WARNING: $(sdns_name): the dnsmasq.postconf hook was missing (another addon rewrote the file?), adding it again"
        hooks_install
    fi
    touch "$DOH_ACTIVE"
    dnsmasq_restart_idle
    # The firmware's `service` only queues the restart for rc and returns:
    # wait for the new dnsmasq.conf (2.1.1 checked the old one and gave up).
    if ! wait_for 10 doh_conf_applied; then
        log_msg "WARNING: $(sdns_name): dnsmasq has not picked up the encrypted DNS servers yet, restarting it again"
        dnsmasq_restart_idle
        wait_for 10 doh_conf_applied
    fi
    if ! doh_conf_applied; then
        DOH_ERR="dnsmasq did not take the encrypted DNS servers ($(doh_postconf_problem)), staying on the normal DNS"
        log_msg "ERROR: $(sdns_name): $DOH_ERR"
        doh_deactivate
        doh_state_set error
        return 1
    fi
    # dnsmasq was just restarted: its cache is empty, this goes upstream.
    if ! wait_for 10 nslookup example.com 127.0.0.1 >/dev/null 2>&1; then
        log_msg "WARNING: $(sdns_name): no answers through the encrypted DNS servers, back to the normal DNS for now (retry every 2 min)"
        doh_deactivate
        doh_state_set fallback
        return 1
    fi
    # the whole network covers the VPN part too
    if [ -f "$DOH_VPN" ]; then
        rm -f "$DOH_VPN"
        iface_exists && fw_apply
    fi
    dns_intercept_apply
    echo 0 > "$DOH_FAILS"
    doh_state_set active
    log_msg "$(sdns_name) active for the whole network: $(sdns_list)"
}

# Scope "VPN": domains of the VPN lists get the proxies as their servers and
# "VPN (all)" devices their own dnsmasq on top of them; everything else keeps
# the normal DNS. Applied by fw_apply while the tunnel runs.
doh_activate_vpn(){
    if [ -f "$DOH_ACTIVE" ]; then
        rm -f "$DOH_ACTIVE"
        dnsmasq_restart_idle
        dns_intercept_apply
    fi
    _dav=0
    [ -f "$DOH_VPN" ] && _dav=1
    touch "$DOH_VPN"
    iface_exists && fw_apply
    echo 0 > "$DOH_FAILS"
    doh_state_set active_vpn
    [ "$_dav" = 1 ] || log_msg "$(sdns_name) active for the VPN: $(sdns_list)"
}

# Proxies are running: switch over if the servers answer.
doh_switch(){
    if ! doh_reachable; then
        log_msg "WARNING: $(sdns_name): servers unreachable ($(sdns_list)), keeping the normal DNS (retry every 2 min)"
        doh_deactivate
        doh_state_set fallback
        return 1
    fi
    if ! wait_for 10 doh_listening; then
        log_msg "WARNING: $(sdns_name): the local proxy is not listening yet (retry every 2 min)"
        doh_state_set starting
        return 1
    fi
    if ! doh_all; then
        doh_activate_vpn
        return 0
    fi
    if [ -f "$DOH_ACTIVE" ] && doh_conf_applied; then
        killall -HUP dnsmasq 2>/dev/null   # re-read the servers file
        echo 0 > "$DOH_FAILS"
        doh_state_set active
        return 0
    fi
    doh_activate
}

# Bring DoH to what the settings ask for. Lock must be held.
doh_apply(){
    if ! doh_enabled; then
        [ -f "$DOH_WANTED" ] || doh_in_use || { doh_state_set off; return 0; }
        doh_deactivate
        doh_proxy_stop
        cru d awg_doh 2>/dev/null
        rm -f "$DOH_SERVERS" "$DOH_FAILS"
        doh_state_set off
        log_msg "Encrypted DNS: off"
        return 0
    fi
    cru a awg_doh "*/2 * * * * $SELF doh_check"
    doh_install || { doh_state_set error; return 1; }
    [ "$(sdns_proto)" = doh ] && doh_urls_check
    doh_all && [ "$(nvram_get_safe dnspriv_enable)" = 1 ] &&
        log_msg "WARNING: $(sdns_name): the firmware's DNS-over-TLS is on too; it is not used while this covers the whole network (WAN > DNS Privacy Protocol: None)"
    if ! doh_proxy_start; then
        DOH_ERR="no usable server"
        log_msg "ERROR: $(sdns_name): $DOH_ERR"
        doh_state_set error
        return 1
    fi
    # TLS needs a correct clock, and until the first NTP sync it is not.
    if [ "$(nvram_get_safe ntp_ready)" != 1 ]; then
        log_msg "$(sdns_name): waiting for the router clock to sync (NTP) before switching DNS"
        doh_deactivate
        doh_state_set time
        return 0
    fi
    doh_switch
    return 0
}

# Save from the web UI: touch DoH only when its settings changed, or when it
# is not working (a save is the user's "try again"; 2.1.1 skipped it).
doh_apply_if_changed(){
    if doh_enabled && [ -f "$DOH_WANTED" ] && [ "$(doh_cfg)" = "$(cat "$DOH_CFG" 2>/dev/null)" ]; then
        case "$(cat "$DOH_STATE" 2>/dev/null)" in active|active_vpn|time) return 0 ;; esac
    fi
    doh_apply
}

# One line on where encrypted DNS stands after a save; status 1 if it failed.
doh_save_summary(){
    case "$(cat "$DOH_STATE" 2>/dev/null)" in
        active|active_vpn) echo "$(sdns_name) active" ;;
        time) echo "$(sdns_name) waits for the router clock (NTP)" ;;
        fallback|starting) echo "$(sdns_name) servers not answering yet, normal DNS for now (retry every 2 min)" ;;
        *) echo "$(sdns_name) failed: ${DOH_ERR:-see the log above}"; return 1 ;;
    esac
}

# Cron every 2 minutes while DoH is on.
do_doh_check(){
    lock_busy && return 0
    lock_acquire || return 0
    if ! doh_enabled; then
        doh_apply
        cru d awg_doh 2>/dev/null
        lock_release
        status_write
        return 0
    fi
    for _df in "$RUN_DIR"/doh.*.log; do
        [ -f "$_df" ] && [ "$(wc -c < "$_df")" -gt 65536 ] && tail -n 50 "$_df" > "$_df.tmp" && mv -f "$_df.tmp" "$_df"
    done
    if { [ "$(sdns_proto)" = dot ] && [ -z "$(stubby_bin)" ]; } || { [ "$(sdns_proto)" = doh ] && ! have "$DOH_BIN"; }; then
        # Removed behind our back: no opkg runs from cron, Apply reinstalls.
        [ "$(cat "$DOH_STATE" 2>/dev/null)" = error ] ||
            log_msg "ERROR: $(sdns_name): the local proxy is missing, normal DNS in use (press Apply to reinstall it)"
        doh_deactivate
        doh_state_set error
        lock_release
        status_write
        return 0
    elif [ ! -f "$DOH_WANTED" ] || ! doh_listening; then
        log_msg "$(sdns_name): the local proxy is not running, restarting it"
        doh_proxy_start
    fi
    if [ "$(nvram_get_safe ntp_ready)" != 1 ]; then
        doh_state_set time
    elif doh_in_use; then
        if [ -f "$DOH_ACTIVE" ] && ! doh_conf_applied; then
            log_msg "WARNING: $(sdns_name): dnsmasq lost the encrypted DNS servers (another dnsmasq.postconf?), restarting dnsmasq"
            postconf_hook_ok || hooks_install
            dnsmasq_restart_idle
            wait_for 10 doh_conf_applied
        fi
        if doh_reachable; then
            echo 0 > "$DOH_FAILS"
            doh_state_set "$(doh_active_state)"
        else
            _dfails=$(( $(cat "$DOH_FAILS" 2>/dev/null || echo 0) + 1 ))
            echo "$_dfails" > "$DOH_FAILS"
            if [ "$_dfails" -ge 2 ]; then
                log_msg "WARNING: $(sdns_name): servers unreachable twice in a row, back to the normal DNS for now"
                doh_deactivate
                doh_state_set fallback
            fi
        fi
    else
        doh_switch
    fi
    lock_release
    status_write
}

# Called by /jffs/scripts/dnsmasq.postconf with the freshly generated
# dnsmasq.conf, synchronously, before dnsmasq starts. Must never break it.
do_dnsmasq_postconf(){ # do_dnsmasq_postconf <dnsmasq.conf>
    [ -f "$1" ] && [ -f "$DOH_ACTIVE" ] && [ -s "$DOH_SERVERS" ] || return 0
    # Upstreams given by address (server=1.2.3.4, also from dnsmasq.conf.add)
    # would get queries past DoH; server=/domain/... lines stay.
    awk -v sf="$DOH_SERVERS" '
        /^servers-file=/ { if (!done) print "servers-file=" sf; done = 1; next }
        /^resolv-file=/ { next }
        /^server=/ && !/^server=\// { next }
        /^no-resolv$/ { nr = 1 }
        { print }
        END { if (!nr) print "no-resolv"; if (!done) print "servers-file=" sf }' "$1" > "$1.awg" &&
        dns_guard_lines >> "$1.awg" &&
        cat "$1.awg" > "$1"
    rm -f "$1.awg"
    return 0
}

# =============================================================
# Firewall
# All rules live in our own chains; teardown = unhook + flush + delete.
# =============================================================

ipt_init(){
    [ -n "$IPT_INIT" ] && return 0
    IPT_INIT=1
    # -w (wait for the xtables lock) appeared in iptables 1.4.20; some
    # Merlin builds still ship 1.4.15, which rejects it outright.
    IPT_W=""
    iptables -w 5 -L INPUT -n >/dev/null 2>&1 && IPT_W="-w 5"
    IP6T=0
    have ip6tables && IP6T=1
}

ipt(){ iptables $IPT_W "$@"; }
ip6t(){ [ "$IP6T" = 1 ] && ip6tables $IPT_W "$@"; }

chain_reset(){ # chain_reset <ipt|ip6t> <table> <chain>
    "$1" -t "$2" -N "$3" 2>/dev/null || "$1" -t "$2" -F "$3"
}

# hook add|del <ipt|ip6t> <table> <parent> <I|A> <chain> [match...]
hook(){
    _ha=$1 _hc=$2 _ht=$3 _hp=$4 _hpos=$5 _hch=$6
    shift 6
    if [ "$_ha" = add ]; then
        "$_hc" -t "$_ht" -C "$_hp" "$@" -j "$_hch" 2>/dev/null ||
            "$_hc" -t "$_ht" "-$_hpos" "$_hp" "$@" -j "$_hch"
    else
        _hn=0
        while [ "$_hn" -lt 10 ] && "$_hc" -t "$_ht" -D "$_hp" "$@" -j "$_hch" 2>/dev/null; do
            _hn=$((_hn + 1))
        done
    fi
}

fw_hooks(){ # add|del
    hook "$1" ipt  filter INPUT       I AWG_IN  -i awg+
    hook "$1" ipt  filter FORWARD     I AWG_FWD
    hook "$1" ipt  filter FORWARD     I AWG_BLK -i br+
    hook "$1" ipt  mangle PREROUTING  A AWG     -i br+
    hook "$1" ipt  mangle FORWARD     A AWG_MSS
    hook "$1" ipt  nat    POSTROUTING I AWG_NAT -o awg+
    [ "$1" = del ] || [ "$IPV6_ON" = 1 ] && hook "$1" ip6t filter FORWARD I AWG6 -i br+
    return 0
}

FW_CHAINS="filter:AWG_IN filter:AWG_FWD filter:AWG_BLK mangle:AWG mangle:AWG_GEO mangle:AWG_MSS nat:AWG_NAT"

# Remove rules left behind by <= 1.6.0 (rules were added straight to the
# built-in chains, and ip rules by source address).
fw_legacy_cleanup(){
    _ri=$(ip -4 addr show br0 2>/dev/null | awk '/inet /{ sub(/\/.*/, "", $2); print $2; exit }')
    _ln=$(ip -4 route show dev br0 2>/dev/null | awk '$1 ~ /\// { print $1; exit }')
    {
        echo "filter INPUT -i $IFACE -j ACCEPT"
        echo "filter FORWARD -i $IFACE -j ACCEPT"
        echo "filter FORWARD -o $IFACE -j ACCEPT"
        echo "filter FORWARD -o $IFACE -p udp --dport 443 -j REJECT"
        echo "filter FORWARD -i br0 -p tcp --dport 853 -j REJECT"
        for _d in $DOH_IPS; do
            echo "filter FORWARD -i br0 -d $_d -p tcp --dport 443 -j REJECT"
            echo "filter FORWARD -i br0 -d $_d -p udp --dport 443 -j REJECT"
        done
        echo "mangle FORWARD -o $IFACE -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu"
        echo "mangle FORWARD -i $IFACE -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu"
        echo "mangle PREROUTING -j AWG"
        echo "nat POSTROUTING -o $IFACE -j MASQUERADE"
        [ -n "$_ln" ] && echo "nat POSTROUTING -s $_ln -o $IFACE -j MASQUERADE"
        if [ -n "$_ri" ]; then
            echo "nat PREROUTING -i br0 -p udp --dport 53 -j DNAT --to $_ri"
            echo "nat PREROUTING -i br0 -p tcp --dport 53 -j DNAT --to $_ri"
        fi
    } | while read -r _t _rule; do
        # shellcheck disable=SC2086
        ipt -t "$_t" -D $_rule 2>/dev/null
    done
    ip6t -D FORWARD -i br0 -o "$IFACE" -j REJECT --reject-with icmp6-adm-prohibited 2>/dev/null
    ip6t -D FORWARD -i "$IFACE" -o br0 -j REJECT --reject-with icmp6-adm-prohibited 2>/dev/null
    _n=0; while [ "$_n" -lt 50 ] && ip rule del prio 97 lookup main 2>/dev/null; do _n=$((_n + 1)); done
    _n=0; while [ "$_n" -lt 50 ] && ip rule del prio 99 lookup "$RT_TABLE" 2>/dev/null; do _n=$((_n + 1)); done
    _n=0; while [ "$_n" -lt 10 ] && ip rule del fwmark "$MARK" 2>/dev/null; do _n=$((_n + 1)); done
    rm -rf "$GEO_DIR/domains" "$AWG_DIR/clients.list" "$SYS_ROOT/tmp/.awg_lock" "$SYS_ROOT/tmp/.awg_geo_update_running"
}

fw_teardown(){
    ipt_init
    fw_hooks del
    for _c in $FW_CHAINS; do
        ipt -t "${_c%%:*}" -F "${_c#*:}" 2>/dev/null
    done
    for _c in $FW_CHAINS; do
        ipt -t "${_c%%:*}" -X "${_c#*:}" 2>/dev/null
    done
    ip6t -F AWG6 2>/dev/null
    ip6t -X AWG6 2>/dev/null
    fw_legacy_cleanup
    rules_del
}

rules_del(){
    for _rt in 300 301 302 303 304 305 306 307 400 401 402 403 404 405 406 407; do
        _n=0; while [ "$_n" -lt 50 ] && ip rule del lookup "$_rt" 2>/dev/null; do _n=$((_n + 1)); done
    done
    # <= 2.0.x marked with mask 0x100
    _n=0; while [ "$_n" -lt 10 ] && ip rule del fwmark 0x100/0x100 2>/dev/null; do _n=$((_n + 1)); done
}

# Marked traffic -> the tunnel's policy table (which failover may point at
# the backup tunnel); traffic from a tunnel address -> its own table.
rules_add(){
    rules_del
    for _t in $(tunnel_ids); do
        _rb=$(tun_backup "$_t")
        tun_select "$_t"
        # a down tunnel keeps its mark rule when a backup can carry its traffic
        iface_exists || [ -n "$_rb" ] || continue
        ip rule add fwmark "$MARK/$MARK_MASK" lookup "$RT_TABLE" prio "$PRIO_MARK"
        _a=$(iface_addr4)
        [ -n "$_a" ] && ip rule add from "$_a" lookup "$RT_OWN" prio "$PRIO_SRC"
    done
    tun_select t0
    return 0
}

# Subnets that must never be sent into the tunnel: everything directly
# connected (LAN, guest networks, the WAN-side modem subnet).
local_subnets(){
    ip -4 route show table main scope link 2>/dev/null | awk -v ifc="$IFACE" '
        $1 ~ /^[0-9.]+(\/[0-9]+)?$/ {
            dev = ""; for (i = 2; i < NF; i++) if ($i == "dev") dev = $(i + 1)
            net = ($1 ~ /\//) ? $1 : $1 "/32"
            if (dev != ifc && !seen[net]++) print net
        }'
}

endpoint_ip(){
    "$AWG_BIN" show "$IFACE" endpoints 2>/dev/null | awk '{ print $2; exit }' | sed 's/:[0-9]*$//; s/^\[//; s/\]$//'
}

# Device rule list from the awg_clients setting: "ip,name,policy,mac,tunnel;..."
# Prints "policy match-kind match-value tunnel name" lines for valid entries,
# direct ones first so an explicit Direct always wins.
clients_rules(){
    # The trailing echo matters: without a final newline `read` drops the
    # last device.
    _crt=$(tunnel_ids | tr '\n' ' ')
    _crd=$(default_tunnel)
    { setting awg_clients; echo; } | tr ';' '\n' | while IFS=',' read -r _ip _name _pol _mac _tun; do
        _tun=$(printf '%s' "$_tun" | tr -d ' \r')
        case " $_crt" in *" ${_tun:-none} "*) ;; *) _tun=$_crd ;; esac
        _ip=$(printf '%s' "$_ip" | tr -d ' \r')
        _pol=$(printf '%s' "$_pol" | tr -d ' \r')
        _mac=$(printf '%s' "$_mac" | tr -d ' \r')
        [ -n "$_ip$_mac" ] || continue
        case "$_pol" in vpn_all|vpn_geo|direct) ;; *) _pol=vpn_all ;; esac
        if [ -n "$_mac" ] && is_mac "$_mac"; then
            echo "$_pol mac $_mac $_tun ${_name:-$_ip}"
        elif is_cidr4 "$_ip"; then
            echo "$_pol ip $_ip $_tun ${_name:-$_ip}"
        else
            log_msg "WARNING: device rule skipped, bad IP/MAC: ip='$_ip' mac='$_mac'"
        fi
    done | awk '$1 == "direct" { print; next } { rest[++n] = $0 } END { for (i = 1; i <= n; i++) print rest[i] }'
}

match_args(){ # match_args <kind> <value>
    if [ "$1" = mac ]; then echo "-m mac --mac-source $2"; else echo "-s $2"; fi
}

dnsmasq_bin(){ if [ -x "$SYS_ROOT/usr/sbin/dnsmasq" ]; then echo "$SYS_ROOT/usr/sbin/dnsmasq"; else echo dnsmasq; fi; }

vpn_dns_stop(){
    [ -f "$VPN_DNS_PID" ] || return 0
    kill "$(cat "$VPN_DNS_PID")" 2>/dev/null
    rm -f "$VPN_DNS_PID"
}

# Second dnsmasq for "VPN (all)" devices (scope "VPN"): upstream = the
# encrypted DNS proxies, same domain rules (ipset=) as the main one; LAN
# names and reverse lookups are asked from the main dnsmasq.
vpn_dns_start(){
    vpn_dns_stop
    _vld=$(nvram_get_safe lan_domain)
    {
        echo "# AmneziaWG: DNS for \"VPN (all)\" devices on the encrypted DNS, generated"
        echo "port=$VPN_DNS_PORT"
        echo "interface=br*"
        echo "bind-dynamic"
        echo "no-resolv"
        echo "servers-file=$DOH_SERVERS"
        echo "cache-size=1500"
        echo "no-negcache"
        echo "edns-packet-max=1232"
        echo "pid-file=$VPN_DNS_PID"
        echo "user=nobody"
        echo "server=//127.0.0.1"
        [ -n "$_vld" ] && echo "server=/$_vld/127.0.0.1"
        echo "server=/in-addr.arpa/127.0.0.1"
        [ -s "$DNSMASQ_AWG_CONF" ] && echo "conf-file=$DNSMASQ_AWG_CONF"
    } > "$VPN_DNS_CONF"
    if ! _vde=$("$(dnsmasq_bin)" -C "$VPN_DNS_CONF" 2>&1); then
        log_msg "ERROR: DNS for VPN (all) devices: dnsmasq did not start: $_vde"
        return 1
    fi
}

# Every LAN DNS query goes to the router, so the domain rules see it (also
# from devices with their own DNS server set). With the VPN dnsmasq running,
# "VPN (all)" devices go to that one.
dns_redirects(){ # dns_redirects <vpn dnsmasq 0|1> <default policy> <device rules>
    if [ "$1" = 1 ]; then
        while read -r _pol _kind _val _tun _name; do
            [ -n "$_pol" ] || continue
            _port=53
            [ "$_pol" = vpn_all ] && _port=$VPN_DNS_PORT
            _m=$(match_args "$_kind" "$_val")
            for _pr in udp tcp; do
                # shellcheck disable=SC2086
                ipt -t nat -A AWG_DNS $_m -p "$_pr" --dport 53 -j REDIRECT --to-ports "$_port"
            done
        done <<EOF
$3
EOF
        ipt -A AWG_LDNS -p udp --dport "$VPN_DNS_PORT" -j ACCEPT
        ipt -A AWG_LDNS -p tcp --dport "$VPN_DNS_PORT" -j ACCEPT
    fi
    _port=53
    [ "$1" = 1 ] && [ "$2" = vpn_all ] && _port=$VPN_DNS_PORT
    ipt -t nat -A AWG_DNS -p udp --dport 53 -j REDIRECT --to-ports "$_port"
    ipt -t nat -A AWG_DNS -p tcp --dport 53 -j REDIRECT --to-ports "$_port"
}

# =============================================================
# DNS interception (independent of the tunnel)
# Every LAN device's DNS goes to the router while the tunnel's routing needs
# it (some VPN policy: the domain ipsets are filled from dnsmasq's answers)
# and while encrypted DNS covers the whole network, tunnel running or not.
# =============================================================

dns_intercept_wanted(){
    [ -f "$DOH_ACTIVE" ] && return 0
    [ "$(cat "$DNS_ENFORCE" 2>/dev/null)" = 1 ] && iface_exists
}

dns_intercept_off(){
    hook del ipt nat PREROUTING I AWG_DNS -i br+
    hook del ipt filter FORWARD I AWG_DNSF -i br+
    hook del ipt filter INPUT I AWG_LDNS -i br+
    hook del ip6t filter FORWARD I AWG_DNS6 -i br+
    for _dc in nat:AWG_DNS filter:AWG_DNSF filter:AWG_LDNS; do
        ipt -t "${_dc%%:*}" -F "${_dc#*:}" 2>/dev/null
        ipt -t "${_dc%%:*}" -X "${_dc#*:}" 2>/dev/null
    done
    ip6t -F AWG_DNS6 2>/dev/null
    ip6t -X AWG_DNS6 2>/dev/null
    return 0
}

# Lock should be held.
dns_intercept_apply(){
    ipt_init
    if ! dns_intercept_wanted; then
        dns_intercept_off
        return 0
    fi
    chain_reset ipt nat AWG_DNS
    chain_reset ipt filter AWG_DNSF
    chain_reset ipt filter AWG_LDNS
    # DoT and DoQ refused, DoH to the best-known resolvers too (their names
    # get NXDOMAIN from dnsmasq): clients fall back to plain DNS.
    ipt -A AWG_DNSF -p tcp --dport 853 -j REJECT
    ipt -A AWG_DNSF -p udp --dport 853 -j REJECT
    for _d in $DOH_IPS; do
        ipt -A AWG_DNSF -d "$_d" -p tcp --dport 443 -j REJECT
        ipt -A AWG_DNSF -d "$_d" -p udp --dport 443 -j REJECT
    done
    _div=0 _did="" _dir=""
    if [ -f "$VPN_DNS_PID" ] && iface_exists; then
        _div=1
        _did=$(setting awg_default_policy)
        _dir=$(clients_rules)
    fi
    dns_redirects "$_div" "$_did" "$_dir"
    hook add ipt nat PREROUTING I AWG_DNS -i br+
    hook add ipt filter INPUT I AWG_LDNS -i br+
    # first in FORWARD: the rejects must come before the tunnel's "-o awg0 -j ACCEPT"
    hook del ipt filter FORWARD I AWG_DNSF -i br+
    hook add ipt filter FORWARD I AWG_DNSF -i br+
    # DNS can only be redirected over IPv4: DNS, DoT and DoQ to servers outside
    # are refused over IPv6, devices then ask over IPv4 and get redirected.
    _div6=$(nvram_get_safe ipv6_service)
    if [ "$IP6T" = 1 ] && [ -n "$_div6" ] && [ "$_div6" != disabled ] && chain_reset ip6t filter AWG_DNS6; then
        for _p6 in "udp 53" "tcp 53" "tcp 853" "udp 853"; do
            # shellcheck disable=SC2086
            ip6t -A AWG_DNS6 -p ${_p6% *} --dport ${_p6#* } -j REJECT --reject-with icmp6-adm-prohibited
        done
        hook del ip6t filter FORWARD I AWG_DNS6 -i br+
        hook add ip6t filter FORWARD I AWG_DNS6 -i br+
    fi
    return 0
}

# List update schedule: off | 1h | 3h | 12h | 1d | 3d (older settings:
# awg_geo_autoupdate=1 = daily at 04:00).
geo_cron_set(){
    cru d awg_geo_update 2>/dev/null
    _gi=$(setting awg_geo_update_interval)
    [ -z "$_gi" ] && [ "$(setting awg_geo_autoupdate)" = 1 ] && _gi=1d
    case "$_gi" in
        1h)  _gc="13 * * * *" ;;
        3h)  _gc="13 */3 * * *" ;;
        12h) _gc="13 */12 * * *" ;;
        1d)  _gc="0 4 * * *" ;;
        3d)  _gc="0 4 */3 * *" ;;
        *)   return 0 ;;
    esac
    cru a awg_geo_update "$_gc $SELF update_geo"
}

# Build all chains from the current settings. Lock must be held.
fw_apply(){
    ipt_init
    settings_load
    IPV6_ON=0
    _v6=$(nvram_get_safe ipv6_service)
    [ -n "$_v6" ] && [ "$_v6" != disabled ] && [ "$IP6T" = 1 ] && IPV6_ON=1

    _default=$(setting awg_default_policy)
    case "$_default" in vpn_all|vpn_geo|direct) ;; *) _default=direct ;; esac
    _rules=$(clients_rules)
    _need_geo=0
    { [ "$_default" = vpn_geo ] || printf '%s\n' "$_rules" | grep -q '^vpn_geo '; } && _need_geo=1
    # Whenever anything is tunnelled, LAN DNS must go through dnsmasq (the
    # domain ipsets are filled from its answers).
    _enforce_dns=0
    { [ "$_default" != direct ] || printf '%s\n' "$_rules" | grep -q '^vpn_'; } && _enforce_dns=1
    # "always direct" matters only when something is tunnelled; "block" always
    _need_direct=0
    [ "$_enforce_dns" = 1 ] && mode_has_lists direct && _need_direct=1
    _need_block=0
    mode_has_lists block && _need_block=1

    sets_ensure
    GEO_CIDRS=0 DCIDRS=0 BCIDRS=0
    [ "$SET_OK" = 1 ] || _need_geo=0
    [ "$DSET_OK" = 1 ] || _need_direct=0
    [ "$BSET_OK" = 1 ] || _need_block=0
    # VPN lists: every running tunnel fills its own sets from its sections
    _vpn_tuns=""
    if [ "$_need_geo" = 1 ]; then
        for _t in $(tunnel_ids); do
            tun_up "$_t" || continue
            [ "$_t" = t0 ] || mode_has_lists vpn "$_t" || continue
            tun_select "$_t"
            # shellcheck disable=SC2046
            _gc=$(net_set_rebuild "$TSET_GEO" $(mode_net_files vpn "$_t"))
            GEO_CIDRS=$((GEO_CIDRS + ${_gc:-0}))
            _vpn_tuns="$_vpn_tuns $_t"
        done
        tun_select t0
    else
        run_ipset flush "$SET_GEO" 2>/dev/null
    fi
    # shellcheck disable=SC2046
    if [ "$_need_direct" = 1 ]; then DCIDRS=$(net_set_rebuild "$SET_DGEO" $(mode_net_files direct))
    else run_ipset flush "$SET_DGEO" 2>/dev/null; run_ipset flush "$SET_DDNS" 2>/dev/null; fi
    # shellcheck disable=SC2046
    if [ "$_need_block" = 1 ]; then BCIDRS=$(net_set_rebuild "$SET_BGEO" $(mode_net_files block))
    else run_ipset flush "$SET_BGEO" 2>/dev/null; fi

    for _c in $FW_CHAINS; do chain_reset ipt "${_c%%:*}" "${_c#*:}"; done

    # --- filter: nothing from the tunnel side may open connections to the
    # router or into the LAN; replies are fine. QUIC is refused into the
    # tunnel so browsers fall back to TCP (no PMTU blackhole for UDP/443).
    # The DoT/DoH rejects must come before "-o awg0 -j ACCEPT".
    ipt -A AWG_IN -m state --state RELATED,ESTABLISHED -j ACCEPT
    ipt -A AWG_IN -j DROP
    ipt -A AWG_FWD -o awg+ -p udp --dport 443 -j REJECT
    ipt -A AWG_FWD -i awg+ -m state --state RELATED,ESTABLISHED -j ACCEPT
    ipt -A AWG_FWD -i awg+ -j DROP
    ipt -A AWG_FWD -o awg+ -j ACCEPT

    # --- nat / mangle basics
    ipt -t nat -A AWG_NAT -j MASQUERADE
    ipt -t mangle -A AWG_MSS -o awg+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    ipt -t mangle -A AWG_MSS -i awg+ -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu

    # --- policy marks: exclusions first
    ipt -t mangle -A AWG -m addrtype --dst-type LOCAL -j RETURN
    for _n in $(local_subnets); do
        ipt -t mangle -A AWG -d "$_n" -j RETURN
    done
    ipt -t mangle -A AWG -d 224.0.0.0/4 -j RETURN
    ipt -t mangle -A AWG -p udp -m multiport --dports 67,68,123 -j RETURN
    # every server's own address stays outside the tunnels
    for _t in $(tunnel_ids); do
        tun_select "$_t"
        iface_exists || continue
        _ep=$(endpoint_ip)
        is_ipv4 "$_ep" && ipt -t mangle -A AWG -d "$_ep" -j RETURN
    done
    tun_select t0
    # "always direct" beats every device policy, "VPN (all)" included
    if [ "$_need_direct" = 1 ]; then
        ipt -t mangle -A AWG -m set --match-set "$SET_DGEO" dst -j RETURN
        ipt -t mangle -A AWG -m set --match-set "$SET_DDNS" dst -j RETURN
    fi
    [ "$_need_block" = 1 ] && ipt -A AWG_BLK -m set --match-set "$SET_BGEO" dst -j REJECT

    # Each tunnel's sets mark for that tunnel; with several tunnels the first
    # match wins (RETURN), a single tunnel keeps the old two rules.
    _dns6_sets=""
    for _t in $_vpn_tuns; do
        tun_select "$_t"
        for _gs in "$TSET_GEO" "$TSET_DNS"; do
            ipt -t mangle -A AWG_GEO -m set --match-set "$_gs" dst -j MARK --set-xmark "$MARK/$MARK_MASK"
            [ "$_vpn_tuns" = " t0" ] || ipt -t mangle -A AWG_GEO -m set --match-set "$_gs" dst -j RETURN
        done
        _dns6_sets="$_dns6_sets $TSET_DNS6"
    done
    tun_select t0

    # Per-device rules. Every device ends in its own RETURN: MARK does not
    # stop the chain, so without it a "VPN (geo)" device fell through to a
    # "VPN (all)" default rule and got all of its traffic tunnelled.
    _devs=0
    _v6_rules=""
    while read -r _pol _kind _val _tun _name; do
        [ -n "$_pol" ] || continue
        _m=$(match_args "$_kind" "$_val")
        case "$_pol" in
            direct)
                # shellcheck disable=SC2086
                ipt -t mangle -A AWG $_m -j RETURN ;;
            vpn_all)
                # shellcheck disable=SC2086
                ipt -t mangle -A AWG $_m -j MARK --set-xmark "$(tun_mark "$_tun")/$MARK_MASK"
                # shellcheck disable=SC2086
                ipt -t mangle -A AWG $_m -j RETURN ;;
            vpn_geo)
                if [ "$_need_geo" = 1 ]; then
                    # shellcheck disable=SC2086
                    ipt -t mangle -A AWG $_m -j AWG_GEO
                else
                    log_msg "WARNING: geo routing unavailable, $_name goes direct"
                fi
                # shellcheck disable=SC2086
                ipt -t mangle -A AWG $_m -j RETURN ;;
        esac
        [ "$_kind" = mac ] && _v6_rules="$_v6_rules$_pol $_val
"
        _devs=$((_devs + 1))
        log_msg "Route: $_name -> $_pol"
    done <<EOF
$_rules
EOF

    case "$_default" in
        vpn_all)
            ipt -t mangle -A AWG -j MARK --set-xmark "$(tun_mark "$(default_tunnel)")/$MARK_MASK" ;;
        vpn_geo)
            [ "$_need_geo" = 1 ] && ipt -t mangle -A AWG -j AWG_GEO ;;
    esac
    log_msg "Default policy: $_default"

    fw_apply_ipv6 "$_default" "$_v6_rules" "$_need_geo" "$_need_direct" "$_dns6_sets"
    fw_hooks add
    rules_add

    _modes=""
    for _t in $_vpn_tuns; do _modes="$_modes vpn:$_t"; done
    [ "$_need_direct" = 1 ] && _modes="$_modes direct"
    [ "$_need_block" = 1 ] && _modes="$_modes block"
    dnsmasq_sync "$_modes" "$_enforce_dns"

    # Encrypted DNS for the VPN part: "VPN (all)" devices get their own dnsmasq
    # on top of the proxies. Redirects only once it really runs.
    if [ -f "$DOH_VPN" ] && { [ "$_default" = vpn_all ] || printf '%s\n' "$_rules" | grep -q '^vpn_all '; }; then
        vpn_dns_start || vpn_dns_stop
    else
        vpn_dns_stop
    fi
    echo "$_enforce_dns" > "$DNS_ENFORCE"
    dns_intercept_apply

    geo_cron_set
    printf 'GEO_CIDRS=%s\nDOMAINS=%s\nDEVICES=%s\nDIRECT_ENTRIES=%s\nBLOCK_ENTRIES=%s\n' "${GEO_CIDRS:-0}" \
        "${DOMAIN_COUNT:-0}" "$_devs" $((DCIDRS + DDOMAINS)) $((BCIDRS + BDOMAINS)) > "$COUNTS_FILE"
    log_msg "Firewall applied: $_devs device rules, ${GEO_CIDRS:-0} GeoIP ranges, ${DOMAIN_COUNT:-0} domains$(
        [ "$_need_direct" = 1 ] && echo ", direct: $((DCIDRS + DDOMAINS))")$(
        [ "$_need_block" = 1 ] && echo ", blocked: $((BCIDRS + BDOMAINS))")"
    return 0
}

# IPv6 never goes into the tunnel (it is IPv4-only), so without this a
# dual-stack client reaches tunnelled sites directly over IPv6. Refuse IPv6
# forwarding where IPv4 would have used the tunnel; clients then fall back
# to IPv4 (Happy Eyeballs) and take the VPN path. Device rules can only be
# matched by MAC here (their IPv4 address means nothing to IPv6).
fw_apply_ipv6(){ # <default> <"policy mac" lines> <need_geo> <need_direct> <VPN dns6 sets>
    [ "$IPV6_ON" = 1 ] || return 0
    chain_reset ip6t filter AWG6 || return 0
    _rej="-j REJECT --reject-with icmp6-adm-prohibited"
    ip6t -A AWG6 -o br+ -j RETURN
    [ "$4" = 1 ] && [ "$SET6_OK" = 1 ] && ip6t -A AWG6 -m set --match-set "$SET_DDNS6" dst -j RETURN
    while read -r _pol _mac; do
        [ -n "$_pol" ] || continue
        case "$_pol" in
            direct) ip6t -A AWG6 -m mac --mac-source "$_mac" -j RETURN ;;
            vpn_all) ip6t -A AWG6 -m mac --mac-source "$_mac" $_rej ;;
            vpn_geo)
                if [ "$SET6_OK" = 1 ] && [ "$3" = 1 ]; then
                    for _s6 in $5; do
                        # shellcheck disable=SC2086
                        ip6t -A AWG6 -m mac --mac-source "$_mac" -m set --match-set "$_s6" dst $_rej
                    done
                fi
                ip6t -A AWG6 -m mac --mac-source "$_mac" -j RETURN ;;
        esac
    done <<EOF
$2
EOF
    case "$1" in
        vpn_all) ip6t -A AWG6 $_rej ;;
        vpn_geo)
            if [ "$SET6_OK" = 1 ] && [ "$3" = 1 ]; then
                for _s6 in $5; do
                    # shellcheck disable=SC2086
                    ip6t -A AWG6 -m set --match-set "$_s6" dst $_rej
                done
            fi ;;
    esac
    log_msg "IPv6 leak guard applied"
}

flush_conntrack(){
    # Existing NAT bindings would keep already-open connections on the old
    # path; dropping them makes clients reconnect through the new one.
    have conntrack && conntrack -F >/dev/null 2>&1
    return 0
}

rp_filter_set(){
    # Replies come back on awg0 for addresses the main table routes via WAN:
    # strict reverse-path filtering would drop them. The max of all/<iface>
    # is used, so loosening "all" is enough.
    _f="$SYS_ROOT/proc/sys/net/ipv4/conf/all/rp_filter"
    [ -f "$_f" ] || return 0
    [ -f "$RP_SAVE" ] || cat "$_f" > "$RP_SAVE" 2>/dev/null
    echo 2 > "$_f" 2>/dev/null
}

rp_filter_restore(){
    _f="$SYS_ROOT/proc/sys/net/ipv4/conf/all/rp_filter"
    if [ -f "$RP_SAVE" ]; then
        cat "$RP_SAVE" > "$_f" 2>/dev/null
        rm -f "$RP_SAVE"
    elif [ -f "$SYS_ROOT/tmp/.awg_rp_all" ]; then           # saved by <= 1.6.0
        cat "$SYS_ROOT/tmp/.awg_rp_all" > "$_f" 2>/dev/null
    fi
    rm -f "$SYS_ROOT/tmp/.awg_rp_all" "$SYS_ROOT/tmp/.awg_rp_awg0" "$SYS_ROOT/tmp/.awg_rp_br0"
}

# =============================================================
# Tunnel
# =============================================================

daemon_start(){
    [ -x "$AWG_GO" ] || chmod 755 "$AWG_GO" 2>/dev/null
    [ -x "$AWG_GO" ] || { log_msg "ERROR: $AWG_GO not found"; return 1; }
    [ -x "$AWG_BIN" ] || { log_msg "ERROR: $AWG_BIN not found"; return 1; }

    modprobe tun 2>/dev/null
    [ -d "$SYS_ROOT/dev/net" ] || mkdir -p "$SYS_ROOT/dev/net"
    [ -c "$SYS_ROOT/dev/net/tun" ] || mknod "$SYS_ROOT/dev/net/tun" c 10 200
    chmod 600 "$SYS_ROOT/dev/net/tun" 2>/dev/null

    # A loaded vanilla in-kernel "wireguard" module (stock WireGuard, no
    # AmneziaWG obfuscation) can be picked up instead of userspace mode,
    # silently dropping every Jc/S/H/I field. Keep it out of the way.
    if lsmod 2>/dev/null | grep -q '^wireguard '; then
        rmmod wireguard 2>/dev/null
    fi
    mkdir -p "$SYS_ROOT/etc/modprobe.d" 2>/dev/null &&
        echo "blacklist wireguard" > "$SYS_ROOT/etc/modprobe.d/blacklist-wireguard.conf" 2>/dev/null

    mkdir -p "$SYS_ROOT/var/run/amneziawg"
    # Bound the Go heap: under sustained load amneziawg-go on 32-bit ARM
    # dies with "fatal error: runtime: out of memory" (address space, not a
    # kernel OOM). LOG_LEVEL=error keeps the daemon's stderr (where the Go
    # runtime writes that fatal error) in $DAEMON_LOG instead of /dev/null.
    _mem=$(awk '/^MemTotal:/{ print $2 }' "$SYS_ROOT/proc/meminfo" 2>/dev/null)
    _lim=200
    if [ -n "$_mem" ]; then
        _lim=$((_mem * 2 / 5 / 1024))
        [ "$_lim" -lt 64 ] && _lim=64
    fi
    [ -f "$DAEMON_LOG" ] && [ "$(wc -c < "$DAEMON_LOG")" -gt 65536 ] && tail -c 16384 "$DAEMON_LOG" > "$DAEMON_LOG.tmp" && mv -f "$DAEMON_LOG.tmp" "$DAEMON_LOG"
    LOG_LEVEL=error GOMEMLIMIT="${_lim}MiB" GOGC=20 "$AWG_GO" "$IFACE" >> "$DAEMON_LOG" 2>&1 &
    if ! wait_for 10 iface_exists; then
        log_msg "ERROR: amneziawg-go did not create $IFACE: $(tail -n 3 "$DAEMON_LOG" 2>/dev/null | tr '\n' ' ')"
        return 1
    fi
    return 0
}

daemon_gone(){ ! pidof amneziawg-go >/dev/null 2>&1; }

# daemon_stop [all]: this tunnel's daemon exits with its interface; "all"
# (or a single-tunnel setup) also kills whatever amneziawg-go is left.
daemon_stop(){
    ip link set "$IFACE" down 2>/dev/null
    ip link del "$IFACE" 2>/dev/null
    if { [ "$1" = all ] || ! have_extra_tunnels; } && pidof amneziawg-go >/dev/null 2>&1; then
        killall amneziawg-go 2>/dev/null
        wait_for 5 daemon_gone ||
            killall -9 amneziawg-go 2>/dev/null
    fi
    rm -f "$SYS_ROOT/var/run/amneziawg/$IFACE.sock"
}

iface_configure(){
    # A freshly re-created interface has rejected the very first setconf
    # with "Protocol not supported" on a watchdog restart; one retry after
    # a short pause has always been enough.
    _try=0
    while :; do
        _try=$((_try + 1))
        _err=$("$AWG_BIN" setconf "$IFACE" "$CONF" 2>&1) && break
        if [ "$_try" -ge 2 ]; then
            log_msg "ERROR: awg setconf failed: ${_err:-no output}"
            return 1
        fi
        log_msg "WARNING: awg setconf failed (${_err:-no output}), retrying"
        sleep 2
    done
    ADDRESS="" MTU=""
    # shellcheck disable=SC1090
    [ -f "$IFACE_ENV" ] && . "$IFACE_ENV"
    for _a in $ADDRESS; do
        ip addr add "$_a" dev "$IFACE" 2>/dev/null
    done
    [ -n "$ADDRESS" ] || log_msg "WARNING: no IPv4 tunnel address set"
    ip link set "$IFACE" mtu "${MTU:-$MTU_DEFAULT}"
    ip link set "$IFACE" up
    ip route replace default dev "$IFACE" table "$RT_TABLE"
    ip route replace default dev "$IFACE" table "$RT_OWN"
    rm -f "$RUN_DIR/failover_$TUN"
}

# tunnel_up <manual|auto>: lock must be held
tunnel_up(){
    if [ -f "$NO_AUTOSTART_FLAG" ] && [ "$1" = auto ]; then
        log_msg "Start skipped: package update in progress"
        return 0
    fi
    if iface_exists; then
        log_msg "Already running"
        return 0
    fi
    settings_reload
    tun_select t0
    gen_config || return 1
    if ! br0_has_ip; then
        log_msg "Waiting for the LAN bridge (br0)..."
        wait_for 30 br0_has_ip || { log_msg "ERROR: br0 has no IP address"; return 1; }
    fi
    daemon_start || { daemon_stop; return 1; }
    iface_configure || { daemon_stop; return 1; }
    rm -f "$DATA_FILE" "$RX_LAST"
    # Extra servers: one that does not come up is logged and left down, the
    # others keep working.
    for _t in $(tunnel_ids); do
        [ "$_t" = t0 ] && continue
        tun_select "$_t"
        rm -f "$DATA_FILE" "$RX_LAST"
        if gen_config && daemon_start && iface_configure; then
            log_msg "Tunnel '$(tun_name "$_t")' ($IFACE) started"
        else
            log_msg "ERROR: tunnel '$(tun_name "$_t")' ($IFACE) did not start"
            daemon_stop
        fi
    done
    tun_select t0
    rp_filter_set
    fw_apply
    flush_conntrack
    touch "$WANTED_FLAG"
    cru a awg_watchdog "*/5 * * * * $SELF watchdog"
    # The page only reads the status file: keep it current while the tunnel
    # runs (2.0.0-2.0.1 rewrote it on operations only, so a working tunnel
    # showed "no connection to the server" 3 minutes after the start).
    cru a awg_status "* * * * * $SELF status_refresh"
    log_msg "Tunnel started"
    return 0
}

# tunnel_down: lock must be held. Leaves the "wanted" flag alone.
tunnel_down(){
    ipt_init
    vpn_dns_stop
    _had_dns=0
    dnsmasq_include_has && _had_dns=1
    fw_teardown
    rm -f "$DNS_ENFORCE"
    dns_intercept_apply
    for _t in $(tunnel_ids) t1 t2 t3 t4 t5 t6 t7; do
        tun_select "$_t"
        ip route flush table "$RT_TABLE" 2>/dev/null
        ip route flush table "$RT_OWN" 2>/dev/null
        [ "$_t" = t0 ] || daemon_stop
    done
    tun_select t0
    rm -f "$RUN_DIR"/failover_t*
    rp_filter_restore
    daemon_stop all
    sets_destroy
    rm -f "$DNSMASQ_AWG_CONF" "$COUNTS_FILE"
    dnsmasq_include_set 0
    [ "$_had_dns" = 1 ] && service restart_dnsmasq >/dev/null 2>&1 &
    flush_conntrack
    log_msg "Tunnel stopped"
}

handshake_age(){
    _ts=$("$AWG_BIN" show "$IFACE" latest-handshakes 2>/dev/null | awk '{ print $2; exit }')
    [ -n "$_ts" ] && [ "$_ts" != 0 ] || return 1
    echo $(($(date +%s) - _ts))
}

# An address inside AllowedIPs to ping through the tunnel: a ping outside
# AllowedIPs never even triggers a handshake (wg drops it locally).
probe_target(){
    sed -n 's/^AllowedIPs = //p' "$CONF" 2>/dev/null | tr ',' '\n' | awk '
        { gsub(/ /, "") }
        $0 ~ /^0\.0\.0\.0\/0$|^0\.0\.0\.0\/1$|^128\.0\.0\.0\/1$/ { print "8.8.8.8"; exit }
        $0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ {
            split($0, p, "/"); split(p[1], o, ".")
            if (p[2] != "" && p[2] + 0 < 32 && o[4] + 0 < 255) o[4]++
            print o[1] "." o[2] "." o[3] "." o[4]; exit
        }'
}

# Seconds a working tunnel can go without a new handshake. WireGuard rekeys
# every REKEY_AFTER_TIME (120 s; in AWG 3.0 RekeyAfterTime, a range, so the
# upper bound counts), plus slack for the handshake itself. A fixed 180 s
# took configs with a longer RekeyAfterTime for dead tunnels.
hs_limit(){
    _hl=$(tset rekey_after | tr -d ' \r')
    _hl=${_hl##*-}
    is_uint "$_hl" 65535 && [ "$_hl" -ge 120 ] || _hl=120
    echo $((_hl + 60))
}

# Alive = a handshake within hs_limit. Pings only nudge a handshake
# for idle tunnels: some servers filter ICMP, so a lost ping alone must
# never count as a dead tunnel (older versions restarted on one lost ping).
tunnel_alive(){
    _age=$(handshake_age) && [ "$_age" -le "$(hs_limit)" ] && return 0
    _t=$(probe_target)
    if [ -n "$_t" ]; then
        ping -c 2 -W 3 -I "$IFACE" "$_t" >/dev/null 2>&1 && return 0
    fi
    sleep 3
    _age=$(handshake_age) && [ "$_age" -le 30 ]
}

# AmneziaWG version the config is written for. The protocol has no version
# negotiation and a server cannot be asked for its version: a server that
# expects other obfuscation just drops what it cannot parse. So this is the
# version the server must run. "" = plain WireGuard (no obfuscation).
config_protocol(){
    settings_load
    if [ -n "$(tset random_trailers)$(tset disable_cookies)" ]; then
        echo 3.1
    elif [ -n "$(tset header_protection_key)$(tset content_padding)$(tset rekey_after)$(tset rekey_timeout)$(tset reject_after)$(tset keepalive_timeout)$(tset max_handshake_attempts)" ]; then
        echo 3.0
    elif [ -n "$(tset s3)$(tset s4)" ] ||
        printf '%s' "$(tset h1)$(tset h2)$(tset h3)$(tset h4)" | grep -q -- -; then
        echo 2.0
    elif [ -n "$(tset i1_b64)$(tset i2_b64)$(tset i3_b64)$(tset i4_b64)$(tset i5_b64)$(tset initdata)" ]; then
        echo 1.5
    elif [ -n "$(tset jc)$(tset s1)$(tset s2)$(tset h1)" ]; then
        echo 1.0
    fi
}

protocol_name(){ _pn=$(config_protocol); echo "${_pn:+AmneziaWG $_pn}${_pn:-plain WireGuard}"; }

# The probe address is inside AllowedIPs only when the whole internet goes
# into the tunnel; split configs (e.g. only the provider's subnet) cannot be
# probed this way.
allowed_covers_probe(){
    sed -n 's/^AllowedIPs = //p' "$CONF" 2>/dev/null | tr ',' '\n' | tr -d ' ' |
        grep -qE '^(0\.0\.0\.0/0|0\.0\.0\.0/1)$'
}

# Data really flows: an HTTP answer from a host behind the tunnel. A
# handshake only proves the handshake obfuscation (S1/S2, H1/H2, I1-I5); wrong
# data obfuscation (S3/S4, H3/H4 -- e.g. an AmneziaWG 2.0 config against a
# 1.x server) completes handshakes and still drops every data packet.
# 0 = flows, 1 = does not, 2 = cannot tell here.
data_probe(){
    allowed_covers_probe || return 2
    _dpc=$(curl -s -o /dev/null -w '%{http_code}' --interface "$IFACE" --connect-timeout 4 --max-time 8 \
        "$DATA_PROBE_URL" 2>/dev/null)
    [ -n "$_dpc" ] && [ "$_dpc" != 000 ]
}

data_mark(){ echo "$(date +%s) $1" > "$DATA_FILE"; }
data_failed(){ [ "$(cut -d' ' -f2 "$DATA_FILE" 2>/dev/null)" = fail ]; }

# A few probes after a fresh handshake. Marks the verdict; returns 1 only
# when data positively does not flow.
data_verify(){
    _dvi=0
    while [ "$_dvi" -lt 3 ]; do
        data_probe
        case $? in
            0) data_mark ok; return 0 ;;
            2) rm -f "$DATA_FILE"; return 0 ;;
        esac
        _dvi=$((_dvi + 1))
        [ "$_dvi" -lt 3 ] && sleep 2
    done
    data_mark fail
    return 1
}

DATA_FAIL_MSG="the server answers handshakes but no data passes through the tunnel: S3/S4 or H3/H4 differ from the server, or the server runs another AmneziaWG version"

# rx bytes of the peer ("" if unknown)
rx_bytes(){ "$AWG_BIN" show "$IFACE" transfer 2>/dev/null | awk '{ print $2; exit }'; }

tunnel_verify(){ # tunnel_verify <seconds>
    _end=$(($(date +%s) + $1))
    while [ "$(date +%s)" -lt "$_end" ]; do
        iface_exists || return 1
        tunnel_alive && return 0
        sleep 2
    done
    return 1
}

# =============================================================
# Commands
# =============================================================

do_start(){ # do_start [manual|auto]
    _mode=${1:-manual}
    lock_acquire || { status_write; return 1; }
    tunnel_up "$_mode"
    _rc=$?
    lock_release
    status_write
    [ "$_rc" -eq 0 ] && iface_exists || return "$_rc"

    log_msg "Checking that the tunnel passes traffic..."
    if tunnel_verify "$VERIFY_TIMEOUT"; then
        if data_verify; then
            log_msg "Tunnel verified: handshake with the server is fresh$([ -f "$DATA_FILE" ] && echo ', data passes')"
        elif [ "$_mode" = manual ]; then
            # Interactive start: roll back so a broken config cannot leave
            # "VPN (all)" devices without internet.
            log_msg "ERROR: $DATA_FAIL_MSG (this config is for $(protocol_name)), stopping"
            do_stop
            _rc=1
        else
            log_msg "WARNING: $DATA_FAIL_MSG (this config is for $(protocol_name))"
        fi
    elif [ "$_mode" = manual ]; then
        log_msg "ERROR: no handshake with the server in $VERIFY_TIMEOUT s, stopping (check endpoint and keys; this config is for $(protocol_name), the server must run the same version with the same Jc/Jmin/Jmax/S1-S4/H1-H4/I1-I5)"
        do_stop
        _rc=1
    else
        log_msg "WARNING: no handshake yet, the watchdog keeps retrying"
    fi
    # Extra servers, one by one: on a manual start a broken one is stopped
    # (its devices fall back to their backup tunnel or go direct).
    if [ "$_rc" -eq 0 ] && iface_exists; then
        _stopped=0
        for _t in $(tunnel_ids); do
            [ "$_t" = t0 ] && continue
            tun_select "$_t"
            iface_exists || continue
            if tunnel_verify "$VERIFY_TIMEOUT" && data_verify; then
                log_msg "Tunnel '$(tun_name "$_t")' verified"
            elif [ "$_mode" = manual ]; then
                log_msg "ERROR: tunnel '$(tun_name "$_t")': no handshake or no data passes (this config is for $(protocol_name)), stopping it"
                daemon_stop
                _stopped=1
            else
                log_msg "WARNING: tunnel '$(tun_name "$_t")' not verified yet, the watchdog keeps retrying"
            fi
        done
        tun_select t0
        if [ "$_stopped" = 1 ] && lock_acquire; then
            fw_apply
            lock_release
        fi
    fi
    geo_ensure_background
    status_write
    return "$_rc"
}

do_stop(){
    lock_acquire || return 1
    tunnel_down
    rm -f "$WANTED_FLAG"
    cru d awg_watchdog 2>/dev/null
    cru d awg_status 2>/dev/null
    cru d awg_geo_update 2>/dev/null
    lock_release
    status_write
}

do_restart(){ # do_restart [manual|auto]
    lock_acquire || return 1
    tunnel_down
    lock_release
    do_start "${1:-manual}"
}

# Download selected-but-missing geo lists in the background and re-apply.
geo_ensure_background(){
    iface_exists || return 0
    _miss=0
    for _md in $MODES; do
        for _s in $(mode_services "$_md" geoip); do [ -s "$(geoip_file "$_s")" ] || _miss=1; done
        for _s in $(mode_services "$_md" geosite); do [ -s "$(geosite_file "$_s")" ] || _miss=1; done
        for _u in $(mode_urls "$_md"); do
            _rb=$(remote_base "$_u")
            [ -s "$_rb.dom" ] || [ -s "$_rb.cidr" ] || _miss=1
        done
    done
    [ "$_miss" = 1 ] || return 0
    log_msg "Downloading missing geo lists in the background"
    ( geo_update missing; reapply_if_running ) </dev/null >/dev/null 2>&1 &
}

reapply_if_running(){
    lock_acquire || return 1
    iface_exists && fw_apply
    lock_release
    status_write
}

# Called at boot by /opt/etc/init.d/S99amneziawg (Entware post-mount).
do_boot(){
    # DoH does not depend on the tunnel or its autostart. Before the first
    # NTP sync it only starts the proxies; the 2-minute check switches DNS.
    if doh_enabled; then
        (
            wait_for 120 has_default_route
            lock_acquire && { doh_apply; lock_release; }
            status_write
        ) </dev/null >/dev/null 2>&1 &
    fi
    if [ "$(setting awg_autostart)" = 0 ] || ! server_configured; then
        if server_configured; then log_msg "Autostart disabled"; else log_msg "No server configured, the tunnel is not started"; fi
        status_write
        return 0
    fi
    (
        wait_for 120 has_default_route || log_msg "WARNING: no default route after 120 s, starting anyway"
        do_start auto
    ) </dev/null >/dev/null 2>&1 &
}

do_watchdog(){
    if [ ! -f "$WANTED_FLAG" ]; then
        cru d awg_watchdog 2>/dev/null
        cru d awg_status 2>/dev/null
        return 0
    fi
    # tunnels started by <= 2.0.1 have no status refresh yet
    cru a awg_status "* * * * * $SELF status_refresh"
    lock_busy && return 0
    log_trim
    tun_select t0
    _why=$(tun_why)
    if [ -n "$_why" ]; then
        log_msg "WATCHDOG: $_why, restarting"
        _tail=$(tail -n 3 "$DAEMON_LOG" 2>/dev/null | tr '\n' ' ')
        [ -n "$_tail" ] && log_msg "WATCHDOG: last daemon output: $_tail"
        do_restart auto
        return
    fi
    watchdog_data_check
    # extra servers: only the broken one is restarted
    _rs=0
    for _t in $(tunnel_ids); do
        [ "$_t" = t0 ] && continue
        tun_select "$_t"
        _why=$(tun_why)
        if [ -z "$_why" ]; then
            watchdog_data_check
        elif lock_acquire; then
            log_msg "WATCHDOG: tunnel '$(tun_name "$_t")' ($IFACE): $_why, restarting it"
            tun_restart_one
            lock_release
            _rs=1
        fi
    done
    tun_select t0
    if [ "$_rs" = 1 ] && lock_acquire; then
        fw_apply
        lock_release
    fi
    failover_check
    status_write
}

# Why the selected tunnel needs a restart ("" = it does not).
tun_why(){
    if ! iface_exists; then
        echo "interface $IFACE missing"
    elif ! have_extra_tunnels && ! pidof amneziawg-go >/dev/null 2>&1; then
        echo "amneziawg-go is not running"
    elif ! tunnel_alive; then
        echo "no handshake with the server for over 3 minutes"
    fi
}

# Handshakes are fine; check that data gets through too, unless the rx
# counter already showed real traffic in the last few minutes.
watchdog_data_check(){
    _dm=$(cut -d' ' -f1 "$DATA_FILE" 2>/dev/null)
    if data_failed || [ -z "$_dm" ] || [ $(($(date +%s) - _dm)) -gt 360 ]; then
        data_probe
        case $? in
            0) data_failed && log_msg "Data passes through the tunnel again$([ "$TUN" = t0 ] || echo " ($(tun_name "$TUN"))")"
               data_mark ok ;;
            1) data_failed || log_msg "WARNING: $([ "$TUN" = t0 ] || echo "tunnel '$(tun_name "$TUN")': ")$DATA_FAIL_MSG (this config is for $(protocol_name))"
               data_mark fail ;;
        esac
        status_write
    fi
}

# Restart the selected (extra) tunnel alone. Lock must be held.
tun_restart_one(){
    daemon_stop
    rm -f "$DATA_FILE" "$RX_LAST"
    if ! { gen_config && daemon_start && iface_configure; }; then
        log_msg "ERROR: tunnel '$(tun_name "$TUN")' did not restart"
        daemon_stop
    fi
}

# ---------------------------------------------------------------- failover
# A tunnel with a backup (setting "backup" = another tunnel id): while it is
# not healthy and the backup is, its policy table (the one its marked traffic
# looks up) routes through the backup's interface; marks and rules stay as
# they are, so nothing else moves. Back to its own interface once healthy.
tun_healthy(){ # tun_healthy <id>
    tun_select "$1"
    iface_exists || return 1
    _tha=$(handshake_age) || return 1
    [ "$_tha" -le "$(hs_limit)" ] && ! data_failed
}

tun_backup(){ # tun_backup <id>: its valid backup tunnel, or nothing
    tun_select "$1"
    _tb=$(tset backup)
    [ -n "$_tb" ] && [ "$_tb" != "$1" ] && tunnel_ids | grep -qx "$_tb" && echo "$_tb"
}

failover_check(){
    for _ft in $(tunnel_ids); do
        _fb=$(tun_backup "$_ft")
        [ -n "$_fb" ] || continue
        _fcur=$(cat "$RUN_DIR/failover_$_ft" 2>/dev/null)
        if tun_healthy "$_ft"; then
            [ -n "$_fcur" ] || continue
            tun_select "$_ft"
            ip route replace default dev "$IFACE" table "$RT_TABLE"
            rm -f "$RUN_DIR/failover_$_ft"
            log_msg "Failover: '$(tun_name "$_ft")' works again, its traffic is back on it"
        elif tun_healthy "$_fb"; then
            [ "$_fcur" = "$_fb" ] && continue
            tun_select "$_ft"
            ip route replace default dev "awg${_fb#t}" table "$RT_TABLE"
            echo "$_fb" > "$RUN_DIR/failover_$_ft"
            log_msg "Failover: '$(tun_name "$_ft")' is not working, its traffic goes through '$(tun_name "$_fb")'"
        fi
    done
    tun_select t0
}

# Cron every minute while the tunnel runs. An idle tunnel (no traffic, no
# keepalive) makes no handshakes, so a stale one only means "idle": one
# ping through the tunnel makes WireGuard handshake, and the next refresh
# shows the real state. A dead server never answers the handshake.
do_status_refresh(){
    if [ ! -f "$WANTED_FLAG" ]; then
        cru d awg_status 2>/dev/null
        return 0
    fi
    for _t in $(tunnel_ids); do
        tun_select "$_t"
        iface_exists && ! lock_busy || continue
        _age=$(handshake_age) || _age=999999
        if [ "$_age" -gt "$(hs_limit)" ]; then
            _pt=$(probe_target)
            [ -n "$_pt" ] && ping -c 1 -W 1 -I "$IFACE" "$_pt" >/dev/null 2>&1
        fi
        # Passive data check: more came back than handshakes and keepalives
        # (well under 4 KiB a minute). Packets the data obfuscation cannot
        # parse are dropped before they are counted.
        _rx=$(rx_bytes)
        if [ -n "$_rx" ]; then
            _rx0=$(cat "$RX_LAST" 2>/dev/null)
            echo "$_rx" > "$RX_LAST"
            case "$_rx0$_rx" in *[!0-9]*) _rx0="" ;; esac   # never feed junk to $(( ))
            if [ -n "$_rx0" ] && [ "$_rx" -gt $((_rx0 + 4096)) ]; then
                data_failed && log_msg "Data passes through the tunnel again"
                data_mark ok
            fi
        fi
    done
    tun_select t0
    lock_busy || failover_check
    status_write
    conns_write
}

# Save from the web UI. Restarts the tunnel when the WireGuard config,
# address or MTU changed (older versions only rewrote the file and left the
# running tunnel on the old keys); otherwise just re-applies routing.
# httpd writes custom_settings.txt in several passes; wait for a key every
# save writes, then one more tick against a half-written later key. The page
# always writes awg_doh ("0"/"1"); a DoH-only setup has no awg_privatekey
# (an empty value is dropped), which cost 2.1.1 the full 5 s on every save.
settings_settle(){
    wait_for 5 grep -qE '^awg_(privatekey|doh) ' "$SETTINGS"
    sleep 1
}

do_saveconf(){
    settings_settle
    settings_reload
    lock_acquire || return 1
    # DoH is independent of the tunnel config: apply it even when that is bad.
    doh_apply_if_changed
    tun_select t0
    if ! server_configured && ! iface_exists; then
        # DoH-only setup: encrypted DNS is all this save does, so its result
        # is the result of the save (2.1.1 said "DoH applied" after a failure).
        _src=0
        if doh_enabled; then
            _dsum=$(doh_save_summary) || _src=1
            log_msg "No server configured: settings saved, $_dsum"
        else
            log_msg "No server configured: settings saved"
        fi
        lock_release
        return $_src
    fi
    gen_config
    _rc=$?
    _changed=$CONFIG_CHANGED
    if [ "$_rc" -ne 0 ]; then
        lock_release
        return 1
    fi
    if iface_exists && [ "$_changed" = 1 ]; then
        log_msg "Configuration changed, restarting the tunnel"
        tunnel_down
        lock_release
        do_start manual
        return $?
    fi
    if iface_exists; then
        # Extra servers: a new or changed one (re)starts alone, a removed one
        # stops; the others keep their connections.
        _ids=" $(tunnel_ids | tr '\n' ' ')"
        for _t in t1 t2 t3 t4 t5 t6 t7; do
            tun_select "$_t"
            case "$_ids" in
                *" $_t "*)
                    gen_config || continue
                    if ! iface_exists; then
                        log_msg "Starting the new tunnel '$(tun_name "$_t")' ($IFACE)"
                        tun_restart_one
                    elif [ "$CONFIG_CHANGED" = 1 ]; then
                        log_msg "Tunnel '$(tun_name "$_t")' changed, restarting it"
                        tun_restart_one
                    fi ;;
                *)
                    if iface_exists; then
                        log_msg "Tunnel $IFACE removed, stopping it"
                        daemon_stop
                        ip route flush table "$RT_TABLE" 2>/dev/null
                        ip route flush table "$RT_OWN" 2>/dev/null
                    fi ;;
            esac
        done
        tun_select t0
        fw_apply && flush_conntrack
    fi
    lock_release
    geo_ensure_background
    return 0
}

do_update_geo(){
    mkdir -p "$GEO_DIR"
    geo_update all
    _rc=$?
    reapply_if_running
    log_msg "Geo databases updated"
    return "$_rc"
}

do_firewall_restart(){
    if iface_exists; then
        log_msg "Firewall restarted by the firmware, re-applying rules"
        reapply_if_running
        return
    fi
    [ -f "$DOH_ACTIVE" ] || return 0
    lock_acquire || return 0
    log_msg "Firewall restarted by the firmware, re-applying DNS interception"
    dns_intercept_apply
    lock_release
}

do_wan_event(){ # do_wan_event <unit> <event>
    [ "$2" = connected ] || return 0
    [ -f "$WANTED_FLAG" ] || return 0
    iface_exists && return 0
    log_msg "WAN $1 connected, starting the tunnel"
    do_start auto
}

latest_version(){
    curl -fsL --connect-timeout 10 --max-time 20 "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null |
        sed -n 's/.*"tag_name"[ ]*:[ ]*"v\{0,1\}\([^"]*\)".*/\1/p' | head -n 1
}

check_update(){
    _latest=$(latest_version)
    if [ -z "$_latest" ]; then
        printf '{"current":"%s","latest":"","update":false,"error":"Cannot reach GitHub"}\n' "$AWG_VERSION"
        return 1
    fi
    _upd=false
    [ "$_latest" != "$AWG_VERSION" ] && _upd=true
    printf '{"current":"%s","latest":"%s","update":%s}\n' "$AWG_VERSION" "$_latest" "$_upd"
}

# Runs the curl installer (the one place that knows how to pick, verify
# and install a release). Called from a /tmp copy of this script, because
# opkg replaces this very file while it runs.
do_update(){
    log_msg "Updating AmneziaWG (current $AWG_VERSION)..."
    if ! fetch "$INSTALLER_URL" "$RUN_DIR/install.sh"; then
        log_msg "ERROR: cannot download the installer"
        return 1
    fi
    sh "$RUN_DIR/install.sh" --upgrade > "$RUN_DIR/install.log" 2>&1
    _rc=$?
    while read -r _l; do log_msg "installer: $_l"; done <<EOF
$(grep -v '^ *$' "$RUN_DIR/install.log" | tail -n 15)
EOF
    rm -f "$RUN_DIR/install.sh"
    [ "$_rc" -eq 0 ] && log_msg "Update finished" || log_msg "ERROR: update failed (installer exit $_rc)"
    return "$_rc"
}

# =============================================================
# Per-device connection stats (/www/user/awg_conns.htm, JSON)
# From the kernel's connection table: a connection goes through the tunnel
# when its reply comes back to the tunnel address (MASQUERADE on awg0);
# everything else from the LAN goes direct. Domains are not in that table,
# only addresses and ports.
# =============================================================

conns_write(){
    [ -d "$WWW_DIR" ] || return 0
    _ct="$SYS_ROOT/proc/net/nf_conntrack"
    [ -r "$_ct" ] || _ct="$SYS_ROOT/proc/net/ip_conntrack"
    _ta=""
    iface_exists && _ta=$(iface_addr4)
    # every running tunnel's address -> its id (VPN = the reply comes back there)
    _tad=""
    for _t in $(tunnel_ids); do
        tun_select "$_t"
        iface_exists || continue
        _a=$(iface_addr4)
        [ -n "$_a" ] && _tad="$_tad$_a=$_t
"
    done
    tun_select t0
    # LAN subnets (bridges) the devices live in
    _lan=$(ip -4 route show table main scope link 2>/dev/null | awk '$1 ~ /\// { for (i = 2; i < NF; i++) if ($i == "dev" && $(i + 1) ~ /^br/) print $1 }' | tr '\n' ' ')
    _rtr=$(ip -4 addr show br0 2>/dev/null | awk '/inet /{ sub(/\/.*/, "", $2); print $2; exit }')
    {
        # names: our device rules (ip/mac -> name), DHCP leases, ARP for MACs
        { setting awg_clients; echo; } | tr ';' '\n' | awk -F, 'NF >= 2 && $2 != "" { print "n\t" $1 "\t" $4 "\t" $2 }'
        [ -f "$SYS_ROOT/var/lib/misc/dnsmasq.leases" ] &&
            awk '{ print "l\t" $3 "\t" $2 "\t" ($4 == "*" ? "" : $4) }' "$SYS_ROOT/var/lib/misc/dnsmasq.leases"
        [ -f "$SYS_ROOT/proc/net/arp" ] && awk 'NR > 1 && $4 != "00:00:00:00:00:00" { print "a\t" $1 "\t" $4 }' "$SYS_ROOT/proc/net/arp"
        if [ -r "$_ct" ]; then
            awk '{ print "c\t" $0 }' "$_ct"
        elif have conntrack; then
            conntrack -L -f ipv4 2>/dev/null | awk '{ print "c\t" $0 }'
        fi
    } | awk -v ta="$_ta" -v tad="$_tad" -v lan="$_lan" -v rtr="$_rtr" -v now="$(date +%s)" '
        function ip2n(ip,   o) { split(ip, o, "."); return ((o[1] * 256 + o[2]) * 256 + o[3]) * 256 + o[4] }
        function inlan(ip,   i, j, p, m) {
            for (i = 1; i <= nl; i++) { split(L[i], p, "/"); m = 1; for (j = p[2]; j < 32; j++) m *= 2; if (int(ip2n(ip) / m) == int(ip2n(p[1]) / m)) return 1 }
            return 0
        }
        function esc(s) { gsub(/[\\"]/, "", s); gsub(/\t/, " ", s); return s }
        BEGIN { nl = split(lan, L, " "); FS = "\t"; nt = split(tad, T, "\n"); for (i = 1; i <= nt; i++) if (T[i] != "") { e = index(T[i], "="); tmap[substr(T[i], 1, e - 1)] = substr(T[i], e + 1) } }
        $1 == "n" { if ($3 != "") nmac[toupper($3)] = $4; if ($2 != "") nip[$2] = $4; next }
        $1 == "l" { lmac[$2] = toupper($3); if ($4 != "") lname[toupper($3)] = $4; next }
        $1 == "a" { amac[$2] = toupper($3); next }
        $1 == "c" {
            n = split($2, f, " "); src = dst = dport = rsrc = rdst = proto = ""; b = 0; k = 0
            # nf_conntrack lines start with "ipv4 2", ip_conntrack / conntrack -L ones with the protocol
            proto = (f[1] ~ /^ipv/) ? f[3] : f[1]
            for (i = 1; i <= n; i++) {
                if (f[i] ~ /^src=/) { k++; if (k == 1) src = substr(f[i], 5); else rsrc = substr(f[i], 5) }
                else if (f[i] ~ /^dst=/) { if (k == 1 && dst == "") dst = substr(f[i], 5); else if (k == 2) rdst = substr(f[i], 5) }
                else if (f[i] ~ /^dport=/ && k == 1 && dport == "") dport = substr(f[i], 7)
                else if (f[i] ~ /^bytes=/) b += substr(f[i], 7)
            }
            if (src !~ /^[0-9.]+$/ || src == rtr || !inlan(src) || inlan(dst)) next
            via = (rdst in tmap) ? "v" : "d"
            if (!(src in seen)) { seen[src] = 1; dev[++nd] = src }
            cnt[src, via]++; byt[src, via] += b
            if (via == "v") { key = src SUBSEP dst SUBSEP dport SUBSEP proto; if (!(key in tn)) tk[src, ++ntk[src]] = key; tn[key]++; tb[key] += b; tt[key] = tmap[rdst] }
        }
        END {
            printf "{\"updated\":%d,\"tunnel_addr\":\"%s\",\"devices\":[", now, ta
            for (d = 1; d <= nd; d++) {
                ip = dev[d]; mac = (ip in amac) ? amac[ip] : ((ip in lmac) ? lmac[ip] : "")
                name = (mac != "" && mac in nmac) ? nmac[mac] : ((ip in nip) ? nip[ip] : ((mac in lname) ? lname[mac] : ""))
                printf "%s{\"ip\":\"%s\",\"mac\":\"%s\",\"name\":\"%s\",\"vpn\":%d,\"direct\":%d,\"vpn_bytes\":%d,\"direct_bytes\":%d,\"top\":[", \
                    (d > 1 ? "," : ""), ip, mac, esc(name), cnt[ip, "v"], cnt[ip, "d"], byt[ip, "v"], byt[ip, "d"]
                # top 15 VPN destinations by connection count (selection, lists are short)
                m = ntk[ip] + 0; for (i = 1; i <= m; i++) used[i] = 0
                for (t = 1; t <= 15 && t <= m; t++) {
                    best = 0
                    for (i = 1; i <= m; i++) if (!used[i] && (best == 0 || tn[tk[ip, i]] > tn[tk[ip, best]])) best = i
                    used[best] = 1; split(tk[ip, best], q, SUBSEP)
                    printf "%s{\"dst\":\"%s\",\"port\":\"%s\",\"proto\":\"%s\",\"n\":%d,\"bytes\":%d,\"tunnel\":\"%s\"}", (t > 1 ? "," : ""), q[2], q[3], q[4], tn[tk[ip, best]], tb[tk[ip, best]], esc(tt[tk[ip, best]])
                }
                printf "]}"
            }
            print "]}"
        }' > "$CONNS_FILE.tmp" && mv -f "$CONNS_FILE.tmp" "$CONNS_FILE"
}

# =============================================================
# Status file for the web UI (/www/user/awg_status.htm, JSON)
# =============================================================

status_write(){
    [ -d "$WWW_DIR" ] || mkdir -p "$WWW_DIR" 2>/dev/null || return 0
    [ -d "$RUN_DIR" ] || mkdir -p "$RUN_DIR"
    _running=false _dump="" _addr="" _link="" _hs_age=-1
    if iface_exists; then
        _running=true
        _dump=$("$AWG_BIN" show "$IFACE" dump 2>/dev/null)
        _addr=$(ip -4 addr show "$IFACE" 2>/dev/null | awk '/inet /{ print $2; exit }')
        # Decided here, on the router's clock: the page compared the
        # browser's clock with a handshake time from a file nobody refreshed.
        _link=down
        if _hs_age=$(handshake_age); then
            if [ "$_hs_age" -le "$(hs_limit)" ]; then
                _link=up
                data_failed && _link=nodata
            fi
        else
            _hs_age=-1
        fi
    fi
    GEO_CIDRS="" DOMAINS="" DEVICES="" DIRECT_ENTRIES="" BLOCK_ENTRIES=""
    # shellcheck disable=SC1090
    [ -f "$COUNTS_FILE" ] && . "$COUNTS_FILE"
    _dns_n=0
    [ "$_running" = true ] && _dns_n=$(set_count "$SET_DNS")
    _rules=$(ip rule show 2>/dev/null | grep -c "lookup $RT_TABLE")
    _geo_dl=false
    geo_cached_any && _geo_dl=true
    _now=$(date +%s)
    {
        printf 'r\trunning\t%s\n' "$_running"
        printf 's\tlink\t%s\n' "$_link"
        printf 's\tawg_protocol\t%s\n' "$(config_protocol)"
        printf 'r\thandshake_age\t%s\n' "$_hs_age"
        printf 'r\tupdated\t%s\n' "$_now"
        printf 's\tversion\t%s\n' "$AWG_VERSION"
        printf 's\tinterface_addr\t%s\n' "$_addr"
        printf 's\tdefault_policy\t%s\n' "$(setting awg_default_policy)"
        printf 's\tclients\t%s\n' "$(setting awg_clients)"
        printf 'r\tactive_rules\t%s\n' "${_rules:-0}"
        printf 'r\tipset_count\t%s\n' "$((${GEO_CIDRS:-0} + ${_dns_n:-0}))"
        printf 'r\tgeo_cidrs\t%s\n' "${GEO_CIDRS:-0}"
        printf 'r\tgeo_domains\t%s\n' "${DOMAINS:-0}"
        printf 'r\tdevice_rules\t%s\n' "${DEVICES:-0}"
        printf 'r\tdirect_entries\t%s\n' "${DIRECT_ENTRIES:-0}"
        printf 'r\tblock_entries\t%s\n' "${BLOCK_ENTRIES:-0}"
        printf 'r\tgeo_downloaded\t%s\n' "$_geo_dl"
        printf 'r\tautostart\t%s\n' "$([ "$(setting awg_autostart)" = 0 ] && echo false || echo true)"
        printf 'r\twanted\t%s\n' "$([ -f "$WANTED_FLAG" ] && echo true || echo false)"
        printf 's\tdoh_state\t%s\n' "$(cat "$DOH_STATE" 2>/dev/null || echo off)"
        printf 's\tdoh_urls\t%s\n' "$([ -s "$DOH_CFG" ] && cut -d'|' -f3 "$DOH_CFG")"
        printf 's\tdoh_proto\t%s\n' "$(cat "$DOH_PROTO_FILE" 2>/dev/null)"
        printf 'r\tdot_enabled\t%s\n' "$([ "$(nvram_get_safe dnspriv_enable)" = 1 ] && echo true || echo false)"
        [ -f "$OP_FILE" ] && printf 'o\t%s\n' "$(cat "$OP_FILE")"
        for _t in $(tunnel_ids); do
            _tbk=$(tun_backup "$_t")
            tun_select "$_t"
            _trn=false _tln="" _tha=-1 _trx=0 _ttx=0
            if iface_exists; then
                _trn=true _tln=down
                if _tha=$(handshake_age); then
                    if [ "$_tha" -le "$(hs_limit)" ]; then
                        _tln=up
                        data_failed && _tln=nodata
                    fi
                else
                    _tha=-1
                fi
                # shellcheck disable=SC2046
                set -- $("$AWG_BIN" show "$IFACE" transfer 2>/dev/null | head -n 1)
                _trx=${2:-0} _ttx=${3:-0}
            fi
            printf 't\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$_t" "$(tun_name "$_t")" "$IFACE" "$_trn" \
                "$_tln" "$_tha" "$(tset peer_endpoint)" "$_trx" "$_ttx" "$(config_protocol)" "$_tbk" \
                "$(cat "$RUN_DIR/failover_$_t" 2>/dev/null)"
        done
        tun_select t0
        [ -n "$_dump" ] && printf '%s\n' "$_dump" | sed 's/^/d\t/'
        [ -f "$LOG_FILE" ] && tail -n 30 "$LOG_FILE" | sed 's/^/l\t/'
    } | awk -v now="$_now" '
        function esc(s,   i, c, o) {
            o = ""
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "\\") o = o "\\\\"
                else if (c == "\"") o = o "\\\""
                else if (c == "\t") o = o "\\t"
                else if (c < " ") continue
                else o = o c
            }
            return o
        }
        function hsize(b) {
            if (b >= 1073741824) return sprintf("%.1f GiB", b / 1073741824)
            if (b >= 1048576) return sprintf("%.1f MiB", b / 1048576)
            if (b >= 1024) return sprintf("%.1f KiB", b / 1024)
            return (b + 0) " B"
        }
        function ago(t,   d) {
            if (t == "" || t == 0) return "never"
            d = now - t
            if (d < 60) return d "s ago"
            if (d < 3600) return int(d / 60) "m ago"
            return int(d / 3600) "h ago"
        }
        {
            tab = index($0, "\t"); kind = substr($0, 1, tab - 1); rest = substr($0, tab + 1)
            if (kind == "s" || kind == "r") {
                tab = index(rest, "\t"); k = substr(rest, 1, tab - 1); v = substr(rest, tab + 1)
                out = out (out == "" ? "" : ",") "\"" k "\":" (kind == "s" ? "\"" esc(v) "\"" : (v == "" ? "0" : v))
            } else if (kind == "t") {
                n = split(rest, f, "\t")
                tj = "{\"id\":\"" esc(f[1]) "\",\"name\":\"" esc(f[2]) "\",\"iface\":\"" esc(f[3]) "\",\"running\":" f[4] \
                    ",\"link\":\"" esc(f[5]) "\",\"handshake_age\":" (f[6] + 0) ",\"endpoint\":\"" esc(f[7]) "\"," \
                    "\"transfer_rx\":\"" hsize(f[8]) "\",\"transfer_tx\":\"" hsize(f[9]) "\",\"protocol\":\"" esc(f[10]) "\"," \
                    "\"backup\":\"" esc(f[11]) "\",\"via\":\"" esc(f[12]) "\"}"
                tuns = tuns (tuns == "" ? "" : ",") tj
            } else if (kind == "o") {
                n = split(rest, f, "|")
                op = "{\"id\":\"" esc(f[1]) "\",\"name\":\"" esc(f[2]) "\",\"state\":\"" esc(f[3]) "\",\"msg\":\"" esc(f[4]) "\"}"
            } else if (kind == "d") {
                n = split(rest, f, "\t")
                if (!dumped) { dumped = 1; pub = f[2]; port = f[3]; next }
                p = "{\"endpoint\":\"" esc(f[3]) "\",\"allowed_ips\":\"" esc(f[4]) "\"," \
                    "\"transfer_rx\":\"" hsize(f[6]) "\",\"transfer_tx\":\"" hsize(f[7]) "\"," \
                    "\"latest_handshake\":\"" ago(f[5]) "\",\"handshake_ts\":" (f[5] + 0) "}"
                peers = peers (peers == "" ? "" : ",") p
            } else if (kind == "l") {
                logtxt = logtxt (logtxt == "" ? "" : "\\n") esc(rest)
            }
        }
        END {
            printf "{%s,\"public_key\":\"%s\",\"listen_port\":\"%s\",\"peers\":[%s],\"tunnels\":[%s],\"op\":%s,\"log\":\"%s\"}\n",
                out, esc(pub), esc(port), peers, tuns, (op == "" ? "null" : op), logtxt
        }' > "$STATUS_FILE.tmp" && mv -f "$STATUS_FILE.tmp" "$STATUS_FILE"
}

# =============================================================
# Web UI page, hooks, install/uninstall
# =============================================================

helper_load(){
    [ -f "$HELPER_SH" ] || { log_msg "ERROR: $HELPER_SH not found (Asuswrt-Merlin only)"; return 1; }
    # shellcheck disable=SC1090
    . "$HELPER_SH"
}

# Insert our tab into the shared /tmp/menuTree.js. Merlin's addon API has
# every addon sed-patch the same bind-mounted copy; unmounting it (as older
# versions did) dropped the tabs of every other installed addon.
menu_tree_patch(){ # menu_tree_patch <userN.asp>|""
    [ -f "$MENU_TREE_TMP" ] || cp "$MENU_TREE" "$MENU_TREE_TMP" || return 1
    sed -i '/tabName: "AmneziaWG"/d' "$MENU_TREE_TMP"
    if [ -n "$1" ]; then
        if grep -q 'url: "Advanced_VPN_OpenVPN.asp"' "$MENU_TREE_TMP"; then
            sed -i "/url: \"Advanced_VPN_OpenVPN.asp\"/a {url: \"$1\", tabName: \"AmneziaWG\"}," "$MENU_TREE_TMP"
        else
            log_msg "WARNING: menuTree.js anchor not found, the AmneziaWG tab may not appear"
        fi
    fi
    # sed -i writes a NEW file (new inode), and a bind mount stays on the
    # inode it was made with: without this remount the web server keeps
    # serving the old copy (2.0.0 bug: tab present in /tmp/menuTree.js but
    # missing in the UI). Same umount+mount as the Merlin addon API example.
    umount "$MENU_TREE" 2>/dev/null
    mount -o bind "$MENU_TREE_TMP" "$MENU_TREE"
}

page_slots_remove(){
    for _f in "$WWW_DIR"/user*.asp; do
        [ -f "$_f" ] && grep -q "AmneziaWG" "$_f" 2>/dev/null && rm -f "$_f"
    done
}

# am_webui_page is set by am_get_webui_page from helper.sh
# shellcheck disable=SC2154
page_mount(){
    helper_load || return 1
    [ -f "$PAGE" ] || { log_msg "ERROR: $PAGE not found"; return 1; }
    page_slots_remove
    am_get_webui_page "$PAGE"
    if [ "$am_webui_page" = none ] || [ -z "$am_webui_page" ]; then
        log_msg "ERROR: no free web UI page slot (Merlin allows 20 addon pages)"
        return 1
    fi
    cp "$PAGE" "$WWW_DIR/$am_webui_page"
    menu_tree_patch "$am_webui_page"
    log_msg "Web UI mounted as $am_webui_page"
}

hook_set(){ # hook_set <script> <line|"">
    _hf="$JFFS_SCRIPTS/$1"
    mkdir -p "$JFFS_SCRIPTS"
    [ -f "$_hf" ] || printf '#!/bin/sh\n' > "$_hf"
    sed -i '\#/jffs/addons/amneziawg/amneziawg.sh#d' "$_hf"
    [ -n "$2" ] && printf '%s\n' "$2" >> "$_hf"
    chmod 755 "$_hf"
}

hooks_install(){
    _s=/jffs/addons/amneziawg/amneziawg.sh
    # Backgrounded: Merlin's rc waits for these scripts; a 60 s tunnel
    # check must not hold up its event queue.
    hook_set service-event "case \"\$2\" in awg*) $_s service_event \"\$1\" \"\$2\" & ;; esac # AmneziaWG"
    hook_set wan-event "$_s wan_event \"\$1\" \"\$2\" & # AmneziaWG"
    hook_set firewall-start "$_s firewall_restart & # AmneziaWG"
    hook_set services-start "$_s mount_ui & # AmneziaWG"
    # Synchronous on purpose: it edits dnsmasq.conf before dnsmasq starts.
    # A no-op while DoH is not active.
    hook_set dnsmasq.postconf "$_s dnsmasq_postconf \"\$1\" # AmneziaWG"
}

hooks_remove(){
    for _h in service-event wan-event firewall-start services-start dnsmasq.postconf; do
        [ -f "$JFFS_SCRIPTS/$_h" ] && hook_set "$_h" ""
    done
}

do_install_page(){
    nvram_get_safe rc_support | grep -q am_addons || { log_msg "ERROR: this firmware has no addon support"; return 1; }
    mkdir -p "$ADDON_DIR"
    if [ "$(readlink -f "$0")" != "$(readlink -f "$SELF")" ]; then
        cp "$0" "$SELF" && chmod 755 "$SELF"
    fi
    page_mount || return 1
    hooks_install
    [ "$(nvram_get_safe jffs2_scripts)" = 1 ] ||
        log_msg "WARNING: enable Administration > System > 'Enable JFFS custom scripts and configs', otherwise the web UI buttons do nothing"
    fw_legacy_cleanup_files
    status_write
    echo "Installed. Web UI: VPN > AmneziaWG"
}

fw_legacy_cleanup_files(){
    rm -rf "$GEO_DIR/domains" "$AWG_DIR/clients.list" "$AWG_DIR/awg0.addr" "$AWG_DIR/awg0.dns" \
        "$SYS_ROOT/tmp/.awg_lock" "$SYS_ROOT/tmp/.awg_geo_update_running" "$SYS_ROOT/tmp/awg_daemon.log"
}

do_mount_ui(){
    page_mount
    status_write
}

do_uninstall(){ # do_uninstall [purge]
    do_stop
    # DNS back to the firmware's servers while the postconf hook still exists
    # (it is a no-op without the active flag). The package stays installed.
    if [ -f "$DOH_WANTED" ] || doh_in_use; then
        doh_deactivate
        doh_proxy_stop
        log_msg "Encrypted DNS stopped; https-dns-proxy / stubby stay installed"
    fi
    cru d awg_doh 2>/dev/null
    hooks_remove
    page_slots_remove
    menu_tree_patch ""
    rm -f "$STATUS_FILE" "$WWW_DIR/awg_update.htm" "$WWW_DIR/domain_categories.htm"
    if [ "$1" = purge ]; then
        [ -f "$SETTINGS" ] && sed -i '/^awg_/d' "$SETTINGS"
        rm -rf "$GEO_DIR" "$CONF" "$IFACE_ENV"
        log_msg "Settings and geo cache removed"
    fi
    rm -rf "$ADDON_DIR"
    log_msg "Uninstalled"
    rm -rf "$RUN_DIR"
}

# =============================================================
# Web UI service events: "awg<action>[_<token>]"
# =============================================================

do_service_event(){ # do_service_event <start|stop|restart> <awgxxx_token>
    _ev=${2%%_*}
    _tok=""
    case "$2" in *_*) _tok=${2#*_} ;; esac
    case "$_ev" in
        awgstart)     op_begin "$_tok" start;    do_start manual; op_end $? ;;
        awgstop)      op_begin "$_tok" stop;     do_stop;         op_end $? ;;
        awgrestart)   op_begin "$_tok" restart;  do_restart manual; op_end $? ;;
        awgsaveconf)  op_begin "$_tok" save;     do_saveconf;     op_end $? "$(tail -n 1 "$LOG_FILE" 2>/dev/null | cut -d' ' -f4-)" ;;
        awgupdategeo) op_begin "$_tok" geo;      do_update_geo;   op_end $? ;;
        awgdoupdate)  op_begin "$_tok" update;   do_update;       op_end $? ;;
        awgcheckupdate) check_update > "$WWW_DIR/awg_update.htm" ;;
        awgconns)     conns_write; return 0 ;;
        *) return 0 ;;
    esac
    status_write
}

usage(){
    cat <<EOF
AmneziaWG for Asuswrt-Merlin $AWG_VERSION
Usage: $0 <command>
  start | stop | restart    control the tunnel
  status                    refresh the web UI status file and print it
  update_geo                re-download the selected GeoIP/GeoSite lists
  check_update | update     check for / install the latest release
  install_page | mount_ui   (re)install the web UI page and hooks
  uninstall [purge]         remove the addon (purge: also its settings)
EOF
}

# Re-run from a /tmp copy for commands that replace this file (update).
reexec_from_tmp(){
    _copy="$RUN_DIR/amneziawg-self.sh"
    [ "$0" = "$_copy" ] && return 0
    mkdir -p "$RUN_DIR"
    cp "$0" "$_copy" && chmod 755 "$_copy" && exec sh "$_copy" "$@"
}

main(){
    [ -d "$RUN_DIR" ] || mkdir -p "$RUN_DIR"
    log_trim
    trap on_exit EXIT
    trap 'exit 1' INT TERM
    case "$1:$3" in
        update:*|service_event:awgdoupdate*) reexec_from_tmp "$@" ;;
    esac
    case "$1" in
        start)            do_start manual ;;
        boot)             do_boot ;;
        stop)             do_stop ;;
        restart)          do_restart manual ;;
        status)           status_write; cat "$STATUS_FILE" 2>/dev/null ;;
        update_geo|download_geo) do_update_geo ;;
        check_update)     check_update ;;
        update)           do_update ;;
        watchdog)         do_watchdog ;;
        status_refresh)   do_status_refresh ;;
        install_page)     do_install_page ;;
        mount_ui)         do_mount_ui ;;
        uninstall)        do_uninstall "$2" ;;
        service_event)    do_service_event "$2" "$3" ;;
        wan_event)        do_wan_event "$2" "$3" ;;
        firewall_restart) do_firewall_restart ;;
        doh_check)        do_doh_check ;;
        dnsmasq_postconf) do_dnsmasq_postconf "$2" ;;
        version)          echo "$AWG_VERSION" ;;
        *)                usage; return 1 ;;
    esac
}

[ "${AWG_SOURCE_ONLY:-0}" = 1 ] || main "$@"
