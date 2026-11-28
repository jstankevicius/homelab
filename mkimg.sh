#!/bin/sh
# mkimg.sh IMAGE OUT: write a bootable USB stick image to OUT, with systemd-boot
# and IMAGE as the only (good) boot entry.
set -e

apk add --no-cache sfdisk mtools systemd-boot

# A 4 GiB GPT disk with one EFI system partition, from 1 MiB to 1 MiB before
# the end (the backup GPT lives there). Room for the three images
# install-image keeps: running, fallback and trial.
# https://unix.stackexchange.com/a/527217/323803
DISK_MIB=4096
SECTORS=$(( (DISK_MIB - 2) * 2048 ))
rm -f "$2"
truncate -s $(( DISK_MIB * 1024 * 1024 )) "$2"
printf "label: gpt\nstart=2048, size=%s, type=uefi\n" "$SECTORS" | sfdisk "$2"
FS="$2"@@$((1024*1024))
# -T: the filesystem fills the partition (the geometry is only a hint).
mformat -i "$FS" -F -T "$SECTORS" -h 64 -s 32 -v alpine
# Volume ID B61B-19E7, which /etc/fstab mounts as /media/usb.
printf '\xE7\x19\x1B\xB6' | dd of="$2" bs=1 count=4 seek=$(( (1024*1024) + 67 )) conv=notrunc
mmd -i "$FS" ::EFI ::EFI/BOOT ::EFI/Linux ::loader
mcopy -i "$FS" /usr/lib/systemd/boot/efi/systemd-bootx64.efi ::EFI/BOOT/BOOTX64.EFI
mcopy -i "$FS" /mnt/root/usr/local/share/boot/loader.conf ::loader/loader.conf
mcopy -i "$FS" "$1" ::EFI/Linux/"$(basename "$1")"
