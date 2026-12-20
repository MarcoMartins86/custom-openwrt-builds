#!/bin/sh
# Exercise the upgrade scripts with a fake SSH server and disposable files.
set -eu
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export T
mkdir "$T/bin" "$T/binaries"
cp try.sh flash.sh "$T/"
echo LAN_ADDRESS=192.0.2.1/24 > "$T/.env"
echo trial > "$T/binaries/revision"
name="$T/binaries/openwrt-ramips-mt7620-tplink_tl-wpa7510-v2"
echo test-image > "$name-squashfs-sysupgrade.bin"
# Unknown commands fail. Run the load, archive and timer checks against
# fixtures only. No real SSH connection, kexec, reboot or flash is possible.
cat > "$T/bin/ssh" <<'MOCK'
#!/bin/sh
set -eu
for cmd do :; done
cd "$T"
case "$cmd" in
	root@*) exit 0 ;;
	*'command -v kexec'*) exit 0 ;;
	'while read '*)
		[ "$MODE" != root-unreadable ] || exit 255
		echo overlay ;;
	'if [ -e /etc/bcmplcd/param ]'*) echo absent ;;
	'cat > /tmp/kexec.elf'|'cat > /tmp/firmware.bin') cat > upload ;;
	'sha256sum < '*) sha256sum < upload ;;
	'sysupgrade -T '*) exit 0 ;;
	'kexec -l '*)
		kexec() { [ "$MODE" != load-failed ]; }
		cmd=$(printf '%s' "$cmd" | sed 's@/sys/kernel/kexec_loaded@loaded@g;s@/tmp/kexec.elf@upload@g')
		eval "$cmd" ;;
	'rm -f /tmp/kexec.elf') rm -f upload ;;
	'cat > /tmp/kexec.sh')
		sed 's@/sys/kernel/kexec_loaded@loaded@g;s@/etc/init.d/network@network@g' > start ;;
	'setsid sh /tmp/kexec.sh'*)
		[ "$MODE" != unloaded ] || echo 0 > loaded
		sh start ;;
	*'test -s etc/bcmplcd/param'*)
		[ "$MODE" != ssh-failed ] || exit 255
		cmd=$(printf '%s' "$cmd" | sed 's@cd /$@cd "$T"@;s@/tmp/keep.tgz@keep.tgz@g')
		tar() {
			[ "$MODE" != tar-failed ] || return 1
			command tar "$@" || return 1
			if [ "$MODE" = corrupt ] && [ "$1" = -czf ]; then echo changed >> etc/bcmplcd/param; fi
		}
		eval "$cmd" ;;
	'if [ -e /sys/firmware/'*)
		cmd=$(printf '%s' "$cmd" | sed 's@/sys/firmware/devicetree/base/chosen/openwrt,kexec-test@marker@g;s@/tmp/@tmp/@g')
		eval "$cmd" ;;
	'sysupgrade -v '*) echo "$cmd" > flashed ;;
	*'/etc/openwrt_release'*) echo 'trial 0' ;;
	*) echo "Unexpected command: $cmd" >&2; exit 1 ;;
esac
MOCK
chmod +x "$T/bin/ssh"
for tool in wifi network kexec reboot sleep; do
	printf '%s\n' '#!/bin/sh' 'echo "${0##*/} $*" >> "$T/actions"' > "$T/bin/$tool"
	chmod +x "$T/bin/$tool"
done
export PATH="$T/bin:$PATH"
test "$(command -v ssh)" = "$T/bin/ssh"
sed 's@/sys/firmware/devicetree/base/chosen/openwrt,kexec-test@marker@g
	s@/init @init @g;s@/proc/mounts@mounts@g;s@/tmp/@tmp/@g
	s@^setsid sh@sh@;s@ 2>&1 &$@ 2>\&1@' files/etc/uci-defaults/00-kexec-return > "$T/timer"
cd "$T"
mkdir -p tmp etc/bcmplcd
touch init
chmod +x init
param=etc/bcmplcd/param
export MODE
fails() {
	if "$@" > output 2>&1; then echo "Unexpected success: $MODE" >&2; exit 1; fi
}

MODE=unmarked
echo old > "$name-initramfs-kexec.elf"
fails sh try.sh
grep -q 'Missing kexec trial marker' output
echo openwrt,kexec-test > "$name-initramfs-kexec.elf"
for MODE in root-unreadable load-failed zero missing unloaded success; do
	: > actions
	echo 1 > loaded
	case "$MODE" in
		zero) echo 0 > loaded ;;
		missing) rm loaded ;;
	esac
	if [ "$MODE" = success ]; then
		sh try.sh > output
		grep -qx 'kexec -e' actions
	else
		fails sh try.sh
		test ! -s actions
	fi
done
echo "kexec load and final check passed"

for MODE in ssh-failed empty tar-failed corrupt absent; do
	echo pairing > "$param"
	case "$MODE" in
		empty) : > "$param" ;;
		absent) rm "$param" ;;
	esac
	fails sh flash.sh -y
	test ! -e flashed
	if [ "$MODE" != absent ]; then
		fails sh flash.sh -y --no-pairing
		test ! -e flashed
	fi
done
sh flash.sh -y --no-pairing > output
grep -q 'sysupgrade -v -n ' flashed
rm flashed
echo pairing > "$param"
sh flash.sh -y --no-pairing > output
grep -q 'sysupgrade -v -f /tmp/keep.tgz ' flashed
tar -xOzf keep.tgz etc/bcmplcd/param | cmp - "$param"
rm flashed
echo "Pairing backup and first install passed"

: > actions
echo 'tmpfs / tmpfs rw 0 0' > mounts
sh timer
test ! -s actions
touch marker
rm mounts
sh timer 2>/dev/null
test ! -s actions
echo 'overlayfs / overlay rw 0 0' > mounts
sh timer
test ! -s actions
echo 'tmpfs / tmpfs rw 0 0' > mounts
chmod -x init
sh timer
test ! -s actions
chmod +x init
touch tmp/keep
sh timer
grep -qx 'sleep 900' actions
if grep -q reboot actions; then exit 1; fi
rm tmp/keep
sh flash.sh -y > output
test -e tmp/keep
test ! -e tmp/kexec-armed
rm tmp/keep flashed
sh timer
grep -q reboot actions
test -e tmp/kexec-reboot
fails sh flash.sh -y
test ! -e flashed
echo "Trial selection, cancellation and timer/flash exclusion passed"
