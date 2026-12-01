#!/usr/bin/env bash
# Repack the existing r2 public USB image with the fixed Bluetooth module and
# firmware installer. No mounts, target disk, Android images, or factory blobs.
set -euo pipefail
test "$#" -eq 3 || { echo "Usage: $0 R2_RAW_IMG PATCHED_BLUETOOTH_KO NEW_OUTPUT_DIR" >&2; exit 2; }
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
base=$(realpath -- "$1")
module=$(realpath -- "$2")
out=$3
tag=preview-20261201-radio
name=w600d-ubuntu-xfce-7.3.6-usb-$tag.img
release=7.3.6-w600d-usb-wifi
bt=/usr/lib/modules/$release/kernel/net/bluetooth/bluetooth.ko
installer=/usr/local/sbin/w600d-install-radio-firmware
old_n9=d8b8488f37f65e41ded9a911950afb000d236b36e5aa94ad9650ad0c3a86fd45
old_rom=534f2152f9b0f48dfcec9c1727b0bab9a3727a655d76d5ec818cc39a55602336
base_sha=$(sha256sum < "$base")
[[ ${base_sha%% *} = 92c319931b6c2d483f2427ca807a68f58c266c53a5efc17500eea14f4c6d1d47 ]]
[[ $(stat -c %s "$base") -eq $((4096 * 1024**2)) ]]
[[ $(modinfo -F vermagic "$module") = "$release "* ]]
grep -aFq 'Read Local Simple Pairing Options advertised but unsupported' "$module"
mkdir -- "$out"
out=$(realpath -- "$out")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
root=$work/root.ext4

cp --sparse=always --reflink=auto -- "$base" "$out/$name"
dd if="$base" of="$root" bs=1M skip=513 count=3583 conv=sparse status=none
install -m 0644 -- "$module" "$work/bluetooth.ko"
install -m 0755 -- "$here/w600d-install-radio-firmware" "$work/installer"
debugfs -w -f - "$root" <<EOF
rm $bt
write "$work/bluetooth.ko" $bt
write "$work/installer" $installer
EOF

debugfs -f - "$root" <<EOF
dump $bt "$work/readback.ko"
dump $installer "$work/readback-installer"
dump /usr/lib/firmware/mediatek/mt7663_n9_v3.bin "$work/default-n9.bin"
dump /usr/lib/firmware/mediatek/mt7663pr2h.bin "$work/default-rom.bin"
EOF
cmp -- "$module" "$work/readback.ko"
cmp -- "$here/w600d-install-radio-firmware" "$work/readback-installer"
debugfs -R "stat $installer" "$root" | grep -Eq 'Type: regular +Mode:  +0755'
(cd "$work"; printf '%s  default-n9.bin\n%s  default-rom.bin\n' "$old_n9" "$old_rom" | sha256sum -c)
e2fsck -fn "$root"

# Do not use conv=sparse here: zero blocks must replace any stale base data.
dd if="$root" of="$out/$name" bs=1M seek=513 conv=notrunc status=none
cmp -n "$((513 * 1024**2))" -- "$base" "$out/$name"
sfdisk --verify "$out/$name"
cd "$out"
sfdisk --json "$name" > usb-partitions.json
sha256sum "$name" > IMAGE-SHA256SUMS
zstd -T4 -3 --keep "$name"
if command -v pigz >/dev/null; then
    pigz -p 4 -n -c "$name" > "$name.gz"
else
    gzip -n -c "$name" > "$name.gz"
fi
zstd -t "$name.zst"
gzip -t "$name.gz"
sha256sum "$name.zst" > SHA256SUMS
sha256sum "$name.gz" > GZIP-SHA256SUMS
printf 'USB image and release checksums: %s\n' "$out"
