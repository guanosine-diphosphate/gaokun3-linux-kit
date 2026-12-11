# 刷写流程 / Flashing guide

> ⚠️ **测试中 / Status: testing** —— 本流程在参考机器上验证过，但尚未覆盖所有
> 地区版本。刷写前请务必先备份 Windows 分区和 EFI 分区。

本页说明如何把一个预装好的 Debian 13 + KDE 镜像写到 MateBook E Go 的内部 NVMe 上，
以及首次启动后会发生什么。

---

## 镜像怎么来的

本仓库**不直接托管镜像文件**（几个 GB，不适合放 git）。获取方式有两条：

### 方式 A：下载现成镜像（推荐）

从 GitHub Releases 页面下载（仓库页面右侧 **Releases**）：

```
<release 页面>/gaokun3-debian13-kde-0.1.1.img.zst
```

文件名形如 `gaokun3-debian13-kde-0.1.1.img.zst`，附带 `SHA256SUMS`。

> **当前状态：镜像制作中（0.1.1 尚未附带镜像）。** 仓库先发布脚本与文档，
> 镜像会在测试通过后挂到 Release 上。

### 方式 B：自己在现有系统上制作

如果机器上已经按 `install/01-kernel.sh` ~ `install/04-oobe.sh` 配好了，
可以用 `scripts/build-image.sh` 从根分区打一个镜像：

```bash
sudo ./scripts/build-image.sh --out /path/to/gaokun3.img.zst
```

原理：`rsync` 根文件系统到临时目录 → 清空机器相关状态（machine-id、SSH host key、
用户账号）→ `mkfs` + 挂载 + 拷贝 → 压缩。

---

## 刷写前准备

### 1. 备份，备份，备份

```bash
# Windows 分区（如果还要用）
sudo dd if=/dev/nvme0n1p3 of=/mnt/data/windows-backup.img bs=4M status=progress

# EFI 分区（GRUB + Windows Boot Manager 都在里面）
sudo dd if=/dev/nvme0n1p1 of=/mnt/data/efi-backup.img bs=4M status=progress
```

> 华为/荣耀笔记本的 BIOS 里可能开着 **BitLocker**。刷写前在 Windows 里
> `manage-bde -status` 确认已关闭或已保存恢复密钥，否则 Windows 分区会锁死。

### 2. 准备一个启动 U 盘

至少 8 GB。用它引导到 Linux（Debian live、Ubuntu live、GParted Live 都行），
因为**不能在正在运行的系统上刷写自己的根分区**。

### 3. 确认目标磁盘

```bash
lsblk -o NAME,SIZE,MODEL,SERIAL
```

内部 NVMe 一般是 `/dev/nvme0n1`。**别刷错盘** —— 刷写会覆盖整块盘。

---

## 刷写步骤

### 步骤 1：写入镜像

从 U 盘启动后，解压并写入：

```bash
# 解压（如果下载的是 .zst）
zstd -d gaokun3-debian13-kde-0.1.1.img.zst -o gaokun3.img

# 校验
sha256sum -c SHA256SUMS

# 写入内部 NVMe（⚠️ 目标盘名务必确认）
sudo dd if=gaokun3.img of=/dev/nvme0n1 bs=4M status=progress conv=fsync

# 让内核重新读分区表
sudo partprobe /dev/nvme0n1
```

### 步骤 2：图形界面工具（可选）

Windows 上可以用 **Rufus** 或 **balenaEtcher** 写入 U 盘，再用 U 盘引导；
Linux 上 **GNOME Disks**（"恢复磁盘映像"）或 **KDE Partition Manager** 也可以。

> 注意：**不要**用 Rufus 的"ISO 模式"写这种整盘镜像，要选 **DD 模式**。

### 步骤 3：首次启动

拔掉 U 盘，开机。几秒后应当看到 **GRUB 菜单**：

```
Debian gaokun3 (7.2.5 EL1) [GL, hard-decode]      ← 正常使用
Debian gaokun3 (7.2.5 EL2) [KVM, no hw decode]    ← 需要虚拟机时
Debian gaokun3 (7.2.5) [verbose]                  ← 排障用
Windows Boot Manager                              ← 如果保留了 Windows
UEFI Firmware Settings
```

选第一项。

---

## 首次启动：创建账号（OOBE）

镜像中**不含任何用户账号**。首次开机会进入设置流程，需要填写：

| 项目 | 说明 |
|---|---|
| 时区 | 默认候选 `Asia/Shanghai` |
| 键盘布局 | 默认 `us`，可改 `cn` |
| 用户名 | 你的账号名（小写英文） |
| 密码 | 会要求输入两次 |

完成之后账号会被加入 `sudo` 组，并启用自动登录（KDE Plasma / Wayland）。

### 关于 "KDE 弹窗"

KDE Plasma 6 **没有**类似 Windows OOBE 的原生账号向导（那是 GNOME 的
`gnome-initial-setup`）。当前镜像采用的是：

1. **systemd-firstboot** —— 首启时在 TTY 上提示时区/键盘/语言
2. **项目自带的 OOBE 服务** —— 创建用户、设密码、加入 sudo、开自动登录
3. 进入桌面后可以再装 `plasma-welcome` 显示欢迎/引导页（纯展示，不建账号）

如果你更希望"图形化弹窗填账号"，可以在镜像里启用 `gnome-initial-setup`
（能跑在 KDE 下，但界面是 GNOME 风格）。这条路线仍在测试中。

---

## 刷完之后

### 挂载 Windows / 数据分区

```bash
# 查看分区
lsblk -f
```

编辑 `/etc/fstab` 加入（UUID 换成自己的）：

```
UUID=<数据分区UUID> /mnt/data ntfs3 defaults,nofail,uid=1000,gid=1000,umask=022,windows_names 0 0
```

再配 polkit 规则让图形界面挂载免密，见 README「数据盘自动挂载」一节。

> ⚠️ **绝对不要**在挂载点上执行 `fuser -km`。它会把 PID 1（systemd）一起杀掉，
> 系统当场崩溃。（这是本项目踩过的真实事故。）

### 恢复 Windows 引导

如果刷写后 Windows 从 GRUB 里消失了：

```bash
sudo os-prober
sudo update-grub
```

还不行就用 Windows 安装 U 盘进恢复环境跑 `bcdboot C:\Windows`。

---

## 回滚

刷写前的备份可以直接写回：

```bash
sudo dd if=/mnt/data/efi-backup.img of=/dev/nvme0n1p1 bs=4M status=progress conv=fsync
sudo dd if=/mnt/data/windows-backup.img of=/dev/nvme0n1p3 bs=4M status=progress conv=fsync
```

---

## 已知问题

| 问题 | 状态 |
|---|---|
| Steam（FEX 跑 x86_64）窗口不显示 | 未解决 |
| 指纹识别 | 无驱动 |
| 手写笔 | 不支持 |
| 自动旋转 | 依赖 SLPI 传感器链路，仍在测试 |
| 部分机器首次启动风扇狂转 | 内核电源管理未完全适配，几分钟后回落 |

更多见 [troubleshooting.md](troubleshooting.md)。
