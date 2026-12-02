# W600D eMMC: battery reporting and Wubi auto-login

Deployed December 2, 2026 on `w600d-linux` (`linux@192.168.1.220`),
running `7.3.6-w600d-cjktty`. Neither change required a reboot to install.

## Battery percentage uses the Smart Battery driver, not ACPI

The W600D boots via device tree. `/sys/class/power_supply` was empty because
the eMMC device tree omitted the battery node, even though this kernel
already ships `sbs-battery.ko`. The W600D factory tree places the fuel gauge
at address `0x0b` on I²C0 (`/i2c@fdd40000`). Eastwoodnet's Cloudbook
`v15-battery` change was the reference for letting the gauge bind without a
charger dependency. This change does not configure the battery charger or
USB-C power delivery.

The gauge was tested live by loading `sbs-battery` and writing
`sbs-battery 0x0b` to `/sys/bus/i2c/devices/i2c-0/new_device`. The kernel
detected the GFL `NB0247-26A589` pack. The gauge reported `capacity=6` and
`acpi -b` printed `Battery 0: Not charging, 5%`. `acpi` reads Linux power
supply data here; the difference is between the two reported values, not
two different batteries.

For persistence, the [battery overlay](../build/linux-7.3.6/w600d-emmc-sbs-battery.dtso)
was merged offline into a separate DTB. From the repo root with `dtc` and
`fdtoverlay` installed, rebuild it from an unchanged copy of the base DTB:

```sh
dtc -@ -I dts -O dtb -o w600d-sbs.dtbo build/linux-7.3.6/w600d-emmc-sbs-battery.dtso
fdtoverlay -i rk3568-w600d-emmc.dtb -o rk3568-w600d-emmc-sbs.dtb w600d-sbs.dtbo
```

The sorted, decompiled DTB diff added only `/i2c@fdd40000/battery@b`.
On the laptop, the new DTB is at
`/media/boot/w600d-cjktty/rk3568-w600d-emmc-sbs.dtb`. Only the default
`ubuntu-cjktty` entry in `/media/boot/extlinux/extlinux.conf` was changed
to point to it. The original DTB, kernel, and `ubuntu-emmc` and
`console-emmc` entries were left unchanged. `/media/boot` was remounted
read-only after deployment.

**Check after boot:** First connect reliable external power. A reboot was
deferred because the battery was low and reported `Not charging`. After
booting the default entry, verify automatic detection without redoing the
manual `new_device` step:

```sh
test -d /sys/firmware/devicetree/base/i2c@fdd40000/battery@b
cat /sys/class/power_supply/sbs-0-000b/capacity
acpi -b
```

**Rollback:** Choose `ubuntu-emmc` or `console-emmc` in the boot menu, or
restore `/media/boot/w600d-cjktty/extlinux-pre-sbs.conf` over
`/media/boot/extlinux/extlinux.conf` while `/media/boot` is temporarily
writable. Sync and remount it read-only afterward.

## Wubi on local tty1 auto-login

`getty@tty1.service` already auto-logs in the `linux` account; its systemd
drop-in was not changed. The following was appended to `/home/linux/.profile`
to run the installed FEP only in an interactive Bash login on `/dev/tty1`:

```sh
case $- in
    *i*)
        if [ -n "${BASH_VERSION:-}" ] && shopt -q login_shell &&
           [ -z "${WUBI_FEP:-}" ] && [ -t 0 ] && [ -t 1 ] &&
           [ "$(tty)" = /dev/tty1 ] && [ -x /usr/local/bin/wubi-fep ]; then
            /usr/local/bin/wubi-fep -s wubi
        fi
        ;;
esac
```

`-s wubi` loads only Wubi and starts in English mode; **Ctrl+Space** switches
to Wubi. Exiting the wrapped shell returns to the plain login shell. SSH,
the serial console, and other virtual terminals do not launch the FEP.

`bash -n` and `dash -n` passed. An ordinary PTY login did not launch Wubi;
a PTY test simulating tty1 confirmed the exact command and the return to a
plain shell on exit. The active tty1 session was left alone. On the next
real tty1 auto-login, verify with `ps -t tty1 -o args=` from SSH.

**Rollback:** Remove the added block from `/home/linux/.profile`, or, if
nothing else was edited afterward, restore `/home/linux/.profile.pre-wubi-fep`.
