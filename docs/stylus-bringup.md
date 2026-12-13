# 触摸 Slave 与手写笔（Himax HX83121A 级联）bring-up 记录

> 状态：**手指触摸已由 himax-thp 接管并工作；手写笔仍无反应。**
> 本文记录 2026-12-13 在 MateBook E Go（gaokun3）上的完整实测过程，包括所有踩过的坑。

## 1. 硬件事实

这颗平板用的触摸不是单颗 IC，而是**两颗 Himax HX83121A 级联**：

| | Master | Slave |
|---|---|---|
| ACPI 设备 | `\_SB.THPA`（HIMX0001） | `\_SB.THPB`（HIMX0002） |
| SPI 总线 | `spi6` = `0x998000`（DT: `spi@998000`） | `spi20` = `0x890000`（DT: `spi@890000`） |
| 引脚 | gpio154-157（miso/mosi/clk/cs，function `qup6`） | gpio87-90（function **`qup20`**） |
| INT | gpio175 | gpio39 |
| 复位 | gpio99（两颗共用，由 Master 管） | — |
| 接口模式脚 | gpio174（低 = SPI 模式，高 = I²C-HID） | 同 Master 共用 |

其余关键点：

- 两颗芯片是**同一型号、同一 compatible**（`himax,hx83121a-ts`），靠 Master 节点上的
  `himax,cascade = <&slave>` 区分角色。
- 芯片固件**支持主动笔**：读 `0x1000719C` 得 `00 03 03 01`，byte3 = 1（`stylus_func=1`）。
- 手写笔的**压力/倾斜/连接状态**不经过触摸芯片，而是从 USB 复合设备
  `12d1:10b8` 的接口 0（HID Report `0x55`）和接口 1（厂商类）来。
- 笔的**位置**由触摸芯片的 Slave 通道（AFE 笔扫描）给出。

## 2. 为什么原驱动做不到

`himax_hx83121a_spi`（主线 / aoripus 7.2.5 内核里那个）：

- 单实例驱动，只处理一个 SPI 设备；DT 里根本没有 Slave 节点。
- 模块里连 `pen`/`stylus`/`BTN_TOOL_PEN` 字符串都没有，纯手指算法。
- 强行让它在 spi20 上 probe 会失败：`himax_mcu_interface_on: failed!`
  `read ahb_addr_conti failed`（Slave 读回全 0），且 INT gpio39 一次不触发。

**结论：必须在驱动层支持双通道，往 himax-spi 上打补丁走不通。**

## 3. 采用的方案

用 [awarson2233/EGoTouchRev](https://github.com/awarson2233/EGoTouchRev) 的 Linux 移植
（v1.5.0，GPL-2.0）：

- `himax-thp.ko` — 内核态，暴露 `/dev/himax_thp`，Master/Slave 各一个通道
  （同一设备节点、`HIMAX_THP_IOC_SET_CHANNEL` 绑定通道）。
- `egotouchd` — 用户态守护进程：取帧 → TSACore 解算 → uhid 虚拟触摸屏。
  Release 里提供静态链接的 arm64 二进制（`egotouch_1.5.0_arm64.deb`）。

本仓库的 `kernel/himax-thp/` 是能匹配本机内核（`7.2.5-...-ucsi`）编译的源码副本，
`install/06-stylus.sh` 负责部署。

## 4. DT 改动

见 `kernel/dts/gaokun3-touch-slave.dtsi`。要点：

1. 新增 `&spi20` + Slave 节点（`thp_slave: touchscreen@0`）。
2. Master 节点（`&spi6/touchscreen@0`）改三处：
   - `interrupts-extended = <&tlmm 175 IRQ_TYPE_EDGE_FALLING>`（从 Level Low 改边沿）
   - `himax,cascade = <&thp_slave>`
   - ~~`mode-gpios = <&tlmm 174 GPIO_ACTIVE_HIGH>`~~ **不要加**（见坑 3）
3. Slave 节点**不要**带 `panel` / `reset-gpios`（见坑 2、4）。

## 5. 踩坑清单（按遇到顺序）

### 坑 1：`qup2` vs `qup20`

写 `function = "qup2"` 时报：

```
sc8280xp-tlmm f100000.pinctrl: invalid group "gpio87" for function "qup2"
```

`/sys/kernel/debug/pinctrl/f100000.pinctrl/pinmux-functions` 里查得到正确名字：

```
function 128: qup20, groups = [ gpio87 gpio88 gpio89 gpio90 gpio91 gpio92 gpio110 ]
```

### 坑 2：Slave 节点必须带 `panel` phandle（对 himax-spi 而言）

`himax-spi-core.c` 把 `devm_drm_panel_add_follower()` 失败当致命错误直接 return，
不带 `panel = <&panel>` 的节点 probe 会中止。**但如果改用 himax-thp，官方 dtso
里 Slave 是不带 panel 的** —— 也就是说这条只对旧驱动成立。

### 坑 3：`mode-gpios` 与 pinctrl 抢 gpio174

按官方 dtso 加 `mode-gpios = <&tlmm 174 GPIO_ACTIVE_HIGH>` 后：

```
sc8280xp-tlmm: pin GPIO_174 already requested by ...
himax-thp spi0.0: error -EINVAL: Error applying setting, reverse things back
```

因为启动 dtb 的 `ts0_default` 已经用 pinctrl 把 gpio174 设成 `output-low`。
**解决办法：去掉 `mode-gpios`**（驱动里它是 `devm_gpiod_get_optional`，没有也能跑，
pinctrl 已保证低电平 = SPI 模式）。

### 坑 4：中断触发方式在开机首次映射时定死

EGoTouchRev 文档原话：中断的触发方式在本次开机内改不了。热切换
（`rmmod himax-spi && insmod himax-thp`）时 pinctrl 会冲突、中断也映射不上，
表现为 `frame interrupt is level triggered` + `Error applying setting`。

**必须让 himax-thp 在开机的第一次就接管**（用 `blacklist` 屏蔽原驱动 + `modules-load`
加载 himax-thp），而不是先让 himax-spi 加载再去切换。

### 坑 5：两个驱动都匹配同一 compatible → `misc_register` EEXIST

如果在 himax-thp 起来时 himax-spi 也加载了，或者 DT 里没有 `himax,cascade`：

```
himax-thp spi1.0: error -EEXIST: misc register
```

前者靠 blacklist 解决；后者靠 cascade。加了 cascade 后
`himax_thp_is_slave()` 才能把 spi0.0 判成 Slave（日志 `match=1`），只注册一个 misc。

### 坑 6：ego 上 `/lib/modules/$(uname -r)/build` 是坏软链

指向另一台编译机的路径。编模块时要显式给 `KDIR=<构建树>`（用 `O=out-ucsi` 那套）。

## 6. 验证方法

```bash
lsmod | grep himax_thp                 # 应为 himax_thp，且没有 himax_hx83121a_spi
ls -l /dev/himax_thp                   # crw-------
systemctl is-active egotouchd          # active
grep "EGoTouch Touchscreen" /proc/bus/input/devices
dmesg | grep "himax-thp"               # 应有 cascaded slave spi0.0
tail /var/log/egotouchd/egotouchd.txt  # Chip initialized, streaming (panel ...)
```

`egotouchd` 打开两个 `/dev/himax_thp`（fd 各一个）说明 Master/Slave 都在读：

```bash
ls -l /proc/$(pgrep -x egotouchd)/fd | grep himax
```

## 7. 当前状态与未解问题

**已可用**：手指触摸（uhid 虚拟触摸屏，120Hz）。

**未解决：手写笔无反应。** 证据链：

- 笔经蓝牙连到 MCU，查询 `0x7101` 返回 `0x01`（已连接）；Windows 下笔完全正常。
- `egotouchd` 日志里芯片始终报 `stylus=0`（`HimaxChip::IsStylusConnected()` 为 false）。
- `InitStylus()` 的实现（`HimaxAfe.cpp`）**只设置软件标志，不发送任何硬件命令**。
- 触发它的 `DeviceRuntime::BuildPenAfeCommandPlan()` 依赖 MCU 上报的笔状态，而
  **Linux 版没有 MCU 通道**（`EGoTouchService/Device/btmcu/` 只有 `win32` 实现）。

所以接下来要么：

1. 移植 `btmcu`（USB `12d1:10b8` 厂商接口）到 Linux，让 egotouchd 知道笔在，
   进而调用 `InitStylus()` / `SetStylusId()`；或
2. 改 egotouchd 在初始化后无条件调用一次 `InitStylus()`，观察 TSACore 是否
   转而把强信号识别为笔（需重编用户态）。

两条路都还没验证。

## 8. 参考

- [awarson2233/EGoTouchRev](https://github.com/awarson2233/EGoTouchRev) — Windows 侧
  clean-room 逆向 + Linux 移植，`docs/linux_port_status.md` 是最全的一手资料。
- [chiyuki0325/EGoTouchRev-Linux](https://github.com/chiyuki0325/EGoTouchRev-Linux) /
  [pgs666/EGoTouchRev-Linux](https://github.com/pgs666/EGoTouchRev-Linux) — 只有触控算法，
  明确写「不支持主动笔协议」。
- 本机 ACPI DSDT 的 `\_SB.THPA` / `\_SB.THPB` 节点（引脚与中断的原始依据）。
