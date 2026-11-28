#!/bin/sh
set -e

# DNS for the static address in /etc/network/interfaces. This can't live in
# root/: alpine-make-rootfs replaces resolv.conf during the build. musl asks
# all nameservers at once, so the fallback costs nothing when the router works.
cat > /etc/resolv.conf <<EOF
nameserver 192.168.1.1
nameserver 1.1.1.1
EOF

rc-update add sysfs sysinit
rc-update add devfs sysinit
rc-update add dmesg sysinit
rc-update add udev sysinit
rc-update add udev-trigger sysinit
rc-update add udev-settle sysinit
rc-update add cgroups sysinit

rc-update add udev-postmount default

rc-update add hwclock boot
rc-update add modules boot
rc-update add sysctl boot
rc-update add hostname boot
rc-update add bootmisc boot
rc-update add syslog boot
rc-update add klogd boot
rc-update add networking boot
rc-update add seedrng boot
rc-update add hwwatchdog boot
rc-update add boot-health boot

rc-update add mount-ro shutdown
rc-update add killprocs shutdown

rc-update add acpid default
rc-update add crond default
rc-update add local default
rc-update add openntpd default
rc-update add sshd default
rc-update add tailscale default
rc-update add tailscale-login default
rc-update add docker default
rc-update add compose default
rc-update add tailscale-serve default
