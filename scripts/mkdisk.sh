#!/usr/bin/env bash
# mkdisk.sh - wrap a root filesystem image into a bootable GPT disk image
#
# Takes the ext4 root image produced by build-image.sh and produces a complete
# disk image with:
#   - GPT partition table
#   - EFI system partition (300 MiB, FAT32)
#   - root partition (rest)
#   - GRUB EFI bootloader installed
#   - a default 'user' account (password: user)
#
# Usage:
#   sudo ./mkdisk.sh --root gaokun3.img --out gaokun3-disk.img [--user user --pass user]
#
set -euo pipefail

ROOT_IMG=""
OUT=""
USRNAME="user"
PASSWD="user"
DISK_SIZE=""

msg()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"

while [ $# -gt 0 ]; do
    case "$1" in
        --root) ROOT_IMG="$2"; shift 2 ;;
        --out)  OUT="$2"; shift 2 ;;
        --size) DISK_SIZE="$2"; shift 2 ;;
        --user) USRNAME="$2"; shift 2 ;;
        --pass) PASSWD="$2"; shift 2 ;;
        *) die "unknown option: $1" ;;
    esac
done

[ -n "$ROOT_IMG" ] && [ -f "$ROOT_IMG" ] || die "--root <ext4 image> required"
[ -n "$OUT" ] || die "--out <disk image> required"

for t in sgdisk mformat mkfs.vfat grub-install chroot; do
    command -v "$t" >/dev/null || warn "missing tool: $t"
done

WORK=$(mktemp -d /var/tmp/mkdisk.XXXXXX)
MNT_ROOT="$WORK/root"
MNT_EFI="$WORK/efi"

cleanup() {
    umount "$MNT_ROOT/boot/efi" 2>/dev/null || true
    umount "$MNT_ROOT" 2>/dev/null || true
    umount "$MNT_EFI" 2>/dev/null || true
    for d in "$WORK"/*; do
        if mountpoint -q "$d" 2>/dev/null; then umount -l "$d" || true; fi
    done
    rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

# ---------------------------------------------------------------- 1. size
ROOT_BYTES=$(stat -c %s "$ROOT_IMG")
# 300 MiB EFI + 64 MiB GPT overhead + root + 10% slack
OVERHEAD=$(( 300*1024*1024 + 64*1024*1024 + ROOT_BYTES/10 ))
TOTAL=$(( ROOT_BYTES + OVERHEAD ))
if [ -n "$DISK_SIZE" ]; then
    TOTAL_FMT="$DISK_SIZE"
else
    TOTAL_FMT=$(( (TOTAL + 1024*1024*1024 - 1) / (1024*1024*1024) ))G
fi
msg "disk image size: $TOTAL_FMT (root=$((ROOT_BYTES/1024/1024))MiB)"

# ---------------------------------------------------------------- 2. layout
msg "creating $OUT with GPT (EFI 300MiB + root)"
truncate -s 0 "$OUT"
truncate -s "$TOTAL_FMT" "$OUT"

sgdisk --zap-all "$OUT" >/dev/null
sgdisk -n 1:2048:+300M -t 1:ef00 -c 1:"EFI System Partition" "$OUT" >/dev/null
sgdisk -n 2:0:0        -t 2:8300 -c 2:"Linux root"         "$OUT" >/dev/null
sgdisk -p "$OUT" | tail -5

# ---------------------------------------------------------------- 3. loop
LOOP=$(losetup --find --show --partscan "$OUT")
msg "loop device: $LOOP"
partprobe "$LOOP" 2>/dev/null || true
sleep 1
p1="${LOOP}p1"; p2="${LOOP}p2"
[ -b "$p1" ] || die "partition $p1 not present"
[ -b "$p2" ] || die "partition $p2 not present"

# ---------------------------------------------------------------- 4. format
msg "formatting EFI partition (vfat)"
mkfs.vfat -F32 -n EFI "$p1" >/dev/null

msg "writing root filesystem into $p2"
dd if="$ROOT_IMG" of="$p2" bs=4M status=progress conv=fsync 2>/dev/null

# ---------------------------------------------------------------- 5. mount
mkdir -p "$MNT_ROOT" "$MNT_EFI"
mount "$p2" "$MNT_ROOT"
mount "$p1" "$MNT_EFI"
mkdir -p "$MNT_ROOT/boot/efi"

# ---------------------------------------------------------------- 6. fstab
msg "writing fstab"
ROOT_UUID=$(blkid -s UUID -o value "$p2")
EFI_UUID=$(blkid -s UUID -o value "$p1")
cat > "$MNT_ROOT/etc/fstab" <<EOF
# <file system>                             <mount point>  <type>  <options>                                  <dump> <pass>
UUID=$ROOT_UUID  /              ext4    errors=remount-ro                          0 1
UUID=$EFI_UUID   /boot/efi      vfat    umask=0077                                 0 1
tmpfs                    /tmp           tmpfs   defaults,nosuid,nodev                      0 0
EOF
cat "$MNT_ROOT/etc/fstab"

# ---------------------------------------------------------------- 7. user
msg "creating default account: $USRNAME"
if ! grep -q "^$USRNAME:" "$MNT_ROOT/etc/passwd"; then
    # Minimal useradd inside chroot needs the target's /proc for some paths
    for d in proc sys dev; do mount --bind "/$d" "$MNT_ROOT/$d" 2>/dev/null || true; done
    chroot "$MNT_ROOT" useradd -m -s /bin/bash -G sudo,audio,video,plugdev,netdev,bluetooth "$USRNAME" || warn "useradd failed"
    chroot "$MNT_ROOT" sh -c "echo '$USRNAME:$PASSWD' | chpasswd" || warn "chpasswd failed"
    for d in proc sys dev; do umount "$MNT_ROOT/$d" 2>/dev/null || true; done
else
    warn "account $USRNAME already exists, leaving as is"
fi

# First-login nag so people change the published password
HOME_DIR="$MNT_ROOT/home/$USRNAME"
if [ -d "$HOME_DIR" ] && [ ! -e "$HOME_DIR/.config/first-login-done" ]; then
    mkdir -p "$HOME_DIR/.config"
    cat > "$HOME_DIR/.config/autostart/change-password.desktop" 2>/dev/null <<'EOF' || true
[Desktop Entry]
Type=Application
Name=Change your password
Comment=The image ships with a default password
Exec=konsole -e bash -c "echo 'Please change your password with: passwd'; passwd; read -p 'Press Enter to close'"
Terminal=false
X-KDE-autostart-after=panel
EOF
    mkdir -p "$HOME_DIR/.config/autostart"
    cat > "$HOME_DIR/.config/autostart/change-password.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Change your password
Comment=This image ships with a default password (user/user)
Exec=konsole -e bash -c "echo 'The default password is user. Please set a new one:'; passwd; read -p 'Press Enter to close'"
Terminal=false
X-KDE-autostart-phase=2
EOF
    chown -R 1000:1000 "$HOME_DIR" 2>/dev/null || true
fi

# ---------------------------------------------------------------- 8. grub
msg "installing GRUB EFI"
GRUB_DIST="gaokun3"
mkdir -p "$MNT_EFI/EFI/BOOT" "$MNT_ROOT/boot/grub"

if [ -d "$MNT_ROOT/usr/lib/grub/arm64-efi" ] || [ -d "$MNT_ROOT/usr/lib/grub/x86_64-efi" ]; then
    ARC=$( [ -d "$MNT_ROOT/usr/lib/grub/arm64-efi" ] && echo arm64 || echo x86_64 )
    for d in proc sys dev dev/pts; do mkdir -p "$MNT_ROOT/$d"; mount --bind "/$d" "$MNT_ROOT/$d" 2>/dev/null || true; done
    mount --bind "$MNT_EFI" "$MNT_ROOT/boot/efi" 2>/dev/null || true

    chroot "$MNT_ROOT" grub-install \
        --target="$ARC-efi" \
        --efi-directory=/boot/efi \
        --bootloader-id="$GRUB_DIST" \
        --no-nvram \
        --removable 2>&1 | tail -5 || warn "grub-install returned non-zero"

    # Minimal menu — only when the rootfs does not already ship its own entries.
    # (A rootfs built from a running gaokun3 install already has 10_first /
    #  15_ucsi / 30_live pointing at the kernels actually present in /boot.)
    if grep -qs "menuentry" "$MNT_ROOT/etc/grub.d/10_first" \
                            "$MNT_ROOT/etc/grub.d/15_ucsi" \
                            "$MNT_ROOT/etc/grub.d/30_live" 2>/dev/null; then
        msg "rootfs already has GRUB entries; leaving them alone"
    else
        cat > "$MNT_ROOT/etc/grub.d/40_custom" <<GRUBEOF
#!/bin/sh
exec tail -n +3 \$0
menuentry 'Debian gaokun3' --id gaokun-default {
    linux /boot/vmlinuz-7.2.5-gaokun3 root=UUID=$ROOT_UUID ro rootwait quiet loglevel=3
    devicetree /boot/sc8280xp-huawei-gaokun3.dtb
}
GRUBEOF
        chmod +x "$MNT_ROOT/etc/grub.d/40_custom"
    fi
    chroot "$MNT_ROOT" update-grub 2>&1 | tail -3 || warn "update-grub failed"

    # Copy fallback bootloader (works even without NVRAM entry)
    if [ -f "$MNT_EFI/EFI/$GRUB_DIST/grubaa64.efi" ]; then
        cp "$MNT_EFI/EFI/$GRUB_DIST/grubaa64.efi" "$MNT_EFI/EFI/BOOT/BOOTAA64.EFI"
    elif [ -f "$MNT_EFI/EFI/$GRUB_DIST/grubx64.efi" ]; then
        cp "$MNT_EFI/EFI/$GRUB_DIST/grubx64.efi" "$MNT_EFI/EFI/BOOT/BOOTX64.EFI"
    fi

    for d in dev/pts dev proc sys; do umount "$MNT_ROOT/$d" 2>/dev/null || true; done
    umount "$MNT_ROOT/boot/efi" 2>/dev/null || true
else
    warn "grub EFI modules not found inside image; boot will need manual GRUB install"
fi

# ---------------------------------------------------------------- 9. finish
msg "unmounting"
sync
umount "$MNT_ROOT"
umount "$MNT_EFI"
losetup -d "$LOOP" 2>/dev/null || true

msg "done: $OUT"
ls -lh "$OUT"

cat <<EOF

Next:
  - Compress:  zstd -19 -T0 -f "$OUT" -o "${OUT}.zst"
  - Split:     split -b 1500M -d "${OUT}.zst" "${OUT}.zst.part"
  - Test on hardware before announcing.
EOF
