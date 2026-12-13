# himax-thp（内核模块源码）

来源：[awarson2233/EGoTouchRev](https://github.com/awarson2233/EGoTouchRev) v1.5.0
的 `Kernel/himax-thp/`，**GPL-2.0**（同仓库 `kernel/LICENSE-GPL-2.0.md`）。

## 相对上游的改动

| 文件 | 改动 | 原因 |
|---|---|---|
| `Makefile` | `obj-m` 去掉 `thp-slave-dt.o` | 我们用 in-tree DT（见 `kernel/dts/`），不需要运行时 overlay 模块 |
| `himax-thp.c` | 无改动 | — |

## 编译

需要目标内核的**已构建**源码树（有 `Module.symvers`）：

```bash
make -C <kernel-build-dir> M=$PWD MO=<输出目录> \
     ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
```

例（aoripus 7.2.5，构建目录 `out-ucsi`）：

```bash
make -C ~/gaokun-build/linux-7.2.5/out-ucsi M=$PWD MO=/tmp/himax-thp-out \
     ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
```

产物 `himax-thp.ko` 的 `vermagic` 必须和目标内核完全一致。

## 部署

用 `install/06-stylus.sh`（会一并处理 egotouchd、udev、blacklist 原驱动）。

## 注意

- 本模块与 `himax_hx83121a_spi` 匹配同一个 compatible，**两者不能同时加载**。
- 需要 DT 里 Master 节点有 `himax,cascade`，否则两个 SPI 设备都会去注册 misc
  设备，第二个报 `-EEXIST`。
- 中断触发方式是开机首次映射时定死的，必须从开机起就由本模块接管。
