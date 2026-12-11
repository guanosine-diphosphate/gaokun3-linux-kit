# 通用镜像构建方案 / Generic image build guide

> 本文描述的是**与具体发行版无关**的构建方法论。目前仓库里的脚本是针对
> Debian 13 + KDE 的，但把下面这条流水线换成任何 rootfs（Ubuntu、Arch、
> Fedora、Alpine、甚至 AOSP 风格的 Android）都只需要替换第 2 步。

## 流水线总览

```
 ① 源系统准备
      ↓  （配好内核、驱动、桌面、传感器）
 ② 打包 rootfs
      ↓  rsync 到临时目录 + 清洗（账号/machine-id/fstab UUID）
 ③ 生成 ext4 镜像
      ↓  mkfs + 挂载 + 拷贝
 ④ 包装成可启动磁盘
      ↓  GPT 分区表 (EFI + root) + 引导器 + fstab 重写
 ⑤ 注入账号 / OOBE
      ↓  useradd 或首次启动向导
 ⑥ 压缩 + 分卷 + 校验
      ↓  zstd -19 + split + sha256
 ⑦ 上传 / 交付
```

---

## ① 源系统准备（发行版相关）

### Debian / Ubuntu

```bash
# 桌面
apt install kde-plasma-desktop sddm
# 网络
apt install network-manager
# 中文字体 + 输入法
apt install fonts-noto-cjk fcitx5 fcitx5-chinese-addons
# 音频
apt install pipewire pipewire-pulse wireplumber
```

### Arch / Manjaro

```bash
pacman -S plasma-meta sddm networkmanager noto-fonts-cjk fcitx5 fcitx5-chinese-addons
```

### Alpine

```bash
apk add kde plasma-desktop sddm networkmanager font-noto-cjk
```

### 内核与驱动（与发行版无关，但是**关键**）

无论用哪个 rootfs，内核必须包含这台机器需要的驱动。请对照检查：

| 类别 | 必须项 | 配置项 |
|---|---|---|
| **USB 键盘/鼠标** | HID 核心 | `CONFIG_HID_GENERIC=y` `CONFIG_USB_HID=y` |
| **USB 网络**（手机共享/网卡） | usbnet + RNDIS + CDC-ECM | `CONFIG_USB_USBNET=m` `CONFIG_USB_NET_RNDIS_HOST=m` `CONFIG_USB_NET_CDCETHER=m` |
| **触屏** | HID 多点触控 | `CONFIG_HID_MULTITOUCH=m` |
| | HID-over-I2C（本机用） | `CONFIG_I2C_HID=y` `CONFIG_I2C_HID_CORE=m` |
| | 具体触屏芯片 | `CONFIG_TOUCHSCREEN_HIMAX_HX83121A_SPI=m` |
| **触屏旋转同步** | 需要在桌面层处理 | 见 `docs/sensors.md` |
| **显示** | MSM DRM | `CONFIG_DRM_MSM=y` |
| **NVMe** | 存储 | `CONFIG_BLK_DEV_NVME=y` |
| **Wi-Fi** | ath11k（本机） | `CONFIG_ATH11K=m` |
| **Modem** | 若需 4G | `CONFIG_QCOM_Q6V5_PAS=m` |

**验证方法**（在源系统上）：

```bash
CFG=/boot/config-$(uname -r)
grep -E "^CONFIG_(HID_GENERIC|USB_HID|USB_USBNET|USB_NET_RNDIS_HOST|USB_NET_CDCETHER|HID_MULTITOUCH|I2C_HID)=" $CFG

# 确认模块进了 initramfs（否则启动早期不可用）
lsinitramfs /boot/initrd-$(uname -r) | grep -E "hid|usbnet|rndis|i2c-hid"
```

同样，`/lib/modules/$(uname -r)/` 里必须有对应 `.ko` 文件。

---

## ② 打包 rootfs（发行版无关）

见 `scripts/build-image.sh`。核心是这一条 rsync：

```bash
rsync -aHAXx --numeric-ids \
    --exclude=/proc/* --exclude=/sys/* --exclude=/dev/* \
    --exclude=/run/*   --exclude=/tmp/* \
    --exclude=/var/tmp/* \
    --exclude=/var/cache/* --exclude=/var/log/* \
    --exclude=/home/* --exclude=/root/* \
    --exclude=/mnt/*  --exclude=/media/* \
    --exclude=/boot/efi/* \
    / "$WORK/root/"
```

### 清洗清单（**所有发行版通用**）

| 项目 | 文件 | 处理 |
|---|---|---|
| 机器 ID | `/etc/machine-id` | 清空（下次启动生成） |
| D-Bus ID | `/var/lib/dbus/machine-id` | 删除 |
| SSH 主机密钥 | `/etc/ssh/ssh_host_*` | 删除（每台机器重新生成） |
| 网络配置 | `/etc/NetworkManager/system-connections/*` | 删除（含他人 WiFi 密码） |
| 用户账号 | `/etc/passwd` `shadow` `group` | 删除 uid≥1000 的账号 |
| 用户目录 | `/home/*` | 清空 |
| root 密码 | `/etc/shadow` 中 root 行 | 设为 `!*`（锁定） |
| fstab | `/etc/fstab` | 删除 UUID 行（写入镜像时要重新生成） |
| 首次启动标记 | 各发行版不同 | 见下 |

**各发行版的首次启动标记**：

- Debian/Ubuntu: `/var/lib/oobe-done`（本项目自定义）
- Fedora: `/etc/systemd/system/multi-user.target.wants/initial-setup.service`
- Arch: 无（需自己加）
- Alpine: `/etc/.setup-done`

---

## ③ 生成 ext4 镜像

```bash
# 计算大小：用量 + 20% + 512MiB
USED=$(du -s -B1 "$WORK/root" | cut -f1)
SIZE=$(( USED + USED/5 + 512*1024*1024 ))

# 稀疏文件 + 格式化
truncate -s "$SIZE" "$WORK/raw.img"
mkfs.ext4 -q -F -L rootfs "$WORK/raw.img"

# 挂载 + 拷贝
mkdir -p "$WORK/mnt"
mount -o loop "$WORK/raw.img" "$WORK/mnt"
rsync -aHAX --numeric-ids "$WORK/root/" "$WORK/mnt/"
umount "$WORK/mnt"
```

---

## ④ 包装成可启动磁盘

见 `scripts/mkdisk.sh`。要点：

### GPT 布局

```bash
sgdisk --zap-all disk.img
sgdisk -n 1:2048:+300M -t 1:ef00 -c 1:"EFI System Partition" disk.img
sgdisk -n 2:0:0        -t 2:8300 -c 2:"Linux root"         disk.img
```

### 引导器（发行版相关）

| 发行版 | 引导器 | 安装命令 |
|---|---|---|
| Debian/Ubuntu | GRUB | `grub-install --target=arm64-efi --efi-directory=/boot/efi --removable` |
| Fedora | GRUB | 同上 |
| Arch | GRUB / systemd-boot | `bootctl install`（systemd-boot 更简单） |
| Alpine | GRUB / syslinux | `grub-install` |

**关键**：用 `--removable` 会写到 `/EFI/BOOT/BOOTAA64.EFI`，这样即使 NVRAM 里没有启动项，固件也能找到它（对 ARM64 设备很重要）。

### fstab 重写

必须用**镜像内分区的实际 UUID**（不是源系统的）：

```bash
ROOT_UUID=$(blkid -s UUID -o value "${LOOP}p2")
EFI_UUID=$(blkid -s UUID -o value "${LOOP}p1")

cat > mnt/etc/fstab <<EOF
UUID=$ROOT_UUID  /          ext4  errors=remount-ro  0 1
UUID=$EFI_UUID   /boot/efi  vfat  umask=0077         0 1
EOF
```

---

## ⑤ 注入账号

### 方式 A：预置固定账号（本版采用）

```bash
chroot mnt useradd -m -s /bin/bash -G sudo user
chroot mnt sh -c 'echo "user:user" | chpasswd'
```

**必须**在首次登录时提示改密码（否则公开镜像谁都能登）。

### 方式 B：OOBE 向导（推荐但复杂）

- **systemd-firstboot**（跨发行版，终端提示）
- **gnome-initial-setup**（GNOME 系）
- 各发行版自己的首次启动服务

### 方式 C：镜像不带账号

要求用户刷写前 chroot 进去 `useradd`（最麻烦但最安全）。

---

## ⑥ 压缩 + 分卷

```bash
# 压缩（16% 左右压缩率，很值）
zstd -19 -T0 --long=27 -f disk.img -o disk.img.zst

# 生成校验
sha256sum disk.img.zst > disk.img.zst.sha256

# 分卷（GitHub Release 单文件上限 2 GiB）
split -b 1500M -d disk.img.zst disk.img.zst.part

# 验证分卷完整性
cat disk.img.zst.part* | sha256sum   # 应与 .sha256 一致
```

**为什么用 1500M 而不是 1900M**：留余量，避免恰好卡在边界上。

---

## ⑦ 交付

### GitHub Release

```bash
gh release upload v0.1.1 disk.img.zst.part* disk.img.zst.sha256 --clobber
```

### 国产网盘（大文件 > 2GB 时）

- OpenList（本项目用）对接百度/阿里/夸克
- 链接写进 Release 说明

---

## 扩展到其他 rootfs 的检查清单

换发行版时，逐项确认：

- [ ] rootfs 里 `/etc/fstab` 已清空 UUID 行
- [ ] rootfs 里已有 EFI 引导器（或准备在包装阶段装）
- [ ] 内核在 `/boot` 里，且 `grub.cfg` 能引用到
- [ ] 设备树（DTB）已就位（ARM 设备必须）
- [ ] 必要的固件在 `/lib/firmware`（Wi-Fi、GPU、DSP）
- [ ] 首次启动能进入系统（无账号时需 `init=/bin/bash`）
- [ ] 驱动齐全（对照 ① 的表格）
- [ ] 时区/键盘/语言默认值可用
- [ ] 网络能起来（否则用户装不了东西）

---

## 本项目现状对照

| 步骤 | 脚本 | 状态 |
|---|---|---|
| ① 源系统准备 | `install/01~04` | ✅ |
| ② 打包 rootfs | `scripts/build-image.sh` | ✅ |
| ③ ext4 镜像 | `scripts/build-image.sh` | ✅ |
| ④ 磁盘包装 | `scripts/mkdisk.sh` | ✅ |
| ⑤ 账号注入 | `scripts/mkdisk.sh`（预置 user/user） | ✅ |
| ⑥ 压缩分卷 | 手动（见上） | ✅ |
| ⑦ 交付 | GitHub Release | ✅ |

未来要做的是把 ①~⑦ 串成一条命令（见 `docs/installer-roadmap.md`）。
