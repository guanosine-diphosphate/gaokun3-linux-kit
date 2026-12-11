# gaokun3 Linux 适配套件

[English](README.md) · **简体中文**

![版本](https://img.shields.io/badge/version-0.1.1-blue)
![状态](https://img.shields.io/badge/status-testing-orange)
![许可](https://img.shields.io/badge/license-MIT%20%2B%20GPL--2.0-green)

> ⚠️ **状态：测试中** —— 以下步骤在参考机器上验证通过，但尚未覆盖本机型的
> 所有地区版本。在完成更广泛的测试前，请把镜像和脚本视为实验性内容。

> 华为 MateBook E Go（型号 `GK-W7X`，代号 `gaokun3`，高通 SC8280XP / 8cx Gen 3）
> 跑 **Debian 13 (trixie) + KDE Plasma (Wayland)** 的适配套件 ——
> 内核配置、设备树补丁、GRUB 主题、传感器（SLPI）配置、首次开机向导（OOBE）。

这是一台出厂只带 Windows 的设备，官方没有任何 Linux 支持。本仓库把"能当日常主力机用"
所需的全部碎片整理在一起，并记录了一路上踩过的坑。

## 版本号规则

第一位：重大突破 / 重构 · 第二位：小范围功能新增 / 迭代 · 第三位：bug 修复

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

# 5. 修复触控单击发钝（关闭 himax 空闲省电；不跑也能用，只是点起来发钝）
sudo ./install/05-touch-idle.sh
```

> 四个脚本都可以单独跑，也可以只挑需要的部分。

### 想要整盘镜像？

如果你希望"刷写一次就得到一个配好的系统"，请看
**[docs/flashing.md](docs/flashing.md)** —— 里面有镜像获取方式、刷写流程、
首次启动向导（OOBE）、以及回滚方法。

> ⚠️ **当前 0.1.1 尚未附带预构建镜像**，仓库先发布脚本和文档；
> 镜像会在测试通过后挂到 [Releases](../../releases) 页面。

### 未来的安装器

我们还在设计一个真正的**安装器 U 盘**：插上、开机、选目标盘、跑脚本就装好，
支持保留 Windows 和自动备份 EFI。设计草案见
**[docs/installer-roadmap.md](docs/installer-roadmap.md)**。

想做的话欢迎一起讨论喵。

### 三种交付形态

这个项目最终会提供三种产物，面向不同需求：

| # | 产品 | 面向 | 状态 |
|---|---|---|---|
| 1 | 开箱即用镜像（Live / 救援） | 想体验或救援 | 🟡 有磁盘镜像，live 模式待做 |
| 2 | 安装器（官方流程 + 完整驱动） | 想装到本机 | 🔴 未开始 |
| 3 | 独立分区镜像（root + EFI） | 高级用户 | 🟡 root 有，EFI 待补 |

详见 **[docs/product-matrix.md](docs/product-matrix.md)**。
想给别的发行版做镜像？见
**[docs/generic-image-guide.md](docs/generic-image-guide.md)** —— 与发行版无关的
构建流水线和驱动检查清单。

---

## 仓库结构

```
install/
  01-kernel.sh        内核 + 设备树 + GRUB 启动项
  02-desktop.sh       KDE Plasma、NetworkManager、字体、fcitx5、PipeWire、蓝牙、TLP
  03-sensors.sh       hexagonrpcd、libssc、从 Windows 分区提取传感器配置
  04-oobe.sh          首次开机建账号（systemd-firstboot + whiptail）
scripts/
  build-image.sh      从运行中的系统打包可发布的镜像（清账号/清 machine-id）
kernel/
  config-7.2.5        本机使用的内核配置
  fastrpc-cma.patch   ★ 核心修复，见下
  LICENSE-GPL-2.0.md  该补丁的许可证说明
grub/
  10_first.template   默认启动项模板（install/01-kernel.sh 展开）
  20_windows.template Windows 启动项模板（检测到 ESP 上的 Windows 才装）
  30_live.template    可选：应急回退内核模板（--live-image 时用）
  40_custom.template  多内核变体参考（EL2/KVM、诊断启动等，手动启用）
docs/
  flashing.md         镜像刷写流程 + 首次启动 OOBE + 回滚
  sensors.md          SLPI 传感器完整打通流程 + 所有坑
  troubleshooting.md  其他所有踩过的坑和修法
VERSION               当前版本号（0.1.1）
LICENSE               MIT（脚本/文档）；内核补丁另见 GPL-2.0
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

## GRUB 主题（自选，不在本仓库）

主题是纯外观素材（背景图 + 字体 + 面板切图），**不随本仓库分发** —— 仓库只管
能启动、能用的部分。想自己做一个：

- 字体用 `grub-mkfont` 从 Noto Sans CJK 生成；`theme.txt` 里引用的必须是
  **PF2 文件内部的名字**（例如 `Noto Sans CJK JP Regular 24`），不是文件名。
- 背景图放 `background.png`，`theme.txt` 里 `desktop-image` 指向它。
- 做好后放到 `/boot/grub/themes/<名字>/`，在 `/etc/default/grub` 里设
  `GRUB_THEME="/boot/grub/themes/<名字>/theme.txt"`，再 `update-grub`。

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
- **触控单击发钝（已在 `05-touch-idle.sh` 修复）** —— aoripus 7.2.5 内核把
  himax 触控的 `idle_enter_frames` 编成 7200，手指离开一会儿后采样率降到
  30ms/帧（≈33Hz），单击会"点不动"或发钝。修复：`options himax_hx83121a_spi
  idle_enter_frames=0`。详见 [docs/troubleshooting.md](docs/troubleshooting.md)。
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

## 致谢与参考

本项目站在这些工作的肩膀上。所有借用内容都在此标注，各自的许可证在
`LICENSE` 和 `kernel/LICENSE-GPL-2.0.md` 中说明。

### 内核 / 设备树

| 来源 | 用途 | 许可证 |
|---|---|---|
| [aoripus/easy-for-gaokun](https://github.com/aoripus/easy-for-gaokun) | gaokun3 内核补丁集、7.2.5 配置 | GPL-2.0 |
| [cheetahbeatbeat/easy-for-gaokun releases](https://github.com/cheetahbeatbeat/easy-for-gaokun/releases) | 预编译 `Image` 与模块 | GPL-2.0 |
| 上游 Linux `arch/arm64/boot/dts/qcom/sc8280xp*.dts*` | 基础设备树 | GPL-2.0 |
| [sm8250 remote heap CMA MR](https://gitlab.postmarketos.org/soc/qualcomm-sm8250/linux/-/merge_requests/12) | FastRPC `memory-region` 修复的写法来源 | GPL-2.0 |
| [matalama80td3l/matebook-e-go-boot-works](https://github.com/matalama80td3l/matebook-e-go-boot-works) | 本机型的 DTS 参考 | GPL-2.0 |

### 传感器（SLPI）

| 来源 | 用途 | 许可证 |
|---|---|---|
| [right-0903/linux-gaokun](https://github.com/right-0903/linux-gaokun) | SLPI 笔记：配置位置、`ssccli` 行为 | （仅文档参考） |
| [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | `hexagonrpcd` 的参数语义 | BSD-3-Clause |
| Debian `hexagonrpcd` 包 | 守护进程本体 | BSD-3-Clause |
| Debian `libssc`（sid） | `ssccli` 工具 | LGPL-2.1 |
| [Radxa Dragon Q6A 讨论](https://forum.radxa.com/t/dragon-q6a-fastrpc-npu-fails-fastrpc-ioctl-init-create-returns-0x80000600-on-cdsp/31078) | "no reserved DMA memory" 诊断思路 | （论坛） |
| Qualcomm Windows 驱动目录 `qcsensorsconfigqrd8280` | 传感器 registry 与各传感器 JSON（本地提取） | 厂商 |

### 文档与工具

| 来源 | 用途 |
|---|---|
| [内核文档：reserved-memory](https://www.kernel.org/doc/html/latest/devicetree/bindings/reserved-memory/reserved-memory.html) | `shared-dma-pool` 语义 |
| GNU GRUB 手册 | `theme.txt` 格式、`grub-mkfont` 内部字体名 |
| Arch Wiki（Qualcomm 相关页） | DSP / FastRPC 背景知识 |

## 许可证

按组件划分：

- **MIT** —— `install/*.sh`、`scripts/*`、`docs/*`、`grub/*`、`README*`、`VERSION`
  （全文见 [LICENSE](LICENSE)）
- **GPL-2.0** —— `kernel/fastrpc-cma.patch`
  （见 [kernel/LICENSE-GPL-2.0.md](kernel/LICENSE-GPL-2.0.md)）

运行时引入的第三方组件（内核、`hexagonrpcd`、`libssc`、KDE、Debian 软件包）
各自保留原有许可证。
