#!/usr/bin/env bash
# Build and install the desktop stack pinned in versions.env (upstream master
# plus the henn patches); every other dependency is Ubuntu's:
#   wlroots + labwc  -> $PREFIX (found through rpath $PREFIX/lib)
#   quickshell       -> $PREFIX/bin/quickshell; /usr/bin/quickshell is diverted to it
#   dms              -> $PREFIX/bin/dms (patched QML shell and the dux-qt-base
#                       runtime embedded); /usr/bin/dms is diverted to it, the apt
#                       dms package only supplies dependencies and the user unit
#   greeter          -> $PREFIX/bin/dms-greeter, linked from /usr/local/bin
#   tlp              -> tlp, tlp-rdw and tlp-pd debs built from the fork; Ubuntu's
#                       copies are pinned out (/etc/apt/preferences.d/henn-tlp);
#                       laptops only, unless asked for by name
#   dotfiles         -> cloned to ~/dotfiles (HENN_DOTFILES), whose install.sh runs
# Run it again after changing versions.env; parts whose pin did not change are skipped.
#
# Usage: ./install.sh [--skip-apt] [--force] [--no-dotfiles] [component...]
#   component: wlroots, labwc, quickshell, dms, greeter, tlp, dotfiles (default: all)
#   --skip-apt  do not add PPAs or install packages
#   --force     rebuild even if the installed pin matches
#   --no-dotfiles  leave the dotfiles out
# HENN_JOBS sets the build parallelism (default 8; more can push a 16 GB
# machine into swap during the C++ builds).
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"
. ./versions.env

PREFIX=${PREFIX:-/opt/henn}
SRC=${HENN_SRC:-${XDG_CACHE_HOME:-$HOME/.cache}/henn-desktop/src}
STATE=$PREFIX/share/henn-desktop/installed.env

skip_apt=
force=
no_dotfiles=
components=()
for arg in "$@"; do
    case $arg in
    --skip-apt) skip_apt=1 ;;
    --force) force=1 ;;
    --no-dotfiles) no_dotfiles=1 ;;
    wlroots | labwc | quickshell | dms | greeter | tlp | dotfiles) components+=("$arg") ;;
    -h | --help)
        sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    *)
        echo "unknown argument: $arg" >&2
        exit 2
        ;;
    esac
done
if [ ${#components[@]} -eq 0 ]; then
    components=(wlroots labwc quickshell dms greeter)
    compgen -G '/sys/class/power_supply/BAT*' >/dev/null && components+=(tlp)
    [ -n "$no_dotfiles" ] || components+=(dotfiles)
fi

JOBS=${HENN_JOBS:-8}
export CMAKE_BUILD_PARALLEL_LEVEL=$JOBS
# wlroots is found in $PREFIX, the build-only wayland-protocols in $BUILD_PREFIX.
BUILD_PREFIX=$SRC/build-prefix
PKGCONF=$PREFIX/lib/pkgconfig:$BUILD_PREFIX/share/pkgconfig

SUDO=
[ "$(id -u)" -eq 0 ] || SUDO=sudo

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

wants() {
    local c
    for c in "${components[@]}"; do [ "$c" = "$1" ] && return 0; done
    return 1
}

installed_ref() {
    [ -r "$STATE" ] && sed -n "s/^$1=//p" "$STATE"
}

up_to_date() {
    [ -z "$force" ] && [ "$(installed_ref "$1")" = "$2" ]
}

record_ref() {
    local tmp
    tmp=$(mktemp)
    { [ -r "$STATE" ] && grep -v "^$1=" "$STATE"; echo "$1=$2"; } >"$tmp" || true
    $SUDO install -Dm644 "$tmp" "$STATE"
    rm -f "$tmp"
}

# fetch <dir> <repo> <ref>: clone or update a checkout and detach it at ref.
fetch() {
    local dir=$SRC/$1
    if [ ! -d "$dir/.git" ]; then
        git clone --filter=blob:none "$2" "$dir"
    fi
    git -C "$dir" remote set-url origin "$2"
    git -C "$dir" fetch --tags origin
    git -C "$dir" checkout --detach --force "$3"
}

# meson_build <dir> <meson setup args...>: configure fresh, build, install.
meson_build() {
    local dir=$1
    shift
    rm -rf "$dir/build"
    PKG_CONFIG_PATH=$PKGCONF meson setup "$dir/build" "$dir" \
        -Dpkg_config_path="$PKGCONF" --wrap-mode=nofallback "$@"
    CPATH=$BUILD_PREFIX/include ninja -C "$dir/build" -j "$JOBS"
    $SUDO ninja -C "$dir/build" install
}

install_packages() {
    log "Adding the DMS PPAs and installing packages"
    $SUDO apt-get update
    $SUDO apt-get install -y software-properties-common git
    $SUDO add-apt-repository -y ppa:avengemedia/dms
    $SUDO add-apt-repository -y ppa:avengemedia/danklinux

    # Build dependencies of wlroots and labwc.
    $SUDO apt-get install -y --no-install-recommends \
        build-essential meson ninja-build pkg-config cmake gettext scdoc \
        wayland-protocols libwayland-dev libdrm-dev libpixman-1-dev \
        libxkbcommon-dev libudev-dev libseat-dev libinput-dev \
        libdisplay-info-dev libliftoff-dev hwdata libgbm-dev libegl-dev \
        libgles-dev libvulkan-dev glslang-tools liblcms2-dev \
        libxcb1-dev libxcb-composite0-dev libxcb-ewmh-dev libxcb-icccm4-dev \
        libxcb-render0-dev libxcb-res0-dev libxcb-xfixes0-dev \
        libxcb-errors-dev xwayland \
        libxml2-dev libglib2.0-dev libcairo2-dev libpango1.0-dev \
        librsvg2-dev libpng-dev libsfdo-dev

    # quickshell, and dux-qt-base inside dms and dms-greeter (a quickshell fork).
    $SUDO apt-get install -y --no-install-recommends \
        qt6-base-dev qt6-base-private-dev qt6-declarative-dev \
        qt6-declarative-private-dev qt6-shadertools-dev qt6-wayland-dev \
        qt6-wayland-private-dev qt6-svg-dev libcli11-dev spirv-tools \
        libjemalloc-dev libpipewire-0.3-dev libpam0g-dev \
        libpolkit-agent-1-dev libpolkit-gobject-1-dev libcpptrace-dev \
        libunwind-dev

    # dms and dms-greeter are built from the forks (Go, toolchain version from
    # their go.mod). The apt dms package still brings the runtime
    # dependencies and the systemd user unit; apt's quickshell is diverted.
    $SUDO apt-get install -y --no-install-recommends golang-go make
    $SUDO apt-get install -y dms

    # TLP debs (see install_tlp).
    $SUDO apt-get install -y --no-install-recommends debhelper dh-python python3

    # What the dotfiles configure or run.
    if wants dotfiles; then
        $SUDO apt-get install -y stow keyd alacritty wlr-randr \
            xdg-desktop-portal-wlr breeze-cursor-theme fonts-noto-core \
            x11-xserver-utils
    fi
}

# Protocol XML and enum headers for the wlroots and labwc builds, kept out of
# the system. Remove once Ubuntu's wayland-protocols is >= 1.48.
build_wayland_protocols() {
    log "Preparing wayland-protocols $WAYLAND_PROTOCOLS_REF (build only)"
    fetch wayland-protocols "$WAYLAND_PROTOCOLS_REPO" "$WAYLAND_PROTOCOLS_REF"
    rm -rf "$SRC/wayland-protocols/build" "$BUILD_PREFIX"
    meson setup "$SRC/wayland-protocols/build" "$SRC/wayland-protocols" \
        --prefix="$BUILD_PREFIX" -Dtests=false
    ninja -C "$SRC/wayland-protocols/build" install
}

build_wlroots() {
    if up_to_date WLROOTS "$WLROOTS_REF"; then
        log "wlroots is already at $WLROOTS_REF"
        return
    fi
    log "Building wlroots $WLROOTS_REF"
    build_wayland_protocols
    fetch wlroots "$WLROOTS_REPO" "$WLROOTS_REF"
    meson_build "$SRC/wlroots" --prefix="$PREFIX" --libdir=lib \
        --buildtype=release -Dexamples=false -Dxwayland=enabled
    record_ref WLROOTS "$WLROOTS_REF"
    # labwc must be relinked against the new wlroots.
    force_labwc=1
}

build_labwc() {
    if [ -z "${force_labwc:-}" ] && up_to_date LABWC "$LABWC_REF"; then
        log "labwc is already at $LABWC_REF"
        return
    fi
    log "Building labwc $LABWC_REF"
    build_wayland_protocols
    fetch labwc "$LABWC_REPO" "$LABWC_REF"
    meson_build "$SRC/labwc" \
        --prefix="$PREFIX" --buildtype=release \
        -Dc_link_args="-Wl,-rpath,$PREFIX/lib" -Dxwayland=enabled
    if ! ldd "$PREFIX/bin/labwc" | grep -q "$PREFIX/lib/libwlroots"; then
        echo "labwc is not linked to $PREFIX/lib/libwlroots" >&2
        exit 1
    fi
    record_ref LABWC "$LABWC_REF"
}

build_quickshell() {
    if up_to_date QUICKSHELL "$QUICKSHELL_REF" &&
        [ "$(readlink /usr/bin/quickshell)" = "$PREFIX/bin/quickshell" ]; then
        log "quickshell is already at $QUICKSHELL_REF"
        return
    fi
    log "Building quickshell $QUICKSHELL_REF"
    fetch quickshell "$QUICKSHELL_REPO" "$QUICKSHELL_REF"
    rm -rf "$SRC/quickshell/build"
    cmake -GNinja -S "$SRC/quickshell" -B "$SRC/quickshell/build" \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DDISTRIBUTOR="henn-desktop (source build)"
    ninja -C "$SRC/quickshell/build" -j "$JOBS"
    $SUDO ninja -C "$SRC/quickshell/build" install
    $SUDO ln -sfn quickshell "$PREFIX/bin/qs"
    # /usr/bin/qs is a relative link to quickshell, so it follows along.
    if [ "$(dpkg-divert --truename /usr/bin/quickshell)" != /usr/bin/quickshell.distrib ]; then
        $SUDO dpkg-divert --local --rename --divert /usr/bin/quickshell.distrib --add /usr/bin/quickshell
    fi
    $SUDO ln -sfn "$PREFIX/bin/quickshell" /usr/bin/quickshell
    record_ref QUICKSHELL "$QUICKSHELL_REF"
}

divert_dms() {
    # Keep apt's binary as /usr/bin/dms.distrib (also on later dms upgrades)
    # and point /usr/bin/dms at ours, so the unit and `dms ipc` use it.
    if [ "$(dpkg-divert --truename /usr/bin/dms)" != /usr/bin/dms.distrib ]; then
        $SUDO dpkg-divert --local --rename --divert /usr/bin/dms.distrib --add /usr/bin/dms
    fi
    $SUDO ln -sfn "$PREFIX/bin/dms" /usr/bin/dms
}

install_dms_portal() {
    # Apps' file dialogs use the DMS file browser (xdg-desktop-portal
    # FileChooser). /etc/xdg overrides labwc's packaged portals.conf.
    $SUDO install -Dm644 "$SRC/dms/assets/dms.portal" /usr/share/xdg-desktop-portal/portals/dms.portal
    printf '%s\n' '[preferred]' 'default=wlr;*' 'org.freedesktop.impl.portal.Inhibit=none' \
        'org.freedesktop.impl.portal.FileChooser=dms;gtk' |
        $SUDO install -Dm644 /dev/stdin /etc/xdg/xdg-desktop-portal/labwc-portals.conf
}

install_dms() {
    if up_to_date DMS "$DMS_REF" && [ "$(readlink /usr/bin/dms)" = "$PREFIX/bin/dms" ]; then
        log "dms is already at $DMS_REF"
        return
    fi
    log "Building dms $DMS_REF"
    fetch dms "$DMS_REPO" "$DMS_REF"
    git -C "$SRC/dms" submodule update --init --recursive

    # Same build as the distro packages: no self-update, shell embedded, plus
    # the dux-qt-base runtime it dlopens (QTBASE=1).
    GOTOOLCHAIN=auto make -C "$SRC/dms/core" build-distro QTBASE=1
    $SUDO install -Dm755 "$SRC/dms/core/bin/dms" "$PREFIX/bin/dms"
    divert_dms
    install_dms_portal
    record_ref DMS "$DMS_REF"
    restart_dms=1
}

install_greeter() {
    if up_to_date GREETER "$GREETER_REF" &&
        [ "$(readlink /usr/local/bin/dms-greeter)" = "$PREFIX/bin/dms-greeter" ]; then
        log "dms-greeter is already at $GREETER_REF"
        return
    fi
    log "Building dms-greeter $GREETER_REF"
    fetch dux-greeter "$GREETER_REPO" "$GREETER_REF"
    git -C "$SRC/dux-greeter" submodule update --init --recursive
    GOTOOLCHAIN=auto make -C "$SRC/dux-greeter/core" build QTBASE=1
    $SUDO install -Dm755 "$SRC/dux-greeter/core/bin/dms-greeter" "$PREFIX/bin/dms-greeter"
    # greetd runs /usr/local/bin/dms-greeter (through the labwc wrapper);
    # apt's /usr/bin/dms-greeter stays for `dms-greeter sync` and its assets.
    $SUDO ln -sfn "$PREFIX/bin/dms-greeter" /usr/local/bin/dms-greeter
    record_ref GREETER "$GREETER_REF"
}

install_tlp() {
    if up_to_date TLP "$TLP_REF" && dpkg-query -W -f='${Status}' tlp-pd 2>/dev/null | grep -q 'ok installed'; then
        log "tlp is already at $TLP_REF"
        return
    fi
    log "Building tlp $TLP_REF"
    fetch TLP "$TLP_REPO" "$TLP_REF"
    rm -f "$SRC"/tlp*.deb
    (cd "$SRC/TLP" && dpkg-buildpackage -us -uc -b)

    # Ubuntu ships TLP 1.8 without tlp-pd; never let apt swap ours for it.
    $SUDO tee /etc/apt/preferences.d/henn-tlp >/dev/null <<'EOF'
# TLP, TLP-RDW and TLP-PD are built from henn-dotfiles/TLP by henn-desktop.
# Never take Ubuntu's versions, not even when they are newer.
Package: tlp tlp-rdw tlp-pd power-profiles-daemon tuned tuned-ppd
Pin: release o=Ubuntu
Pin-Priority: -1
EOF
    # confold keeps a /etc/tlp.conf the user changed.
    $SUDO apt-get install -y -o Dpkg::Options::=--force-confold \
        "$SRC"/tlp_*.deb "$SRC"/tlp-rdw_*.deb "$SRC"/tlp-pd_*.deb
    $SUDO systemctl restart tlp tlp-pd
    record_ref TLP "$TLP_REF"
    restart_dms=1
}

install_dotfiles() {
    local dir=${HENN_DOTFILES:-$HOME/dotfiles}
    if [ ! -e "$dir" ]; then
        git clone "$DOTFILES_REPO" "$dir"
    elif [ "$(git -C "$dir" remote get-url origin 2>/dev/null)" != "$DOTFILES_REPO" ]; then
        echo "$dir is not a clone of $DOTFILES_REPO: skipping the dotfiles (set HENN_DOTFILES to use another directory)" >&2
        return 0
    fi
    log "Installing the dotfiles from $dir"
    "$dir/install.sh"
}

[ -n "$skip_apt" ] || install_packages
mkdir -p "$SRC"
wants wlroots && build_wlroots
wants labwc && build_labwc
wants quickshell && build_quickshell
wants dms && install_dms
wants greeter && install_greeter
wants tlp && install_tlp
wants dotfiles && install_dotfiles

if [ -n "${restart_dms:-}" ] && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] &&
    systemctl --user is-active --quiet dms 2>/dev/null; then
    log "Restarting the dms service"
    systemctl --user daemon-reload
    systemctl --user restart dms
    systemctl --user try-restart xdg-desktop-portal
fi

log "Done. Installed pins ($STATE):"
cat "$STATE"
