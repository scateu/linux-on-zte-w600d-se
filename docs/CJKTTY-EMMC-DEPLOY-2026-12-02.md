# W600D cjktty eMMC deployment — 2026-12-02

Target: `linux@192.168.1.220`, booting `/dev/mmcblk0p20` with the boot files on
`/dev/mmcblk0p13`. This uses the [cjktty build](CJKTTY-2026-12-02.md) and the
**existing eMMC DTB**, not the bundled USB DTB. Run the blocks from the local
repo in one Bash session. Both old extlinux entries remain available.

**Result:** Booted `7.3.6-w600d-cjktty` from eMMC and reconnected over
Ethernet. `tty1` stayed at 120 columns × 33 rows after userspace started,
and the keyboard reported UTF-8 mode. Wi-Fi got an IPv4 address, Bluetooth
initialized, and the stock Image and eMMC DTB hashes still matched.
Visual verification of the CJK glyphs on the LCD remains separate.

## 1. Rebuild the existing Bluetooth fix for this release

The live laptop needs the `0005g` fix with its factory radio firmware.
Build only the replacement module; leave the original cjktty artifacts intact.

```bash
set -euo pipefail
host=linux@192.168.1.220
work=/home/k/ztebook/w600d-cjktty-20261202
ssh -o BatchMode=yes -o ConnectTimeout=8 trash 'set -euo pipefail;
work=$HOME/ztebook/w600d-cjktty-20261202; addon=$work/emmc-deploy;
mkdir "$addon"; cat > "$addon/0005g-bluetooth-handle-unsupported-local-pairing-options.patch";
mkdir -p "$addon/source/net";
cp -a "$work/linux-7.3.6/net/bluetooth" "$addon/source/net/";
git -C "$addon/source" apply --check "$addon/0005g-bluetooth-handle-unsupported-local-pairing-options.patch";
git -C "$addon/source" apply "$addon/0005g-bluetooth-handle-unsupported-local-pairing-options.patch";
make -C "$work/linux-7.3.6" O="$work/build" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
  "CC=ccache aarch64-linux-gnu-gcc" M="$addon/source/net/bluetooth" -j12 modules 2>&1 | tee "$addon/build-bluetooth.log";
aarch64-linux-gnu-strip --strip-debug -o "$addon/bluetooth.ko" "$addon/source/net/bluetooth/bluetooth.ko";
cd "$addon"; vm=$(modinfo -F vermagic bluetooth.ko); test "${vm%% *}" = 7.3.6-w600d-cjktty;
sha256sum bluetooth.ko > SHA256SUMS' \
  < build/linux-7.3.6/patches/0005g-bluetooth-handle-unsupported-local-pairing-options.patch
```

## 2. Stage and verify the files

Relay through the Mac using the existing SSH keys; no local artifact copies.

```bash
ssh -o BatchMode=yes -o ConnectTimeout=8 trash "cd '$work/artifacts' && tar -cf - Image SHA256SUMS config-7.3.6-w600d-cjktty System.map-7.3.6-w600d-cjktty kernelrelease modules-7.3.6-w600d-cjktty.tar.gz rk3568-zte-w600d-mainline-v6-wifi-bt.dtb" |
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$host" 'set -eu; umask 077; stage=$HOME/w600d-cjktty-deploy-20261202; mkdir "$stage"; cd "$stage"; tar -xf -; sha256sum -c SHA256SUMS'
ssh -o BatchMode=yes -o ConnectTimeout=8 trash "cd '$work/emmc-deploy' && tar -cf - bluetooth.ko SHA256SUMS" |
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$host" 'set -eu; cd "$HOME/w600d-cjktty-deploy-20261202"; mkdir bluetooth; cd bluetooth; tar -xf -; sha256sum -c SHA256SUMS'
```

## 3. Install the release and add the default boot entry

Check disk IDs and stock hashes. The guarded udev rule and boot-only unit
mask prevent Ubuntu from replacing the CJK font; the stock entries still
use Ubuntu's usual console configuration. No GPT or bootloader writes.

```bash
ssh -o BatchMode=yes -o ConnectTimeout=8 "$host" 'sudo -n bash -s -- "$HOME/w600d-cjktty-deploy-20261202"' <<'BASH'
set -euo pipefail
stage=$1
release=7.3.6-w600d-cjktty
old=7.3.6-w600d-usb-wifi
boot=/media/boot
conf=$boot/extlinux/extlinux.conf
rule=90-console-setup.rules
vend=$boot/w600d-emmc
new=$boot/w600d-cjktty
dtb=rk3568-w600d-emmc.dtb
firm=/lib/firmware/updates
cd "$stage"
sha256sum -c SHA256SUMS
(cd bluetooth && sha256sum -c SHA256SUMS)
test "$(cat kernelrelease)" = "$release"
test "$(uname -r)" = "$old"
test "$(findmnt -n -o SOURCE --mountpoint /)" = /dev/mmcblk0p20
test "$(findmnt -n -o SOURCE --mountpoint "$boot")" = /dev/mmcblk0p13
test "$(lsblk -no PARTUUID /dev/mmcblk0p13)" = 7c6c0000-0000-4d3d-8000-15b700004c82
test "$(lsblk -no PARTUUID /dev/mmcblk0p20)" = b4190000-0000-4e19-8000-09960000123b
test "$(fdtget -t s "$vend/$dtb" /mmc@fe310000 status)" = okay
for path in "$new" "/lib/modules/$release" "$firm/$release" "/etc/udev/rules.d/$rule"; do
  test ! -e "$path"
done
printf '%s\n' \
  "a31498eaaee406236adcc8cebb2188335e151994818f4fb37aaf4f04b2d57c8b  $conf" \
  "f3eb7e6fb5a07af13c6f33ac38925a5060ff2031dfbd78aa9b5b53f1d6f946e8  $vend/Image" \
  "384052f3a340cfb37f9f3b51e9fa3cdfd571ff983054c74d043f2bdbf578d8e9  $vend/$dtb" | sha256sum -c -
args=$(sed -n 's/^[[:space:]]*APPEND[[:space:]]\+//p' "$conf" | sed -n '1p')
test "$args" = "$(cat /proc/cmdline)"
backup=$(mktemp -d /root/w600d-debug-backups/cjktty-deploy-20261202.XXXXXX)
cp -a "$conf" "$backup/extlinux-original.conf"
sha256sum "$vend/Image" "$vend/$dtb" > "$backup/stock-SHA256SUMS"
{
  printf '%s\n\n' 'ACTION=="add", SUBSYSTEM=="vtconsole|vc", PROGRAM=="/usr/bin/grep -qw w600d_cjktty=1 /proc/cmdline", GOTO="w600d_cjktty_console_setup_end"'
  cat "/usr/lib/udev/rules.d/$rule"
  printf '\n%s\n' 'LABEL="w600d_cjktty_console_setup_end"'
} > "$backup/$rule"
udevadm verify "$backup/$rule"
modstage=$(mktemp -d /lib/modules/.w600d-cjktty.XXXXXX)
tar --numeric-owner -xzf "modules-$release.tar.gz" -C "$modstage"
install -m 0644 bluetooth/bluetooth.ko "$modstage/lib/modules/$release/kernel/net/bluetooth/bluetooth.ko"
mv -T "$modstage/lib/modules/$release" "/lib/modules/$release"
rmdir "$modstage/lib/modules" "$modstage/lib" "$modstage"
depmod -a "$release"
for mod in bluetooth mt7663s btmtksdio cdc_ether; do
  vm=$(modinfo -k "$release" -F vermagic "$mod")
  test "${vm%% *}" = "$release"
  printf '%s: %s\n' "$mod" "$vm"
done
install -d -m 0755 "$firm/$release/mediatek"
for fw in mt7663pr2h.bin mt7663_n9_v3.bin; do
  install -m 0644 "$firm/$old/mediatek/$fw" "$firm/$release/mediatek/$fw"
  cmp "$firm/$old/mediatek/$fw" "$firm/$release/mediatek/$fw"
done
install -m 0644 "$backup/$rule" "/etc/udev/rules.d/$rule"
sed -e 's/^DEFAULT ubuntu-emmc$/DEFAULT ubuntu-cjktty/' -e 's/^TIMEOUT 20$/TIMEOUT 50/' \
  "$backup/extlinux-original.conf" > "$backup/extlinux-cjktty.conf"
printf '\nLABEL ubuntu-cjktty\n    MENU LABEL Ubuntu - W600D eMMC (CJK console)\n    LINUX /w600d-cjktty/Image\n    FDT /w600d-emmc/%s\n    APPEND %s fbcon=font:CJK32x32 w600d_cjktty=1 systemd.mask=console-setup.service\n' "$dtb" "$args" >> "$backup/extlinux-cjktty.conf"
mount -o remount,rw "$boot"
trap 'mount -o remount,ro "$boot"' EXIT
install -d -m 0755 "$new"
install -m 0644 Image "$new/Image"
install -m 0644 "$backup/extlinux-original.conf" "$new/extlinux-original.conf"
awk '$2=="Image"' SHA256SUMS | (cd "$new" && sha256sum -c -)
install -m 0644 "$backup/extlinux-cjktty.conf" "$conf.cjktty-new"
mv -T "$conf.cjktty-new" "$conf"
sync
mount -o remount,ro "$boot"
trap - EXIT
cmp "$conf" "$backup/extlinux-cjktty.conf"
sha256sum -c "$backup/stock-SHA256SUMS"
grep -E '^(DEFAULT|TIMEOUT|LABEL| *LINUX| *FDT)' "$conf"
findmnt -n -o TARGET,SOURCE,OPTIONS --mountpoint "$boot"
printf 'Rollback backup: %s\n' "$backup"
BASH
```

## 4. Reboot with the documented DRM shutdown workaround

This immediately restarts after sync and confirmation that the two block
mounts are read-only. Save active work first. Do not use it if the checks fail.

```bash
ssh -o BatchMode=yes -o ConnectTimeout=8 "$host" 'sudo -n bash -s' <<'BASH'
set -euo pipefail
boot=/media/boot
grep -qx 'DEFAULT ubuntu-cjktty' "$boot/extlinux/extlinux.conf"
test "$(findmnt -n -o OPTIONS --mountpoint "$boot" | cut -d, -f1)" = ro
systemd-run --unit=w600d-cjktty-reboot --on-active=5s /bin/bash -s -c '
set -euo pipefail
sync
printf s > /proc/sysrq-trigger
printf u > /proc/sysrq-trigger
for ((i=0; i<30; i++)); do
  mounts=$(findmnt -rn -o SOURCE,OPTIONS)
  if awk '\''$1 ~ /^\/dev\// { n++; if ($2 ~ /(^|,)rw(,|$)/) bad=1 } END { exit !(n>=2 && !bad) }'\'' <<< "$mounts"; then
    printf b > /proc/sysrq-trigger
    exit 0
  fi
  sleep 1
done
printf "%s\n" "Not rebooting: a block-backed mount is still writable" >&2
exit 1
'
BASH
```

Rollback: choose `ubuntu-emmc` or `console-emmc` in the boot menu. The
original configuration is saved as `/media/boot/w600d-cjktty/extlinux-original.conf`
and in `/root/w600d-debug-backups/cjktty-deploy-20261202.BwPE8B/`.

## 5. Verify boot, font and UTF-8

The first boot reached SSH but a same-line `IMPORT{cmdline}` / `ENV` test
did not skip Ubuntu's cached font. The recipe above uses the corrected
`PROGRAM` guard. `udevadm test` showed it matching both vtconsole devices
and skipping `cached_setup_font.sh` before the second reboot.

```bash
ssh -o BatchMode=yes -o ConnectTimeout=8 "$host" 'set -eu;
test "$(uname -r)" = 7.3.6-w600d-cjktty;
grep -F "fbcon=font:CJK32x32" /proc/cmdline;
findmnt -n -o TARGET,SOURCE,OPTIONS --mountpoint /;
findmnt -n -o TARGET,SOURCE,OPTIONS --mountpoint /media/boot;
test "$(sudo -n stty -F /dev/tty1 size)" = "33 120";
test ! -e /run/console-setup/font-loaded;
localectl status;
test "$(locale charmap)" = UTF-8;
sudo -n kbd_mode -C /dev/tty1;
systemctl is-system-running;
sudo -n journalctl -k -b --no-pager | grep -E "120x33|N9 Firmware Version|combo HCI initialization"'
```

The laptop already had `LANG=en_US.UTF-8` in `/etc/default/locale` and
`/etc/locale.conf`; no locale install or change was needed.
