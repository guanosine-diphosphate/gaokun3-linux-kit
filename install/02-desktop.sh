#!/usr/bin/env bash
# 02-desktop.sh - make the installed system usable as a daily driver
#
# Installs the KDE Plasma desktop plus everything a fresh install needs to be
# usable offline-ish and online out of the box: NetworkManager, CJK fonts, a
# Chinese input method, audio, Bluetooth, power management.
#
set -euo pipefail

msg() { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq

# ---------------------------------------------------------------- networking
msg "network stack"
apt-get install -y --no-install-recommends \
    network-manager network-manager-openvpn-gnome network-manager-pptp-gnome \
    modemmanager mobile-broadband-provider-info \
    wpasupplicant iw wireless-tools rfkill \
    plasma-nm

# Make sure NetworkManager actually owns the interfaces (Debian sometimes leaves
# ifupdown / systemd-networkd enabled instead).
systemctl enable --now NetworkManager
systemctl disable --now systemd-networkd 2>/dev/null || true
systemctl disable --now networking 2>/dev/null || true

# ---------------------------------------------------------------- desktop
msg "KDE Plasma"
apt-get install -y --no-install-recommends \
    kde-plasma-desktop sddm \
    plasma-workspace-wayland \
    kde-config-gtk-style kde-config-screenlocker \
    dolphin konsole kate ark kcalc \
    plasma-systemmonitor \
    kde-spectacle kdeconnect

systemctl enable sddm

# ---------------------------------------------------------------- fonts
msg "fonts (CJK coverage)"
apt-get install -y --no-install-recommends \
    fonts-noto-cjk fonts-noto-cjk-extra fonts-noto-color-emoji \
    fonts-dejavu-core fonts-liberation2 \
    fontconfig
fc-cache -f >/dev/null

# ---------------------------------------------------------------- input method
msg "Chinese input (fcitx5)"
apt-get install -y --no-install-recommends \
    fcitx5 fcitx5-chinese-addons fcitx5-frontend-qt6 fcitx5-frontend-gtk3 \
    fcitx5-config-qt
cat > /etc/environment.d/90-fcitx5.conf <<'EOF'
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx
XMODIFIERS=@im=fcitx
EOF

# ---------------------------------------------------------------- audio
msg "audio (PipeWire)"
apt-get install -y --no-install-recommends \
    pipewire pipewire-pulse wireplumber \
    libspa-0.2-bluetooth
systemctl --global enable pipewire pipewire-pulse wireplumber 2>/dev/null || true

# ---------------------------------------------------------------- bluetooth
msg "bluetooth"
apt-get install -y --no-install-recommends bluetooth bluez
systemctl enable --now bluetooth

# ---------------------------------------------------------------- power
msg "power management"
apt-get install -y --no-install-recommends tlp tlp-rdw powertop
systemctl enable --now tlp

# ---------------------------------------------------------------- useful bits
msg "base utilities"
apt-get install -y --no-install-recommends \
    build-essential git curl wget nano vim less htop btop tmux \
    rsync unzip zip p7zip-full zstd xz-utils \
    file tree jq bash-completion openssh-client \
    ffmpeg \
    lm-sensors smartmontools \
    alsa-utils

cat <<'EOF'

Desktop stack installed.

Notes for this device:
  * The panel is DSI-1, 2560x1600, mounted rotated. If everything is sideways,
    rotate the output:   kscreen-doctor output.DSI-1.rotation.right
  * KDE scaling around 1.75 works well on the 12.35" panel.
  * If Chinese text shows as boxes, run:  fc-list :lang=zh | head
    (the fonts above should satisfy it)

EOF
