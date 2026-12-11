#!/usr/bin/env bash
# 04-oobe.sh - first-boot setup (create your own user, timezone, keymap)
#
# The image ships with no user account: the first boot asks for everything and
# then never asks again. That keeps the published image free of anyone's
# personal data.
#
# Usage:
#   sudo ./04-oobe.sh            # run interactively now
#   sudo ./04-oobe.sh --enable   # install as a first-boot service (image build)
#
set -euo pipefail

msg()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

OOBE_DONE=/var/lib/oobe-done

# ---------------------------------------------------------------- enable mode
if [ "${1:-}" = "--enable" ]; then
    msg "installing first-boot OOBE service"
    install -m 0755 "$0" /usr/local/bin/oobe-setup
    cat > /etc/systemd/system/oobe.service <<'EOF'
[Unit]
Description=First boot setup (user account, locale, keymap)
After=local-fs.target
Before=display-manager.service sddm.service
ConditionPathExists=!/var/lib/oobe-done

[Service]
Type=oneshot
ExecStart=/usr/local/bin/oobe-setup
StandardInput=tty
StandardOutput=tty
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
ExecStartPost=/bin/touch /var/lib/oobe-done

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable oobe.service
    msg "done. On next boot you will be asked to create an account."
    exit 0
fi

# ---------------------------------------------------------------- already done
if [ -e "$OOBE_DONE" ]; then
    warn "OOBE already completed ($OOBE_DONE exists). Delete it to rerun."
    exit 0
fi

ask() { # ask <prompt> <default> ; echoes the answer
    local prompt="$1" def="${2:-}" ans
    if command -v whiptail >/dev/null; then
        ans=$(whiptail --inputbox "$prompt" 10 60 "$def" 3>&1 1>&2 2>&3) || true
    else
        read -r -p "$prompt [$def]: " ans || true
        ans="${ans:-$def}"
    fi
    printf '%s' "$ans"
}

# ---------------------------------------------------------------- 1. locale / tz
msg "locale and keymap"
# systemd-firstboot can do tz/keymap/root password interactively, but it insists
# on a tty, so drive it manually instead when we are already on one.
if [ -t 0 ]; then
    systemd-firstboot --prompt-timezone --prompt-keymap --prompt-locale || true
else
    tz=$(ask "Timezone" "Asia/Shanghai")
    [ -n "$tz" ] && ln -sf "/usr/share/zoneinfo/$tz" /etc/localtime && echo "$tz" > /etc/timezone
    km=$(ask "Keymap" "us")
    [ -n "$km" ] && printf 'KEYMAP=%s\n' "$km" > /etc/vconsole.conf
    loc=$(ask "Locale" "en_US.UTF-8")
    [ -n "$loc" ] && echo "LANG=$loc" > /etc/locale.conf && sed -i "s/^#$loc/$loc/" /etc/locale.gen 2>/dev/null && locale-gen
fi

# ---------------------------------------------------------------- 2. user
msg "creating your account"
while :; do
    u=$(ask "Username" "")
    [ -z "$u" ] && { echo "username cannot be empty"; continue; }
    id "$u" >/dev/null 2>&1 && { echo "user $u already exists"; continue; }
    break
done

while :; do
    p1=$(ask "Password for $u" "")
    p2=$(ask "Repeat password" "")
    [ -n "$p1" ] && [ "$p1" = "$p2" ] && break
    echo "passwords do not match (or empty), try again"
done

useradd -m -s /bin/bash -G sudo,audio,video,plugdev,netdev,bluetooth "$u"
printf '%s:%s' "$u" "$p1" | chpasswd
msg "user $u created (member of sudo)"

# Same account for SDDM autologin, so a fresh device boots straight to desktop.
install -d -m 0755 /etc/sddm.conf.d
cat > /etc/sddm.conf.d/10-oobe.conf <<EOF
[Autologin]
User=$u
Session=plasma
Relogin=false
EOF

# ---------------------------------------------------------------- 3. finish
touch "$OOBE_DONE"
chmod 644 "$OOBE_DONE"

cat <<EOF

Setup complete.

  user:     $u
  autologin: enabled (KDE Plasma / Wayland)

Reboot to start your session:  systemctl reboot

EOF
