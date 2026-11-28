#!/bin/sh
set -e

__() { printf "\n\033[1;32m* %s [%s]\033[0m\n" "$1" "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"; }

ROOTFS_DEST=$(mktemp -d)

__ "Fetching alpine-make-rootfs"

wget https://raw.githubusercontent.com/alpinelinux/alpine-make-rootfs/v0.7.0/alpine-make-rootfs \
    && echo '91ceb95b020260832417b01e45ce02c3a250c4527835d1bdf486bf44f80287dc  alpine-make-rootfs' \
    | sha256sum -c || exit 1 && chmod +x alpine-make-rootfs

__ "Merging secrets into the rootfs skeleton"

# root/ is the committed skeleton; secrets/ (gitignored) has the same layout
# and is copied on top. Secret files are made readable by root only.
SKEL=$(mktemp -d)
cp -a /mnt/root/. "$SKEL"
mkdir -p "$ROOTFS_DEST/usr/share/sysconf"
SECRETS_LIST="$ROOTFS_DEST/usr/share/sysconf/secrets"
: > "$SECRETS_LIST"
if [ -d /mnt/secrets ]; then
    (cd /mnt/secrets && find . -type f | sed 's|^\.||' | sort) > "$SECRETS_LIST"
    while read -r p; do
        if [ -e "/mnt/root$p" ]; then
            echo "$p is both in root/ and in secrets/" >&2
            exit 1
        fi
        echo "  $p"
    done < "$SECRETS_LIST"
    cp -a /mnt/secrets/. "$SKEL"
    while read -r p; do chmod go-rwx "$SKEL$p"; done < "$SECRETS_LIST"
else
    echo "  (no secrets/ folder)"
fi

__ "Building rootfs"

mkdir -p "$ROOTFS_DEST/etc"
basename "$1" > "$ROOTFS_DEST/etc/image-release"

# Where sysconf pushes live changes to, and its baseline: the committed
# skeleton, without secrets.
printf "REMOTE='%s'\nBRANCH='%s'\n" "${SYSCONF_REMOTE:-}" "${SYSCONF_BRANCH:-main}" \
    > "$ROOTFS_DEST/etc/sysconf.conf"
cp -a /mnt/root "$ROOTFS_DEST/usr/share/sysconf/base"

# Stop mkinitfs from running during apk install.
mkdir -p "$ROOTFS_DEST/etc/mkinitfs"
echo "disable_trigger=yes" > "$ROOTFS_DEST/etc/mkinitfs/mkinitfs.conf"

# A stable release, matching the alpine:3.22 build container. Bump both together.
export ALPINE_BRANCH=v3.22
export SCRIPT_CHROOT=yes
export FS_SKEL_DIR="$SKEL"
export FS_SKEL_CHOWN=root:root
PACKAGES="$(grep -v -e '^#' -e '^$' /mnt/packages)"
export PACKAGES
./alpine-make-rootfs "$ROOTFS_DEST" /mnt/setup.sh

# Checksums of /etc as built, so sysconf can spot later changes.
(cd "$ROOTFS_DEST" && find etc -type f -exec sha256sum {} + | sort -k2) \
    > "$ROOTFS_DEST/usr/share/sysconf/manifest"

__ "Building initramfs"

cd "$ROOTFS_DEST"
find . -path "./boot" -prune -o -print | cpio -o -H newc | gzip > "$ROOTFS_DEST/boot/initramfs-lts"

__ "Building UKI image"

apk add --no-cache systemd-efistub ukify

# The default rdinit is /init, while the default init is /sbin/init.
# net.ifnames=0 keeps the interface named eth0, as root/etc/network/interfaces
# expects. The last console gets OpenRC's output: the screen, on real hardware.
# panic=10 reboots after a kernel panic, which counts as a failed boot.
CMDLINE="rdinit=/sbin/init net.ifnames=0 panic=10 console=ttyS0 console=tty1"

# systemd-boot orders images by IMAGE_ID, then IMAGE_VERSION (newest first).
name=$(basename "$1" .efi)
OS_RELEASE=$(mktemp)
cat > "$OS_RELEASE" <<EOF
NAME="Alpine server"
ID=alpine-server
IMAGE_ID=alpine-server
IMAGE_VERSION=${name#alpine.}
PRETTY_NAME="Alpine server ${name#alpine.}"
EOF

mkdir -p "$(dirname "$1")"

ukify build --output "$1" --cmdline "$CMDLINE" \
    --uname "$(ls "$ROOTFS_DEST/lib/modules")" \
    --linux "$ROOTFS_DEST/boot/vmlinuz-lts" \
    --initrd "$ROOTFS_DEST/boot/amd-ucode.img" \
    --initrd "$ROOTFS_DEST/boot/intel-ucode.img" \
    --initrd "$ROOTFS_DEST/boot/initramfs-lts" \
    --os-release "@$OS_RELEASE"

__ "Created image!"

ls -lh "$1"
