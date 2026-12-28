# tl-wpa7510-v2

An OpenWrt image that turns the extender of a [TP-Link TL-WPA7510 v2](https://www.tp-link.com/support/download/tl-wpa7510-kit/)
powerline kit into a Wi-Fi access point bridged into the main router's network over the
powerline. The extender has a MediaTek MT7620A with 2.4 GHz Wi-Fi, an MT7610E for 5 GHz,
64 MB of memory and 8 MB of flash, and a Broadcom BCM60350 powerline chip with the
Ethernet socket behind it.

The build pins a [test revision](https://github.com/MarcoMartins86/openwrt/commit/0795eb0849005bb8f5ae0edbfe220d08b032632c)
of the [device port](https://github.com/openwrt/openwrt/pull/26820) on OpenWrt main.
It includes `bcmplcd`, which loads the powerline chip's firmware at every start and
keeps its settings, and `bcmplc`, which pairs it.
Two patches here let OpenWrt's image tool build images for this model.

The BCM60350 bridges the Ethernet socket and the powerline network to one link on
the SoC. The board uses `eth0` directly for LAN and leaves out the `swconfig` package.
The [MT7620 driver](https://github.com/openwrt/openwrt/commit/598dab8db5f8ff303077894c701af1a8192c50e1)
sets the internal switch to transparent mode. This device's `kernel.config` also
disables `SWCONFIG` and `AR8216_PHY`. Other MT7620 boards may need them to separate
their LAN and WAN ports.

What the extender does once flashed:

| Area | Setup | Configured in |
|---|---|---|
| Network | The Ethernet socket, the powerline and both Wi-Fi networks are one bridge in the main router's network, which hands out the addresses, so the devices on it show up there like any other. The extender itself is at `192.168.2.4/24`, with `192.168.2.1` as gateway and DNS. No DHCP or DNS server, no firewall, no IPv6 | `99-uci_config` |
| Wi-Fi | The same network on both radios, with WPA2: 2.4 GHz at 20 MHz and 5 GHz at 80 MHz, on the channels set in `.env` | `99-wifi_config` |
| Powerline | `bcmplcd` loads the chip at every start, from the chip's partitions on the flash, which hold the pairing made with the stock firmware. The pair button pairs anew, and `bcmplcd` keeps the new pairing | the fork's `bcmplcd` |
| Buttons and LEDs | As on TP-Link's firmware: pairing and leaving the powerline network, all LEDs off and on, Wi-Fi off and on, restart and factory reset, see [Good to know](#good-to-know) | the fork's `bcmplcd` and board files |
| Access | SSH with keys only, and a host key that comes with the image | `99-uci_config`, `build.sh` |
| Settings | Kept on the flash as usual, but `flash.sh` starts every flash from the image's settings, keeping only a powerline pairing | `flash.sh` |
| Updates | A new image can run from memory first, started by kexec from the running one over SSH, and go to the flash once it works: no serial port needed | `try.sh`, `flash.sh` |

The scripts are in [files/etc/uci-defaults](files/etc/uci-defaults). OpenWrt runs each of them
on the first boot after a flash. The names and addresses on this page are the defaults;
what can be chosen is listed under [Settings](#settings).

## Build

The inputs are all in this folder:

| File | Holds |
|---|---|
| `.env` | The [settings](#settings): everything that can be chosen about the image, and the fork's commit to build |
| `private/.env` | Your own values for those settings, and the private ones. Not in the repo |
| `openwrt.config` | OpenWrt's build configuration, as far as it differs from the device's defaults: the packages left out, and the options of the kernel, Wi-Fi, SSH and command-line tools |
| `kernel.config` | Kernel options on top of those OpenWrt builds the device's kernel with |
| `patches/` | Changes to OpenWrt's source: IPv6 made optional again, and frames on a VLAN leave the Ethernet port with the right VLAN ID |
| `firmware-utils-patches/` | The TL-WPA7510 v2 flash layout for `tplink-safeloader` and a fix that gives the file system the full space after the kernel |
| `kernel-patches/` | Fixes for the kernel, added to OpenWrt's own: without them, starting another kernel with kexec ends in a kernel BUG, or the new kernel can hang at its start |
| `mac80211-patches/` | Changes to mac80211, the kernel's Wi-Fi stack, and its drivers, added to OpenWrt's own patches for them in the folder of the same name: the transmit queues hold at most 1/32 of the memory, the 2.4 GHz radio keeps sending when a station leaves in the middle of a download, frees what it holds when it restarts and no longer stops sending when its reports on sent frames go missing, and the devices on 2.4 GHz share its airtime, by what they send as well as by what they receive, so one download no longer holds up the others and an upload leaves the downloads more room, and its driver forgets a device that leaves before the device is freed |
| `ksyms-keep.txt` | The kernel exports the image's modules use, which the kernel keeps; it drops the rest. `ksyms.sh` makes it from a build's modules |
| `files/` | Files copied into the image: the first-boot scripts |
| `private/files/` | The same, for files that should not be public: the SSH keys allowed in, and the extender's host key, which the first build makes. Not in the repo |

On a Linux machine [set up for building OpenWrt](https://openwrt.org/docs/guide-developer/toolchain/install-buildsystem):

```
./build.sh
```

Or with Docker, in OpenWrt's SDK container, which brings every tool the build needs:

```
docker compose run --rm builder
```

`build.sh` checks out the fork at the commit in `.env` into `openwrt/`, applies `patches/`,
`firmware-utils-patches/`, `kernel-patches/`, `mac80211-patches/` and `kernel.config`,
configures the build from `openwrt.config`, and builds everything, the toolchain first.
The first build takes about 15 minutes on 20 cores and fills about 10 GB. Later builds only
redo what changed. The source archives stay in `dl/`. Both folders can be deleted at any time.

The build stops when `make defconfig` or the kernel leaves out a line of `openwrt.config` or
`kernel.config`, as both drop what they cannot set without a word. It ends by printing the
size of kernel and root file system against the 5,952 KB firmware partition, and what that
leaves for the settings.

It also stops when a module needs a kernel export that `ksyms-keep.txt` does not list, as
can happen after a newer commit or a module added to the image. Then build once with
`NO_TRIM=1`, which keeps all the exports, run `./ksyms.sh` to list the ones the modules use
now, and build again.

The first build makes the extender's SSH host key, in `private/files/etc/dropbear/`, and
adds its public half to `private/known_hosts` for the extender's address. Later builds keep
using it, so the extender keeps its identity from one image to the next.

The images land in `binaries/`, with OpenWrt's names, next to a `.manifest` listing every
package and version that went in, and `revision`, OpenWrt's revision of the build:

| Image | For |
|---|---|
| `openwrt-*-squashfs-factory.bin` | The first flash, from TP-Link's web page |
| `openwrt-*-squashfs-sysupgrade.bin` | Flashing from OpenWrt, by `flash.sh` |
| `openwrt-*-initramfs-kexec.elf` | Booting from memory on the running extender, by `try.sh`, to try an image before flashing it |
| `openwrt-*-initramfs-kernel.bin` | Booting from memory with the boot loader, for recovery |

> **Note** The images hold the Wi-Fi password and the SSH host key. Do not hand them out.

The container runs as user 1000. If that is not you, give it the folders first with
`mkdir -p binaries dl openwrt private && chown 1000 binaries dl openwrt private`. `JOBS` sets
how many jobs run at once, one per core by default, `AUTOREMOVE=1` deletes each package's
build files once it is built, for a machine short of disk space, and `NO_TRIM=1` keeps all
the kernel's exports.

## Settings

`.env` holds every choice with a default. To change one, put it into `private/.env`, which
is read after `.env` and is not in the repo; this keeps your own values out of a public
fork. The build writes the settings into the image, where the first-boot scripts read them.
Both files are read by the shell, so put the Wi-Fi password in single quotes
(`WIFI_KEY='…'`): unquoted, the shell acts on characters such as `&`, `;` and spaces, and
inside double quotes still on `$`, `\` and backticks.

| Setting | Default | What it sets |
|---|---|---|
| `OPENWRT_GIT`, `OPENWRT_BRANCH`, `OPENWRT_COMMIT` | the fork, its branch with the port, a commit of it | The source to build |
| `SDK_TAG` | `ramips-mt7620-main` | OpenWrt's SDK container for `docker compose`, for its tools only |
| `AP_NAME` | `wpa7510` | Host name |
| `LAN_ADDRESS` | `192.168.2.4/24` | The extender's address and the size of the network. It has to be outside the range the main router hands out |
| `GATEWAY` | `192.168.2.1` | The main router: way to the internet and DNS server |
| `TIMEZONE`, `TIMEZONE_RULE` | `Europe/Lisbon`, `WET0WEST,M3.5.0/1,M10.5.0` | Time zone, and the rule behind it, which is the last line of `/usr/share/zoneinfo/<name>` on most Linux systems |
| `WIFI_SSID` | `OpenWrt` | Name of the Wi-Fi network, on both radios |
| `WIFI_COUNTRY` | `PT` | Country code, which decides the channels and power allowed |
| `WIFI_CHANNEL_2G` | `auto` | `1` to `13`, or `auto` for the quietest one when the extender starts |
| `WIFI_CHANNEL_5G`, `WIFI_HTMODE_5G` | `auto`, `VHT80` | `36` to `64` or `100` to `140`, or `auto`, and the width: `VHT20`, `VHT40` or `VHT80`. Channels 36 to 48 need no radar detection; the others make the extender listen for radar for a minute before it sends. The radio sends at most 13 dBm on 36 to 64 and 10 dBm above |

Private settings, which only make sense in `private/.env`:

| Setting | What it sets |
|---|---|
| `WIFI_KEY` | The Wi-Fi password, 8 to 63 characters. Without it the image comes with Wi-Fi switched off |
| `KEY`, `KNOWN_HOSTS` | For `flash.sh`: the SSH private key to log in with, and the file holding the host key of the system running before the flash. After the flash, `flash.sh` checks the extender by the host key in `private/known_hosts` |
| `ROUTER`, `PORT` | For `flash.sh`: where to reach the extender, if not at the address in `LAN_ADDRESS` on port 22 |

## SSH access

SSH only accepts keys once there are any, so put the public keys allowed to log in as root
into `private/files/etc/dropbear/authorized_keys` before building. They have to be Ed25519
keys: RSA and ECDSA are left out of the image. Without the file, SSH takes the root
password, which a fresh image does not have.

The extender's own host key comes with the image (see [Build](#build)). To check it from
another machine, use `private/known_hosts`, as in
`ssh -o UserKnownHostsFile=private/known_hosts root@192.168.2.4`.

## Size

The firmware partition is 5,952 KB: the stock firmware's kernel and root file system, and
the 192 KB the stock layout leaves unused after them. Kernel and root file system have to
fit it, and what they leave holds the settings. Everything above it (TP-Link's settings, the
powerline chip's firmware and parameters, the MAC address and the Wi-Fi calibration) stays
as it is.

With OpenWrt's defaults for the device the image does not fit; without the packages of a
router (DHCP and DNS server, firewall, PPP) it leaves 151 KB. What got it to 1.8 MB,
measured on the device's branch, in bytes:

| Change | Kernel | Root file system |
|---|---|---|
| Without the packages of a router | 2,924,347 | 3,016,072 |
| Kernel without BPF, ethtool's netlink interface, System V IPC, multipath TCP, key rings, swap, core dumps, debugging, multicast routing and snooping, policy routing, parallel flash, other vendors' firmware layouts, regulators, USB and partition tables; Wi-Fi without mesh and debugging files; hostapd-basic-mbedtls instead of wpad-basic-mbedtls | −580,491 | −222,264 |
| Kernel exports kept only for the image's modules (`ksyms-keep.txt`); command-line tools nothing uses; SSH with Ed25519 only and without its client; no urngd | −219,096 | −48,636 |
| No package manager, and with it no TLS library; no IPv6; hostapd-mini, WPA2 only | −150,553 | −540,788 |
| kexec, to try an image from memory before flashing it ([Try an image first](#try-an-image-first)) | +2,705 | +63,596 |
| Buttons and LEDs as on TP-Link's firmware, and more `bcmplc` commands; the kernel only differs from one build to the next | −268 | +2,588 |
| Failsafe starts the powerline chip with the pairing kept with the settings | +12 | +140 |
| The fix for the boot crash in its reviewed form: most of the memory before the kernel's code given back, module code kept out of such places too, the old workarounds dropped, list checks back on ([Good to know](#good-to-know)) | +13,141 | +2,568 |
| Wi-Fi transmit queues that hold at most 1/32 of the memory (`mac80211-patches/`, [Good to know](#good-to-know)) | −20 | +156 |
| The 2.4 GHz radio keeps sending when a station leaves in the middle of a download (`mac80211-patches/rt2x00/`, [Good to know](#good-to-know)) | 0 | +16 |
| A restart of the 2.4 GHz radio frees the frames it held and leaves nothing that can hang it (`mac80211-patches/rt2x00/`, [Good to know](#good-to-know)) | 0 | +228 |
| The devices on 2.4 GHz share its airtime, and one download no longer holds up the others (`mac80211-patches/subsys/611-…`, `rt2x00/637-…`, [Good to know](#good-to-know)) | 0 | +1,032 |
| The 2.4 GHz radio no longer stops sending when its reports on sent frames go missing (`mac80211-patches/rt2x00/623-07-…` and a patch OpenWrt has since, [Good to know](#good-to-know)) | 0 | +72 |
| The device's port as submitted to OpenWrt, on a newer OpenWrt and without swconfig | −3,213 | +57,992 |
| Frames on a VLAN leave the Ethernet port with the right VLAN ID (`patches/0002-…`, `0003-…`, [Good to know](#good-to-know)) | −2,237 | 0 |
| The 2.4 GHz driver forgets a device that leaves before the device is freed, also when the radio restarts, with the airtime patches as now proposed (two patches OpenWrt has since, `mac80211-patches/subsys/611-…`, `rt2x00/637-…`, [Good to know](#good-to-know)); the kernel and the packing differ a little from one build to the next | +46 | −1,108 |
| The 2.4 GHz driver counts one preamble for the frames it sends in one A-MPDU, and the airtime of the frames it receives as well (`mac80211-patches/rt2x00/637-…`, `638-…`, [Good to know](#good-to-know)) | 0 | +572 |
| The 2.4 GHz fixes for a station leaving, a restart and missing reports in their reworked form, and one more kernel export for them (`mac80211-patches/rt2x00/623-…`, `637-…`, `ksyms-keep.txt`, [Good to know](#good-to-know)) | +74 | +240 |
| A newer OpenWrt, which changed how the 2.4 GHz driver receives; three fixes for what a restart mixes up; six more kernel exports (`mac80211-patches/rt2x00/624-…`, `ksyms-keep.txt`, [Good to know](#good-to-know)) | −178 | +2,392 |
| The powerline programs as now proposed to OpenWrt: pairing and cancelling, and a new key, end in a known state or say why not; after a power cut in the middle of saving the pairing, the next save no longer puts it at risk ([Good to know](#good-to-know)); on a newer OpenWrt | −78 | +444 |
| **The image now** | **1,984,191** | **2,335,312** |

That leaves 1,775,345 bytes, 1.8 MB, for the settings.

Measured and left out, each on its own:

| Change | Saves | Costs |
|---|---|---|
| Kernel compiled for size (`-Os`) | 347 KB | Some processor speed, which Wi-Fi and the bridge use |
| Kernel without its symbol table | 160 KB | Crash reports with addresses instead of function names |
| No process sandboxing (ujail, seccomp, namespaces) | 103 KB | ntpd and hostapd run without it |
| Squashfs blocks of 1 MB instead of 256 KB | 75 KB | A few MB of memory for the blocks the kernel keeps unpacked |
| Kernel without traffic control | 11 KB | fq_codel on the Ethernet side |

## Checks and updates

Every pull request and every change to `main` that touches this folder is built on GitHub in
the SDK container, with the settings in `.env`
([tl-wpa7510-v2.yml](../.github/workflows/tl-wpa7510-v2.yml)). That build uses no secrets, so
its image has none of the private settings; the image to flash is built on your own machine
as above. The run keeps the image's package list.

To update the build, set `OPENWRT_COMMIT` in `.env` to the full commit ID of the
device port. Keep a tag for each pinned commit in the fork, such as
`builds/tl-wpa7510-v2/0795eb0849`, so a fresh clone can still find it after a rebase.

Check the version in `tools/firmware-utils/Makefile` when updating the pin. Drop each
patch in `firmware-utils-patches/` once that version includes the fix. When both are
included, remove the patch directory and its handling in `build.sh`. Once OpenWrt
includes the device, the build can use OpenWrt's own source and releases.

## Flash

For an extender already running OpenWrt:

```
./flash.sh
```

It uploads the image, checks it, and upgrades the extender over SSH, then waits for it to
come back with the image's revision and the host key in `private/known_hosts`. The SSH key
and known-hosts file come from `private/.env`, see [Settings](#settings). The image
supplies the settings. Before upgrading, `flash.sh` archives the powerline parameters,
extracts them in a temporary directory and compares them with the original. If the
file is missing or the backup fails, the upgrade stops, even with `-y`.

Only for a first installation with **no saved pairing**, use `./flash.sh --no-pairing`.
This allows a missing file. An existing file still has to pass the backup check.

### Try an image first

Build with your own SSH and Wi-Fi settings first. The public build has no authorized
SSH key and leaves Wi-Fi disabled. Keep a second way to reach the extender when
testing a network change. Use the scripts from the same checkout as the image.

```
./try.sh
```

`try.sh` uploads the kexec ELF and checks its checksum. It waits for a successful
load and for `/sys/kernel/kexec_loaded` to read `1` before stopping the network.
An extender already running from RAM first reboots into flash to free memory.
A successful trial reports the new revision and restores any saved pairing.

**A trial automatically reboots into the flashed image after 15 minutes.** This
covers a kernel that boots but loses network access. The timer starts on the
extender even if SSH never reconnects. Only the kexec ELF carries the device
tree marker that arms it. Flash and serial recovery boots leave it off.
Rebuild older images before using this version of `try.sh`.

- To stay in RAM after checking connectivity, run `touch /tmp/keep` on the extender.
- To return to the flashed image, reboot the extender.
- To install the tested image, run `./flash.sh` on the build host. It disarms the
  timer before sysupgrade and stops if the timer already claimed the reboot.
- If `try.sh` times out after five minutes, allow the full 15 minutes plus boot
  time for the previous system to return. The timer needs early userspace to
  start. It cannot cover every boot failure.

An image that hangs before it is up does not need a power cut either: the kernel keeps the
watchdog running through kexec (`watchdog.stop_on_reboot=0` in `kernel.config`), and with
nothing to feed it, the watchdog restarts the extender into the flashed image after about half
a minute.

What this cannot try is the way from the flash: the boot loader starting the kernel from it,
and the root file system and settings on it. These only change with the device's partitions,
its image recipe or a much bigger kernel, but a flash that does not boot can only be recovered
over the serial port (see [Recovery](#recovery)).

Nor can it try the 5 GHz radio. A restart resets the radio's chip; kexec does not, and
neither does its driver, so the chip goes on from the state the old kernel left it in. In
most tries the radio then did not come on the air, or dropped off it within a minute or two,
while OpenWrt showed it as up. A restart into the flashed image brings it back.

### First flash

From TP-Link's firmware, in its web page (tried with firmware 2.0.5, Build 20240306, EU):

1. Open the extender's web page, at `http://tplinkplc.net` or the address the main router
   gave it, log in, and go to **System Tools > Firmware Upgrade**.
2. Click **Browse**, choose
   `openwrt-ramips-mt7620-tplink_tl-wpa7510-v2-squashfs-factory.bin` from `binaries/`,
   click **Upgrade** and confirm. **Keep the file name short**: the web page drops an
   upload whose file name has 69 characters or more, and then says "Wrong file". OpenWrt's
   name for the image has 63; OpenWrt's release images, named `openwrt-<version>-ramips-…`,
   have to be renamed first.
3. The extender writes the image and restarts into OpenWrt, a few minutes in all. It comes
   up at `LAN_ADDRESS`, with the settings of the build and the extender's host key, so
   `flash.sh` takes it from there.

The web page takes the image as TP-Link's own: same format and checksum, and a support list
with the unit's model. That list names the EU model (`special_id:45550000`); a unit made for
another region refuses the image. The web page writes OpenWrt's kernel and root file system
and its own partition table entries for them, and leaves the rest of the flash alone.

Once OpenWrt runs, save a copy of the flash's partitions: they hold the only copy of the
unit's MAC addresses, Wi-Fi calibration and powerline parameters.

```
for p in $(ssh root@192.168.2.4 "sed -n 's/^\(mtd[0-9]*\):.*/\1/p' /proc/mtd"); do
	ssh root@192.168.2.4 "cat /dev/${p}" > "${p}.bin"
done
```

### Failsafe

When the image starts but its settings keep you out, with a wrong address or SSH key for
instance, OpenWrt's failsafe mode starts it without them:

1. Put this machine on the extender's Ethernet socket, with an address in `192.168.1.0/24`
   such as `192.168.1.2` and no gateway, and off Wi-Fi: many ISP modems are `192.168.1.1`
   too, and traffic that leaves another way reaches the modem instead.
2. Restart the extender, or power it on. When the power LED blinks quickly, five times a
   second for 4 seconds, press any button, the LED button for instance. After a power cut
   that is 10 to 15 seconds after power-on; pressing once a second from then on works too.
   The power LED then blinks twice as fast and keeps blinking.
3. `ssh root@192.168.1.1`, with the SSH key of the build. Failsafe makes a new host key at
   every start, so SSH says it changed.

There, `mount_root` brings the settings in for a look or a fix, `firstboot -y` followed by
`reboot` goes back to the image's settings, as the reset button does, and `reboot` alone
leaves failsafe.

The powerline chip starts with the parameters kept with the settings, a pairing made with the
pair button included, so after a power cut the extender is back in its powerline network, and
failsafe answers from the rest of the network too. When the settings cannot be read, the chip
takes the pairing in its flash partition.

### Recovery

When a flash does not boot at all, the boot loader can boot the image from memory, but only
over the serial port: nothing in it checks a button. It needs a 3.3 V USB serial adapter.

1. The serial port is four pads in a row on the board: TX, RX, GND, 3.3 V. Wire the
   adapter's RXD to TX, its TXD to RX and GND to GND, and leave 3.3 V unconnected. 115200
   baud, 8N1.
2. Put this machine on the Ethernet socket with a TFTP server holding
   `openwrt-*-initramfs-kernel.bin`, and let UDP port 69 through its firewall.
3. Power the extender on. Each boot loader stage shows a menu for a second; press `4` to get
   the `MT7620 #` prompt. Type slowly: whole lines sent at once lose characters.
4. Load the powerline chip, which the Ethernet socket is behind, then boot the image from
   memory:

   ```
   plcboot
   setenv ipaddr 192.168.2.4
   setenv serverip <this machine's address>
   tftpboot 0x82000000 openwrt-…-initramfs-kernel.bin
   bootm 0x82000000
   ```

   `plcboot` ends with `plcboot res: success`; without it, `tftpboot` only prints `T T T`.
5. The image from memory comes up with the settings of this build, at `LAN_ADDRESS`, and
   with the extender's host key. Restore the saved pairing parameters before running
   `KNOWN_HOSTS=private/known_hosts ./flash.sh`. If there was never a saved pairing,
   use the [first installation option](#flash).

### Back to TP-Link's firmware

This takes the stock firmware from a backup of the whole flash made before OpenWrt: its
`0x60000` to `0x630000`, 6,094,848 bytes, which hold TP-Link's kernel and root file system.
The stock firmware's serial console takes `root` with the password `sohoadmin`, and
`tftp -p -l /dev/mtdblock0 -r backup-8MB.bin <TFTP server>` sends the whole flash to a TFTP
server that takes uploads; pull it twice and compare. Then, from OpenWrt:

```
dd if=backup-8MB.bin of=stock.bin bs=64k skip=6 count=93
ssh root@192.168.2.4 'cat > /tmp/stock.bin' < stock.bin
ssh root@192.168.2.4 sysupgrade -F -n /tmp/stock.bin
```

`-F` because the file has none of OpenWrt's image information. This was tried from an
extender flashed with `flash.sh`, which leaves TP-Link's partition table alone, not yet after
an install from the web page, which changes it.

## Good to know

- **The powerline chip has no flash of its own.** After every power cut it waits for its
  firmware, and until `bcmplcd` has sent it, the Ethernet socket and the powerline carry
  nothing, although the socket shows a link. The chip keeps running across a restart of the
  extender.
- **Buttons**, as on TP-Link's firmware:
  - pair: a short press starts a pairing with another adapter, while the power LED blinks,
    and a second press ends it. Held for 6 seconds, the extender leaves its powerline network
    for one of its own. All LEDs blink once when either changed the network.
  - LED: all five LEDs off and on, and the setting stays after a restart.
  - Wi-Fi: both radios off and on.
  - reset: a short press restarts the extender; held for 5 seconds, it goes back to the
    image's settings.
- **Pairing**: a press of the pair button on two adapters joins them. Two adapters that are in
  the same network already both wait for a third, and their pairing times out: to pair them
  anew, one leaves first. Pairing and leaving give the network a new key, which `bcmplcd`
  keeps in `/etc/bcmplcd/param`. `flash.sh` keeps that file, but going back to the image's
  settings with the reset button drops it, and the chip takes the pairing in its flash
  partition again at its next start, after a power cut: pair it again then.
- **`bcmplc`** talks to the chip: `info` (the adapters in the network and their rates),
  `status` (of the last pairing), `eth` (the link of the Ethernet socket, which is on the
  chip, out of Linux's sight), `led [<mac>] [on|off]` (the LEDs of the chip or of another
  adapter; switching them restarts that adapter), `name <name>` (a network key from a network
  name, the same on every adapter set to that name), `key`, `leave`, `pair`, `cancel` and
  `restart`. The chip goes on with a pairing when the extender restarts in the middle of it,
  and `cancel` ends that one too. After a new key the chip takes about 5 seconds to answer
  again, which `bcmplc` waits for.
- **A power cut while `bcmplcd` saves the pairing** can leave `param` and `param.tmp` in
  `/etc/bcmplcd` as two names of one file. The next save sorts that out.
- **No LuCI and no package manager**: everything comes with a new image.
- **kexec and the device tree**: the kernel looks for its device tree right after its own end,
  where the image recipe puts it, and the kernel here has no other way for kexec to hand one
  over. So `build.sh` builds the image for kexec the same way: the unpacked kernel and the
  device tree after it, in an ELF file that starts at the kernel's entry point.
- **kexec and the kernel**: OpenWrt's own patch that passes kexec's command line to the new
  kernel copies it into kernel text, and the kernel's hardened copies from user space stop
  that with a kernel BUG on the first `kexec -l`. `kernel-patches/331-…` copies it through a
  buffer of its own.
- **kexec and the caches**: the old kernel still runs a few functions after it has flushed its
  caches, and the code that copies the new kernel over it jumps to it without flushing them
  again, so the new kernel can run stale instructions of the old one where both have code at
  the same address. It does that as early as `boot_cpu_init()`, and hangs before it prints
  anything when its layout differs there, as it does between versions. `kernel-patches/332-…`
  syncs each copied page with the instruction cache.
- **The boot crash**: the MT7620's processor core can return from an interrupt to a wrong
  address when the kernel runs code in its first 32 KB, which OpenWrt's kernels for this
  chip did at the time of writing. The fork keeps the kernel's code out of there, gives
  most of that memory back, and keeps the code of modules out of such places too. With
  that, the kernel's list checks (`LIST_HARDENED`), which OpenWrt turned off for this chip
  after these crashes, are on again.
- **VLANs on the Ethernet side**: the Ethernet driver leaves the VLAN tag of the frames it
  sends to the chip. It can pass only 4 bits for it, the number of a slot in a table of 16
  VLAN IDs, and it filled that table only for VLANs made on `eth0` itself. The frames of a
  VLAN on the bridge went out with whatever ID their slot held: on the device, the replies of
  `br-lan.3751` left tagged 7, so nothing on VLAN 3751 could reach the extender.
  `patches/0003-…` keeps each slot at the ID of its own number, 0 to 15, and lets Linux
  insert the tag for all other IDs. Measured on the device, VLANs 7, 3751 and 3767 then
  carried about 90 Mbit/s of TCP each way with the right tags. Tags inserted by Linux cost
  nothing measurable: sending 50 Mbit/s took 17% of the processor, against 18% with the
  chip's. `0002-…` adds the kernel's own check for frames with two tags to the driver's, which
  `0003-…` extends; in this image, built without DSA, it changes nothing by itself. The
  image's settings use no VLANs, so this only matters for those you add. They are patches
  proposed for OpenWrt's main branch; drop them once the fork has them.
- **Wi-Fi queues and memory**: mac80211 lets the transmit queues of the 5 GHz radio, an
  802.11ac one, hold 16 MB, and those of the 2.4 GHz radio 4 MB: together more than the
  extender has free. When the Wi-Fi is slower than the traffic coming in over the powerline,
  they fill up. `mac80211-patches/subsys/306-…` caps them at 1/32 of the memory, 1,870,080
  bytes here, on both radios. Measured on the device with a 90 Mbit/s UDP flood to a client
  on 5 GHz kept to the two lowest 802.11ac rates (about 56 Mbit/s), four rounds of each: the
  16 MB queue filled every time and took the memory available from about 18 MB down to
  between 2.9 and 4 MB, while with the cap it stayed at 18 MB, at the same speed and delay
  and about the same loss (37% against 36%, what the client cannot take either way); TCP
  downloads ran at the same speed with both. With memory filled first, the 16 MB
  queue ran the extender out of memory: the kernel ended netifd, hostapd and logd, the Wi-Fi
  was gone until procd had started them again, and 97% of the flood was lost. The cap, in the
  same conditions, kept the flood at 56 Mbit/s. It is a patch proposed for OpenWrt's main
  branch; drop it once the fork has it.
- **2.4 GHz stops when a station leaves**: when a station stopped answering in the middle of
  a download, because it left or because hostapd dropped it for missing ACKs, the driver of
  the 2.4 GHz radio (rt2800) could hand back transmit slots before the radio's DMA engine
  had read them. The DMA engine then stopped, and the radio sent nothing, usually until the
  driver's watchdog restarted it 5 to 8 seconds later: no device on 2.4 GHz got anything
  meanwhile. It happened three times in about a day, each time a tablet with a weak signal
  was dropped while downloading. `mac80211-patches/rt2x00/623-01-…` hands back only the
  slots the DMA engine has read, which it marks in each slot. It reads that mark under the
  lock the driver holds while it puts a new frame in a slot, so it cannot see the mark a
  slot kept from its last use, which only a second processor core could. After such a
  departure the radio works through the frames it still holds for that station, for up to
  2.7 seconds measured, and `623-02-…` lets the flush that follows wait for that, up to 1
  second, instead of giving up after 250 ms with "Queue 2 failed to flush". Measured on the
  device with a laptop downloading: without the patches, its departure upset the DMA engine
  2 of 2 times, once for 2 seconds and once until the watchdog stepped in. With them as they
  are now, 14 departures and 2 drops the way hostapd drops a station gave no stop and no
  warning, and samples of the radio's registers every 20 ms never showed the error that
  stops the DMA engine. They cost one more read of memory, under a lock, for each frame sent
  and each timeout check, and the flush after such a departure can end up to 0.75 seconds
  later for each queue still draining; frames for that queue would have waited behind those
  of the station that left anyway, but the other queues wait as well. They are patches
  proposed for OpenWrt's main branch; drop them once the fork has them.
- **What a 2.4 GHz restart leaves behind**: when the 2.4 GHz radio restarts, as the driver's
  watchdog restarts it when its DMA engine stops, the driver left the frames still in its
  transmit rings. Their memory was never freed, and their slots kept marks that, once the
  radio was back, could make the driver's transmit-done work loop for ever: in one test that
  hung the whole extender until its hardware watchdog reset it. `623-04-…` hands those
  frames back when the radio goes off, once the driver's report timer and work have stopped
  and the DMA engine is idle, `623-03-…` lets the driver report them as dropped rather than
  as failed, and `623-05-…` keeps a mark left behind from starting that loop. If the DMA
  engine has not stopped, the frames stay, as before: it could still read them. Measured on
  the device, 25 restarts with a PC downloading handed back 33 to 65 frames each, in 0.13 to
  0.37 ms. With the patches as they are now, 12 more restarts, 10 of them with the DMA
  engine paused for 2 seconds first, as when it hangs, kept the PC connected and its
  download running every time, and so did 4 in which a test switch made the frames stay. In
  a test of the patches' first version, the frames left, reported as failed, got a
  downloading device disconnected at each of 12 restarts, and reported as dropped, at none
  of 12. They belong to the same proposal for OpenWrt's main branch; drop them with the
  others.
- **What a 2.4 GHz restart mixes up**: the radio numbers its stations and counts the
  encrypted packets per number, and the driver keeps those counts over a restart so that
  connections survive it. But it gave the stations their numbers anew, in the order they
  came back. If one had left before, another could get its number and its count, under its
  own old key, and a lower count makes the station drop everything as repeated: it stayed
  connected but got no data until it joined again. `624-03-…` gives each station the number
  it had. With such a change forced, a PC's download went on after 20 of 20 restarts with
  the patch and after none of 8 without. `624-04-…` clears the driver's count of stations by
  the length of the A-MPDUs they can take: counted again at every restart, a station with a
  small limit went on limiting the others after it had left (8 KB instead of 16 KB).
  `624-05-…` clears the marks of the beacons the restart cleared, or the radio could be told
  to send one too many; I know of no visible effect. They cost next to nothing, belong to
  the same proposal, and go with the others.
- **2.4 GHz best effort stops for good**: the driver of the 2.4 GHz radio completes a frame
  whose report from the radio is overdue after 2 seconds, but it checks for such frames only
  while its report timer runs, and two things stopped that timer while frames still waited.
  Its check for waiting frames compared two positions in a queue's ring of 64 slots, which
  meet in an empty queue and in a full one alike: with all 64 slots in use it saw nothing
  waiting. OpenWrt has the fix for that since December 2026. And the timer serves all four
  queues, but the driver stopped it whenever any queue sent its last frame, a single voice
  frame for example (`mac80211-patches/rt2x00/623-07-…`). When the reports came only through
  the timer, as while a ring is full, the timer passed them on and stopped without checking
  for overdue frames: with `623-07-…` its work checks them and starts the timer again, and
  steady traffic no longer puts the timer off. It happened once here: a PC left in the
  middle of a download while the best-effort ring was full, the radio sent no reports for
  its 64 frames, and best effort on 2.4 GHz sent nothing for 6 minutes, until a restart. The
  radio's DMA engine was idle, so the driver's watchdog did not step in. A ring fills up
  although the driver stops a queue when 7 slots are left, because the broadcast frames held
  for the next beacon go straight to the driver. With a test switch that let the ring fill
  up and dropped the reports that came while it was full, best effort stopped in each of 5
  one-minute runs without either fix, 23 times in all, in 2 of 4 with the first alone, and
  in none of 4 with both. When the switch let 1, 5 or 16 of the reports of a full ring
  through and dropped the rest, a report timeout got best effort going again within 2.2
  seconds all 78 times with them, and only 4 of 13 times, after up to 21 seconds, with the
  timer as it was. They cost, while frames wait for their reports, about five runs a second
  of the timer and the work behind it, at most 0.58 ms each in a normal download; downloads,
  pings and the processor load did not change measurably. The patch belongs to the same
  proposal for OpenWrt's main branch; drop it with the others.
- **One download no longer holds up the other devices**: mac80211 hands the 2.4 GHz radio's
  driver (rt2800) the frames of each station in turn, until the driver's queue is full. A
  station that found the queue full got nothing, but still went to the back of the line,
  behind the one that had filled it. The driver stops taking frames when fewer than 7 of its
  64 places are free, and takes more as soon as one frame has gone out, so while one device
  downloaded, the others hardly got a turn on 2.4 GHz. `mac80211-patches/rt2x00/637-…` makes
  the driver estimate the airtime of each frame it sends, so mac80211 shares the airtime
  between the devices that have something to receive (airtime fairness): a device that keeps
  the queue full gives up its turn once it has had its share. The frames the radio sends in
  one A-MPDU share a preamble, and the driver counts one for them. `subsys/611-…` lets a
  station that found the queue full keep its place, so it goes first next time. It leaves
  stations to airtime fairness where that is on, so it only acts for drivers that report no
  airtime, or here if airtime fairness is switched off. Measured with 60-second downloads to
  a PC and a laptop (802.11n) and an 802.11g USB adapter, three runs each, while the Odyssey
  pinged the idle LG washer, also on 2.4 GHz:

  | Downloading | Total | Washer's pings (median) | Lost |
  |---|---|---|---|
  | PC and USB adapter, without the patches | 24.5 Mbit/s | 1.2 s | 55% |
  | PC and USB adapter, with them | 24.5 Mbit/s | 36 ms | 0% |
  | All three, without the patches | 30.6 Mbit/s | 2.1 s | 68% |
  | All three, with them | 26.1 Mbit/s | 32 ms | 1.3% |

  The total with all three is lower because the slow adapter gets more of it. These numbers
  count the airtime of sent frames only, as 637 alone does. The estimate misses some: only
  frames whose report the driver can match are charged. Taking the PC or the laptop off the
  extender in the middle, 15 times in different ways, the extender kept sending to the other
  one at every sample, about once a second. The driver finds the device of each report in a
  table of the devices it knows, but took a device out of it only after mac80211 could
  already have freed it; OpenWrt has the fix for that since December 2026.
- **An upload no longer shuts out the downloads**: mac80211 shares the airtime by what each
  device receives and what it sends, but the driver reported only what it sends, so a device
  that uploaded looked as if it used almost no airtime. `mac80211-patches/rt2x00/638-…`
  makes the driver also estimate the airtime of each frame it receives and charge it to the
  device that sent it. The extender can only hold back what it sends to that device, mostly
  TCP acknowledgements, which slows the upload. Measured as above, against counting sent
  frames only: while the PC uploaded, the laptop downloaded at 5.2 Mbit/s instead of 1.3
  (12% of what it got alone instead of 3%) and the USB adapter at 1.7 instead of 0.6 (12%
  instead of 4%), for about the same total. The PC's upload was 4% to 9% slower, and the
  washer's pings took longer: 97 ms instead of 78 next to the laptop's download, 196 instead
  of 101 next to the USB adapter's. With the PC and the USB adapter both uploading, the
  total stayed the same, and fell by up to 18% in an earlier session with stronger signals.
  The radio marks the frames it receives in an A-MPDU, but on this chip it hardly ever marks
  the last one, so the A-MPDUs a device sends back to back can count as one, each after the
  first a preamble (40 or 44 µs) short. These and the patches above are proposed for
  OpenWrt's main branch; drop them once the fork has them.
