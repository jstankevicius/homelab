# homelab

An Alpine Linux server for running Docker Compose stacks, built as a single
x86-64 EFI image (a UKI) that systemd-boot starts from a USB stick. The whole
system runs from RAM: every boot starts from the image, and anything that
should survive a reboot lives either in this repo or on the data disk.

## Layout

- `packages`: the Alpine packages installed in the image, from Alpine 3.22
  (`ALPINE_BRANCH` in `build.sh`; bump it together with the `alpine:3.22`
  build containers in `alpine`).
- `setup.sh`: runs inside the image's root filesystem at build time (enables
  services and so on).
- `root/`: copied over the image's filesystem, so `root/etc/hostname` becomes
  `/etc/hostname`.
- `secrets/` (gitignored): same layout as `root/`, copied on top of it at
  build time. Use it for private keys, passwords and `.env` files.
- `root/etc/compose/<name>/`: one folder per Compose stack.

## USB stick

Any genuine stick of 4 GB or more. The server must boot it in UEFI mode, with
Secure Boot off (systemd-boot and the images aren't signed). `flash` wipes the
whole stick and creates a 4 GiB boot partition, which holds the three images
`install-image` keeps (running, fallback and trial). Once booted, the system
runs from RAM and rarely writes to the stick, so speed and endurance hardly
matter. Keep a second flashed stick as a spare.

## Updating the server

Commit and push your changes, then on the server:

```
update            # pull, build, and install the new image for a trial boot
update --reboot   # ... and reboot into it
```

The build runs natively there, in `/data/homelab`. The first `update` clones
the repo and creates `/data/homelab/secrets` from the secrets in the running
image. After that, that folder is where secrets live: edit, add or rotate them
there.

`update` refuses to run while there are changes the reboot would lose:
tracked files that aren't pushed, and other changed or new files under
`/etc` (`sysconf unsaved` lists both). Push them, or list files that are
expected to change in `/etc/sysconf/ignore`. `--force` skips the check.

Every Saturday at 03:00, cron runs `update --reboot`, to pick up Alpine
security fixes. Its output goes to `/data/update.log`. If there are unsaved
changes, the weekly update is skipped until they're dealt with.

## Falling back to the previous image

New images are installed as trials (`EFI/Linux/alpine.YYYYMMDDNN+3.efi` on the
USB stick). systemd-boot boots the newest image that still has tries left,
using one up each time, and otherwise the newest image marked good.

During a trial boot, `boot-health` checks for up to 10 minutes that:

- the gateway answers a ping,
- sshd is listening on port 22,
- Tailscale is connected (only once it's been set up on this USB stick, and
  only while `1.1.1.1` answers, so an internet outage isn't blamed on the
  image).

If all pass, the image is marked good. If something still fails after 10
minutes, the image is marked bad and the server reboots into the previous
one. With no internet the trial just keeps waiting: it's neither marked good
nor rolled back. Images already marked good never reboot because of a check.

A boot that never gets as far as `boot-health` is covered too: a kernel panic
reboots after 10 seconds (`panic=10`), and if the board has a hardware
watchdog (`/dev/watchdog`), a hung kernel reboots after 60 seconds. Each of
those uses up a try. Without a hardware watchdog, a hang needs a power cycle,
after which the next try (or the previous image) boots.

```
boot-health status      # how the last trial went, the checks right now, and saved logs
boot-health mark-good   # keep the running trial image without waiting
```

Trial boots keep a snapshot of the system on the USB stick, refreshed every
minute: service status, network, `dmesg` and `/var/log/messages`. When a trial
fails, or dies before finishing (a hang, panic or power cut), the snapshot
is kept as `/media/usb/persist/boot-health/failed-*.log` or `unfinished-*.log`
(the newest 10). A kernel panic's own message isn't in it, only what led up to
it.

The USB stick keeps the running image, the newest other good image and the
new trial; `install-image` removes the rest when installing.

## Building on a Mac

```
./alpine build [--fixup]   # build images/alpine.YYYYMMDDNN.efi (needs Docker)
./alpine format            # QEMU disks: a USB stick with the latest image, a data disk
./alpine qemu              # boot the QEMU USB stick (SSH on localhost:2222)
./alpine flash diskN       # write a USB stick with the latest image (marked good)
./alpine deploy HOST[:PORT] # install the latest image on HOST for a trial boot
```

The build runs in an x86-64 container. On an ARM Mac, Docker emulates it,
which makes it slow; `qemu` is emulated there too. To try the update and
fallback path in QEMU, build a second image and `./alpine deploy
localhost:2222`, then reboot the VM.

## Network

`eth0` has the static address `192.168.1.123/24` with gateway `192.168.1.1`
(see `root/etc/network/interfaces`). DNS goes to `192.168.1.1` with
`1.1.1.1` as a fallback; that's set in `setup.sh`, since the build replaces
any `resolv.conf` in `root/`.

In QEMU the virtual network is also `192.168.1.0/24`, so the same image boots
unchanged there.

## Tailscale

`tailscaled` starts at boot and keeps its state on the USB stick
(`/media/usb/persist/tailscaled.state`), so the server stays the same
Tailscale device across reboots and image updates.

To join the tailnet automatically, put an auth key in
`secrets/etc/tailscale/authkey`. At boot, the `tailscale-login` service uses
it only if Tailscale isn't logged in yet, so normally just on the very first
boot. Extra flags for that first `tailscale up` (like `--ssh`) go in
`root/etc/conf.d/tailscale-login`. Without a key, run `tailscale up` once by
hand.

A reusable key keeps working if the saved state is lost (a new USB stick, for
example). A key with a tag also turns off node key expiry, so the server won't
need logging in again every few months. Auth keys themselves expire after at
most 90 days, but once the server has joined it no longer needs its key.

Tailscale's MagicDNS replaces `/etc/resolv.conf` while it's connected. Use
`tailscale up --accept-dns=false` to keep the DNS servers above.

### Publishing services on the tailnet

`/etc/tailscale/serve` lists what `tailscale serve` publishes, one entry per
line. At boot the `tailscale-serve` service replaces Tailscale's serve
settings with exactly that list, so the file is the whole config. It needs
HTTPS certificates turned on for the tailnet (admin console, DNS page). If
Tailscale isn't connected within a minute of boot, nothing is published until
`rc-service tailscale-serve restart`.

## Data disk

Docker keeps its images, containers and volumes in `/data/docker`, on an ext4
filesystem labelled `data`. Format one with `mkfs.ext4 -L data /dev/sdX`. If
that disk isn't mounted, Docker refuses to start rather than filling up RAM.

## Compose stacks

At boot the `compose` service runs `docker compose up -d` for each folder in
`/etc/compose`, using the folder name as the project name. Put persistent
data in named volumes or under `/data`, never in relative bind mounts:
`/etc/compose` is in RAM and is reset on every boot. Restart the stacks with
`rc-service compose restart`.

### Dozzle

The `dozzle` stack is a web UI for the logs, resource use and health of
every container, at `https://alpine.<tailnet>.ts.net/`. It only listens on
localhost; Tailscale publishes it, so it's only reachable from your tailnet,
and it has no login of its own. It talks to Docker through a proxy that
allows only read-only API calls, so it can't start, stop or change anything.
Everyone on the tailnet who can reach the server can read all container logs
and container settings, including environment variables, which often hold
secrets.

Secrets for a stack go in `secrets/etc/compose/<name>/` (for example an `.env`
file next to the `compose.yaml` that's in `root/`).

## Secrets

Everything under `secrets/` ends up in the image readable by root only. The
image itself is not encrypted, so anyone with the USB stick can read them.

You'll probably want:

- `secrets/root/.ssh/id_ed25519`: a GitHub deploy key with write access to
  this repo, used by `sysconf push`.
- `secrets/etc/ssh/ssh_host_ed25519_key` (and `.pub`): a fixed SSH host key.
  Without one, the server gets a new host key on every boot.

Your own public key for logging in isn't secret, so it goes in
`root/root/.ssh/authorized_keys`. Until it's there, the only way in is root
on the console, which has no password.

A file can be in `root/` or in `secrets/`, but not both: the build stops if it
finds one in both.

## Saving changes made on the server

Edits on the running server are lost at the next reboot unless they get back
into this repo. `sysconf` does that:

```
sysconf status            # what changed since the image was built
sysconf diff [PATH...]    # show changes to tracked files
sysconf add PATH...       # track a new file or folder (e.g. a new stack)
sysconf push -m MESSAGE   # commit tracked changes to the repo and push
```

Files from `root/` are tracked automatically. `status` also lists other
changed or new files under `/etc`, which you can bring in with `add`. Files
from `secrets/` are never tracked. `/etc/sysconf/ignore` lists generated files
that `status` skips.

`push` clones the branch the image was built from (set at build time from
`git remote get-url origin` and the current branch; override with
`SYSCONF_REMOTE` and `SYSCONF_BRANCH`), merges your changes into its latest
commit, and pushes. If the same lines were also changed in the repo, nothing
is pushed and `sysconf` leaves the clone in `/tmp` for you to fix by hand.

Pull afterwards and rebuild so the next image includes the changes.
