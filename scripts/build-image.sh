#!/usr/bin/env bash
# build-image.sh - pack the running system into a flashable disk image
#
# This runs ON the target machine (or an identical one) and produces an image
# that is safe to publish: no accounts, no machine-id, no SSH host keys.
#
# Usage:
#   sudo ./build-image.sh --out /mnt/data/gaokun3.img.zst
#   sudo ./build-image.sh --out /tmp/test.img --no-compress --size 8G
#
set -euo pipefail

OUT=""
SIZE=""
COMPRESS=1
DSIZE_ARG=""

msg()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"

while [ $# -gt 0 ]; do
    case "$1" in
        --out)          OUT="$2"; shift 2 ;;
        --size)         SIZE="$2"; shift 2 ;;
        --no-compress)  COMPRESS=0; shift ;;
        *) die "unknown option: $1" ;;
    esac
done

[ -n "$OUT" ] || die "--out is required"
command -v rsync >/dev/null || die "rsync missing"
command -v partprobe >/dev/null || die "partprobe missing (parted)"

# ---------------------------------------------------------------- 1. snapshot
WORK=$(mktemp -d /var/tmp/gaokun-img.XXXXXX)
trap 'rm -rf "$WORK" 2>/dev/null || true' EXIT

msg "staging the root filesystem into $WORK/root"
mkdir -p "$WORK/root"

# Exclusions: virtual filesystems, plus the large / machine-specific payloads
# that must not ship in a published image.
#
# PRINCIPLE: ship a CLEAN SYSTEM.
#   - Keep everything installed by apt (system, KDE, drivers, base tools in
#     /usr/bin: curl, wget, git, nano, htop, rsync, zstd, ...)
#   - Drop anything a human installed by hand into /opt or their home dir.
#
# Sizes on the reference machine, for context:
#   /home               41G   user data (never published)
#   /opt               5.0G   WPS 2.2G, xiezuo 1.2G, wechat 718M, QQ 652M, chrome 448M
#   /var/lib/waydroid  3.2G   Android container images (regenerated on demand)
#   /var/lib/flatpak   1.7G   per-user Flatpak runtimes (pulled in again)
#   /var/log           1.8G   logs
rsync -aHAXx --numeric-ids \
    --exclude=/proc/* --exclude=/sys/* --exclude=/dev/* \
    --exclude=/run/* --exclude=/tmp/* \
    --exclude=/var/tmp/* \
    --exclude=/var/cache/* --exclude=/var/log/* \
    --exclude=/var/lib/waydroid/* \
    --exclude=/var/lib/flatpak/* \
    --exclude=/var/lib/clash-verge-service/* \
    --exclude=/opt/* \
    --exclude=/home/* \
    --exclude=/root/* \
    --exclude=/mnt/* --exclude=/media/* \
    --exclude=/boot/efi/* \
    --exclude=/lost+found \
    --exclude=/swapfile --exclude=/swap.img \
    / "$WORK/root/"

# /opt is emptied, but keep the directory itself so third-party installers
# still have somewhere to land.
mkdir -p "$WORK/root/opt"

# ---------------------------------------------------------------- 2. scrub
msg "scrubbing machine-specific state"

# Identity that must be regenerated per install
: > "$WORK/root/etc/machine-id"
rm -f "$WORK/root/var/lib/dbus/machine-id"
rm -f "$WORK/root/etc/ssh/ssh_host_"*
rm -f "$WORK/root/etc/udev/rules.d/70-persistent-net.rules"

# NetworkManager connection profiles (contain other people's WiFis)
rm -rf "$WORK/root/etc/NetworkManager/system-connections/"*

# Personal GRUB theme: its background image is the owner's own wallpaper.
# Shipping it would leak personal artwork into every installed system.
rm -rf "$WORK/root/boot/grub/themes/"* 2>/dev/null || true
sed -i '/^GRUB_THEME=/d' "$WORK/root/etc/default/grub" 2>/dev/null || true

# Generic hostname (the builder's machine name must not leak either)
echo gaokun3 > "$WORK/root/etc/hostname" 2>/dev/null || true
sed -i 's/^127\.0\.1\.1.*/127.0.1.1\tgaokun3/' "$WORK/root/etc/hosts" 2>/dev/null || true

# Root path in fstab may point at OUR uuid; drop it so the image is portable
sed -i '/^UUID=.*\s\/\s+ext4/d' "$WORK/root/etc/fstab"
sed -i '/^UUID=.*\s\/boot\/efi\s/d' "$WORK/root/etc/fstab"
sed -i '/^UUID=.*\s\/mnt\/data\s/d' "$WORK/root/etc/fstab"

# Accounts: keep system users, drop humans and their home directories
msg "removing human accounts"
for h in $(awk -F: '($3>=1000 && $3<65534) {print $1}' "$WORK/root/etc/passwd"); do
    warn "  dropping account: $h"
    sed -i "/^$h:/d" "$WORK/root/etc/passwd"
    sed -i "/^$h:/d" "$WORK/root/etc/shadow"
    sed -i "/^$h:/d" "$WORK/root/etc/group"
    sed -i "/^$h:/d" "$WORK/root/etc/gshadow"
    rm -rf "$WORK/root/home/$h"
done
mkdir -p "$WORK/root/home"

# Nothing should be able to log in with a password on first boot
if [ -e "$WORK/root/etc/shadow" ]; then
    sed -i 's/^root:.*/root:!*:19000:0:99999:7:::/' "$WORK/root/etc/shadow"
fi

# Make sure the OOBE service is armed
if [ -x "$WORK/root/usr/local/bin/oobe-setup" ]; then
    ln -sf /etc/systemd/system/oobe.service \
        "$WORK/root/etc/systemd/system/multi-user.target.wants/oobe.service" 2>/dev/null || true
else
    warn "oobe-setup not installed; first boot will have NO account (root locked)"
fi

# First-boot marker must not exist
rm -f "$WORK/root/var/lib/oobe-done"

# ---------------------------------------------------------------- 3. image
# Choose a duration: explicit --size wins, else size of the staged data.
USED=$(du -s -B1 "$WORK/root" | cut -f1)
NEED=$(( USED + USED / 5 + 512*1024*1024 ))     # +20% + 512 MiB slack
if [ -n "$SIZE" ]; then
    DSIZE_ARG="$SIZE"
else
    DSIZE_ARG=$(( (NEED + 1024*1024*1024 - 1) / (1024*1024*1024) ))G
fi

msg "creating raw image ($DSIZE_ARG) at $OUT"
truncate -s 0 "$WORK/raw.img"
truncate -s "$DSIZE_ARG" "$WORK/raw.img"
mkfs.ext4 -q -F -L gaokun3 "$WORK/raw.img"

msg "copying filesystem into the image"
MNT="$WORK/mnt"
mkdir -p "$MNT"
mount -o loop "$WORK/raw.img" "$MNT"
rsync -aHAX --numeric-ids "$WORK/root/" "$MNT/"

# GRUB needs these present inside the image
mkdir -p "$MNT/boot/efi" "$MNT/proc" "$MNT/sys" "$MNT/dev" "$MNT/tmp"
chmod 1777 "$MNT/tmp"

df -h "$MNT" || true
umount "$MNT"

# ---------------------------------------------------------------- 4. compress
if [ "$COMPRESS" -eq 1 ]; then
    command -v zstd >/dev/null || die "zstd missing (apt install zstd)"
    msg "compressing with zstd -19"
    zstd -19 -T0 --long=27 -f "$WORK/raw.img" -o "$OUT"
else
    mv "$WORK/raw.img" "$OUT"
fi

msg "done"
ls -lh "$OUT"
cat <<EOF

Next steps:
  1. Publish the image (+ sha256sum) as a GitHub Release asset:
       sha256sum "$OUT" > SHA256SUMS
  2. The image is a single ext4 partition blob. To make it bootable as a disk
     image you additionally need a partition table + EFI system partition.
     Use scripts/mkdisk.sh for that step.
  3. Test the result on real hardware before announcing it.

EOF
