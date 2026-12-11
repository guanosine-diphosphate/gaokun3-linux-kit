# Troubleshooting

Everything that went wrong while bringing this machine up, and what actually
fixed it. If you hit something on this hardware, check here first.

## Kernel won't mount root: `VFS: Unable to mount root fs on unknown-block(0,0)`

The NVMe controller enumerates slower than the kernel tries to mount root, and
this kernel has no initramfs. Add `rootwait` to the kernel command line:

```
root=UUID=... ro rootwait
```

## Compiling a new kernel: "sector count halves" bug

A self-built 7.2.5 tree at one point reported a 512 GB disk as 238.5 GB, which
then panics on mount. This was tied to the build configuration, not the patches;
if you hit it, diff your `.config` against the aoripus one. Building with the
exact aoripus config produced a working image.

## `tar -C / -xf modules.tar` bricked the machine

The modules archive contains a real `lib/` directory. Extracting it at `/`
overwrites the usr-merge symlink `/lib -> usr/lib`, and the system stops
executing binaries (`awk`, `wc` vanish; sshd closes connections with
`Connection closed by remote host`).

Always extract to a scratch dir:

```bash
tmp=$(mktemp -d); tar -C "$tmp" -xf modules.tar
cp -a "$tmp/lib/modules/." /lib/modules/; depmod -a
```

## Waydroid: container dies immediately, `InitFatalReboot: signal 6`

Chain from `dmesg`:

```
init: createProcessGroup(1069, 607) failed for service 'lmkd': Read-only file system
Service 'lmkd' (pid 607) exited with status 0
critical process 'lmkd' exited 4 times before boot completed
InitFatalReboot: signal 6
```

`/var/lib/waydroid/lxc/waydroid/config` had `lxc.mount.auto = cgroup:ro ...`.
Changing it to `cgroup:mixed` did **not** help on this kernel; Waydroid
nonetheless runs fine on the current setup, so leave the default alone unless you
specifically need cgroup v1 for something else.

## Steam (FEX-Emu): client runs, no window

Process count looks healthy (`steamrt64/steam` + several `steamwebhelper`) and
the tray icon shows up, but the CEF window never appears:

```
logs/cef_log.txt:  X error received. Request: SendEventRequest,
                   Error: WindowError{... .major_opcode = 25}
logs/webhelper.txt: X Error of failed request: BadWindow (invalid Window parameter)
```

`-cef-disable-gpu` does not help. This looks like a FEX/XWayland interaction
around `X_SendEvent`; unresolved as of writing.

## Chromium/Edge under FEX: no network at all

Not fixable locally. FEX lists networking gaps in its known limitations
(advanced socket options, splice behaviour), and Chromium's network stack dies on
them. Use a native ARM64 browser instead.

## Chinese text shows as boxes (tofu)

```bash
fc-list :lang=zh | head          # is anything there?
```

If empty, install `fonts-noto-cjk` and rerun `fc-cache -f`. Under FEX, some
apps additionally need the font *family* to resolve, not just any CJK glyph
coverage.

## GRUB theme: pink bar only visible at the corners

That is a 9-slice scaling problem — the `select_*.png` pieces were not split at
the right coordinates. The centre tile and edges must all be present, otherwise
only the corner slices render.

## GRUB theme: font shows as garbage / not applied

`theme.txt` must reference the **internal** name stored in the PF2 file, which
is not the filename. Check it:

```bash
grub-mkfont -s 24 --range=0x20-0x7e,0x4e00-0x9fff NotoSansCJK-Regular.ttc -o noto24.pf2
# internal name is e.g. "Noto Sans CJK JP Regular 24" — use exactly that
```

## KDE Wallet prompts for a password at login

Use a blank-password wallet (KWallet / KDE Wallet → create a *new* wallet named
`kdewallet` with an empty password), or disable the wallet entirely if you don't
store secrets in it.

## `pkill -f <pattern>` kills your own shell

If the pattern also appears in the command line of the shell running `pkill`,
it matches itself. Use `killall <name>`, or the classic bracket trick:
`pkill -f "[s]teamrt64/steam"`.
