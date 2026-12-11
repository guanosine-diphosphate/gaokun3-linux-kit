# gaokun3 Linux Kit

**English** · [简体中文](README.zh-CN.md)

![Version](https://img.shields.io/badge/version-0.1.1-blue)
![Status](https://img.shields.io/badge/status-testing-orange)
![License](https://img.shields.io/badge/license-MIT%20%2B%20GPL--2.0-green)

> ⚠️ **Status: testing** — these steps work on the reference machine, but they
> are not yet proven across all regional variants of this laptop. Treat the
> image and scripts as experimental until a broader test round completes.

Linux bring-up kit for the **Huawei MateBook E Go** (model `GK-W7X`, codename
`gaokun3`, Qualcomm **SC8280XP** / 8cx Gen 3).

This repo collects the pieces needed to run **Debian 13 (trixie) + KDE Plasma
(Wayland)** on this device as a daily driver, plus a few fixes that are not yet
upstream.

## Hardware

| Item | Value |
|---|---|
| SoC | Qualcomm SC8280XP (8cx Gen 3) |
| Codename | `gaokun3` (DTS: `sc8280xp-huawei-gaokun3`) |
| Display | 12.35" 2560x1600 (DSI-1), 120 Hz touchscreen |
| Storage | NVMe SSD (Windows + Linux dual boot) |
| Sensors | Accelerometer / ALS / etc. behind **SLPI** (Sensor Low Power Island) |
| Missing upstream | Fingerprint reader, stylus |

## Quick start

```bash
# 1. Kernel + DTB (adds the FastRPC CMA fix for the sensor DSP)
sudo ./install/01-kernel.sh

# 2. Desktop stack: KDE, NetworkManager, CJK fonts, input method, audio, ...
sudo ./install/02-desktop.sh

# 3. SLPI sensors: hexagonrpcd + libssc/ssccli + config extracted from Windows
sudo ./install/03-sensors.sh

# 4. First-boot setup (create your own user, timezone, keymap)
sudo ./install/04-oobe.sh
```

## Repository layout

```
install/
  01-kernel.sh        kernel + DTB + GRUB entries
  02-desktop.sh       KDE Plasma, NetworkManager, fonts, fcitx5, pipewire
  03-sensors.sh       hexagonrpcd, libssc, sensor config from Windows partition
  04-oobe.sh          first-boot user creation (systemd-firstboot + whiptail)
scripts/
  build-image.sh      pack the running system into a publishable image
kernel/
  config-7.2.5        defconfig used here
  fastrpc-cma.patch   *** the important one *** see below
  LICENSE-GPL-2.0.md  license note for that patch
grub/
  10_first.template   default entry (expanded by install/01-kernel.sh)
  20_windows.template Windows entry (installed only if Windows is on the ESP)
  30_live.template    optional fallback kernel (pass --live-image)
  40_custom.template  reference: extra kernel variants (EL2/KVM, verbose boot)
docs/
  flashing.md         image flashing, first-boot OOBE, rollback
  sensors.md          SLPI bring-up, full walkthrough + pitfalls
  troubleshooting.md  everything else that broke and how it was fixed
VERSION               current version (0.1.1)
LICENSE               MIT (scripts/docs); kernel patch is GPL-2.0 separately
```

## The important fix: FastRPC CMA for SLPI

`kernel/fastrpc-cma.patch` adds a 32 MiB `shared-dma-pool` reserved region and
points the SLPI FastRPC node at it.

**Symptom without it**

```
qcom,fastrpc 2400000.remoteproc:...: no reserved DMA memory for FASTRPC
```

then, when starting `hexagonrpcd`:

```
Could not attach to FastRPC node: Broken pipe
Unable to initialize accelerometer sensor: endpoint hangup
```

and in `dmesg`:

```
remoteproc remoteproc0: crash detected in slpi: type watchdog
remoteproc remoteproc0: handling crash #8 in slpi
```

The DSP can't load its sensor config without DMA-capable host memory, so the
firmware watchdog resets it in a loop.

**With the patch**

```
Reserved memory: created CMA memory pool at 0x..., size 32 MiB
OF: reserved mem: initialized node fastrpc-mem, compatible id shared-dma-pool
qcom,fastrpc 2400000.remoteproc:...: assigned reserved memory node fastrpc-mem
```

## GRUB theme (optional, not shipped here)

Theme assets (background image, fonts, panel slices) are **not** part of this
repo — it only covers what makes the machine boot and work. To build your own:

- Generate fonts with `grub-mkfont` from Noto Sans CJK; `theme.txt` must reference
  the font by its **internal** PF2 name (`Noto Sans CJK JP Regular 24`), which is
  not the same as the filename.
- Put your background at `background.png` and point `desktop-image` at it.
- Drop the result into `/boot/grub/themes/<name>/`, set
  `GRUB_THEME="/boot/grub/themes/<name>/theme.txt"` in `/etc/default/grub`, then
  run `update-grub`.

## Known limitations

- **Steam (x86_64 via FEX-Emu)** — the client starts, the tray icon appears, but
  the CEF window never maps: `X error ... SendEventRequest ... BadWindow`. Likely
  FEX/XWayland interaction, unsolved.
- **Fingerprint reader** — no mainline driver.
- **Stylus** — not supported.
- **Touchscreen taps feel mushy (fixed by `install/05-touch-idle.sh`)** — the
  aoripus 7.2.5 kernel compiles `himax_hx83121a_spi` with `idle_enter_frames=7200`,
  so after a short pause the scan rate drops to 30 ms/frame (~33 Hz) and single
  taps feel unresponsive. Fix: `options himax_hx83121a_spi idle_enter_frames=0`.
  See [docs/troubleshooting.md](docs/troubleshooting.md).
- **Auto-rotation** — requires the SLPI sensor path to work end-to-end
  (this repo gets the accelerometer talking, but iio-sensor-proxy integration is
  still manual; see `docs/sensors.md`).

## Credits

This project stands on the shoulders of others. Everything borrowed is credited
here; the licenses of those works are respected in `LICENSE` and
`kernel/LICENSE-GPL-2.0.md`.

### Kernel / device tree

| Source | What was used | License |
|---|---|---|
| [aoripus/easy-for-gaokun](https://github.com/aoripus/easy-for-gaokun) | gaokun3 kernel patch set, prebuilt 7.2.5 config | GPL-2.0 |
| [cheetahbeatbeat/easy-for-gaokun releases](https://github.com/cheetahbeatbeat/easy-for-gaokun/releases) | prebuilt `Image` + modules | GPL-2.0 |
| Upstream Linux `arch/arm64/boot/dts/qcom/sc8280xp*.dts*` | base device trees | GPL-2.0 |
| [sm8250 remote heap CMA MR](https://gitlab.postmarketos.org/soc/qualcomm-sm8250/linux/-/merge_requests/12) | pattern for the FastRPC `memory-region` fix | GPL-2.0 |
| [matalama80td3l/matebook-e-go-boot-works](https://github.com/matalama80td3l/matebook-e-go-boot-works) | DTS reference for this exact model | GPL-2.0 |

### Sensors (SLPI)

| Source | What was used | License |
|---|---|---|
| [right-0903/linux-gaokun](https://github.com/right-0903/linux-gaokun) | SLPI notes: config location, `ssccli` behaviour | (docs only) |
| [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | `hexagonrpcd` behaviour, `-f/-d/-s/-R` semantics | BSD-3-Clause |
| Debian `hexagonrpcd` package | the daemon itself | BSD-3-Clause |
| Debian `libssc` (sid) | `ssccli` tool | LGPL-2.1 |
| [Radxa Dragon Q6A thread](https://forum.radxa.com/t/dragon-q6a-fastrpc-npu-fails-fastrpc-ioctl-init-create-returns-0x80000600-on-cdsp/31078) | diagnosing "no reserved DMA memory for FASTRPC" | (forum) |
| Qualcomm Windows driver tree (`qcsensorsconfigqrd8280`) | sensor registry + per-sensor JSON, extracted locally | vendor |

### Documentation and tooling

| Source | What was used |
|---|---|
| [Kernel docs: reserved-memory](https://www.kernel.org/doc/html/latest/devicetree/bindings/reserved-memory/reserved-memory.html) | `shared-dma-pool` semantics |
| GNU GRUB manual | `theme.txt` format, `grub-mkfont` internal font naming |
| Arch Wiki (Qualcomm pages) | general DSP/FastRPC background |

## License

Split by component:

- **MIT** — `install/*.sh`, `scripts/*`, `docs/*`, `grub/*`, `README*`, `VERSION`
  (full text in [LICENSE](LICENSE))
- **GPL-2.0** — `kernel/fastrpc-cma.patch`
  (see [kernel/LICENSE-GPL-2.0.md](kernel/LICENSE-GPL-2.0.md))

Third-party components pulled in at runtime (kernel, `hexagonrpcd`, `libssc`,
KDE, Debian packages) keep their own licenses.

