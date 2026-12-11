#!/usr/bin/env bash
# 01-kernel.sh - install a working gaokun3 kernel + DTB + GRUB entries
#
# This device does not boot the stock Debian kernel: the panel needs ACPI/DT
# quirks that only exist in the gaokun3 tree. We use the aoripus build
# (kernel-7.2.5-aoripus-ml-gaokun3-eog-el1-venus-r4), patched with the FastRPC
# CMA fix from kernel/fastrpc-cma.patch.
#
# You need either:
#   - a prebuilt Image + DTB (pass --image and --dtb), or
#   - the kernel source tree and cross toolchain (pass --src)
#
set -euo pipefail

msg()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"

IMAGE=""
DTB=""
SRC=""
LIVE_IMAGE=""
LIVE_DTB=""
LIVE_KVER=""
while [ $# -gt 0 ]; do
    case "$1" in
        --image) IMAGE="$2"; shift 2 ;;
        --dtb)   DTB="$2";   shift 2 ;;
        --src)   SRC="$2";   shift 2 ;;
        --live-image) LIVE_IMAGE="$2"; shift 2 ;;
        --live-dtb)   LIVE_DTB="$2";   shift 2 ;;
        --live-kver)  LIVE_KVER="$2";  shift 2 ;;
        *) die "unknown option: $1" ;;
    esac
done

# ---------------------------------------------------------------- prerequisites
msg "checking tools"
for t in dtc cpio; do command -v "$t" >/dev/null || die "$t missing (apt install device-tree-compiler cpio)"; done

# ---------------------------------------------------------------- build path
if [ -n "$SRC" ]; then
    [ -d "$SRC/arch/arm64/boot" ] || die "$SRC is not a kernel tree"
    msg "applying FastRPC CMA patch"
    patch -d "$SRC" -p1 --forward < "$(dirname "$0")/../kernel/fastrpc-cma.patch" || true

    msg "building DTB (needs ARCH/CC set by caller)"
    ( cd "$SRC" && make ARCH=arm64 CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}" \
        qcom/sc8280xp-huawei-gaokun3.dtb )
    DTB="$SRC/arch/arm64/boot/dts/qcom/sc8280xp-huawei-gaokun3.dtb"
    IMAGE="${IMAGE:-$SRC/arch/arm64/boot/Image}"
fi

[ -n "$IMAGE" ] && [ -f "$IMAGE" ] || die "no Image given (use --image or --src)"
[ -n "$DTB" ]   && [ -f "$DTB" ]   || die "no DTB given (use --dtb or --src)"

# ---------------------------------------------------------------- install
KVER="7.2.5-gaokun3"
msg "installing kernel to /boot"
cp "$IMAGE" "/boot/vmlinuz-$KVER"
cp "$DTB"   /boot/sc8280xp-huawei-gaokun3.dtb

# Modules: decompress to a scratch dir first. NEVER `tar -C /` -- the archive
# contains a real lib/ tree which would clobber the usr-merge symlink
# /lib -> usr/lib and brick the system.
if [ -n "${MODULES:-}" ] && [ -f "$MODULES" ]; then
    msg "installing modules from $MODULES"
    tmp=$(mktemp -d)
    tar -C "$tmp" -xf "$MODULES"
    cp -a "$tmp/lib/modules/." /lib/modules/
    depmod -a "$KVER"
    rm -rf "$tmp"
fi

# ---------------------------------------------------------------- grub
KIT_DIR=$(cd "$(dirname "$0")/.." && pwd)
ROOT_UUID=$(findmnt -no UUID /)
[ -n "$ROOT_UUID" ] || die "cannot determine root UUID"

# ---------- initramfs ----------
if command -v update-initramfs >/dev/null 2>&1; then
    msg "generating initramfs for $KVER"
    update-initramfs -c -k "$KVER" >/dev/null 2>&1 || true
fi
INITRD=""
for cand in "initrd.img-$KVER" "initrd-$KVER.img" "initrd-$KVER"; do
    [ -f "/boot/$cand" ] && INITRD="$cand" && break
done
[ -n "$INITRD" ] || die "no initrd for $KVER (run: update-initramfs -c -k $KVER)"

install -d -m 0755 /etc/grub.d /boot/grub/themes

# ---------- theme ----------
if [ -f "$KIT_DIR/grub/theme/theme.txt" ]; then
    msg "installing GRUB theme -> /boot/grub/themes/ayaka"
    rm -rf /boot/grub/themes/ayaka
    install -d -m 0755 /boot/grub/themes/ayaka
    cp -a "$KIT_DIR/grub/theme/." /boot/grub/themes/ayaka/
fi

# ---------- 10_first: default entry ----------
msg "writing /etc/grub.d/10_first"
sed -e "s|__KVER__|$KVER|g" \
    -e "s|__ROOT_UUID__|$ROOT_UUID|g" \
    -e "s|__INITRD__|$INITRD|g" \
    "$KIT_DIR/grub/10_first.template" > /etc/grub.d/10_first
chmod 0755 /etc/grub.d/10_first

# ---------- 20_windows: only when Windows is actually present ----------
if [ -d /boot/efi/EFI/Microsoft ]; then
    ESP_DEV=$(findmnt -no SOURCE /boot/efi 2>/dev/null || true)
    ESP_UUID=""
    [ -n "$ESP_DEV" ] && ESP_UUID=$(blkid -s UUID -o value "$ESP_DEV" 2>/dev/null || true)
    if [ -n "$ESP_UUID" ]; then
        msg "writing /etc/grub.d/20_windows (ESP $ESP_UUID)"
        sed -e "s|__ESP_UUID__|$ESP_UUID|g" \
            "$KIT_DIR/grub/20_windows.template" > /etc/grub.d/20_windows
        chmod 0755 /etc/grub.d/20_windows
    else
        msg "skip 20_windows: cannot read ESP UUID"
    fi
fi

# ---------- 30_live: optional known-good fallback kernel ----------
if [ -n "$LIVE_IMAGE" ] && [ -f "$LIVE_IMAGE" ]; then
    LIVE_KVER="${LIVE_KVER:-live-test}"
    msg "installing fallback kernel as $LIVE_KVER"
    cp "$LIVE_IMAGE" "/boot/vmlinuz-$LIVE_KVER"
    [ -n "$LIVE_DTB" ] && [ -f "$LIVE_DTB" ] && cp "$LIVE_DTB" "/boot/dtb-$LIVE_KVER"
    if command -v update-initramfs >/dev/null 2>&1; then
        update-initramfs -c -k "$LIVE_KVER" >/dev/null 2>&1 || true
    fi
    LIVE_INITRD="initrd-$LIVE_KVER"
    for cand in "initrd.img-$LIVE_KVER" "initrd-$LIVE_KVER.img" "initrd-$LIVE_KVER"; do
        [ -f "/boot/$cand" ] && LIVE_INITRD="$cand" && break
    done
    msg "writing /etc/grub.d/30_live"
    sed -e "s|__LIVE_KVER__|$LIVE_KVER|g" \
        -e "s|__ROOT_UUID__|$ROOT_UUID|g" \
        -e "s|__LIVE_INITRD__|$LIVE_INITRD|g" \
        -e "s|__LIVE_DTB__|dtb-$LIVE_KVER|g" \
        "$KIT_DIR/grub/30_live.template" > /etc/grub.d/30_live
    chmod 0755 /etc/grub.d/30_live
fi

# Auto-generated entries would flood the menu next to our hand-written ones.
chmod -x /etc/grub.d/10_linux /etc/grub.d/30_os-prober 2>/dev/null || true

# ---------- /etc/default/grub ----------
if [ -f /etc/default/grub ]; then
    grep -q '^GRUB_THEME='      /etc/default/grub || echo 'GRUB_THEME="/boot/grub/themes/ayaka/theme.txt"' >> /etc/default/grub
    grep -q '^GRUB_DEFAULT='    /etc/default/grub && sed -i 's|^GRUB_DEFAULT=.*|GRUB_DEFAULT=saved|'    /etc/default/grub || echo 'GRUB_DEFAULT=saved'    >> /etc/default/grub
    grep -q '^GRUB_SAVEDEFAULT=' /etc/default/grub || echo 'GRUB_SAVEDEFAULT=true' >> /etc/default/grub
    grep -q '^GRUB_TIMEOUT='    /etc/default/grub && sed -i 's|^GRUB_TIMEOUT=.*|GRUB_TIMEOUT=3|'        /etc/default/grub || echo 'GRUB_TIMEOUT=3'       >> /etc/default/grub
    grep -q '^GRUB_GFXMODE='    /etc/default/grub || echo 'GRUB_GFXMODE=2560x1600,1280x800,auto' >> /etc/default/grub
    grep -q '^GRUB_DISABLE_SUBMENU=' /etc/default/grub || echo 'GRUB_DISABLE_SUBMENU=y' >> /etc/default/grub
fi

update-grub

cat <<EOF

Kernel installed.

Notes:
  * fbcon=rotate:1 turns the firmware console upright. If your panel is a
    different orientation, adjust or drop it.
  * The DTB we installed contains the FastRPC CMA fix; without it the sensor
    DSP crashes in a watchdog loop (see kernel/fastrpc-cma.patch).
  * Steam via FEX is known to fail to map its window on this machine.

EOF
