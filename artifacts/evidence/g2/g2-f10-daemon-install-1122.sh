#!/bin/bash
# P34WD-40 F10: ONE `fwupdmgr local-install` through the private P34 daemon of the signed 87.16 cabinet onto hub 17ef:1122 only,
# no retry, followed in the SAME script by a cold power cycle and ONE read-only firmware-dump (the C06b post-write check).
#
# Start state (from C06b): both banks of the last known flash parse as 0x8716 and bank1 equals the 87.16 image. The cabinet is the
# SAME version, so it needs --allow-reinstall; the plugin then writes bank1 only (bank1 is not newer than bank2 -> bank1):
# erase 0x0-0x7fff (8 HID commands), write (1 HID command), read-back, one hub reset. The reset of 1122 also drops 1123, 1125, 1126.
# What this proves: the daemon/fwupdmgr path (OnlyTrusted default, test-signed cabinet, private socket, 40 s RemoveDelay,
# fwupdmgr exit code) reaches the same erase + write on 1122 that fwupdtool reached in C06b, and the flash afterwards is as preset.
# What it does NOT prove: an upgrade or downgrade through the daemon (same version), bank-newer-than-bank2 branch,
# interrupted-write recovery, LVFS / release signing (a throw-away TEST certificate is used), the host's ESRT isolation.
# The post-write flash cannot show the write by itself (same data); the HID erase/write counts are the evidence of the write.
#
# NOT AUTHORISED until the owner gives a written one-run authorisation; never started by the agent. Run as the normal user inside tmux.
#   bash g2-f10-daemon-install-1122.sh [--preflight-only]     # preflight: reads only, nothing is sent to the dock
set -u

BUNDLE=/home/gene/p34run/bundle-f10-20261029            # daemon, fwupdmgr, pki (test cert), fwupd.conf, signed cabinets
DUMPB=/home/gene/p34run/bundle-fix2-20261028            # read-only dump tool and dump quirks (as Dump #3 and C06/C06b)
WQUIRKS="$BUNDLE/quirks-f10-1122"                   # 1122 and 4C41 entries only: no other hub is touched
DQUIRKS="$DUMPB/quirks-g2run6"                          # the quirks Dump #3 and C06b used
F10QUIRKS="$BUNDLE/quirks-f10"                          # the six P34 entries of up/p34wd40 (F02/F04); source of truth for the write entries
REF=/home/gene/p34run/f04-baseline-20261029-152326.txt  # topology after the power cycle, F02 topology
REF_SHA=869959e1327a56bf578c141d612d0e50c70bb27e81f2745c610a479b89ba05be
HUB_PATH=1-4.1
HID_PATH=1-4.1.5
HUB_BCD=8716
HUB_VER=87.16
# PID+IC+BONDING instance GUID of the 1122 hub; the cabinet carries the PROJECT GUID
HUB_GUID=86123aec-72f8-5b77-94ff-d07116d47de3
CAB_GUID=7ea0761a-9e0c-5879-b808-e8d9b8beafae
F02_DEVID=a6ac74eb9d266e92632936d19976d755b043b55c
CAB="$BUNDLE/cabs/p34-L2-1122-87.16.cab"
CAB_SHA=3e67381b72ab21ea81825ee74405f096f610245a71a3b210e8021aba8e790bac
PAYLOADS=/home/gene/p34-payloads/dump1122-1121
IMAGE="$PAYLOADS/L2_dev1122_bank1_FW8716.bin"
IMAGE_SIZE=31744
IMAGE_SHA=46db77ac78228fcf3a06177f48132e3d4e695bf7ade35a560a234c9249c588cd
BACKUP="$PAYLOADS/flash-1122-postC06b-full-262144.bin"   # the latest known flash state: the state this run starts from
BACKUP_SHA=e85ff141cc1a655e627a2451532d8b56cd66b1036b5ed6a0d92abe256c7b51e2
ORIG="$PAYLOADS/flash-1122-full-262144.bin"              # Dump #3, before any write
ORIG_SHA=0b8ff597d24fe31cf45c38018b488cf37937062c0fd51a438bfd5240e8f37a9a
POST="$PAYLOADS/flash-1122-postF10-full-262144.bin"
DUMP_SIZE=262144
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-F10-1122.consumed"
LOCK="$STATE/.g2-f10-1122.lock"
REPLUG_MAX_S=100
PRE=0
[ "${1:-}" = "--preflight-only" ] && PRE=1

topo() {
	local d
	for d in /sys/bus/usb/devices/[0-9]*; do
		[ -f "$d/idVendor" ] || continue
		printf '%s %s:%s bcdDevice=%s\n' "$(basename "$d")" "$(cat "$d/idVendor")" \
			"$(cat "$d/idProduct")" "$(cat "$d/bcdDevice" 2>/dev/null)"
	done | LC_ALL=C sort
}

die() { echo "ABORT: $*" >&2; exit 1; }

# Fail-closed: isolated only when the unit is inactive/failed AND masked AND no live fwupd process (zombies hold nothing).
daemon_isolated() {
	local st en
	st=$(systemctl is-active fwupd 2>&1)
	en=$(systemctl is-enabled fwupd 2>&1)
	case "$st" in inactive | failed) ;; *) return 1 ;; esac
	case "$en" in masked | masked-runtime) ;; *) return 1 ;; esac
	ps -C fwupd -o stat= | grep -qv '^Z' && return 1
	return 0
}
DAEMON_MSG="host fwupd daemon is not isolated (needs: inactive and masked, no fwupd process); the owner must isolate it first; the hub was not touched"

for c in flock python3 systemctl sha256sum awk gcab cmp tmux; do command -v "$c" >/dev/null || die "$c is missing"; done

# ---- one-run guard: first thing, before any check or prompt ----
# The marker is created only right before the install starts and is never removed by this script. Once it exists
# (even after Ctrl-C, timeout or a failed run) every later start aborts here; re-arming needs the owner to remove
# it by hand with a new authorisation.
CONSUMED=0
FINISHED=0
MON=
BUS=
DAEMON_PIDFILE=
if [ "$PRE" = 0 ]; then
	[ -n "${TMUX:-}" ] || die "run this inside tmux (the dock power cycle can drop the network); the authorisation is not consumed"
	{ [ -e "$MARKER" ] || [ -L "$MARKER" ]; } && die "the F10 authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another F10 run holds the lock $LOCK"
fi

stop_daemon() {
	[ -n "$DAEMON_PIDFILE" ] && [ -s "$DAEMON_PIDFILE" ] || return 0
	local p
	p=$(cat "$DAEMON_PIDFILE")
	sudo -n kill -TERM "$p" 2>/dev/null
	for _ in $(seq 1 20); do
		sudo -n kill -0 "$p" 2>/dev/null || return 0
		sleep 1
	done
	sudo -n kill -KILL "$p" 2>/dev/null
}
on_exit() {
	local rc=$?
	stop_daemon
	[ -n "$MON" ] && sudo -n pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
	[ "$CONSUMED" = 1 ] && [ "$FINISHED" != 1 ] && echo "ended-without-verdict rc=$rc $(date -Is)" >>"$MARKER"
	[ "$PRE" = 1 ] && [ -n "${OUT:-}" ] && rm -rf "$OUT"
	return 0
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ---- pre-flight: reads only, nothing is sent to the dock ----
( cd "$BUNDLE" && sha256sum -c SHA256SUMS.f10 ) >/dev/null 2>&1 || die "F10 bundle checksum failed"
( cd "$DUMPB" && sha256sum -c SHA256SUMS.fix ) >/dev/null 2>&1 || die "dump bundle checksum failed"
for Qd in "$WQUIRKS" "$DQUIRKS"; do
	( cd "$Qd" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "$Qd checksum failed"
	[ "$(ls "$Qd" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
		|| die "$Qd holds unexpected files"
	[ "$(grep -c '^\[USB' "$Qd/genesys.quirk")" = 2 ] \
		&& grep -q '^\[USB\\VID_17EF&PID_1122\]' "$Qd/genesys.quirk" \
		&& grep -q '^\[USB\\VID_17EF&PID_4C41\]' "$Qd/genesys.quirk" \
		|| die "$Qd/genesys.quirk must hold exactly the 1122 and 4C41 entries"
done
grep -q '^Flags = strict-project-check,hid-transport,require-hid-proxy,single-hid-proxy,dual-image$' "$WQUIRKS/genesys.quirk" || die "1122 write Flags line differs"
grep -q '^RemoveDelay = 40000$' "$WQUIRKS/genesys.quirk" || die "RemoveDelay quirk missing"
grep -q '^Flags = strict-project-check,require-hid-proxy,single-hid-proxy$' "$DQUIRKS/genesys.quirk" || die "1122 dump Flags line differs"
# the write quirks must be the P34 entries of the F10 bundle, otherwise this run would not test the P34 quirk entries
qsec() { awk -v h="$2" '$0 == h { p = 1 } p && /^$/ { exit } p' "$1"; }
for h in '[USB\VID_17EF&PID_1122]' '[USB\VID_17EF&PID_4C41]'; do
	[ -n "$(qsec "$F10QUIRKS/genesys.quirk" "$h")" ] \
		&& [ "$(qsec "$F10QUIRKS/genesys.quirk" "$h")" = "$(qsec "$WQUIRKS/genesys.quirk" "$h")" ] \
		|| die "write quirk entry $h differs from the F10 bundle quirks-f10/genesys.quirk"
done
for f in cfi.quirk genesys-usbhub-fwbank.quirk; do
	cmp -s "$F10QUIRKS/$f" "$WQUIRKS/$f" || die "$f of the write quirks differs from the F10 bundle"
done
# trust configuration: the formal setting, only the test cert in the private pki dir
grep -q '^OnlyTrusted=true$' "$BUNDLE/fwupd.conf" || die "fwupd.conf lacks OnlyTrusted=true"
[ "$(ls "$BUNDLE/pki/fwupd")" = "p34-f04-test.pem" ] || die "pki/fwupd must hold only the test cert"
for p in uefi_capsule uefi_recovery; do
	tr ';=' '\n\n' <"$BUNDLE/fwupd.conf" | grep -qx "$p" || die "fwupd.conf does not disable $p"
done
! tr ';=' '\n\n' <"$BUNDLE/fwupd.conf" | grep -qx genesys || die "fwupd.conf would disable the genesys plugin"
# files
chk() { [ "$(sha256sum "$1" 2>/dev/null | cut -c1-64)" = "$2" ] || die "$3: missing or sha256 differs ($1)"; }
chk "$CAB" "$CAB_SHA" "signed cabinet"
chk "$IMAGE" "$IMAGE_SHA" "87.16 image"
chk "$BACKUP" "$BACKUP_SHA" "C06b dump"
chk "$ORIG" "$ORIG_SHA" "Dump #3"
chk "$REF" "$REF_SHA" "baseline topology"
[ "$(stat -c %s "$IMAGE")" = "$IMAGE_SIZE" ] || die "image has the wrong size"
# start state: both banks of the last known flash hold the 87.16 image, so the install is a same-version rewrite of bank1
cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$BACKUP" || die "the C06b dump does not hold the 87.16 image in bank1"
PT=$(mktemp -d /tmp/f10-parse-XXXXXX)
dd if="$BACKUP" of="$PT/bank2.bin" bs=1 skip=32768 count="$IMAGE_SIZE" status=none
( cd "$DUMPB" && env CACHE_DIRECTORY="$PT/c" STATE_DIRECTORY="$PT/s" FWUPD_LOCALSTATEDIR="$PT/l" FWUPD_DATADIR_QUIRKS="$WQUIRKS" \
	LD_LIBRARY_PATH="$DUMPB/lib" timeout 60 ./fwupdtool --plugins genesys firmware-parse "$PT/bank2.bin" genesys-usbhub ) >"$PT/parse.txt" 2>&1
grep -q '<version_raw>0x8716</version_raw>' "$PT/parse.txt" || { rm -rf "$PT"; die "bank2 of the C06b dump does not parse as 0x8716"; }
rm -rf "$PT"
[ "$(stat -c %s "$BACKUP")" = "$DUMP_SIZE" ] || die "C06b dump has the wrong size"
{ [ -e "$POST" ] || [ -L "$POST" ]; } && die "$POST already exists"
# option names of this fwupdmgr
FH=$(cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdmgr install --help 2>&1)
for o in 'local-install' '--allow-reinstall' '--assume-yes' '--no-reboot-check' '--no-unreported-check' '--no-metadata-check' '--no-remote-check' '--no-device-prompt'; do
	printf '%s\n' "$FH" | grep -q -- "$o" || die "this fwupdmgr has no $o"
done
DH=$(cd "$DUMPB" && LD_LIBRARY_PATH="$DUMPB/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$DH" | grep -q '^  firmware-dump ' || die "the dump fwupdtool has no firmware-dump command"

if [ "$PRE" = 1 ]; then
	OUT=$(mktemp -d /tmp/f04-preflight-XXXXXX)
else
	OUT=/home/gene/p34run/f10-install1122-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$OUT" || die "cannot create $OUT"
fi
# cabinet content (file-only): payload equals the 87.16 image, metainfo carries the 1122 PROJECT GUID and 87.16
mkdir -p "$OUT/cab" && gcab -x -C "$OUT/cab" "$CAB" >/dev/null 2>&1 || die "cannot extract $CAB"
cmp -s "$OUT/cab/firmware.bin" "$IMAGE" || die "the cabinet payload differs from the 87.16 image"
grep -q "<firmware type=\"flashed\">$CAB_GUID</firmware>" "$OUT/cab/firmware.metainfo.xml" || die "cabinet metainfo lacks the 1122 PROJECT GUID"
grep -q "<release .*version=\"$HUB_VER\"" "$OUT/cab/firmware.metainfo.xml" || die "cabinet release version is not $HUB_VER"
# topology: the same-version write must leave it equal to the baseline
LC_ALL=C sort "$REF" >"$OUT/topo-exp.txt"
topo >"$OUT/topo-before.txt"
diff "$OUT/topo-exp.txt" "$OUT/topo-before.txt" >"$OUT/topo-start-diff.txt" \
	|| die "topology differs from the baseline, see $OUT/topo-start-diff.txt (power-cycle the dock and re-read the baseline)"
grep -q "^$HUB_PATH 17ef:1122 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1122 bcd $HUB_BCD"
grep -q "^$HID_PATH 17ef:4c41 " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:4c41"
# expected flash after the write: the C06b dump with bank1 (0x0, $IMAGE_SIZE bytes) replaced by the 87.16 image (= the C06b dump itself)
cp "$BACKUP" "$OUT/expected-post.bin" && chmod u+w "$OUT/expected-post.bin" && dd if="$IMAGE" of="$OUT/expected-post.bin" conv=notrunc status=none \
	&& [ "$(stat -c %s "$OUT/expected-post.bin")" = "$DUMP_SIZE" ] || die "cannot build the expected post-write flash"
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: both bundles, both quirk dirs (write entries equal the F10 bundle's P34 entries), OnlyTrusted + test cert + uefi_capsule/uefi_recovery disabled in the conf, signed cabinet sha256 and content (payload = 87.16 image, PROJECT GUID, 87.16), C06b dump holds the 87.16 image in both banks, fwupdmgr options, baseline sha256 and topology equal, host fwupd isolated, no post-write file exists. Nothing was sent to the dock."
	[ -n "${TMUX:-}" ] || echo "note: \$TMUX is empty; the real run requires tmux."
	exit 0
fi

HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(ps -C fwupd -o pid=,stat= 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
echo "fwupd=$(sha256sum "$BUNDLE/fwupd" | cut -c1-64) fwupdmgr=$(sha256sum "$BUNDLE/fwupdmgr" | cut -c1-64) dump-tool=$(sha256sum "$DUMPB/fwupdtool" | cut -c1-64) cab=$CAB_SHA image=$IMAGE_SHA script=$(sha256sum "$0" | cut -c1-64) hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved F10: ONE fwupdmgr local-install of the TEST-SIGNED cabinet $(basename "$CAB") (sha256 $CAB_SHA, image sha256 $IMAGE_SHA) through the private daemon (OnlyTrusted (default true), uefi_capsule/uefi_recovery disabled, quirks for 1122 + 4C41 only) onto hub 17ef:1122 (HID 4c41) only, with --allow-reinstall (installed 87.16 in both banks, same version). Expected: bank1 only, erase 0x0-0x7fff, write, read-back, one hub reset. If it is interrupted, bank1 may stay invalid; recovery = full dock power cycle, then an external route with the C06b dump (bank2 still holds 87.16). The reset of 1122 also drops 1123, 1125 and 1126 for a moment. Not retried on any failure."
read -r -p "Dock fully power-cycled and topology re-read since the C06b dump (done for the F04 baseline; F04 ended with a dump, so power-cycle again)? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Is an off-host copy of $(basename "$BACKUP") (sha256 ${BACKUP_SHA:0:8}...) stored? Type BACKUPCOPIED: " a
[ "$a" = "BACKUPCOPIED" ] || die "no backup-copy confirmation"
read -r -p "Type WRITE-1122-F10 to send ONE local-install: " a
[ "$a" = "WRITE-1122-F10" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# the hub resets about 5 s after the write ends and may do so after the tool has exited: wait 8 s, then until the topology
# equals the expected one in 3 consecutive reads, at most REPLUG_MAX_S s. Sets WAIT_S, writes $1/topo-after.txt
wait_baseline() {
	local t=8 ok=0
	sleep 8
	while [ $t -lt "$REPLUG_MAX_S" ] && [ $ok -lt 3 ]; do
		topo >"$1/topo-after.txt"
		if diff -q "$OUT/topo-exp.txt" "$1/topo-after.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
		sleep 1
		t=$((t + 1))
	done
	WAIT_S=$t
	topo >"$1/topo-after.txt"
	diff "$OUT/topo-exp.txt" "$1/topo-after.txt" >"$1/topo-ref-after.diff" 2>&1
}

start_usbmon() { # $1 = timeout s, $2 = output file; whole bus, control URBs only: interrupt data of other devices never reaches the disk
	sudo sh -c "exec timeout $1 cat $USBMON/${BUS}u" | awk '$4 ~ /^C[io]:/ { print; fflush() }' >"$2" &
	MON=$!
	sleep 2
	kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null
}

stop_usbmon() {
	sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
	wait "$MON" 2>/dev/null
	MON=
}

# ================= phase 1: the write through the daemon =================
W="$OUT/write"
WORK="$W/work"
SOCK="$WORK/fwupd.sock"
mkdir -p "$WORK/etc/fwupd" "$WORK/etc/pki/fwupd" "$WORK/local" "$WORK/cache" "$WORK/state" || die "cannot create $W"
cp "$BUNDLE/fwupd.conf" "$WORK/etc/fwupd/fwupd.conf" && cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$WORK/etc/pki/fwupd/" || die "cannot prepare the private sysconfdir"

# only these fwupdmgr invocations are possible outside the single local-install below
fm() {
	case "$1" in
	--version | get-plugins | get-devices | get-history) ;;
	*) echo "refused fwupdmgr sub-command: $1" >&2; return 2 ;;
	esac
	sudo env FWUPD_DBUS_SOCKET="$SOCK" LD_LIBRARY_PATH="$BUNDLE/lib" timeout 120 "$BUNDLE/fwupdmgr" "$@" </dev/null
}

START=$(date +%s)
start_usbmon 1500 "$W/usbmon-ctl.txt" || die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
daemon_isolated || die "$DAEMON_MSG; the authorisation is not consumed"
[ "$(cat /sys/bus/usb/devices/$HUB_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HID_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HUB_PATH/busnum 2>&1)" = "$HUB_DEV $HID_DEV $BUS" ] \
	|| die "bus/devnum of the hub or its HID changed since pre-flight; the hub was not touched and the authorisation is not consumed"
topo | diff -q "$OUT/topo-before.txt" - >/dev/null \
	|| die "topology changed since pre-flight; the hub was not touched and the authorisation is not consumed"

# start the private daemon (enumeration sends ISP_ENTER and flash reads, no write); the authorisation is consumed only after the checks below
DAEMON_PIDFILE="$W/daemon.pid"
echo "daemon-start $(date -Is)" >"$W/steps.txt"
sudo sh -c 'echo $$ >"$0"; exec "$@"' "$DAEMON_PIDFILE" \
	env FWUPD_DBUS_SOCKET="$SOCK" FWUPD_POLKIT_NOCHECK=1 FWUPD_SYSCONFDIR="$WORK/etc" \
	FWUPD_LOCALSTATEDIR="$WORK/local" FWUPD_DATADIR_QUIRKS="$WQUIRKS" \
	CACHE_DIRECTORY="$WORK/cache" STATE_DIRECTORY="$WORK/state" \
	LD_LIBRARY_PATH="$BUNDLE/lib" "$BUNDLE/fwupd" -vv >"$W/daemon.log" 2>&1 &
READY=0
for _ in $(seq 1 120); do
	grep -q 'ready for requests' "$W/daemon.log" 2>/dev/null && { READY=1; break; }
	grep -q 'Failed to load daemon' "$W/daemon.log" 2>/dev/null && break
	sleep 1
done
echo "daemon-ready=$READY $(date -Is)" >>"$W/steps.txt"
[ "$READY" = 1 ] || die "the private daemon did not become ready, see $W/daemon.log; no write was sent and the authorisation is not consumed"

fm get-plugins >"$W/get-plugins.txt" 2>&1
fm get-devices --json >"$W/get-devices-pre.json" 2>"$W/get-devices-pre.err"
fm get-devices >"$W/get-devices-pre.txt" 2>&1

# pre-write gate (reads only): plugins as isolated, exactly one device with the 1122 GUID at 87.16, no UEFI device
cat >"$W/check-pre.py" <<'EOF'
import json, re, sys

out, guid, ver, f02id = sys.argv[1:5]
fails = 0


def rec(ok, msg):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + msg)


plug = {}
cur = None
for ln in open(out + "/get-plugins.txt", errors="replace"):
    m = re.match(r"^([a-z0-9_]+):\s*$", ln)
    if m:
        cur = m.group(1)
        plug[cur] = ""
    elif cur:
        plug[cur] += ln
for p in ("uefi_capsule", "uefi_recovery"):
    rec(p in plug and "Disabled" in plug[p], "plugin %s is disabled" % p)
rec("genesys" in plug and "Disabled" not in plug["genesys"], "plugin genesys is enabled")
try:
    devs = json.load(open(out + "/get-devices-pre.json"))["Devices"]
except Exception as e:  # noqa: BLE001
    rec(False, "get-devices JSON unusable: %s" % e)
    sys.exit(1)
rec(not [d for d in devs if d.get("Plugin") in ("uefi_capsule", "uefi_recovery")], "no uefi_capsule / uefi_recovery device in the list")
for d in devs:
    print("INFO device %s %s %s %s" % (d.get("Plugin"), d.get("Name"), d.get("DeviceId"), d.get("Version")))
cand = [d for d in devs if guid in d.get("Guid", [])]
rec(len(cand) == 1, "exactly one device carries the 1122 GUID %s (found %d)" % (guid, len(cand)))
if len(cand) == 1:
    d = cand[0]
    rec(d.get("Plugin") == "genesys", "device plugin %r" % d.get("Plugin"))
    rec(d.get("Version") == ver, "device version %r (expected %s)" % (d.get("Version"), ver))
    rec("updatable" in d.get("Flags", []), "flags %s contain updatable" % d.get("Flags"))
    rec(not d.get("Problems"), "problems %s" % d.get("Problems", []))
    rec(re.fullmatch(r"[0-9a-f]{40}", d.get("DeviceId", "")) is not None, "DeviceId %s is a 40-hex id" % d.get("DeviceId"))
    print("INFO DeviceId %s (F02: %s, %s)" % (d.get("DeviceId"), f02id, "same" if d.get("DeviceId") == f02id else "different"))
    open(out + "/device-id.txt", "w").write(d.get("DeviceId", ""))
sys.exit(1 if fails else 0)
EOF
python3 "$W/check-pre.py" "$W" "$HUB_GUID" "$HUB_VER" "$F02_DEVID" >"$W/check-pre.txt" 2>&1
PRC=$?
echo "pre-check-rc=$PRC $(date -Is)" >>"$W/steps.txt"
if [ "$PRC" != 0 ]; then
	cat "$W/check-pre.txt"
	die "the pre-write gate failed (see $W/check-pre.txt); no write was sent and the authorisation is not consumed; the daemon only enumerated (ISP_ENTER and reads), power-cycle the dock before another try"
fi
DEVID=$(cat "$W/device-id.txt")
[[ "$DEVID" =~ ^[0-9a-f]{40}$ ]] || die "bad device id; the authorisation is not consumed"
# the private daemon is itself a process named fwupd, so only the host unit can be checked here
case "$(systemctl is-active fwupd 2>&1)/$(systemctl is-enabled fwupd 2>&1)" in
inactive/masked* | failed/masked*) ;;
*) die "the host fwupd unit is no longer inactive and masked; the authorisation is not consumed" ;;
esac
[ "$(sha256sum "$CAB" | cut -c1-64)" = "$CAB_SHA" ] || die "cabinet changed; the authorisation is not consumed"

# consume the authorisation; atomic create-exclusive, so a second start cannot pass
( set -C; printf 'consumed %s\nscript_sha256=%s\nimage_sha256=%s\ncab_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\ndevice_id=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$IMAGE_SHA" "$CAB_SHA" "$OUT" "$HUB_DEV" "$HID_DEV" "$DEVID" >"$MARKER" ) 2>/dev/null \
	|| die "cannot create the one-run marker $MARKER; fwupdmgr install was not started"
CONSUMED=1
echo "install-start $(date -Is)" >>"$W/steps.txt"
sudo env FWUPD_DBUS_SOCKET="$SOCK" LD_LIBRARY_PATH="$BUNDLE/lib" timeout 900 "$BUNDLE/fwupdmgr" -v local-install "$CAB" "$DEVID" \
	--allow-reinstall --assume-yes --no-reboot-check --no-unreported-check --no-metadata-check --no-remote-check --no-device-prompt \
	</dev/null >"$W/fwupdmgr-install.log" 2>&1
WRC=$?
echo "exit=$WRC" >"$W/exit-code.txt"
echo "install-exited $WRC $(date -Is)" >>"$MARKER"
echo "install-exited $WRC $(date -Is)" >>"$W/steps.txt"
wait_baseline "$W"
# daemon's view after the replug (reads only), then stop the daemon
fm get-devices --json >"$W/get-devices-post.json" 2>"$W/get-devices-post.err"
fm get-history --json >"$W/get-history.json" 2>"$W/get-history.err"
fm get-history >"$W/get-history.txt" 2>&1
stop_daemon
echo "daemon-stopped $(date -Is)" >>"$W/steps.txt"
stop_usbmon
sudo chown -R "$(id -u):$(id -g)" "$W" 2>/dev/null
journalctl -k --since "@$START" --no-pager >"$W/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$W/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$W/hid-set-report-heads.txt"
awk '$3 == "S" && $4 ~ /^Co:/ { print $6, $7, $8 }' "$W/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$W/co-requests.txt"
pcw() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$W/hid-set-report-heads.txt"; }
N_ERASE=$(pcw '^40830120[0-7]0010000$')
N_WRITE=$(pcw '^408300000000')
N_OTHER=$(( $(pcw '^4083') - N_ERASE - N_WRITE ))
N_ENTER=$(pcw '^40810100')
N_RESET=$(pcw '^40810300')
N_EXIT=$(pcw '^40810200')
POSTVER=$(python3 - "$W/get-devices-post.json" "$HUB_GUID" <<'EOF'
import json, sys
try:
    devs = json.load(open(sys.argv[1]))["Devices"]
    c = [d for d in devs if sys.argv[2] in d.get("Guid", [])]
    print(c[0].get("Version", "?") if len(c) == 1 else "n=%d" % len(c))
except Exception as e:  # noqa: BLE001
    print("unreadable")
EOF
)
# health gate (decides whether the post-write dump may run): fwupdmgr exit 0, hub and HID back, topology equals the baseline
WHEALTH=1
[ "$WRC" = 0 ] && [ ! -s "$W/topo-ref-after.diff" ] && WHEALTH=0
# evidence gate: the HID traffic that proves erase + program ran
WCOUNTS=1
[ "$N_ERASE" = 8 ] && [ "$N_WRITE" = 1 ] && [ "$N_OTHER" = 0 ] && [ "$N_ENTER" -ge 1 ] && [ "$N_RESET" -ge 1 ] && [ "$N_EXIT" = 0 ] && WCOUNTS=0
{
	echo "fwupdmgr local-install exit: $WRC (expected 0)"
	echo "replug wait: ${WAIT_S}s; topology vs baseline: $(wc -l <"$W/topo-ref-after.diff") diff lines (expected 0)"
	echo "version in the daemon after the install: $POSTVER (expected $HUB_VER); bcdDevice after: $(grep "^$HUB_PATH " "$W/topo-after.txt") (expected $HUB_BCD)"
	echo "--- fwupdmgr output (last lines) ---"
	tail -n 12 "$W/fwupdmgr-install.log" | cut -c1-200
	echo "--- engine path in the daemon log (trust, reinstall, version) ---"
	grep -aEi 'trusted|reinstall|downgrad|older|Successfully|ReleaseVersion|update-state|UpdateState' "$W/daemon.log" | sort | uniq -c | head -15 | cut -c1-200
	echo "--- history (UpdateState / version lines) ---"
	grep -aEi 'update state|state|version|plugin' "$W/get-history.txt" | head -12 | cut -c1-200
	echo "kernel usb/xhci error lines (informational, the reset disconnects are expected): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$W/kernel-journal.txt")"
	echo "daemon log error/fail lines: $(grep -aEic 'error|fail' "$W/daemon.log")"
	echo "--- bank decision in the daemon log ---"
	grep -aEi 'bank[12]ver|BackupHubFwBank1|RunningBank|Bank2Addr|UpdateBank' "$W/daemon.log" | sort | uniq -c | head -12 | cut -c1-200
	echo "--- HID command payloads ---"
	echo "erase 4083 0120 s0 01 0000, s = 0..7 (expect 8): $N_ERASE"
	echo "write command 4083 0000 0000 ... (expect 1): $N_WRITE"
	echo "other 4083 payloads (expect 0): $N_OTHER"
	echo "ISP_ENTER 4081 0100 (>=1, enumeration counts too): $N_ENTER   reset 4081 0300 (expect >=1, normally 1): $N_RESET   ISP_EXIT 4081 0200 (expect 0): $N_EXIT"
	echo "flash reads c082 ....: $(pcw '^c082')"
	echo "WRITE HEALTH (fwupdmgr exit 0, topology = baseline): $([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITE EVIDENCE (8 erase + 1 write command, no other 4083, >=1 reset): $([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL)"
} >"$W/verdict.txt" 2>&1
echo "write-phase health=$([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL) evidence=$([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL) $(date -Is)" >>"$MARKER"
cat "$W/verdict.txt"

if [ "$WHEALTH" != 0 ]; then
	( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
	echo "verdict-written $(date -Is)" >>"$MARKER"
	FINISHED=1
	echo "output dir: $OUT"
	echo "STOP: the write phase failed its health gate. Do NOT rerun and do NOT start the post-write dump. Power-cycle the dock, check that 1122 enumerates, report the output dir. Recovery if bank1 is invalid: external route with $BACKUP."
	exit 1
fi

# ================= phase 2: cold power cycle, then the read-only post-write dump =================
echo
echo "Write phase passed its health gate. Now: fully power-cycle the dock (remove all power and the dock's USB link, wait about 10 s, reconnect)."
read -r -p "Dock back after the power cycle? Type COLDCYCLED (the script then re-checks the baseline): " a
[ "$a" = "COLDCYCLED" ] || { echo "no cold-cycle confirmation: the post-write dump was NOT run; the write result above stands"; FINISHED=1; echo "post-dump-skipped $(date -Is)" >>"$MARKER"; exit 1; }
D="$OUT/post"
mkdir -p "$D/work" || die "cannot create $D"
ok=0
for _ in $(seq 1 60); do
	topo >"$D/topo-before.txt"
	if diff -q "$OUT/topo-exp.txt" "$D/topo-before.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
	[ $ok -ge 3 ] && break
	sleep 2
done
if [ $ok -lt 3 ]; then
	diff "$OUT/topo-exp.txt" "$D/topo-before.txt" >"$D/topo-ref-before.diff" 2>&1
	echo "post-dump-skipped: topology does not equal the baseline after the power cycle $(date -Is)" >>"$MARKER"
	FINISHED=1
	echo "STOP: topology does not equal the baseline after the power cycle (see $D/topo-ref-before.diff); the post-write dump was NOT run. Report."
	exit 1
fi
daemon_isolated || { echo "STOP: $DAEMON_MSG; the post-write dump was NOT run"; echo "post-dump-skipped: daemon $(date -Is)" >>"$MARKER"; FINISHED=1; exit 1; }
sudo -v || { echo "STOP: sudo failed; the post-write dump was NOT run"; echo "post-dump-skipped: sudo $(date -Is)" >>"$MARKER"; FINISHED=1; exit 1; }
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
sudo test -r "$USBMON/${BUS}u" || { echo "STOP: usbmon not readable; the post-write dump was NOT run"; echo "post-dump-skipped: usbmon $(date -Is)" >>"$MARKER"; FINISHED=1; exit 1; }

DSTART=$(date +%s)
start_usbmon 300 "$D/usbmon-ctl.txt" || { echo "STOP: usbmon capture is not running; the post-write dump was NOT run"; echo "post-dump-skipped: usbmon-capture $(date -Is)" >>"$MARKER"; FINISHED=1; exit 1; }
echo "post-dump-start $(date -Is)" >>"$MARKER"
sudo env CACHE_DIRECTORY="$D/work/cache" STATE_DIRECTORY="$D/work/state" \
	FWUPD_LOCALSTATEDIR="$D/work/local" FWUPD_DATADIR_QUIRKS="$DQUIRKS" \
	LD_LIBRARY_PATH="$DUMPB/lib" timeout 240 "$DUMPB/fwupdtool" -vv --plugins genesys \
	firmware-dump "$D/flash-1122-post.bin" "$HUB_GUID" </dev/null >"$D/fwupdtool.log" 2>&1
DRC=$?
echo "exit=$DRC" >"$D/exit-code.txt"
echo "post-dump-tool-exited $DRC $(date -Is)" >>"$MARKER"
wait_baseline "$D"
stop_usbmon
sudo chown "$(id -u):$(id -g)" "$D/flash-1122-post.bin" 2>/dev/null
journalctl -k --since "@$DSTART" --no-pager >"$D/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$D/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$D/hid-set-report-heads.txt"
pcd() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$D/hid-set-report-heads.txt"; }
DSIZE=$(stat -c %s "$D/flash-1122-post.bin" 2>/dev/null || echo 0)
DSHA=$(sha256sum "$D/flash-1122-post.bin" 2>/dev/null | cut -c1-64)
DNONFF=$(tr -d '\377' <"$D/flash-1122-post.bin" 2>/dev/null | wc -c)
DFID=$(grep -cE 'Flash ID: +c8 40 12' "$D/fwupdtool.log")
D4083=$(pcd '^4083')
NDIFF=-1
if [ "$DSIZE" = "$DUMP_SIZE" ]; then
	NDIFF=$(cmp -l "$OUT/expected-post.bin" "$D/flash-1122-post.bin" 2>/dev/null | wc -l)
	cmp -l "$OUT/expected-post.bin" "$D/flash-1122-post.bin" 2>/dev/null | awk 'NR == 1 { f = $1 } { l = $1 } END { if (NR) printf "first differing offset (1-based) %d, last %d\n", f, l }' >"$D/cmp-summary.txt"
fi
NORIG=-1
[ "$DSIZE" = "$DUMP_SIZE" ] && NORIG=$(cmp -l "$ORIG" "$D/flash-1122-post.bin" 2>/dev/null | wc -l)
DHEALTH=1
[ "$DRC" = 0 ] && [ "$DSIZE" = "$DUMP_SIZE" ] && [ "$DFID" -ge 1 ] && [ "$DNONFF" -gt 0 ] && [ ! -s "$D/topo-ref-after.diff" ] && [ "$D4083" = 0 ] && DHEALTH=0
SAME=1
# preset criterion: bank1 head equals the 87.16 image and bank2 (0x8000-0xffff) equals the C06b dump
[ "$DSIZE" = "$DUMP_SIZE" ] && cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1122-post.bin" \
	&& cmp -s -i 32768 -n 32768 "$BACKUP" "$D/flash-1122-post.bin" && SAME=0
{
	echo "post-write dump: exit $DRC (expected 0), size $DSIZE (expected $DUMP_SIZE), sha256 $DSHA"
	echo "non-FF bytes: $DNONFF (expected > 0)   'Flash ID: c8 40 12' lines: $DFID (expected >= 1)"
	echo "replug wait: ${WAIT_S}s; topology vs baseline: $(wc -l <"$D/topo-ref-after.diff") diff lines (expected 0)"
	echo "HID SET_REPORT: ISP_ENTER $(pcd '^40810100'), reset $(pcd '^40810300'), erase/write 4083xxxx $D4083 (expected 0)"
	echo "kernel usb/xhci error lines (informational): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$D/kernel-journal.txt")"
	echo "bank1 head equals the 87.16 image: $(cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1122-post.bin" && echo yes || echo NO); bank2 equals the C06b dump: $(cmp -s -i 32768 -n 32768 "$BACKUP" "$D/flash-1122-post.bin" && echo yes || echo NO)"
	echo "information: differing bytes vs the C06b dump (= expected post-write flash, $BACKUP_SHA): $NDIFF $(cat "$D/cmp-summary.txt" 2>/dev/null) (0 = the whole flash is unchanged)"
	echo "information: differing bytes vs the ORIGINAL Dump #3 ($ORIG_SHA): $NORIG"
	echo "POST-DUMP HEALTH: $([ "$DHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITTEN RANGE (bank1 = image, bank2 = C06b dump): $([ "$SAME" = 0 ] && echo PASS || echo FAIL)"
} >"$D/verdict.txt" 2>&1
cat "$D/verdict.txt"
if [ "$DHEALTH" = 0 ]; then
	cp -n "$D/flash-1122-post.bin" "$POST" && chmod 444 "$POST" \
		&& [ "$(sha256sum "$POST" | cut -c1-64)" = "$DSHA" ] \
		&& echo "copy kept outside the repo: $POST" \
		|| echo "WARNING: copy to $POST failed; the dump stays in $D"
fi
FINAL=FAIL
[ "$WHEALTH" = 0 ] && [ "$WCOUNTS" = 0 ] && [ "$DHEALTH" = 0 ] && [ "$SAME" = 0 ] && FINAL=PASS
{
	echo "VERDICT 1122 F10 (fwupdmgr local-install through the private daemon, test-signed 87.16 same-version reinstall + cold cycle + post-write dump, written-range criterion): $FINAL"
	echo "claim boundary: one daemon/fwupdmgr-level cabinet install (OnlyTrusted=true, TEST certificate, --allow-reinstall, same version 87.16) onto 1122, 8 erase + 1 write HID commands, written range as preset. The write itself is shown by the HID counts, not by the flash content (same data). Not claimed: upgrade or downgrade through the daemon, LVFS or release signing, bank-newer-than-bank2 branch, which bank the hub boots, interrupted-write recovery, the host's ESRT isolation, 1123 and 1121 through the daemon."
} | tee "$OUT/verdict-final.txt"
echo "final-verdict $FINAL $(date -Is)" >>"$MARKER"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
echo "output dir: $OUT"
echo "Do NOT rerun. Anything other than PASS means: stop, power-cycle the dock, report."
[ "$FINAL" = PASS ]
