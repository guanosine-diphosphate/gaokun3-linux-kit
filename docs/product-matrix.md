# 产品矩阵 / Product matrix

> 本仓库最终要交付**三种形态**，面向不同用户。三者共用同一套内核、
> 驱动配置和 rootfs 构建流水线（见 `docs/generic-image-guide.md`）。

## 总览

| # | 产品 | 面向 | 交付物 | 状态 |
|---|---|---|---|---|
| **1** | 开箱即用镜像 | 想体验 / 救援 | `gaokun3-*-disk.img.zst`（可 dd 到 U 盘或 NVMe） | 🟡 有磁盘镜像，缺 live 模式 |
| **2** | 安装器 | 想装到本机 | 安装器 ISO/U 盘 | 🔴 未开始 |
| **3** | 独立分区镜像 | 高级用户 | `root.img` + `efi.img` | 🟡 root 有，EFI 待补 |

---

## 1️⃣ 开箱即用镜像（Live / 体验 / 救援）

### 目标

插 U 盘 → 开机 → 直接进桌面，不改动本机硬盘。

**三类使用场景**：

1. **体验**：想看看这台机器跑 Linux 什么样，不冒险动自己的 Windows
2. **救援**：本机系统坏了，用 U 盘启动去备份数据、修复引导
3. **快速部署**：U 盘直接 `dd` 到 NVMe，跳过安装流程

### 交付物

```
gaokun3-debian13-kde-<ver>-live.img.zst       ← 烧到 U 盘（≥8GB）
```

### 技术要点

| 项目 | 做法 |
|---|---|
| **不碰硬盘** | fstab **不写**磁盘分区，根文件系统用 **overlayfs**（内存写入） |
| **持久化（可选）** | U 盘留一个 `persistence` 分区，overlay 写那里 |
| **自动登录** | SDDM autologin 到 `user`，无密码 |
| **救援工具** | `gparted`、`testdisk`、`ddrescue`、`chntpw`（改 Windows 密码） |
| **EFI 备份助手** | 一键把本机 `/boot/efi` 打包到 U 盘 |

### 与「磁盘镜像」的区别

| | 磁盘镜像（当前） | Live 镜像（目标） |
|---|---|---|
| fstab | 固定 UUID（绑死分区） | **不写**（overlay） |
| 修改系统 | 持久（改动保留） | 内存（重启丢失） |
| 用途 | 装到硬盘 | 体验 / 救援 |

**实现路径**：在当前 `disk.img` 基础上
1. 把 `/etc/fstab` 里的 root 行改成 `overlay`
2. 删掉 `machine-id`（每次启动重新生成）
3. 打包成 `live.img`

---

## 2️⃣ 安装器（官方流程 + 完整驱动）

### 目标

像装普通 Linux 一样装这台机器：**分区、建用户、装引导**都由安装器完成。

### 为什么不用现成的

- **官方 Debian ISO 装不了**：ACPI 不描述显示，起不来
- **官方内核缺 gaokun3 的补丁**（显示、触屏、传感器）

### 交付物

```
gaokun3-installer-<ver>.iso     ← 烧到 U 盘（≥4GB）
```

### 技术方案（两条路线）

#### 路线 A：改造官方 netinst ISO（推荐）

```
Debian 官方 arm64 netinst
   + 替换内核为 gaokun3 内核
   + 加入 /lib/firmware（ath11k、venus、adsp/slpi）
   + preseed.cfg（自动分区/建用户）
   + postinst 脚本（装桌面、传感器、GRUB 主题）
```

**优点**：官方安装器成熟，分区/加密/LVM 都支持
**缺点**：需要重新打包 ISO（改 `initrd` 和 squashfs）

#### 路线 B：Debian live + 自定义安装脚本

```
Debian live（已有驱动的）
   + install.sh（whiptail 界面，走 docs/installer-roadmap.md 的流程）
```

**优点**：脚本好写，复用产品 1 的环境
**缺点**：分区逻辑要自己实现（尤其保留 Windows）

### 必须包含的组件（踩过坑的）

| 类别 | 包 | 为什么 |
|---|---|---|
| **Wi-Fi** | `firmware-atheros`（ath11k） | 没有这个连不上网，装不了系统 |
| **网络管理** | `network-manager`、`wpa_supplicant` | 安装器里要能配 Wi-Fi |
| **USB 网络** | 内核 `usbnet`/`rndis_host`/`cdc_ether` | 手机 USB 共享网络（无 Wi-Fi 时救命） |
| **触屏** | 内核 `i2c-hid`、`hid-multitouch` | 没有鼠标时唯一的输入设备 |
| **键盘** | 内核 `usb-hid` | 基本输入 |
| **分区工具** | `parted`、`sgdisk`、`ntfs-3g` | 分区 + 处理 Windows 分区 |
| **GRUB** | `grub-efi-arm64` | 装引导 |
| **工具链**（可选） | `build-essential`、`dkms` | 用户可能要自己编译 |

### 状态

🔴 未开始。设计见 `docs/installer-roadmap.md`。

---

## 3️⃣ 独立分区镜像（高级用户）

### 目标

给想自己控制分区布局、或要装到加密/LVM/特殊布局上的用户。

### 交付物

```
gaokun3-debian13-kde-<ver>-root.img.zst    ← ext4 根分区
gaokun3-debian13-kde-<ver>-efi.img.zst     ← FAT32 EFI 分区（含 GRUB）
```

### 用法

```bash
# 1. 用户自己分区
sgdisk -n 1:0:+300M -t 1:ef00 /dev/nvme0n1   # EFI
sgdisk -n 2:0:0     -t 2:8300 /dev/nvme0n1   # root

# 2. 写两个镜像
zstd -d efi.img.zst -o efi.img
dd if=efi.img of=/dev/nvme0n1p1 bs=4M conv=fsync
zstd -d root.img.zst -o root.img
dd if=root.img of=/dev/nvme0n1p2 bs=4M conv=fsync

# 3. 挂载改 fstab（写实际 UUID）+ 装 GRUB
#    （或者直接用 efi.img 里已有的 GRUB，它通过 UUID 找 root）
```

### 状态

🟡 **root.img 已有**（`gaokun3-*-0.1.1.img.zst`），
**efi.img 待补** —— 需要一个预置 GRUB 的 300M FAT32 分区镜像。

---

## 共用基础

三种产品共享：

```
内核        7.2.5 + fastrpc-cma.patch（传感器必需）
固件        ath11k / venus / adsp / slpi
桌面        KDE Plasma (Wayland)
输入        fcitx5 中文
传感器      hexagonrpcd + libssc
主题        GRUB 粉色高亮 + 蓝色文字
```

差异只在**交付形态**和**首次启动行为**。

---

## 优先级建议

1. **先补齐产品 3 的 efi.img**（最省事，30 分钟）
2. **再做产品 1 的 live 模式**（改 fstab → overlay，1 小时）
3. **最后做产品 2 安装器**（最复杂，1-2 天）
