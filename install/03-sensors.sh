#!/usr/bin/env bash
# 03-sensors.sh - bring up the SLPI sensor stack on gaokun3
#
# What this does:
#   1. Extracts the Qualcomm sensor configuration from an existing Windows
#      installation (the vendor tree only ships it there).
#   2. Installs hexagonrpcd (Debian) and libssc/ssccli.
#   3. Starts SLPI, then hexagonrpcd with the arguments that actually work.
#
# Requirements:
#   - A Windows partition mounted (auto-detected, or pass the mount path)
#   - The kernel DTB must contain the FastRPC CMA fix (see kernel/fastrpc-cma.patch)
#
# Usage:
#   sudo ./03-sensors.sh [WINDOWS_MOUNT]
#
set -euo pipefail

WIN="${1:-}"
SENSOR_ROOT=/vendor/etc/sensors

msg() { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root"

# ---------------------------------------------------------------- 1. locate Windows
if [ -z "$WIN" ]; then
    msg "looking for a Windows partition"
    for d in /mnt/win /mnt/windows /run/media/*/*Windows* /media/*/*Windows*; do
        if [ -d "$d/Windows/System32" ]; then WIN="$d"; break; fi
    done
fi
[ -n "$WIN" ] && [ -d "$WIN/Windows/System32" ] || {
    die "no Windows partition found. Mount it and rerun: sudo $0 /mnt/win"
}

CONFIG_DIR=$(find "$WIN/Windows/System32/DriverStore/FileRepository" \
    -maxdepth 1 -type d -name 'qcsensorsconfigqrd8280.inf_*' 2>/dev/null | head -1)
[ -n "$CONFIG_DIR" ] || die "qcsensorsconfigqrd8280 not found under DriverStore"
msg "sensor config package: $CONFIG_DIR"

# ---------------------------------------------------------------- 2. copy config
msg "installing sensor config into $SENSOR_ROOT"
mkdir -p "$SENSOR_ROOT/config"

# The registry descriptor. It contains CRLF line endings and paths that make
# sense on Windows/Android only, so normalise and rewrite those.
cp "$CONFIG_DIR/sns_reg_config" "$SENSOR_ROOT/sns_reg_config"
sed -i 's/\r$//' "$SENSOR_ROOT/sns_reg_config"
# Point every "file=...=..." entry at real sysfs nodes on this machine.
sed -i 's|^file=hw_platform=.*|file=hw_platform=/sys/devices/soc0/hw_platform|'      "$SENSOR_ROOT/sns_reg_config"
sed -i 's|^file=platform_subtype=.*|file=platform_subtype=/sys/devices/soc0/platform_subtype|' "$SENSOR_ROOT/sns_reg_config"
sed -i 's|^file=soc_id=.*|file=soc_id=/sys/devices/soc0/soc_id|'                    "$SENSOR_ROOT/sns_reg_config"
sed -i 's|^file=revision=.*|file=revision=/sys/devices/soc0/revision|'              "$SENSOR_ROOT/sns_reg_config"

# Per-sensor JSON files, plus the low-power-island defaults.
cp "$CONFIG_DIR"/*.json "$SENSOR_ROOT/config/" 2>/dev/null || true
# dos2unix without requiring the package
find "$SENSOR_ROOT/config" -name '*.json' -exec sed -i 's/\r$//' {} +

# The DSP writes its live registry here; the descriptor points at
# /persist/sensors/registry/registry.
mkdir -p /persist/sensors/registry

msg "config files installed:"
ls -1 "$SENSOR_ROOT/config" | sed 's/^/    /'

# ---------------------------------------------------------------- 3. userspace
msg "installing hexagonrpcd"
apt-get update -qq
apt-get install -y --no-install-recommends hexagonrpcd

# Debian trixie does not ship libssc; grab it from sid (same ABI, works fine).
if ! command -v ssccli >/dev/null; then
    msg "installing libssc from Debian sid"
    tmp=$(mktemp -d)
    ver=0.4.4-2.1
    base=https://deb.debian.org/debian/pool/main/libs/libssc
    for f in "libssc2_${ver}_arm64.deb" "libssc-bin_${ver}_arm64.deb"; do
        curl -fsSL -o "$tmp/$f" "$base/$f" || die "download failed: $f"
    done
    dpkg -i "$tmp"/libssc2_*.deb "$tmp"/libssc-bin_*.deb || apt-get -f install -y
    rm -rf "$tmp"
fi

# droid-juicer is pulled in as a Recommends and loops forever on this device
# (100% CPU in its postinst), deadlocking dpkg. We do the extraction ourselves.
if dpkg -l droid-juicer >/dev/null 2>&1; then
    warn "removing droid-juicer (its postinst hangs on this machine)"
    systemctl mask droid-juicer.service || true
    pkill -9 -f droid-juicer || true
    rm -f /var/lib/dpkg/info/droid-juicer.postinst
    dpkg --remove --force-all droid-juicer || true
fi

# ---------------------------------------------------------------- 4. start SLPI
msg "starting the SLPI remote processor"
if [ "$(cat /sys/class/remoteproc/remoteproc0/state)" != "running" ]; then
    echo start > /sys/class/remoteproc/remoteproc0/state
    sleep 3
fi
[ "$(cat /sys/class/remoteproc/remoteproc0/state)" = "running" ] \
    || die "SLPI failed to start; check dmesg"

# The Debian unit ships with a /dev/fastrpc-adsp device path and a chrooted
# root dir. On this SoC the sensor DSP is 'sdsp' and the config lives in
# /vendor/etc/sensors, so both defaults are wrong here.
msg "installing hexagonrpcd override"
mkdir -p /etc/systemd/system/hexagonrpcd.service.d
cat > /etc/systemd/system/hexagonrpcd.service.d/gaokun3.conf <<'EOF'
[Service]
# -f : FastRPC node (sensor DSP is 'sdsp', not 'adsp')
# -d : DSP name
# -s : attach to sensorspd
# -R : root dir for served files (-  the config tree)
# Note: -R is a chroot-like root, so it must point at /vendor/etc/sensors.
ExecStart=
ExecStart=/usr/libexec/hexagonrpc/hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -R /vendor/etc/sensors/
EOF

systemctl daemon-reload
systemctl restart hexagonrpcd
sleep 3
systemctl --no-pager --lines=5 status hexagonrpcd || true

# ---------------------------------------------------------------- 5. verify
msg "reading the accelerometer (10 s)"
timeout 15 ssccli --sensor accelerometer || warn "ssccli returned nothing"

cat <<'EOF'

If the accelerometer printed numbers, the sensor path works end to end.
Next steps for auto-rotation:

  - read the accelerometer periodically (e.g. every 250 ms)
  - map the dominant axis to a rotation
  - apply it with:  kscreen-doctor output.DSI-1.rotation.{normal,right,inverted,left}

EOF
