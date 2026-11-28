#!/bin/sh
# =============================================================
# Package output/* into Entware .ipk files (one per router arch)
# and write output/SHA256SUMS. The version comes from AWG_VERSION in
# addon/amneziawg.sh, the single place it is defined.
#
# Expects (from ./build.sh / the Dockerfile):
#   output/amneziawg-go-aarch64  output/amneziawg-go-armv7  output/amneziawg-go-armv5
#   output/awg-aarch64           output/awg-arm
# Needs GNU tar (gtar on macOS: brew install gnu-tar).
# =============================================================
set -eu
cd "$(dirname "$0")"
ROOT=$(pwd)

VERSION=$(sed -n 's/^AWG_VERSION="\([^"]*\)"$/\1/p' addon/amneziawg.sh)
[ -n "$VERSION" ] || { echo "ERROR: AWG_VERSION not found in addon/amneziawg.sh" >&2; exit 1; }
PKG_VERSION="$VERSION-1"

if command -v gtar >/dev/null 2>&1; then TAR=gtar; else TAR=tar; fi
"$TAR" --version 2>/dev/null | grep -q 'GNU tar' || { echo "ERROR: GNU tar required" >&2; exit 1; }

# Reproducible archives: fixed mtime, root ownership, sorted entries.
: "${SOURCE_DATE_EPOCH:=$(git log -1 --format=%ct 2>/dev/null || date +%s)}"
TAR_OPTS="--format=gnu --owner=0 --group=0 --numeric-owner --sort=name --mtime=@$SOURCE_DATE_EPOCH"

tgz(){ # tgz <out.tar.gz> <dir> <entries...>
    _out=$1 _dir=$2
    shift 2
    # shellcheck disable=SC2086
    (cd "$_dir" && "$TAR" $TAR_OPTS -cf - "$@") | gzip -9n > "$_out"
}

write_control(){ # <dir> <arch> <installed size KiB>
    cat > "$1/control" <<EOF
Package: amneziawg
Version: $PKG_VERSION
Section: net
Architecture: $2
Maintainer: stxlvn
Source: https://github.com/stxlvn/asuswrt-merlin-amneziawg
Description: AmneziaWG VPN for Asuswrt-Merlin
 DPI-obfuscated WireGuard (AmneziaWG 2.0/3.x) with a web UI, per-device
 policy routing and GeoIP/GeoSite selective routing. Userspace
 amneziawg-go: works on any kernel version.
Installed-Size: $3
EOF

    cat > "$1/postinst" <<'EOF'
#!/bin/sh
for f in /opt/amneziawg/amneziawg-go /opt/amneziawg/awg /opt/etc/init.d/S99amneziawg /jffs/addons/amneziawg/amneziawg.sh; do
    [ -f "$f" ] || { echo "ERROR: $f missing"; exit 1; }
    chmod 755 "$f"
done
ln -sf /opt/amneziawg/awg /opt/bin/awg
mkdir -p /opt/amneziawg/geo/geoip /opt/amneziawg/geo/services
# Stock in-kernel WireGuard must never take over awg0 (no obfuscation).
mkdir -p /etc/modprobe.d && echo "blacklist wireguard" > /etc/modprobe.d/blacklist-wireguard.conf
lsmod 2>/dev/null | grep -q '^wireguard ' && rmmod wireguard 2>/dev/null
if [ -f /usr/sbin/helper.sh ]; then
    /jffs/addons/amneziawg/amneziawg.sh install_page || true
fi
exit 0
EOF

    # opkg runs prerm with "upgrade" on some builds: only wipe on removal,
    # otherwise every update threw away the downloaded geo lists.
    cat > "$1/prerm" <<'EOF'
#!/bin/sh
case "$1" in
    upgrade) exit 0 ;;
esac
if [ -x /jffs/addons/amneziawg/amneziawg.sh ]; then
    /jffs/addons/amneziawg/amneziawg.sh uninstall >/dev/null 2>&1 || true
fi
rm -f /opt/bin/awg
rm -rf /opt/amneziawg
exit 0
EOF
    : > "$1/conffiles"
    chmod 755 "$1/postinst" "$1/prerm"
}

build_ipk(){ # <entware arch> <amneziawg-go binary> <awg binary>
    _arch=$1 _go=output/$2 _awg=output/$3
    _ipk="amneziawg_${PKG_VERSION}_${_arch}.ipk"
    for _f in "$_go" "$_awg"; do
        [ -f "$_f" ] || { echo "ERROR: $_f not found (run ./build.sh)" >&2; return 1; }
    done

    _work=$(mktemp -d)
    _data="$_work/data"
    mkdir -p "$_data/opt/amneziawg" "$_data/opt/etc/init.d" "$_data/jffs/addons/amneziawg" "$_work/control"

    # The symlink must be IN the package: 1.6.0 shipped it, so opkg removes
    # it as an obsolete file after postinst when the new package lacks it.
    mkdir -p "$_data/opt/bin"
    ln -s ../amneziawg/awg "$_data/opt/bin/awg"
    install -m 755 "$_go" "$_data/opt/amneziawg/amneziawg-go"
    install -m 755 "$_awg" "$_data/opt/amneziawg/awg"
    install -m 755 addon/amneziawg.sh "$_data/jffs/addons/amneziawg/amneziawg.sh"
    install -m 644 addon/amneziawg_page.asp "$_data/jffs/addons/amneziawg/amneziawg_page.asp"
    cat > "$_data/opt/etc/init.d/S99amneziawg" <<'EOF'
#!/bin/sh
# Entware init: "start" runs at boot (post-mount). It returns at once and
# brings the tunnel up in the background once the WAN has a default route.
case "$1" in
    start)   /jffs/addons/amneziawg/amneziawg.sh boot ;;
    stop)    /jffs/addons/amneziawg/amneziawg.sh stop ;;
    restart) /jffs/addons/amneziawg/amneziawg.sh restart ;;
    status)  /jffs/addons/amneziawg/amneziawg.sh status ;;
    *)       echo "Usage: $0 {start|stop|restart|status}"; exit 1 ;;
esac
EOF
    chmod 755 "$_data/opt/etc/init.d/S99amneziawg"

    _size=$(( ($(wc -c < "$_go") + $(wc -c < "$_awg") + $(wc -c < addon/amneziawg.sh) + $(wc -c < addon/amneziawg_page.asp)) / 1024 ))
    write_control "$_work/control" "$_arch" "$_size"
    echo "2.0" > "$_work/debian-binary"

    tgz "$_work/control.tar.gz" "$_work/control" ./control ./postinst ./prerm ./conffiles
    tgz "$_work/data.tar.gz" "$_data" ./jffs ./opt
    # Entware opkg reads .ipk as tar.gz (not the Debian ar format)
    tgz "$ROOT/output/$_ipk" "$_work" ./debian-binary ./control.tar.gz ./data.tar.gz
    rm -rf "$_work"
    echo "  output/$_ipk ($(wc -c < "output/$_ipk") bytes)"
}

echo "Packaging AmneziaWG $PKG_VERSION"
rm -f output/amneziawg_*.ipk output/SHA256SUMS
build_ipk aarch64-3.10 amneziawg-go-aarch64 awg-aarch64   # GT-AX11000, RT-AX86U, RT-AX88U, ...
build_ipk armv7-3.2    amneziawg-go-armv7   awg-arm       # RT-AX56U, RT-AX58U, other HND ARM32
build_ipk armv7-2.6    amneziawg-go-armv5   awg-arm       # RT-AC68U, RT-AC66U and older ARM

cd output
if command -v sha256sum >/dev/null 2>&1; then
    sha256sum amneziawg_*.ipk > SHA256SUMS
else
    shasum -a 256 amneziawg_*.ipk > SHA256SUMS
fi
echo "  output/SHA256SUMS"
