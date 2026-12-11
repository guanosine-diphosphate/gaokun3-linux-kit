# License of `fastrpc-cma.patch`

`kernel/fastrpc-cma.patch` is a Linux kernel device tree patch. It modifies
`arch/arm64/boot/dts/qcom/sc8280xp-huawei-gaokun3.dts`, which is part of the
Linux kernel source tree.

## GPL-2.0

This patch is distributed under the **GNU General Public License version 2**
(GPL-2.0), the same license as the kernel source it applies to.

The full license text ships with every Linux kernel source tarball at
`LICENSES/preferred/GPL-2.0` (newer trees) or `COPYING` (older trees). You can
also read it online:

  - https://www.gnu.org/licenses/old-licenses/gpl-2.0.html
  - SPDX identifier: `GPL-2.0`
  - Canonical URL: https://spdx.org/licenses/GPL-2.0.html

## Upstream compatibility

The change follows the same pattern as the upstream work that added FastRPC
memory regions for `adsp`/`cdsp`/`slpi` on other Qualcomm SoCs, for example:

  - `arm64: dts: qcom: sm8250: remote heap CMA for ADSP, CDSP, SLPI`
    https://gitlab.postmarketos.org/soc/qualcomm-sm8250/linux/-/merge_requests/12

Since it is a small, self-contained device tree change in the same style, it is
intended to be submittable upstream under GPL-2.0 with a `Signed-off-by` trailer.

## SPDX header

Kernel tree files should carry:

```
// SPDX-License-Identifier: GPL-2.0-only
```

The `.dts` file in question is a binding description rather than code, so the
kernel convention is to inherit the tree license.
