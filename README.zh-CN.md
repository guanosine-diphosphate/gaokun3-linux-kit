# gaokun3 Linux 适配套件

[English](README.md) · **简体中文**

> 华为 MateBook E Go（型号 `GK-W7X`，代号 `gaokun3`，高通 SC8280XP / 8cx Gen 3）
> 跑 **Debian 13 (trixie) + KDE Plasma (Wayland)** 的适配套件 ——
> 内核配置、设备树补丁、GRUB 主题、传感器（SLPI）配置、首次开机向导（OOBE）。

这是一台出厂只带 Windows 的设备，官方没有任何 Linux 支持。本仓库把"能当日常主力机用"
所需的全部碎片整理在一起，并记录了一路上踩过的坑。

---

## 硬件规格

| 项目 | 参数 |
|---|---|
| SoC | 高通 SC8280XP（骁龙 8cx Gen 3） |
| 代号 | `gaokun3`（设备树：`sc8280xp-huawei-gaokun3`） |
| 屏幕 | 12.35 英寸 2560×1600（DSI-1），120 Hz 触屏，出厂竖装 |
| 存储 | NVMe SSD（Windows + Linux 双系统） |
| 传感器 | 加速度计 / 环境光等，**挂在高通 SLPI（低功耗传感器岛）上** |
| 上游缺失 | 指纹识别、手写笔 |

---

## 快速开始

```bash
# 1. 内核 + 设备树（含传感器 DSP 的 FastRPC CMA 修复）
sudo ./install/01-kernel.sh

# 2. 桌面全套：KDE、NetworkManager、中文字体、输入法、音频、蓝牙、电源管理
sudo ./install/02-desktop.sh

# 3. 传感器：hexagonrpcd + libssc/ssccli + 从 Windows 分区提取配置
sudo ./install/03-sensors.sh

# 4. 首次开机向导：创建自己的账号、时区、键盘布局
sudo ./install/04-oobe.sh
```

> 四个脚本都可以单独跑，也可以只挑需要的部分。

---

## 仓库结构

```
install/
  01-kernel.sh        内核 + 设备树 + GRUB 启动项
  02-desktop.sh       KDE Plasma、NetworkManager、字体、fcitx5、PipeWire、蓝牙、TLP
  03-sensors.sh       hexagonrpcd、libssc、从 Windows 分区提取传感器配置
  04-oobe.sh          首次开机建账号（systemd-firstboot + whiptail）
kernel/
  config-7.2.5        本机使用的内核配置
  fastrpc-cma.patch   ★ 核心修复，见下
grub/
  40_custom.template  GRUB 菜单模板（内核变体、Windows、UEFI）
  theme/              GRUB 主题（粉色高亮 + 蓝色文字）
docs/
  sensors.md          SLPI 传感器完整打通流程 + 所有坑
  troubleshooting.md  其他所有踩过的坑和修法
```

---

## 核心修复：给 SLPI 补 FastRPC CMA 内存区

`kernel/fastrpc-cma.patch` 给 SLPI 的 FastRPC 节点挂上一块 32 MiB 的
`shared-dma-pool` 预留内存。

### 不打补丁的症状

```
qcom,fastrpc 2400000.remoteproc:...: no reserved DMA memory for FASTRPC
```

然后启动 `hexagonrpcd` 时：

```
Could not attach to FastRPC node: Broken pipe
Unable to initialize accelerometer sensor: endpoint hangup
```

`dmesg` 里则是：

```
remoteproc remoteproc0: crash detected in slpi: type watchdog
remoteproc remoteproc0: handling crash #8 in slpi
```

**原因**：DSP 需要一块可 DMA 的主机内存来加载自己的传感器配置文件
（`/vendor/etc/sensors/*`）。没有这块内存，配置加载失败，固件的看门狗就会
不断复位 DSP，形成死循环。

> 注意：上游给 `adsp` 配的是一块 `no-map` 预留区，**不是 DMA 池**。
> 照抄那个写法对 `sdsp` 没用。

### 打了补丁之后

```
Reserved memory: created CMA memory pool at 0x..., size 32 MiB
OF: reserved mem: initialized node fastrpc-mem, compatible id shared-dma-pool
qcom,fastrpc 2400000.remoteproc:...: assigned reserved memory node fastrpc-mem
```

---

## 传感器（SLPI）链路一览

```
传感器芯片（I2C/SPI）
      ↓
SLPI 固件（qcslpi8280.mbn，remoteproc0）
      ↓ FastRPC（需要 CMA 才能加载配置文件）
      ↓ QMI over QRTR（service 400 = SSC）
hexagonrpcd（提供配置，转发 FastRPC 调用）
      ↓
libssc / ssccli（通过 QMI 与 SSC 服务通信）
      ↓
用户态程序（自动旋转等）
```

传感器芯片**不需要内核驱动**——数据是通过 QMI 传上来的。真正需要的是：

1. DSP 跑起来；
2. FastRPC 能把配置文件交给它（**就是上面那个 CMA 补丁**）；
3. 配置文件本身（高通只把它放在 Windows 驱动目录里）。

详细步骤和踩坑记录见 **[docs/sensors.md](docs/sensors.md)**。

### 三个最容易踩的坑（提前告诉你）

| 坑 | 说明 |
|---|---|
| `sdsp` ≠ `adsp` ≠ `slpi` | SC8280XP 上传感器 DSP 的 FastRPC 节点叫 `/dev/fastrpc-sdsp` |
| `-s` 不是 "serve files" | 是 "attach to sensorspd" |
| `-R` 不是普通目录 | 它类似 chroot 根目录，必须指向 `/vendor/etc/sensors/` |

---

## GRUB 主题

粉色选中条（`#ff69b4`）+ 蓝色默认文字（`#8fb8ff`）。
字体用 `grub-mkfont` 从 Noto Sans CJK 生成，`theme.txt` 里引用的必须是
**PF2 文件内部的名字**（例如 `Noto Sans CJK JP Regular 24`），而不是文件名。

菜单条目顺序由 `/etc/grub.d/` 下脚本的**文件名数字**决定，想调顺序就改编号。

---

## 数据盘自动挂载

如果机器上还有一块 NTFS 数据分区（双系统常见），可以这样配置：

```bash
# /etc/fstab
UUID=<你的分区UUID> /mnt/data ntfs3 defaults,nofail,uid=1000,gid=1000,umask=022,windows_names 0 0
```

配合 polkit 规则实现图形界面挂载免密：

```javascript
// /etc/polkit-1/rules.d/50-udisks2-mount.rules
polkit.addRule(function(action, subject) {
    if (action.id.indexOf("org.freedesktop.udisks2.") === 0 &&
        subject.isInGroup("sudo")) {
        return polkit.Result.YES;
    }
});
```

> ⚠️ **千万不要**在挂载点上用 `fuser -km` —— 它会把占用该挂载点的**所有**进程
> 杀掉，包括 PID 1 (systemd) 和内核线程，直接导致系统崩溃。

---

## 启动优化

`qcom-modem-setup.service` 会在每次启动时寻找蜂窝模块，找不到就等 46 秒超时。
如果这台机器没有 4G/5G 模块，建议直接屏蔽：

```bash
sudo systemctl disable qcom-modem-setup.service
sudo systemctl mask qcom-modem-setup.service
```

启动时间从约 54 秒降到约 9 秒。

---

## 已知限制

- **Steam（FEX-Emu 跑 x86_64）** —— 客户端能启动、托盘图标出现，但 CEF 窗口
  始终不显示：`X error ... SendEventRequest ... BadWindow`。疑似 FEX/XWayland 交互问题，未解决。
- **指纹识别** —— 无主线驱动。
- **手写笔** —— 不支持。
- **触屏旋转同步** —— 屏幕旋转后触摸坐标需要额外处理。
- **自动旋转** —— 需要 SLPI 传感器链路完全打通（本仓库已能让加速度计工作，但
  `libssc` 尚未桥接到 `iio-sensor-proxy`，所以需要自己写守护进程调用
  `kscreen-doctor`）。

更多问题见 **[docs/troubleshooting.md](docs/troubleshooting.md)**。

---

## 首次开机向导（OOBE）

发布的镜像里**不含任何用户账号**，首次开机会要求你创建自己的账号：

```bash
# 现在交互式运行
sudo ./install/04-oobe.sh

# 或者装成首次启动服务（做镜像时用）
sudo ./install/04-oobe.sh --enable
```

流程：设置时区 / 键盘布局 → 创建用户名和密码 → 加入 sudo 组 → 启用自动登录。

---

## 致谢

本项目站在这些工作的肩膀上：

- [aoripus/easy-for-gaokun](https://github.com/aoripus/easy-for-gaokun) —— 内核补丁
- [right-0903/linux-gaokun](https://github.com/right-0903/linux-gaokun) —— SLPI 相关笔记
- 上游 Linux `arm64: dts: qcom:` 的 FastRPC memory-region 工作
- 以及 Radxa 社区关于 "no reserved DMA memory for FASTRPC" 的讨论

## 许可证

内核补丁 / 设备树：**GPL-2.0**
脚本和文档：**MIT**
