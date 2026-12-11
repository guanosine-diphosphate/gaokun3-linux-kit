#!/usr/bin/env bash
# 05-touch-idle.sh - 关闭 himax 触控的空闲省电策略（单击发钝修复）
#
# 症状：
#   触屏单击/轻点"点不动"或明显发钝，尤其是手指离开屏幕静置一会儿再点的第一下。
#   触摸屏本身没坏、也没换硬件。
#
# 原因：
#   aoripus 7.2.5 内核把 himax_hx83121a_spi 的 idle_enter_frames 编译成 7200。
#   手指离开满 7200 帧后驱动进入 idle 模式，采样周期从 60~120Hz 降到
#   idle_poll_ms=30ms（≈33Hz），唤醒后的第一下还要再等一个 30ms 周期。
#   dmesg 里能看到：
#     himax-spi spi0.0: idle: one frame every 30ms after 7200 contact-free frames
#     himax-spi spi0.0: idle exit: touch after 30ms sampling
#
# 修复：
#   模块参数 idle_enter_frames=0。
#   drivers/input/touchscreen/himax-spi-core.c 注释写明 "Opt-in idle policy,
#   disabled by default (idle_enter_frames = 0)"，且代码在 !idle_enter_frames 时直接 return。
#
# 代价：触摸控制器不再休眠，待机功耗略增（笔记本续航影响很小）。
#       想折中可改 idle_enter_frames=72000（10 倍后才进空闲）。
set -euo pipefail

msg()  { printf '\033[1;35m==>%s\033[0m %s\n' '' "$*"; }
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

msg "写入 /etc/modprobe.d/himax-idle.conf"
cat > /etc/modprobe.d/himax-idle.conf <<'EOF'
# 关闭 himax 触控空闲省电策略（默认 7200 帧后降到 30ms/帧 ≈ 33Hz，单击发钝）。
# 0 = 完全禁用 opt-in idle policy，见 himax-spi-core.c。
options himax_hx83121a_spi idle_enter_frames=0
EOF

# 模块已加载时立即生效，免重启
if [ -w /sys/module/himax_hx83121a_spi/parameters/idle_enter_frames ]; then
    echo 0 > /sys/module/himax_hx83121a_spi/parameters/idle_enter_frames
    msg "已在运行内核上立即生效"
fi

msg "当前 idle_enter_frames = $(cat /sys/module/himax_hx83121a_spi/parameters/idle_enter_frames 2>/dev/null || echo '未加载')"
msg "完成（重启后依旧生效）"
