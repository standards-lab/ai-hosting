# The strix-halo runbook

How a Strix Halo host, headless Ubuntu Server 26.04 on an AMD Strix Halo whose GPU is gfx1151, comes
to serve its rows: the suite's install, the root steps, and each row's commands. The two Framework
desktops are the class's hosts: `framework-1` serves `audio` alone, and `framework-2` serves
`embedding` alone. Each keeps its model store on its second NVMe
([The model store](#the-model-store)), and each reboots unattended ([Reboots](#reboots)). Each row's
settings live in the class's [profile](profile.toml), whose keys [the schema](../README.md) defines;
this runbook names them and restates no value.

The architect runs the root steps, the commands with `sudo`. The rest run as the account that
serves the rows, which the suite runs as; no `hosting` command needs `sudo`.

## Install the suite

Clone ai-hosting into the serving account's home as `~/ai-hosting`. In the clone, with mise's
tools on PATH (`mise activate`), install the pinned tools, then link the suite's one command,
`~/.local/bin/hosting`, into the clone:

```sh
git clone https://github.com/standards-lab/ai-hosting.git ~/ai-hosting
cd ~/ai-hosting
mise trust
mise install
mise run install
hosting
```

`hosting` with no arguments lists every command. `mise run uninstall` removes the link.

Over non-interactive ssh, run the suite from the clone, where mise puts its tools on PATH:
`ssh <host> 'cd ~/ai-hosting && hosting engine status'`. On a host whose non-interactive shell
doesn't activate mise or put `~/.local/bin` on PATH, run it through mise instead:
`ssh <host> 'cd ~/ai-hosting && mise exec -- bin/hosting engine status'`.

A row whose model is gated needs a Hugging Face token on the host, which hf keeps in
`~/.cache/huggingface`; the suite downloads every other model without one:

```sh
mise exec -- hf auth login
```

## Root steps

Run them once on each host, in order, from the clone, after
[Install the suite](#install-the-suite) and before its first `hosting engine install`.
`hosting engine install` and `update` refuse a host that lacks the nonlocal bind, pointing here.
The steps that need a reboot share the one that ends [the GTT limit](#the-gtt-limit).

### The BIOS

Set these at the console before the system is installed:

- **The GPU's dedicated frame buffer (UMA): 0.5 GB.** Auto gave the same 512 MiB on both hosts'
  current firmware, but a firmware update may change what Auto gives. The frame buffer, in bytes,
  prints `536870912`:

  ```sh
  cat /sys/class/drm/card*/device/mem_info_vram_total
  ```

- **Power on after power loss: on**, so the host returns by itself after an outage.

### The system disk

Install Ubuntu Server on the disk that isn't the model store, with no encryption, so a reboot waits
for nobody. The two NVMe drives may be the same model and size, and the kernel may number them
differently after a reboot, so tell them apart by serial number:

```sh
lsblk -o NAME,SERIAL,SIZE,TYPE,FSTYPE,MOUNTPOINTS
```

### The kernel and the power profile

Ubuntu's OEM kernel, 7.3, and the `performance` power profile, which `power-profiles-daemon` sets
and keeps across reboots. The audio row ran about 8% slower on Ubuntu 26.04's standard 7.0 kernel,
and about 6% slower on the `balanced` profile
([audio-ubuntu](../../docs/findings/audio.md#audio-ubuntu)):

```sh
sudo apt install -y linux-oem-26.04b power-profiles-daemon
sudo systemctl enable --now power-profiles-daemon
sudo powerprofilesctl set performance
```

The standard kernel stays installed, as a fallback in the boot menu. After the reboot, the first
command prints a release that starts with `7.3`, and the second prints `performance`:

```sh
uname -r
cat /sys/firmware/acpi/platform_profile
```

### amdgpu_top

`hosting engine memory` reads the GPU's memory through `amdgpu_top`, which Ubuntu doesn't package.
Install its latest release's package, the one without the GUI:

```sh
url=$(curl -fsSL https://api.github.com/repos/Umio-Yasuno/amdgpu_top/releases/latest |
  mise exec -- jq -r '.assets[].browser_download_url | select(test("without_gui.*_amd64[.]deb$"))')
curl -fL -o /tmp/amdgpu_top.deb "$url"
sudo apt install -y /tmp/amdgpu_top.deb
rm /tmp/amdgpu_top.deb
```

`apt` doesn't update it; run the step again for a newer release.

### Docker without sudo

Ubuntu's own Docker packages. The account joins the `docker` group, so the suite runs Docker without
`sudo`; the group takes effect at the next login:

```sh
sudo apt install -y docker.io docker-buildx
sudo usermod -aG docker "$(id -un)"
```

### The GPU's device files

A row's container runs as the account and takes no `--group-add`, so `/dev/kfd` and the render node
under `/dev/dri` must be open to every account. Ubuntu opens them to the `render` group alone; a
udev rule opens them to all:

```sh
sudo tee /etc/udev/rules.d/70-gpu-compute.rules >/dev/null <<'EOF'
KERNEL=="kfd", MODE="0666"
SUBSYSTEM=="drm", KERNEL=="renderD*", MODE="0666"
EOF
```

After the reboot, each line starts with `crw-rw-rw-`:

```sh
ls -l /dev/kfd /dev/dri/renderD*
```

### The nonlocal bind

Each row publishes its port on the host's tailnet address only. Docker starts its containers at
boot before Tailscale holds that address, so the kernel must let a socket bind an address the host
doesn't hold yet. Set it now and at every boot:

```sh
echo 'net.ipv4.ip_nonlocal_bind = 1' | sudo tee /etc/sysctl.d/90-nonlocal-bind.conf
sudo sysctl --system
sysctl net.ipv4.ip_nonlocal_bind
```

The last command prints `net.ipv4.ip_nonlocal_bind = 1`. A host that already sets it in another
file under `/etc/sysctl.d` needs no second one.

### The model store

Every row's container mounts the class's model store, the profile's `store`, as its Hugging Face
cache. The store is the host's second NVMe, the disk that doesn't hold the root, formatted as plain
ext4 and mounted at the store. It holds only public model weights, so it needs no encryption
(`architecture/principles/development-secrets.md`, "What is not a secret"). Off the root, it
survives a reinstall of the system.

Find the second disk: `lsblk` lists each NVMe as a `disk`, and the root's is the one with the
partition mounted at `/`. The other is the store's:

```sh
lsblk -o NAME,SERIAL,SIZE,TYPE,FSTYPE,UUID,MOUNTPOINTS
```

**A store kept from before a reinstall is not formatted.** Mount it by its filesystem's UUID, which
`lsblk` printed, and check that it lists its `models--` directories and that their owner is the
account's `id -u`:

```sh
uuid=<the store's UUID>
store=$(mise exec -- yq -p toml -oy '.store' classes/strix-halo/profile.toml)
sudo install -d "$store"
echo "UUID=$uuid $store ext4 defaults,noatime 0 2" | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount "$store"
ls -ln "$store"
```

A second disk that already holds an ext4 filesystem mounted elsewhere keeps it: skip to
[A second disk already formatted](#a-second-disk-already-formatted). Otherwise format it, which
erases it, naming it in `disk` (`/dev/` and the name `lsblk` printed); then mount it at the store
by UUID with `noatime`, at once and at every boot, and own the store as the account, since the
containers write it as that account, not as root:

```sh
disk=/dev/<second disk>
store=$(mise exec -- yq -p toml -oy '.store' classes/strix-halo/profile.toml)
sudo mkfs.ext4 "$disk"
echo "UUID=$(sudo blkid -s UUID -o value "$disk") $store ext4 defaults,noatime 0 2" |
  sudo tee -a /etc/fstab
sudo install -d "$store"
sudo systemctl daemon-reload
sudo mount "$store"
sudo install -d -o "$(id -un)" -g "$(id -gn)" "$store"
findmnt "$store"
```

`findmnt` prints the store with the disk as its source and `noatime` among its options.

The kernel may number the two NVMe drives differently after a reboot: on `framework-2` the store's
disk came up under the other `nvme` name. So the fstab line names the disk by UUID, and no step
names a device after the first `lsblk`.

#### A second disk already formatted

The disk's ext4 filesystem moves to the store: in its `/etc/fstab` line (`sudoedit /etc/fstab`),
change the mountpoint to the store and add `noatime` to the options, and name the disk by its
`UUID=` (`sudo blkid`) if the line names it otherwise. If the store on the root
already holds models, stop the rows first, copy the store onto the disk at its old mountpoint, and
clear the root's copy; then mount the disk at the store, own it, and start the rows again, with
`old` the mountpoint the fstab line named:

```sh
old=<old mountpoint>
store=$(mise exec -- yq -p toml -oy '.store' classes/strix-halo/profile.toml)
docker stop $(docker ps -q --filter label=ai-hosting.row)
sudo cp -a "$store"/. "$old"/
sudo find "$store" -mindepth 1 -delete
sudo umount "$old"
sudo install -d "$store"
sudo systemctl daemon-reload
sudo mount "$store"
sudo install -d -o "$(id -un)" -g "$(id -gn)" "$store"
docker start $(docker ps -aq --filter label=ai-hosting.row)
findmnt "$store"
```

On a host with no rows yet, the two `docker` commands and the copy have nothing to move; skip
them.

### The GTT limit

The GPU shares the host's RAM: the firmware carves out 512 MiB as its own ([the BIOS](#the-bios)),
and the GPU reaches the rest as GTT, system memory it maps on demand. The kernel's TTM limit caps
the GTT, and defaults to half of RAM. Set it to 112 GiB, 29,360,128 pages of 4 KiB, which leaves
about 11 GiB of the 123 GiB for the host. The boot images carry the option only once rebuilt, and
the reboot applies it with every step above:

```sh
echo 'options ttm pages_limit=29360128' | sudo tee /etc/modprobe.d/ttm.conf
sudo update-initramfs -u -k all
sudo reboot
```

amdgpu's own `gttsize` option is deprecated and unset. After the reboot, TTM's limit, in 4 KiB
pages, prints `29360128`, and the GTT the GPU reports, in bytes, prints `120259084288`:

```sh
cat /sys/module/ttm/parameters/pages_limit
cat /sys/class/drm/card*/device/mem_info_gtt_total
```

### The firewall

Ubuntu Server ships ufw inactive, and the rows need no rule: each publishes its port on the host's
tailnet address only.

## The rows

`hosting profile render <alias>` prints the `docker run` command a row runs, without running it.
`hosting engine install` pulls the row's model into the store, builds or pulls its image, starts
its container, and records the alias on the host; `hosting engine update` and `uninstall` with no
alias act on every recorded row. Each host serves one row
([placement](../../docs/policy.md#placement)); `engine install` refuses rows on one host whose
fractions sum over 1.

### audio

The row runs the profile's `image`, `ai-hosting/vllm-openai-rocm-audio`, which `engine install` and
`update` build on the host from
[`images/vllm-openai-rocm-audio`](../../images/vllm-openai-rocm-audio/Dockerfile)
([engines.md](../../context/engines.md), "The audio image").

```sh
hosting profile render audio
hosting engine install audio
hosting engine update audio
hosting engine metrics audio
hosting engine uninstall audio
```

### embedding

```sh
hosting profile render embedding
hosting engine install embedding
hosting engine update embedding
hosting engine metrics embedding
hosting engine uninstall embedding
```

The row serves the profile's `model`, which takes its input with a prefix the caller adds: each
query starts `query: ` and each passage `passage: `; the row adds neither. An input may run to the
row's `context` in tokens, counting the two special tokens the tokenizer adds; the row refuses a
longer one with a 400 and never truncates it
([findings](../../docs/findings/embedding.md#e5-probes)). A caller that counts runes sizes its
chunks from the [tokens per rune](../../docs/findings/embedding.md#e5-runes).

### Every row

Read-only:

```sh
hosting engine status
hosting engine models
hosting engine memory
hosting model list
hosting model prune
```

`hosting engine memory` reads `amdgpu_top -p` and the GTT. `hosting model prune --yes` deletes
what `hosting model prune` lists: the models no recorded row serves, and incomplete downloads.

Replacing a row's model is `hosting profile set <alias> model=<repository>`, then
`hosting model pull <repository>`, then `hosting engine update <alias>`, then a commit of the
profile ([host-classes.md](../../context/host-classes.md), "Replacing a model").

## Reboots

A Strix Halo host reboots unattended, with no monitor or keyboard, and can be rebooted remotely: its
root isn't encrypted, each row's container restarts by itself with `--restart unless-stopped`, and
the nonlocal bind lets it publish before Tailscale is up. A row is serving again once
`hosting engine status` shows it healthy.
