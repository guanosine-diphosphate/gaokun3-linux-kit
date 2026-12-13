#!/usr/bin/env bash
# 06-stylus.sh - 第二颗触摸 IC（Slave）与 himax-thp 驱动（手写笔实验性支持）
#
# 背景：
#   MateBook E Go 的触摸是两颗 Himax HX83121A 级联（Master spi6 / Slave spi20）。
#   原 himax_hx83121a_spi 驱动只处理 Master，Slave 整个没接，手写笔因此在
#   Linux 上完全不可用（社区两个项目也都卡在"Slave 能接但只读到无笔帧"）。
#
#   本脚本安装 awarson2233/EGoTouchRev 的 himax-thp 驱动 + egotouchd 守护进程：
#     himax-thp.ko  内核态，暴露 /dev/himax_thp（Master/Slave 各一个通道）
#     egotouchd     用户态，取帧 → TSACore 解算 → uhid 虚拟触摸屏
#
# 前置条件（缺一不可）：
#   1) 启动用的 dtb 必须包含 Slave 节点：见 kernel/dts/gaokun3-touch-slave.dtsi
#      （Master INT 已改 Edge Falling，这是 himax-thp 的要求）
#   2) 能访问内核源码/构建树来编模块；没有就设 KDIR=<path>
#   3) 网络可访问 GitHub（或已把 egotouchd 放在本地）
#
# 风险：装上后触摸改由 egotouchd 提供。若 egotouchd 起不来触摸会失效，
#       用 06-stylus.sh --uninstall 或删配置后重启回到原驱动。
#
# 已知限制（2026-12 实测）：
#   - 手指触摸工作正常
#   - **手写笔仍然没有反应**：芯片帧里 stylus=0。MCU 报告笔已连接，
#     Windows 下笔也正常，所以是 Linux 侧还缺唤醒笔扫描的环节（MCU 通道
#     未移植到 Linux —— EGoTouchRev 的 btmcu/ 只有 win32 实现）。
#     纯软件 UI 层不需要它，但笔识别需要。
set -euo pipefail

msg()  { printf '\033[1;35m==>%s\033[0m %s\n' '' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[!]\033[0m %s\n' "$*" >&2; }

[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
KREL="$(uname -r)"
KDIR="${KDIR:-/lib/modules/$KREL/build}"
EGOTOUCH_VER="v1.5.0"
DEB_URL="https://github.com/awarson2233/EGoTouchRev/releases/download/${EGOTOUCH_VER}/egotouch_${EGOTOUCH_VER#v}_arm64.deb"

# ─── 卸载分支 ────────────────────────────────────────────────────────────────
if [ "${1:-}" = "--uninstall" ]; then
    msg "卸载 06-stylus 配置"
    systemctl stop egotouchd 2>/dev/null || true
    rm -f /etc/modprobe.d/blacklist-himax-spi.conf
    rm -f /etc/modules-load.d/himax-thp.conf
    rm -f /usr/lib/udev/rules.d/60-egotouch.rules
    rm -f /usr/lib/systemd/system/egotouchd.service
    rm -f "/lib/modules/$KREL/extra/himax-thp.ko"
    depmod -a "$KREL"
    systemctl daemon-reload
    udevadm control --reload-rules
    msg "已移除。启动项/ dtb 请自行切回（本脚本不改 GRUB）。重启后回到 himax_hx83121a_spi"
    exit 0
fi

# ─── 1. 检查内核构建树 ──────────────────────────────────────────────────────
if [ ! -e "$KDIR/Makefile" ]; then
    err "找不到内核构建树: $KDIR"
    err "请设置 KDIR=<path-to-built-kernel-tree> 后重跑"
    err "（例：KDIR=\$HOME/gaokun-build/linux-7.2.5/out-ucsi）"
    exit 1
fi
msg "内核构建树: $KDIR"

# ─── 2. 编译并安装 himax-thp.ko ─────────────────────────────────────────────
SRC="$REPO_DIR/kernel/himax-thp"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

msg "编译 himax-thp.ko"
make -C "$KDIR" M="$SRC" MO="$BUILD" \
     ARCH=arm64 CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}" modules

install -D -m 0644 "$BUILD/himax-thp.ko" "/lib/modules/$KREL/extra/himax-thp.ko"
depmod -a "$KREL"
msg "已安装 /lib/modules/$KREL/extra/himax-thp.ko"

# ─── 3. 安装 egotouchd ──────────────────────────────────────────────────────
if [ -x /usr/bin/egotouchd ]; then
    msg "egotouchd 已存在，跳过下载"
else
    TMP="$(mktemp -d)"
    trap 'rm -rf "$BUILD" "$TMP"' EXIT
    if [ -n "${EGOTOUCH_DEB:-}" ] && [ -f "${EGOTOUCH_DEB}" ]; then
        DEB="$EGOTOUCH_DEB"
    else
        msg "下载 egotouch $EGOTOUCH_VER（约 1.1MB）"
        curl -fsSL -o "$TMP/egotouch.deb" "$DEB_URL"
        DEB="$TMP/egotouch.deb"
    fi
    dpkg-deb -x "$DEB" "$TMP/x"
    install -m 0755 "$TMP/x/usr/bin/egotouchd" /usr/bin/egotouchd
    msg "已安装 /usr/bin/egotouchd"
fi

# ─── 4. 服务 / udev / 模块加载 ──────────────────────────────────────────────
msg "配置 systemd + udev + 模块加载"
cat > /usr/lib/systemd/system/egotouchd.service <<'EOF'
[Unit]
Description=EGoTouch touchscreen daemon
BindsTo=dev-himax_thp.device
After=dev-himax_thp.device

[Service]
ExecStart=/usr/bin/egotouchd --log-dir /var/log/egotouchd
Restart=on-failure
RestartSec=2
LogsDirectory=egotouchd
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
EOF

cat > /usr/lib/udev/rules.d/60-egotouch.rules <<'EOF'
# himax-thp 的字符设备出现时拉起 egotouchd
SUBSYSTEM=="misc", KERNEL=="himax_thp", TAG+="systemd", ENV{SYSTEMD_WANTS}+="egotouchd.service"
EOF

echo himax_thp > /etc/modules-load.d/himax-thp.conf
echo uhid      > /etc/modules-load.d/egotouch-uhid.conf

# 屏蔽原驱动：两边都匹配 himax,hx83121a-ts，抢起来会 misc_register EEXIST
cat > /etc/modprobe.d/blacklist-himax-spi.conf <<'EOF'
# 06-stylus.sh：让 himax-thp 独占触摸。回滚用 `06-stylus.sh --uninstall`
blacklist himax_hx83121a_spi
install himax_hx83121a_spi /bin/true
EOF

systemctl daemon-reload
udevadm control --reload-rules
msg "配置完成"

# ─── 5. 提示 ────────────────────────────────────────────────────────────────
cat <<'EOF'

后续步骤：
  1. 确认启动 dtb 已包含 Slave 节点（kernel/dts/gaokun3-touch-slave.dtsi）
     且启动项指向它 —— himax-thp 需要 himax,cascade 属性认 Slave。
  2. 重启。开机后 himax_thp 自动加载 → /dev/himax_thp → udev 拉起 egotouchd。
  3. 验证：
       lsmod | grep himax_thp
       systemctl is-active egotouchd
       grep "EGoTouch Touchscreen" /proc/bus/input/devices
       tail /var/log/egotouchd/egotouchd.txt
  4. 预期日志：`Chip initialized, streaming (panel ...)`

注意：本方案目前只解决【手指触摸】。手写笔仍无反应（见脚本头部"已知限制"）。
EOF
