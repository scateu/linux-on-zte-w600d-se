# W600D SE MT7663S: factory firmware result and setup

## What fixed the connection

On December 1, 2026, the internal SDIO MT7663S joined an open 5 GHz guest
network (5825 MHz) and a WPA phone hotspot on 2.4 GHz (2437 MHz), with an IPv4
lease on each. Bluetooth initialized and was powered. Ethernet remained the
management path. The failing and working trials used the same DTB. The owner
also reported normal operation after the switch.

| In-place configuration | Result |
| --- | --- |
| W103D, upstream `linux-firmware` pair, 50 MHz SDR104 at 1.8 V | Repeated authentication timeouts on the guest/hotspot targets; Bluetooth initialized. |
| Same boot/DTB, factory pair, original Bluetooth stack | BT read the factory ROM patch and hit `Opcode 0x100c failed: -56`; Wi-Fi waited for the shared-eFuse handoff and probed out with `-110`. N9 was not read. Reverting the override and resetting the radio restored both functions. |
| Same boot/DTB, factory pair, patched Bluetooth stack | Both factory files were read; BT logged `combo HCI initialization result=0`; N9 reported `7663mp1827`, build `20230629193734`. Both bands associated and obtained IPv4. |

The HCI fix handles only Unknown HCI Command (`-EBADRQC`) for the optional Read
Local Simple Pairing Options query when the controller falsely advertises it.
It clears that capability and continues initialization, leaving other errors
and W103D's eFuse ordering intact. It lets the combo device start with the
factory firmware; it isn't an authentication fix by itself.

**Keep W103D, not stock `mt7663s`.** The USB recipe already uses the isolated
driver and compatibility fixes (`0005`, 7.3-adapted `0006`, `0011`–`0013`, and
the W600D guard). It adds
[`0005g`](../build/linux-7.3.6/patches/0005g-bluetooth-handle-unsupported-local-pairing-options.patch)
from the [hardware-tested CloudBook Air 7.3.5 reference](https://github.com/kuaner/cloudbook-air-mainline-linux/blob/6ed04edfae035f6d9b20766fb1706854e23401aa/docs/USB_TEST_KIT_7.3.md).
That project reproduces firmware hangs after reboot, P2P/ROC/scheduled-scan
failures, band-switch authentication timeouts, and Wi-Fi/BT eFuse races with
stock even at the same firmware. The patched module is still named `mt7663s`.

### Earlier tests and the DTS question

- An independent USB monitor saw successful authentication replies on air.
  With the original Linux firmware the W103D SDIO RX hook counted beacons but
  no matching auth replies at either 150 MHz SDR104 or a live downclock to
  25 MHz SDR104. That downclock retained 1.8 V signaling. A separate 50 MHz
  SDR104 DTB trial also failed with the old blobs.
- The old firmware sometimes joined a pinned 2.4 GHz AP and passed traffic.
  An explicit scan caused a local reason-4 disconnect about 137 ms after
  completion. Deferring scan completion until the existing restore worker
  ran didn't fix it: the disconnect still followed about 133 ms later. The
  scan-order, RX tracing, and join-rate experiments are not in the release.
- Swapping firmware with the DTS held constant fixes the observed association
  failure on the tested 50 MHz setup. It does **not** prove electrical-mode
  equivalence: the factory pair has not yet been tested on the release's
  original 25 MHz SD high-speed/3.3 V DTB. The release keeps that DTB unchanged
  and omits the SDR104 experiments. Cold boot, an explicit connected scan,
  and sustained traffic on both bands with the USB release remain to be
  verified on hardware.

## Provenance and checksums

The old N9 `3.1.1` build `20200604161656` is MediaTek's upstream
`mediatek/mt7663_n9_v3.bin`, from [`linux-firmware` revision
`16a7a3f83c2f83239b0395faac8da4acbbbb0ffe`](../reference/download-metadata/mt7663s-firmware.json),
not an Ubuntu package or an Android dump. Both installed files matched the
pinned build inputs. The USB image retains them and MediaTek's license as
the fallback.

The local factory backup lists `super` but doesn't contain its image or a
vendor dump. The test laptop's unmounted eMMC `super` still had the Android B
logical partition. We validated both metadata copies for the extent, read the
partition without mounting or changing it, and used read-only `debugfs` on a
temporary extent copy. The files from vendor build `eng.root.20240731.132237`
match the pair from Android A on a second factory W600D. The N9 build ID also
matches the CloudBook test; no byte comparison to that reference was made.

| File in Android `/vendor/etc/firmware` | Linux name under `mediatek/` | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `WIFI_RAM_CODE_MT7663.bin` | `mt7663_n9_v3.bin` | 448792 | `efc90bf73546475dad162d0952ebf452fd60123d9a22f54063d6d70b1bc41c27` |
| `mt7663_patch_e2_hdr.bin` | `mt7663pr2h.bin` | 278558 | `7922b5b836bc0570704eae9b365b8c84b2d9fe7f1ad6148a01071c9191dcdb54` |

The runtime test used a `/run` override and temporary `bluetooth.ko` built
against the test kernel. Only the wireless host `fe2c0000.mmc` was reset.
Installed firmware, modules, boot settings and Android stayed unchanged.
Nothing from the live root filesystem was copied into the public image.
The temporary override and Bluetooth module do not survive reboot.

## Provision your own USB installation

**The factory blobs are not in Git or in the GitHub release.** Use the pair
from your own W600D. With Android running and authorized ADB connected to the
right device, copy the two files to a private directory:

```sh
umask 077
mkdir -p w600d-private-firmware
adb pull /vendor/etc/firmware/WIFI_RAM_CODE_MT7663.bin w600d-private-firmware/
adb pull /vendor/etc/firmware/mt7663_patch_e2_hdr.bin w600d-private-firmware/
```

From a complete owner backup, extract the two `etc/firmware` files from the
same `vendor_a` or `vendor_b` logical filesystem, not `boot_a`/`boot_b`.
Don't mix versions or bypass hash validation. Follow the [USB install
guide](INSTALL.md) for writing the `preview-20261201-radio` image. Copy the
private directory to the USB Linux user's home, then run:

```sh
sudo w600d-install-radio-firmware "$HOME/w600d-private-firmware"
sudo poweroff
```

Power the laptop back on. The installer puts the renamed pair under
`/lib/firmware/updates/7.3.6-w600d-usb-wifi/mediatek/` without overwriting the
fallback pair or touching Android. Check the result on the next boot:

```sh
sudo journalctl -k -b | grep -E 'N9 Firmware Version|combo HCI initialization'
bluetoothctl show
iw dev wlan0 link
nmcli -g IP4.ADDRESS device show wlan0
```

Look for `20230629193734` and `combo HCI initialization result=0`. A warning
that opcode `0x100c` is unsupported is expected if initialization then
succeeds. To roll back, move just the two installed overrides out of the
release-specific `mediatek/` path and power-cycle again.

## Reproduce the USB release

`preview-20261201-radio` repacks `preview-20261126-r2`. The MBR and FAT boot
partition (Image, DTB, extlinux) remain byte-for-byte identical. Only
the matching `bluetooth.ko` and installer change in ext4. On a Linux build
host, set `SRC` and `BUILD` to the absolute r2 source and prepared output
paths and `R2_IMG` to the uncompressed r2 image. From `build/linux-7.3.6/`:

```sh
work=$(mktemp -d)
mkdir "$work/net"
cp -a "$SRC/net/bluetooth" "$work/net/"
patch_file="$PWD/patches/0005g-bluetooth-handle-unsupported-local-pairing-options.patch"
# Apply once, starting from the original r2 Bluetooth source.
(cd "$work" && git apply "$patch_file")
make -C "$SRC" O="$BUILD" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    M="$work/net/bluetooth" -j8 modules
aarch64-linux-gnu-strip --strip-debug "$work/net/bluetooth/bluetooth.ko"
bash scripts/repack-usb-radio-preview.sh "$R2_IMG" \
    "$work/net/bluetooth/bluetooth.ko" "artifacts/releases/preview-20261201-radio"
```

The repacker checks the r2 image hash, module release, read-back files,
ext4 integrity, boot-partition identity, and both compressed image formats.
It never accepts a factory blob or target disk. The regular source-build
recipe also applies the Bluetooth patch and installs the helper.
