# ZTE W600D SE: Ubuntu on internal eMMC

**November 30, 2026 (UTC+08:00).** Ubuntu 24.04.5 LTS / XFCE was migrated from
the working Kingston USB to the internal eMMC. A manual eMMC boot and then an
**unattended warm reboot with the USB stick physically removed** both passed.
The old kernel/factory boot chain was retained; no custom U-Boot was flashed.
This records the actual installation and the remaining problems. It is not a
generic flash recipe for a second laptop.

## Live layout and boot path

The RK3568 eMMC is the A3A551 at `fe310000`, 60,620,800 sectors of 512 bytes
(28.9 GiB). It enumerates as `/dev/mmcblk0` under this DTB. Always identify it
again by controller, device type, partition GUID and geometry before using any
partition number in a write command.

| Partition | Live LBA range (inclusive) | PARTUUID | Role |
| --- | --- | --- | --- |
| `backup` (`p13`, U-Boot `mmc 0:d`) | 733184–3878911 | `7c6c0000-0000-4d3d-8000-15b700004c82` | Existing ext4, not reformatted. Keeps the original factory files and adds the Linux boot files; mounted read-only at `/media/boot`. |
| `userdata` (`p20`) | 15325184–60620735 | `b4190000-0000-4e19-8000-09960000123b` | Reformatted as ext4 (`W600D_EMMC`) for `/`. Android user data was erased; this was not a secure erase. |

The GPT names, partition extents and GUIDs were kept. Android `boot_a`,
`boot_b`, `super`, and the other Android-specific partitions were not formatted
or reclaimed. They are not a usable Android backup now that `userdata` has
been replaced. Neither the factory SPL, `uboot_a`, `uboot_b`, TF-A, OP-TEE nor
the device-specific factory partitions were replaced. The Linux installation
did not edit `misc`; factory U-Boot can still do its usual bookkeeping there.

```text
BootROM → factory SPL → existing USB-first factory U-Boot in uboot_a
  → bootcmd_usb0 (known rescue path, when the stick is present)
  → bootcmd_mmc0 → bootable GPT entry p13 → /extlinux/extlinux.conf
  → /w600d-emmc/Image + /w600d-emmc/rk3568-w600d-emmc.dtb on p13
  → Linux / on p20 (root=PARTUUID=b4190000-0000-4e19-8000-09960000123b)
```

The Linux files above are relative to p13. At runtime they are underneath
`/media/boot`, not the root filesystem's `/boot` directory. The extlinux
configuration offers the default Ubuntu desktop and a text-console entry
using the same kernel, DTB and eMMC root. The kernel still reports
`7.3.6-w600d-usb-wifi` because the existing working `Image.wifi-20261125` was
reused. Its name does not indicate which disk supplied `/`.

## What changed and in what order

1. **Booted the rescue USB and checked why Linux could not see eMMC.** The
   kernel already had built-in `MMC_BLOCK` and `MMC_SDHCI_OF_DWCMSHC`; the
   USB v6 Wi-Fi/BT device tree had `mmc@fe310000` disabled. A separate DTB and
   a manual extlinux entry were added under `/w600d-emmc-test/` on the USB
   boot partition. The normal USB extlinux entry, Image, DTB and filesystem
   identifiers were not replaced. One warm U-Boot USB scan required `usb reset`
   before the Kingston stick enumerated.
2. **Enabled only the eMMC controller in the DTB.** The tested variant is
   equivalent to applying the following board override to the v6 source,
   leaving the USB, radio, panel and secure-memory settings in place:

   ```dts
   &sdhci {
       status = "okay";
       bus-width = <8>;
       non-removable;
       pinctrl-names = "default";
       pinctrl-0 = <&emmc_bus8 &emmc_clk &emmc_cmd &emmc_datastrobe>;
       max-frequency = <50000000>;
       cap-mmc-highspeed;
   };
   ```

   The live edit used the phandles from the exact USB DTB and was tested
   while `/` was still on the USB. The 50 MHz limit is intentional for the
   first deployment. Linux's `Disabling HS200/HS400, frequency too low` line
   follows from that limit; the controller and partitions enumerated normally.
   This is independent of the factory U-Boot eMMC timing.
3. **Verified identity and saved recovery data.** Before formatting p20,
   a fresh first-16-MiB eMMC dump, GPT tail, `misc` dump and SHA-256 manifest
   were saved on the rescue USB root filesystem in
   `/root/w600d-debug-backups/emmc-preinstall.8jymhE/`. The running `uboot_a`
   matched the known factory-v15 USB-first image. There is **no** Android
   `userdata` backup or full disk backup in that directory. Keep the stick.
4. **Copied Ubuntu without repartitioning.** Only `userdata` was formatted.
   The USB root was synced and deliberately remounted read-only before the
   copy. A filesystem-level tar copy preserved ownership, ACLs, extended
   attributes and hard links, leaving temporary data, persistent journal
   entries and debug backups out. No MBR USB image was written to the whole
   eMMC. The eMMC copy got its own `fstab` and the USB growth service was not
   enabled on it:

   ```fstab
   PARTUUID=b4190000-0000-4e19-8000-09960000123b / ext4 defaults,noatime 0 1
   PARTUUID=7c6c0000-0000-4d3d-8000-15b700004c82 /media/boot ext4 ro,nofail,x-systemd.device-timeout=5 0 0
   ```

   `findmnt --verify` reported zero errors and `e2fsck -fn` on the unmounted
   new root completed all five passes. The kernel and DTB copied to p13
   matched their source hashes after write. `EXT4-fs (sda2) ... err -30`
   during the copy was an attempted write after remounting the USB source
   read-only (`EROFS`), not an eMMC error. Tar's future-mtime warnings came
   from the incorrect system clock, not an unsuccessful copy.
5. **Tested eMMC manually before enabling autoboot.** From the factory prompt:

   ```text
   sysboot mmc 0:d any ${scriptaddr} /extlinux/extlinux.conf
   ```

   Ubuntu came up with `/` on p20 and an active local XFCE session. Only then
   was GPT attribute bit 2 (legacy BIOS bootable) enabled on p13. Both GPT
   copies were CRC-checked and read back. The only partition entry change
   was this one attribute; no bootloader partition or other GPT entry was
   rewritten. The USB still has priority when the factory scan finds it.
6. **Verified default boot with no USB, without interrupting U-Boot.** The
   user removed the unmounted USB stick. The eMMC system was synced and its
   block filesystems verified read-only before a guarded reboot, avoiding
   the known DRM shutdown path (see [native U-Boot notes](NATIVE-UBOOT.md)).
   Factory UART reported `0 Storage Device(s) found`, then
   `Scanning mmc 0:d...`, loaded the p13 extlinux config and booted Ubuntu.
   Serial login, LightDM, `graphical.target` and the `linux` seat0 session
   all came up. `/` was ext4 `rw,noatime` on p20 with about 20 GiB free;
   `/media/boot` was ext4 read-only on p13. Normal shutdown and a cold
   power-on were not exercised by this check.

Post-reboot SHA-256 readbacks:

| Item | SHA-256 |
| --- | --- |
| Existing `uboot_a` | `36e264b12dc757a2a92900d101f7423c5681585ad7cc524c924582bad54e629d` |
| eMMC `/media/boot/w600d-emmc/Image` | `f3eb7e6fb5a07af13c6f33ac38925a5060ff2031dfbd78aa9b5b53f1d6f946e8` |
| eMMC `/media/boot/w600d-emmc/rk3568-w600d-emmc.dtb` | `384052f3a340cfb37f9f3b51e9fa3cdfd571ff983054c74d043f2bdbf578d8e9` |

## A/B and recovery

Live `misc+0x800` had a valid CRC: A `(priority 15, tries 0, successful 1)`;
B `(14, 0, 1)`. The no-USB boot log independently reported `_a, successful: 1,
tries-remain: 0`. A confirmed slot with zero tries remains bootable. Linux
does **not** need a mark-success hook, and no slot flags were changed.
Do not convert A to a trial slot or use mainline `bcb ab_select` on this
Rockchip-format record. See [factory A/B behavior](AB-BOOT-RETRIES.md).

If autoboot stops working, first try the explicit `sysboot` command above
or boot the known rescue stick. Use its separate eMMC-enabled entry if Linux
needs to access the internal drive. Restoring the GPT boot flag is not the
same as restoring Android data. Don't overwrite the whole disk, `misc`, or
the first 16 MiB to fix an extlinux or rootfs problem. The partition-only
factory backup and limits of board recovery are in [Recovery](RECOVERY.md).

## Linux health check after the no-USB reboot

- **Storage and base system passed.** `systemctl is-system-running` returned
  `running`; `systemctl --failed` listed no system units. Both eMMC ext4
  `errors_count` values were `0`, and the inspected boot log showed no eMMC
  I/O or ext4 failures. LightDM and the local graphical session were active.
- **Clock needs attention.** The RTC and system clock read **August 8, 2017**
  on this November 30, 2026 boot. NTP was active but still unsynchronized
  on a second check. Ethernet was connected; `wlan0` was still configuring.
  Check clock persistence and network/NTP reachability before relying on
  time-sensitive functions such as TLS or package downloads.
- **Desktop audio session is not clean.** PipeWire and PipeWire-Pulse were
  active for `linux`, but its WirePlumber user service was `failed`. The
  journal showed session-bus/RTKit warnings and repeated WirePlumber starts.
  Audio playback was not tested.
- **Other warnings:** `pam_lastlog.so` is missing from the copied login
  setup, but the tested logins worked. LightDM warned about missing
  AccountsService; BlueZ warned about optional SAP and network profiles.
  The eDP driver warned about unknown panel `KDC 0x0802` and used conservative
  timings; the graphical session started. KASLR logged that no seed was
  supplied. No packages or settings were changed during the health check.

This is still the bring-up userspace copied from the working USB, including
its serial root autologin. Limit access to its UART/serial bridge. For follow-up,
the build-control host kept the no-USB serial and health logs in
`/tmp/w600d-emmc-install/` (not part of this Git commit).
