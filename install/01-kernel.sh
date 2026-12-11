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
while [ $# -gt 0 ]; do
    case "$1" in
        --image) IMAGE="$2"; shift 2 ;;
        --dtb)   DTB="$2";   shift 2 ;;
        --src)   SRC="$2";   shift 2 ;;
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

# ---------------------------------------------------------------- grub entry
msg "writing GRUB entry"
ROOT_UUID=$(findmnt -no UUID /)
[ -n "$ROOT_UUID" ] || die "cannot determine root UUID"

install -d -m 0755 /etc/grub.d /boot/grub/themes
cat > /etc/grub.d/40_custom <<EOF
#!/bin/sh
exec tail -n +3 \$0

menuentry 'Debian gaokun3 (7.2.5 EL1) [GL, hard-decode]' --id gaokun-72orig {
    linux    /boot/vmlinuz-$KVER root=UUID=$ROOT_UUID ro rootwait \\
             clk_ignore_unused pd_ignore_unused arm64.nopauth efi=noruntime \\
             iommu.passthrough=0 iommu.strict=0 pcie_aspm.policy=powersupersave \\
             fbcon=rotate:1 quiet loglevel=3
    devicetree /boot/sc8280xp-huawei-gaokun3.dtb
}
EOF
chmod 0755 /etc/grub.d/40_custom

# Existing installations may have a root grub elsewhere; keep the theme block
# intact and just refresh the menu.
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
