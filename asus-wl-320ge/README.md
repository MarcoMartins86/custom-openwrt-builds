# asus-wl-320ge

An OpenWrt 25.12 image that turns an [ASUS WL-320gE](https://openwrt.org/toh/asus/wl-320g) into a
Wi-Fi access point bridged into the main router's network, or a repeater that extends an
existing Wi-Fi over the air with no cable. The WL-320gE has a Broadcom
BCM5352 at 200 MHz, 4 MB of flash, 16 MB of memory, an 802.11g radio and one Ethernet port.
OpenWrt's own images stopped fitting its flash after 17.01, and it stopped building images
for 16 MB devices after 22.03. This image is built from OpenWrt's source instead: stateless,
with everything an access point does without left out, and the kernel and Wi-Fi stack
trimmed to what this device uses. See [Memory](#memory) for how it fits in 16 MB, and how
that was measured.

What the access point does once flashed:

| Area | Setup | Configured in |
|---|---|---|
| Network | The Ethernet port and the Wi-Fi are one bridge in the main router's network, which hands out the addresses. The access point itself is at `192.168.2.3/24`, with `192.168.2.1` as gateway and DNS. No DHCP or DNS server, no firewall, no IPv6 | `99-uci_config` |
| Wi-Fi | One 2.4 GHz network with WPA2 on a fixed channel, or as a repeater the uplink's. hostapd runs on its own from `/etc/hostapd.conf`, which build.sh writes from the settings; OpenWrt's Wi-Fi scripts are left out, so a hook hands the access point to netifd as a bridge port whenever the LAN comes up, and a restart of netifd no longer leaves it out. The radio's transmit queues hold at most 408 KB, 1/32 of the memory | `build.sh`, `files/etc/init.d/ap`, `files/etc/hotplug.d/iface/50-ap-bridge`, `mac80211-patches/subsys/306-…` |
| Repeater | With `REPEATER=1`, the access point also joins a Wi-Fi as a client on a second interface (`sta0`), and `relayd` ties that uplink to the bridge, so its clients reach the main router over the air without a cable. The one radio carries both on one channel, which the access point takes from the uplink: it starts once the uplink has joined, on its channel, and stops when the uplink has been gone for 20 seconds, which frees the radio for the uplink to find the network on any channel. Both use the radio's one address: the radio acknowledges frames for that address only | `build.sh`, `files/etc/init.d/repeater`, `files/usr/sbin/follow-uplink` |
| Settings | Stateless: everything comes from the image. `/etc` gets a RAM overlay at every boot and the rest stays the read-only squashfs; nothing writes to the flash outside a firmware upgrade, and a change made on the access point is gone after a restart | `files/lib/preinit/80_mount_root`, `kernel.config` |
| Radio calibration | The radio keeps the calibration it has in NVRAM from the factory. OpenWrt's nvram start script takes this board, board type 0x467, for a Linksys WRT54G and writes Linksys values over it, so the image replaces that script with one that does nothing; see [Good to know](#good-to-know) for a device that ran an older image | `files/etc/init.d/nvram` |
| Restart | Every day at 04:00, with about a minute without Wi-Fi: about 3.7 MB are available after boot and about 1 MB less after a day. There is no cron daemon; the service reads the clock, and acts only once the clock has been set from the network, never in the first hour after a start | `files/etc/init.d/restart`, `files/etc/init.d/sysntpd` |
| Access | SSH with keys only. The host key is made once by build.sh and comes with the image, so it stays the same | `99-uci_config`, `build.sh` |
| Memory | Swap compressed in memory (zram), a trimmed kernel, small buffers and tables; see [Memory](#memory) | `kernel.config`, `kernel-patches/`, `mac80211-patches/` |

The script in [files/etc/uci-defaults](files/etc/uci-defaults) runs at every boot, on the
settings as the image brings them. The names and addresses on this page are the defaults;
what can be chosen is listed under [Settings](#settings).

## Build

```sh
docker compose run --rm builder
```

This builds OpenWrt from its source in OpenWrt's SDK container, which brings the tools,
and puts the image in `binaries/`, with its checksum. The first build takes about 40
minutes; the next ones only redo what changed. [build.sh](build.sh) does the work:

- clones OpenWrt at the release's tag into `openwrt/`, with the downloads in `dl/`, and checks
  out `OPENWRT_COMMIT` of the release's branch instead while the tag does not have it (see
  [.env](.env)); the image then keeps the release's name, and its revision names the commit
- applies [patches/](patches) to it, adds [kernel.config](kernel.config) to the kernel's
  options, and copies [kernel-patches/](kernel-patches),
  [mac80211-patches/](mac80211-patches) and [netifd-patches/](netifd-patches) among
  OpenWrt's own patches
- builds with [openwrt.config](openwrt.config), and stops when a line of it, or of
  kernel.config, did not make it into the result
- makes the SSH host key the first time (into `private/`), writes `/etc/hostapd.conf`,
  `/etc/build.env` and, as a repeater, the uplink's `/etc/wpa_supplicant-uplink.conf` from
  the settings, and checks the image fits the 3,904 KB firmware partition

| Patches | What for |
|---|---|
| `patches/0001` | IPv6 can be left out again (OpenWrt 25.12 builds it in) |
| `patches/0002` | hostapd without ucode, which takes about 300 KB of memory in it |
| `patches/0003` | the WL-320gE as a device: the product ID ASUS's firmware asks for, no marker for a settings partition, and b43 available with PCI left out of the kernel |
| `patches/0004` | the Wi-Fi packages without what an 802.11g b43 access point does without, none of which this image loaded: OpenWrt's Wi-Fi scripts and the ucode modules they load, GCM, which only GCMP keys use, the random number generators behind CTR, and cordic, which only b43's N and LP PHYs use (the kernel keeps GCM and cordic as modules, as mac80211 and b43 ask for them) |
| `patches/0005`, `netifd-patches/` | netifd without ucode, which only runs OpenWrt's Wi-Fi scripts in it, and without packet steering, which spreads the network's work over CPU cores this device has one of |
| `patches/0006` | b43 switches on the kernel's page pool, which its receive path below takes its buffers from (the option has no prompt) |
| `patches/0007`, `openwrt.config` | firmware 784.2, which the b43 patches below were made with, downloaded from SourceForge: OpenWrt's address for it, lwfinger.com, is gone |
| `kernel-patches/999-net-bridge-…` | netifd can make a bridge in a kernel without VLAN filtering: it always sends "filtering off", which such a kernel refused, so no bridge came up at all |
| `kernel-patches/999-iomap-…`, `999-mm-…`, `999-squashfs-…` | buffers allocated at boot made smaller: a 64 KB zero buffer, 32 KB network page caches, eight squashfs metadata blocks |
| `mac80211-patches/brcm/813`–`896` | a series of b43 patches made for 802.11n hardware, without 841, of which this G radio runs the general part: received frames taken in NAPI polls into page pool buffers, fast transmit, transmit status handled without the driver's lock, airtime fairness, frames held for phones in power save until they wake, and b43's own transmit queue bounded. 882 and 883 are the two fixes this radio needed: it marks 802.11g frames the way 802.11n hardware marks 802.11n ones, so they were dropped; and one transmit descriptor per frame needs room in front of each frame that Ethernet frames do not have, so mac80211 copied every one. 884 has b43 report whether each frame was acknowledged, so mac80211 sends a phone in power save the frames it missed when it wakes. 841 is left out: it writes the address block acks are sent from into the radio's template memory, at a spot that this radio's firmware uses for something else, and with that spot overwritten the radio stopped acknowledging frames from other access points: as the repeater's uplink it joined, but the WPA handshake never finished (the b43-next driver writes it on 802.11n radios only). Against the image without the series, in three rounds in turns on the same day: TCP upload 18.2–18.4 Mbit/s instead of 15.8–16.1, a 30 Mbit/s UDP download 18.4 Mbit/s instead of 10.9, ping during transfers 30–42 ms instead of 47–95, 39 % CPU instead of 47 % at a 5 Mbit/s download; TCP download about the same, 14–18 Mbit/s against 12–18. A phone dozing on the access point lost 0–5 of 90 pings during a download to another client instead of 76–78, which costs that download about 1 Mbit/s on average while the phone dozes. They take about 180 KB of memory after boot |
| `mac80211-patches/` (the rest) | 512 Wi-Fi queue flows instead of 4096 (224 KB); 128 b43 transmit slots instead of 256; for the repeater, b43 able to run an access point and a station together on the one radio at one address, which mac80211 is changed to allow: the access point owns the radio whichever comes up first, and its group key takes a pairwise key slot, as the four group key slots are found by key index and the uplink's group key would overwrite it: the access point only sends with its group key, and a frame sent names its slot; b43 starting an access point's beacons at the next beacon time on the radio's clock: it started them as if the clock were near zero, and an access point that starts in the second half of the clock's 72-minute cycle got no beacons out. That happened when it restarted beside the uplink, whose clock the radio takes on. Without beacons, the broadcasts held for phones in power save were never sent and all their ordinary traffic stopped: a phone joined but got no address; b43 dropping a broadcast for phones in power save when its ring for them is full, as mac80211 does when it holds them itself, instead of stopping all ordinary traffic until the next beacon: if none came, the uplink stopped too, and mac80211 held every broadcast until memory ran out |
| `mac80211-patches/subsys/306-…` | the Wi-Fi transmit queues hold at most 1/32 of the memory, 408 KB here, instead of mac80211's 4 MB, more than the device has available; it replaces the 512 KB the access point service set with `iw`; see [Good to know](#good-to-know) |

The kernel keeps only the exports the image's modules use, listed in
[ksyms-keep.txt](ksyms-keep.txt). A module needing one that is not there stops the build;
then build once with `NO_TRIM=1`, run [ksyms.sh](ksyms.sh), and build again.

## Settings

[.env](.env) holds every setting with its default. Your own values, and anything private, go
into `private/.env`, which overrides it and is not in the repo:

| Setting | Default | What for |
|---|---|---|
| `AP_NAME` | `wl320ge` | the access point's name |
| `LAN_ADDRESS` | `192.168.2.3/24` | its address, outside the main router's DHCP range |
| `GATEWAY` | `192.168.2.1` | the main router |
| `TIMEZONE`, `TIMEZONE_RULE` | Lisbon | the time zone |
| `WIFI_SSID`, `WIFI_COUNTRY`, `WIFI_CHANNEL` | `OpenWrt`, `PT`, `11` | the network. The channel is fixed: the Wi-Fi driver cannot survey channels for the access point to pick one. A repeater takes the uplink's instead |
| `WIFI_KEY` | none | the password, 8 to 63 characters, in `private/.env` only. Without it the image comes with Wi-Fi off |
| `REPEATER`, `UPLINK_SSID`, `UPLINK_BSSID` | off | `REPEATER=1` extends the Wi-Fi above instead of only serving it; `UPLINK_SSID` names the network to join when it is not `WIFI_SSID` (same password), and `UPLINK_BSSID` pins which access point to join. Then a `WIFI_KEY` is needed |
| `RESTART_AT` | `04:00` | the time of the daily restart, in the time zone above; empty for none |
| `KEY` | none | for flash.sh: the SSH key to log in with |

`private/files/` is copied into the image last: put the public SSH key allowed to log in at
`private/files/etc/dropbear/authorized_keys`. build.sh adds the host key there, and its public
half to `private/known_hosts`. The image holds the Wi-Fi password and the host key: do not
hand it out.

## SSH access

```sh
ssh -i ~/.ssh/openwrt_router -o UserKnownHostsFile=private/known_hosts root@192.168.2.3
```

`logread` shows the log (32 KB, kept in memory until the next restart), `dmesg` the kernel's.
There is no login on the serial console; the console still shows the kernel's messages, and
OpenWrt's failsafe mode works as usual.

## Size

| Part | Size |
|---|---|
| Kernel, LZMA | 1,116 KB |
| Root file system, squashfs in 4 KB blocks | 2,296 KB |
| Image, with the boot loader's stub | 3,456 KB of 3,904 KB |

The smallest squashfs blocks cost about 500 KB of flash over 32 KB blocks and save about
140 KB of memory; with no settings partition, the flash has the room.

## Memory

Of the 16 MB, the kernel image takes 3,560 KB, its page structures 128 KB; about 12.5 MB is
left for everything else. The access point needs about 10 MB of that once running.

This was measured in QEMU, on its MIPS Malta board, with a build of the same configuration
for it: the same kernel options and patches, programs built for the same instruction set
(no MIPS16, which this CPU does not have), and the guest given as much memory after boot
as the device has. The kernel's allocation profiling (`/proc/allocinfo`) and each
process's memory map then showed where every page went. The image boots as on the device
(squashfs, the `/etc` overlay), with the access point on a virtual radio:

| Memory | Result |
|---|---|
| 16 MB | runs, 2.8 MB free after boot; a 2.7 MB fill of `/tmp` goes to zram and every service keeps running |
| 16 MB, a client joining and pinging | runs: WPA2, 15 of 15 pings |
| 15 MB | runs, 1.5 MB free after boot |
| 14 MB | runs, 1 MB free after boot |

On the device itself, as a repeater with the b43 series above, 3.1–3.2 MB stay available
after a client's load tests through it. Before the series, with about 180 KB more, uploads
of 160 and 320 MB from a wired client through the repeater ran without touching swap.
The 180 KB is after boot. In the load tests as an access point, 300–500 KB less stayed
available than before the series while a client uploaded at full speed, which b43 receives,
and up to 250 KB less while it downloaded.

What made the room, largest first:

| Change | Memory saved |
|---|---|
| hostapd without ucode, and netifd without the Wi-Fi scripts | 720 KB, and 200 KB of ucode code no longer loaded |
| Kernel exports trimmed to what the modules use | 585 KB |
| TCP source port table (`INET_TABLE_PERTURB_ORDER`) | 255 KB |
| Wi-Fi queue flows (mac80211) | 224 KB |
| netifd without ucode at all, and GCM and cordic out of memory (on the device: 170 to 280 KB more available after boot) | about 200 KB |
| `/etc` alone on the RAM overlay | 144 KB |
| Squashfs in 4 KB blocks | 140 KB |
| No jffs2 (stateless), kernel log of 8 KB, PCI left out | 130, 100, 125 KB |
| No time daemon (the time is set once at boot), no console login, 32 KB log | 60, 80, 32 KB |
| Smaller boot-time buffers and tables (patches above, `tcpmhash_entries=16`) | about 200 KB |

The cost: the access point is an appliance. Any change, the Wi-Fi's included, is a new build
and a flash. Changes made over SSH are gone at the next restart.

## Flash

### First flash

From ASUS's firmware, through its web page, with this machine's cable in the access
point's Ethernet port and this machine at an address on `192.168.1.0/24` (ASUS's default
is `192.168.1.1`, login `admin`/`admin`):

```sh
./flash.sh --stock
```

flash.sh checks it is talking to a WL-320gE, asks, and uploads the image. ASUS's firmware
takes it because it carries the WL-320gE's product ID (`patches/0003`). After about two
minutes the access point runs OpenWrt at `192.168.2.3`: move its cable to the main router's
network, and flash.sh waits for it there.

Keep a copy of the stock flash before the first flash: its boot loader, firmware and
settings partitions. The settings partition holds the device's MAC address and radio
calibration, which no download has.

### Recovery

The boot loader (CFE) has a recovery mode of its own, which a failed flash does not touch:
hold the reset button while switching the access point on, and a few seconds after (ASUS
routers of its age show it by a slowly blinking power light). It then takes an image by
TFTP at its old address, `192.168.1.1`, from a machine on `192.168.1.0/24`. Send it this image, or ASUS's firmware to go back.

### Upgrades

Once the access point runs OpenWrt:

```sh
./flash.sh
```

It streams the image over SSH straight into the firmware partition with `mtd` and reboots:
`mtd` checks the image's header as it writes, with stateless settings there is nothing to
keep, and the 16 MB device has no room to stage the image before writing it. Flash over
the Ethernet cable, not through the access point's own Wi-Fi: a connection that drops
halfway leaves half an image, and then only the boot loader's recovery mode takes a new one.

## Good to know

- The access point is 802.11g only, up to 54 Mbps on the air.
- A Wi-Fi network with the same name and password as another access point in the house
  lets devices move between them.
- As a repeater every packet crosses the air twice on the one channel, to the access point
  and on over the uplink, so throughput about halves and latency rises under load (TCP to
  the main router 8.5–8.7 Mbit/s down and 7.6–7.8 up, pings 76–115 ms meanwhile, against
  about 17 and 18 Mbit/s as an access point): it is for reach and light use, not a busy link. It also holds the uplink until the station has joined and the
  gateway answers, so `relayd` routes it at once instead of finding it slowly.
- As a repeater it has no Wi-Fi network of its own while the uplink is down: the access
  point goes off about 25 seconds after the uplink is lost, and is back about 7 seconds
  after the uplink has joined again. When the network it repeats moves to another channel,
  its clients are without Wi-Fi for about half a minute. Without an uplink it is reachable
  through its Ethernet port only.
- The Ethernet port keeps its 200 receive buffers. With 64, a burst from a wired client
  ran them dry, and the driver's recovery, a chip reset that swaps every buffer, let the
  chip write into freed memory: the device crashed during a large upload.
- Without the kernel's VLAN filtering, netifd makes no bridge unless the kernel has
  `kernel-patches/999-net-bridge-accept-vlan-filtering-off.patch`: the access point then
  has no address, and its Wi-Fi accepts clients that can reach nothing.
- The Wi-Fi transmit queues hold at most 408 KB (`mac80211-patches/subsys/306-…`, 1/32 of
  the memory). Measured on the device as an access point with a 30 Mbit/s UDP flood to a
  client, more than the radio sends, against mac80211's own 4 MB set with `iw`: with 4 MB,
  the first such round after a boot restarted the device, in both runs, and the other three
  rounds got 14–16 Mbit/s through with half the flood lost and pings at 53–58 ms; with the
  cap, four rounds got 20–21 Mbit/s through with 29–32 % lost, what the radio cannot send,
  and pings at 38–40 ms, without a restart. TCP downloads ran at the same speed with both.
  It is a patch proposed for OpenWrt's main branch, which applies to 25.12.6 unchanged; drop
  it once OpenWrt has it.
- Older images let OpenWrt's nvram start script overwrite the radio's calibration in NVRAM
  at their first boot, with a Linksys WRT54G's values: `pa0b0`, `pa0b1` and `pa0b2`, from
  which b43 estimates its transmit power, and `pa0maxpwr`, its limit, 19.5 dBm instead of
  18.5. It also set `opo` to 0, which only Broadcom's own driver reads. The boot loader's
  defaults hold the factory values too. On a device that ran such an image, this puts them
  back, and the radio uses them from the next boot:

  ```sh
  for k in pa0b0 pa0b1 pa0b2 pa0maxpwr opo; do
  	v="$(tr '\0' '\n' < /dev/mtdblock0 | grep -m 1 "^$k=")" && nvram set "$v"
  done
  nvram commit
  ```

  The RAM settings the script changed as well (`sdram_init`, `sdram_ncdl`) stay as they
  are: the boot loader sets up the memory with them, and the device has run fine on them.
  On the device here, the factory values changed nothing measurable: as a repeater, its
  uplink heard it within 1 dB of before, as much as the signal in the other direction
  moved between the two measurements, at 54 Mbit/s either way.
