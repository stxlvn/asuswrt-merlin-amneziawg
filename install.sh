#!/bin/sh
# =============================================================
# AmneziaWG for Asuswrt-Merlin: installer / updater / uninstaller
#
#   curl -fsSL https://raw.githubusercontent.com/stxlvn/asuswrt-merlin-amneziawg/main/install.sh | sh
#
# Options (after "sh -s --" when piping):
#   --version X.Y.Z   install that release instead of the latest
#   --ipk FILE        install a local .ipk (no download)
#   --force           reinstall even if this version is already installed
#   --no-verify       skip the SHA-256 check (not recommended)
#   uninstall [--purge]   remove the addon (--purge: also its settings)
#
# Runs on the router (BusyBox ash). Every download is checked against the
# SHA-256 GitHub publishes for the release asset (or the release's
# SHA256SUMS file) before opkg sees it.
# =============================================================

R="${AWG_INSTALL_ROOT:-}"   # "" on the router; a fake root in tests/
REPO="${AWG_REPO:-stxlvn/asuswrt-merlin-amneziawg}"
API="https://api.github.com/repos/$REPO/releases"
DL="https://github.com/$REPO/releases"
ADDON="$R/jffs/addons/amneziawg/amneziawg.sh"
NO_AUTOSTART_FLAG="$R/tmp/.awg_no_autostart"
SUPPORTED_ARCHES="aarch64-3.10 armv7-3.2 armv7-2.6"

export PATH="$R/opt/bin:$R/opt/sbin:$PATH:/usr/sbin:/usr/bin:/sbin:/bin"

WANT_VERSION=""
LOCAL_IPK=""
FORCE=0
VERIFY=1
ACTION=install
PURGE=""
QUIET_UPGRADE=0

say(){ printf '%s\n' "$*"; }
usage(){
    cat <<EOF
AmneziaWG for Asuswrt-Merlin installer
  curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | sh -s -- [options]
Options:
  --version X.Y.Z       install that release instead of the latest
  --ipk FILE            install a local .ipk (no download)
  --force               reinstall even if this version is already installed
  --no-verify           skip the SHA-256 check (not recommended)
  uninstall [--purge]   remove the addon (--purge: also its settings)
EOF
}
die(){ printf 'ERROR: %s\n' "$*" >&2; cleanup; exit 1; }

TMP=""
cleanup(){
    [ -n "$TMP" ] && rm -rf "$TMP"
    rm -f "$NO_AUTOSTART_FLAG"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

while [ $# -gt 0 ]; do
    case "$1" in
        --version) WANT_VERSION=${2#v}; shift ;;
        --ipk) LOCAL_IPK=$2; shift ;;
        --force) FORCE=1 ;;
        --no-verify) VERIFY=0 ;;
        --upgrade) QUIET_UPGRADE=1 ;;
        uninstall|--uninstall) ACTION=uninstall ;;
        --purge) PURGE=purge ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
    shift
done

fetch(){ # fetch <url> <out>
    curl -fsSL --retry 3 --connect-timeout 15 --max-time 300 \
        -A "amneziawg-merlin-installer" -o "$2" "$1"
}

# Merlin's ash has no working `command -v` (nor `id`): find programs by
# scanning PATH ourselves.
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

sha256_of(){
    if have sha256sum; then
        sha256sum "$1" | cut -d' ' -f1
    elif have openssl; then
        openssl dgst -sha256 -r "$1" | cut -d' ' -f1
    else
        return 1
    fi
}

# --------------------------------------------------------------- checks

# Merlin's BusyBox has no `id` applet; the kernel's view of our uid is
# always in /proc (the fake root in tests can provide its own).
is_root(){
    _st="$R/proc/self/status"
    [ -f "$_st" ] || _st=/proc/self/status
    [ "$(awk '/^Uid:/ { print $2; exit }' "$_st" 2>/dev/null)" = 0 ]
}

preflight(){
    is_root || die "run this as the router's admin user (root)"
    if [ ! -f "$R/usr/sbin/helper.sh" ] || ! nvram get rc_support 2>/dev/null | grep -q am_addons; then
        die "this is not Asuswrt-Merlin with addon support (384.15 or newer is required)"
    fi
    if [ ! -x "$R/opt/bin/opkg" ]; then
        say "Entware is not installed. Install it first:"
        say "  1. plug in a USB drive (ext4)"
        say "  2. run: amtm   and choose 'ep' (Entware)"
        die "Entware not found"
    fi
    if [ "$(nvram get jffs2_scripts 2>/dev/null)" != 1 ]; then
        say "Enabling 'JFFS custom scripts and configs' (needed for the web UI and autostart)..."
        nvram set jffs2_scripts=1 && nvram commit
    fi
    have curl || die "curl not found in PATH ($PATH)"
}

detect_arch(){
    for _a in $(opkg print-architecture 2>/dev/null | awk '$1 == "arch" { print $2 }'); do
        for _s in $SUPPORTED_ARCHES; do
            [ "$_a" = "$_s" ] && { echo "$_a"; return 0; }
        done
    done
    case "$(uname -m)" in
        aarch64) echo "aarch64-3.10" ;;
        armv7l)
            case "$(uname -r)" in 2.6.*) echo "armv7-2.6" ;; *) echo "armv7-3.2" ;; esac ;;
        *) return 1 ;;
    esac
}

installed_version(){
    opkg list-installed amneziawg 2>/dev/null | awk '{ print $3 }' | sed 's/-[0-9]*$//'
}

# --------------------------------------------------------------- release lookup

# Sets PKG_NAME, PKG_URL, PKG_SHA (may be empty), PKG_VERSION.
find_release(){
    _arch=$1
    if [ -n "$WANT_VERSION" ]; then
        _api="$API/tags/v$WANT_VERSION"
        _base="$DL/download/v$WANT_VERSION"
    else
        _api="$API/latest"
        _base="$DL/latest/download"
    fi
    PKG_NAME="" PKG_URL="" PKG_SHA="" PKG_VERSION=""

    # 1) GitHub API: asset list with a sha256 digest per asset
    if fetch "$_api" "$TMP/release.json" 2>/dev/null; then
        _line=$(tr ',{}' '\n\n\n' < "$TMP/release.json" | awk -F'"' -v arch="$_arch" '
            $2 == "tag_name" { tag = $4 }
            $2 == "name" { name = $4 }
            $2 == "digest" { dig = $4; sub(/^sha256:/, "", dig) }
            $2 == "browser_download_url" {
                if (name ~ ("^amneziawg_.*_" arch "[.]ipk$")) { print tag "\t" name "\t" dig "\t" $4; exit }
                name = ""; dig = ""
            }')
        if [ -n "$_line" ]; then
            PKG_VERSION=$(printf '%s' "$_line" | cut -f1 | sed 's/^v//')
            PKG_NAME=$(printf '%s' "$_line" | cut -f2)
            PKG_SHA=$(printf '%s' "$_line" | cut -f3)
            PKG_URL=$(printf '%s' "$_line" | cut -f4)
        fi
    fi

    # 2) No API (rate limit, blocked): the release's SHA256SUMS file
    if [ -z "$PKG_NAME" ] && fetch "$_base/SHA256SUMS" "$TMP/SHA256SUMS" 2>/dev/null; then
        # "hash  name" or "hash *name" (binary-mode sha256sum)
        _line=$(awk -v arch="$_arch" '{ n = $2; sub(/^[*]/, "", n) }
            n ~ ("^amneziawg_.*_" arch "[.]ipk$") { print $1 "\t" n; exit }' "$TMP/SHA256SUMS")
        if [ -n "$_line" ]; then
            PKG_SHA=$(printf '%s' "$_line" | cut -f1)
            PKG_NAME=$(printf '%s' "$_line" | cut -f2)
            PKG_URL="$_base/$PKG_NAME"
            PKG_VERSION=$(printf '%s' "$PKG_NAME" | sed 's/^amneziawg_\([^-_]*\)-.*/\1/')
        fi
    fi
    [ -n "$PKG_NAME" ] || die "no package for $_arch in release ${WANT_VERSION:-latest} (is GitHub reachable? try: curl -I https://github.com)"

    # Old releases have no SHA256SUMS: their digest came from the API above
    if [ -z "$PKG_SHA" ] && [ -f "$TMP/SHA256SUMS" ]; then
        PKG_SHA=$(awk -v n="$PKG_NAME" '{ f = $2; sub(/^[*]/, "", f) } f == n { print $1 }' "$TMP/SHA256SUMS")
    fi
    case "$PKG_URL" in
        https://github.com/*) ;;
        *) die "unexpected download URL: $PKG_URL" ;;
    esac
}

# --------------------------------------------------------------- actions

do_uninstall(){
    is_root || die "run this as root"
    if [ -x "$ADDON" ]; then
        say "Stopping and removing the addon..."
        "$ADDON" uninstall $PURGE </dev/null
    fi
    if opkg list-installed amneziawg 2>/dev/null | grep -q .; then
        opkg remove amneziawg </dev/null
    fi
    say "AmneziaWG removed.${PURGE:+ Settings were deleted too.}"
}

do_install(){
    preflight
    TMP=$(mktemp -d "$R/tmp/amneziawg-install.XXXXXX" 2>/dev/null) || {
        TMP="$R/tmp/amneziawg-install.$$"
        mkdir -p "$TMP" || die "cannot create a temp directory"
    }

    _arch=$(detect_arch) || die "unsupported CPU: $(uname -m) (supported: $SUPPORTED_ARCHES)"
    _cur=$(installed_version)
    say "Router architecture: $_arch"
    [ -n "$_cur" ] && say "Installed version:   $_cur"

    if [ -n "$LOCAL_IPK" ]; then
        [ -f "$LOCAL_IPK" ] || die "file not found: $LOCAL_IPK"
        _ipk=$LOCAL_IPK
        _ver=$(basename "$LOCAL_IPK" | sed -n 's/^amneziawg_\([^-_]*\)-.*/\1/p')
    else
        say "Looking up release ${WANT_VERSION:-latest}..."
        find_release "$_arch"
        _ver=$PKG_VERSION
        say "Release:             $_ver ($PKG_NAME)"
        if [ "$_cur" = "$_ver" ] && [ "$FORCE" != 1 ]; then
            say "AmneziaWG $_ver is already installed (use --force to reinstall)."
            return 0
        fi
        _ipk="$TMP/$PKG_NAME"
        say "Downloading..."
        fetch "$PKG_URL" "$_ipk" || die "download failed: $PKG_URL"
        if [ "$VERIFY" = 1 ]; then
            [ -n "$PKG_SHA" ] || die "the release publishes no SHA-256 for $PKG_NAME (re-run with --no-verify to install anyway)"
            _got=$(sha256_of "$_ipk") || die "no sha256sum/openssl to verify the download (re-run with --no-verify to skip)"
            [ "$_got" = "$PKG_SHA" ] || die "SHA-256 mismatch for $PKG_NAME: expected $PKG_SHA, got $_got"
            say "SHA-256 verified:    $_got"
        else
            say "WARNING: SHA-256 check skipped (--no-verify)"
        fi
    fi

    _was_running=0
    ip link show awg0 >/dev/null 2>&1 && _was_running=1
    if [ "$_was_running" = 1 ] && [ -x "$ADDON" ]; then
        say "Stopping the running tunnel..."
        "$ADDON" stop </dev/null
    fi

    # opkg may run the init script; keep it from starting a half-updated tunnel
    touch "$NO_AUTOSTART_FLAG"
    _opts=""
    [ "$FORCE" = 1 ] && _opts="--force-reinstall"
    say "Installing with opkg..."
    # shellcheck disable=SC2086
    if ! opkg install $_opts "$_ipk" </dev/null; then
        say "opkg refused the package, retrying with --force-architecture"
        # shellcheck disable=SC2086
        opkg install $_opts --force-architecture "$_ipk" </dev/null || die "opkg install failed"
    fi
    rm -f "$NO_AUTOSTART_FLAG"

    [ -x "$ADDON" ] || die "installation incomplete: $ADDON missing"
    "$ADDON" install_page </dev/null >/dev/null 2>&1 || say "WARNING: web UI page could not be mounted (see: $ADDON install_page)"

    if [ "$_was_running" = 1 ]; then
        say "Starting the tunnel again..."
        "$ADDON" start </dev/null || say "WARNING: the tunnel did not come back up, check the log in the web UI"
    fi

    _now=$("$ADDON" version 2>/dev/null)
    say ""
    say "============================================"
    say "  AmneziaWG ${_now:-$_ver} installed"
    say "============================================"
    if [ "$QUIET_UPGRADE" != 1 ]; then
        say "  Web UI:  VPN > AmneziaWG (log out and back in if the tab is missing)"
        say "  CLI:     $ADDON {start|stop|restart|status}"
        say "  Remove:  curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | sh -s -- uninstall"
    fi
}

case "$ACTION" in
    uninstall) do_uninstall ;;
    *) do_install ;;
esac
