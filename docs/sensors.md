# SLPI sensors on gaokun3 — full walkthrough

How the accelerometer/ALS etc. get from the Qualcomm Sensor Low Power Island
(SLPI) to userspace on this machine, and everything that had to be fixed along
the way.

## The stack

```
  sensor chips (I2C/SPI)
        │
  SLPI firmware  (qcslpi8280.mbn, remoteproc0)
        │  FastRPC  ── needs a CMA "remote heap" to load files from the host
        │  QMI over QRTR (service 400 = SSC)
  hexagonrpcd   (serves sensor config, relays FastRPC calls)
        │
  libssc / ssccli  (talks QMI to the SSC service)
        │
  userspace (what you build)
```

Nothing here needs a kernel driver for the sensor chips themselves — the data
comes out over QMI. What you *do* need is:

1. the DSP running,
2. FastRPC able to hand the DSP its config files,
3. the config itself (Qualcomm only ships it inside the Windows driver tree).

## Step 0 — the DTB must have the FastRPC CMA region

This is the one that bit us for hours. Check for:

```bash
dmesg | grep -i 'no reserved DMA memory'
```

If that line is present, the SLPI will load its firmware but cannot fetch its
sensor config from the host. The firmware watchdog then resets it in a loop:

```
remoteproc remoteproc0: crash detected in slpi: type watchdog
remoteproc remoteproc0: handling crash #8 in slpi
```

Apply `kernel/fastrpc-cma.patch` and rebuild the DTB. Good state looks like:

```
Reserved memory: created CMA memory pool at 0x..., size 32 MiB
qcom,fastrpc 2400000.remoteproc:...: assigned reserved memory node fastrpc-mem
```

Note that `adsp` upstream gets a `no-map` region, not a DMA pool — copying that
pattern does not help `sdsp`.

## Step 1 — extract the sensor config from Windows

The Debian/upstream driver does not carry the vendor sensor registry; the
Windows installation on the same machine does.

```bash
WIN=/mnt/win   # wherever your Windows partition is mounted

# registry descriptor + per-sensor JSON
CFG=$(find $WIN/Windows/System32/DriverStore/FileRepository \
        -maxdepth 1 -type d -name 'qcsensorsconfigqrd8280.inf_*' | head -1)

sudo mkdir -p /vendor/etc/sensors/config
sudo cp "$CFG/sns_reg_config" /vendor/etc/sensors/
sudo cp "$CFG"/*.json /vendor/etc/sensors/config/

# CRLF -> LF (the parser is strict)
sudo sed -i 's/\r$//' /vendor/etc/sensors/sns_reg_config
sudo find /vendor/etc/sensors/config -name '*.json' -exec sed -i 's/\r$//' {} +
```

The descriptor also needs its sysfs paths rewritten for Linux:

```bash
sudo sed -i 's|^file=hw_platform=.*|file=hw_platform=/sys/devices/soc0/hw_platform|'               /vendor/etc/sensors/sns_reg_config
sudo sed -i 's|^file=platform_subtype=.*|file=platform_subtype=/sys/devices/soc0/platform_subtype|' /vendor/etc/sensors/sns_reg_config
sudo sed -i 's|^file=soc_id=.*|file=soc_id=/sys/devices/soc0/soc_id|'                               /vendor/etc/sensors/sns_reg_config
sudo sed -i 's|^file=revision=.*|file=revision=/sys/devices/soc0/revision|'                         /vendor/etc/sensors/sns_reg_config
```

And the output registry directory it points at has to exist:

```bash
sudo mkdir -p /persist/sensors/registry
```

## Step 2 — packages

```bash
sudo apt install hexagonrpcd          # in trixie main
# libssc is only in sid; the trixie ABI is compatible
sudo apt install ./libssc2_0.4.4-2.1_arm64.deb ./libssc-bin_0.4.4-2.1_arm64.deb
```

`hexagonrpcd` pulls in `droid-juicer` as a *Recommends*. On this machine
`droid-juicer`'s postinst spins at 100% CPU forever and deadlocks dpkg. Remove
it:

```bash
sudo pkill -9 -f droid-juicer
sudo systemctl mask droid-juicer.service
sudo rm -f /var/lib/dpkg/info/droid-juicer.postinst
sudo dpkg --remove --force-all droid-juicer
sudo dpkg --configure -a
```

## Step 3 — start the DSP

```bash
sudo sh -c 'echo start > /sys/class/remoteproc/remoteproc0/state'
cat /sys/class/remoteproc/remoteproc0/state      # -> running
```

At that point `/dev/fastrpc-sdsp` should exist. Yes, **sdsp** — on SC8280XP the
sensor DSP exposes its FastRPC node under that name, not `slpi` and definitely
not `adsp`.

## Step 4 — run hexagonrpcd with the right arguments

The Debian unit defaults to `/dev/fastrpc-adsp` and a chrooted root dir, both of
which are wrong here. Arguments that work:

```bash
/usr/libexec/hexagonrpc/hexagonrpcd \
    -f /dev/fastrpc-sdsp \
    -d sdsp \
    -s \
    -R /vendor/etc/sensors/
```

Argument meanings (from `--help`, and **not** what you'd guess):

| flag | meaning | pitfall |
|---|---|---|
| `-f` | FastRPC device node | must be the **device**, not a directory |
| `-d` | DSP name | `sdsp` on this SoC |
| `-s` | attach to sensorspd | easy to mistake for "serve files" |
| `-R` | root dir of served files | acts like a chroot: it is the *config* root, so `/vendor/etc/sensors/`, not `/` |

A healthy run prints nothing except possibly:

```
Could not open .//lowi//lowi_lp.conf: No such file or directory
```

`lowi` is WiFi-based location scanning; it is optional for the IMU and safe to
ignore.

Persist it with a drop-in:

```bash
sudo mkdir -p /etc/systemd/system/hexagonrpcd.service.d
sudo tee /etc/systemd/system/hexagonrpcd.service.d/gaokun3.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/libexec/hexagonrpc/hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -R /vendor/etc/sensors/
EOF
sudo systemctl daemon-reload && sudo systemctl restart hexagonrpcd
```

## Step 5 — read data

```bash
ssccli --debug --sensor accelerometer
```

Useful debug lines while it is coming up:

```
[qrtr] added server on 9:13 -> service 400, version 1, instance 0
QRTR node discovered for SSC service
QMI device at 'qrtr://9' ready
```

If you see `endpoint hangup` or `Broken pipe`, go back to step 0 — the DSP has
no DMA memory to work with.

## Auto-rotation

`libssc` does not register with `iio-sensor-proxy`, so KDE's rotation support
cannot see the data. The practical route is a small daemon:

```bash
# poll, then apply
kscreen-doctor output.DSI-1.rotation.right
```

Map the dominant accelerometer axis to `normal` / `left` / `inverted` / `right`
with hysteresis so it does not flap when held at 45°.

## Known non-working pieces

- `libssc` → `iio-sensor-proxy` bridge: upstream gap, not a local misconfig.
- `lowi` / WiFi-location: config absent, irrelevant for rotation.
