# gaokun3 Linux Kit

**English** · [简体中文](README.zh-CN.md)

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
kernel/
  config-7.2.5        defconfig used here
  fastrpc-cma.patch   *** the important one *** see below
grub/
  40_custom.template  GRUB menu entries (kernel variants, Windows, UEFI)
  theme/              GRUB theme (pink highlight, blue text)
docs/
  sensors.md          SLPI bring-up, full walkthrough + pitfalls
  troubleshooting.md  everything else that broke and how it was fixed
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

## GRUB theme

Pink selection bar (`#ff69b4`), blue default text (`#8fb8ff`). Fonts are
generated with `grub-mkfont` from Noto Sans CJK; the `theme.txt` references the
font by its **internal** PF2 name (`Noto Sans CJK JP Regular 24`), which is not
the same as the filename.

## Known limitations

- **Steam (x86_64 via FEX-Emu)** — the client starts, the tray icon appears, but
  the CEF window never maps: `X error ... SendEventRequest ... BadWindow`. Likely
  FEX/XWayland interaction, unsolved.
- **Fingerprint reader** — no mainline driver.
- **Stylus** — not supported.
- **Auto-rotation** — requires the SLPI sensor path to work end-to-end
  (this repo gets the accelerometer talking, but iio-sensor-proxy integration is
  still manual; see `docs/sensors.md`).

## Credits

Built on the work of:
- [aoripus/easy-for-gaokun](https://github.com/aoripus/easy-for-gaokun) — kernel patches
- [right-0903/linux-gaokun](https://github.com/right-0903/linux-gaokun) — SLPI notes
- Upstream Linux `arm64: dts: qcom:` FastRPC memory-region work

## License

GPL-2.0 (kernel/DTS patches), MIT (scripts and docs).
