#!/bin/bash
# P34WD-40 F11b: ONE `fwupdmgr update` 88.10 -> 88.17 of hub 17ef:1123 only, through the private P34 daemon, from the local
# SIGNED test remote "p34-test" (the F09 metadata: hw.xml.gz + hw.good.jcat, real P34 releases; the cabinet is downloaded over
# http from 127.0.0.1:18091, which serves ONLY the two 1123 cabinets). No retry. The SAME script then asks for a cold power cycle
# and takes ONE read-only firmware-dump (post-write check).
#
# Start state = the post-F11a dump (flash-1123-postF11a-full-262144.bin): bank1 = the 88.10 image, bank2 = 88.17, bcdDevice 8810
# (1123 and its USB3 half 1126). The daemon must offer exactly one upgrade, 88.17, flag is-upgrade, from p34-test. NO --force,
# NO --allow-reinstall, NO --allow-older. Expected writes (as C05b/F11a): erase 0x0-0x7fff (8 HID commands), write (1), read-back,
# one hub reset; bcdDevice 8817 afterwards; the flash is then EXACTLY the post-F10 dump again (bank2 and everything above 0x7c00
# unchanged).
# What this proves: a user-level upgrade through the daemon (OnlyTrusted=true, remote + signature + version selection, is-upgrade
# flag, private socket, 40 s RemoveDelay) writes bank1 only and the flash afterwards is as preset (= the pre-F11 state).
# What it does NOT prove: LVFS / release signing (a throw-away TEST certificate), interrupted-write recovery, which bank the hub
# boots, the host's ESRT isolation, 1122 and 1121, the unexplained hub-side change of the upper flash slots (any change outside
# bank1 FAILS this script).
#
# NOT AUTHORISED until the owner gives a written one-run authorisation; never started by the agent. Run as the normal user inside tmux.
#   bash g2-f11b-daemon-upgrade-1123.sh [--preflight-only]     # preflight: reads only, nothing is sent to the dock
set -u

BUNDLE=/home/gene/p34run/bundle-f10-20261029            # daemon, fwupdmgr, pki (test cert), fwupd.conf, signed cabinets
DUMPB=/home/gene/p34run/bundle-fix2-20261028            # read-only dump tool and dump quirks (as Dump #1 and C05/C05b)
WQUIRKS="$BUNDLE/quirks-f10-1123"                   # 1123 and 4C42 entries only: no other hub is touched
DQUIRKS="$DUMPB/quirks-g2dump1123"
F10QUIRKS="$BUNDLE/quirks-f10"                          # the six P34 entries of up/p34wd40 (F02/F10); source of truth for the write entries
META=/home/gene/p34run/f09-20261030-093432/hw-metadata  # F09 metadata of the real releases: hw.xml.gz, hw.good.jcat (+ hw.xml, SHA256SUMS)
REMOTE=p34-test
PORT=18091
REF=/home/gene/p34run/f04-baseline-20261029-152326.txt  # baseline topology = the expected topology AFTER the upgrade (1123 and 1126 at 8817)
REF_SHA=869959e1327a56bf578c141d612d0e50c70bb27e81f2745c610a479b89ba05be
HUB_PATH=1-4.1.2
HID_PATH=1-4.1.2.4
HUB_BCD=8810
HUB_VER=88.10
TARGET_BCD=8817
TARGET_VER=88.17
# PID+IC+BONDING instance GUID of the 1123 hub; the cabinet carries the PROJECT GUID
HUB_GUID=902a9f13-d633-5b5a-8b97-38f577769599
CAB_GUID=9a0bece0-69e7-5489-a218-6645fb94f72d
F02_DEVID=5ed6bd98b7284f70c849a63dae6dd2d2bc78b938
CAB="$BUNDLE/cabs/p34-L3-1123-88.17.cab"            # the release the daemon must download and install (upgrade target)
CAB_SHA=f20785c7721ac6b8b4e9c592f5b5809cb210d6b8eb94f9289125032d62bdaf0d
CAB10="$BUNDLE/cabs/p34-L3-1123-88.10.cab"          # the start version; served, but must NOT be downloaded by F11b
CAB10_SHA=2a34eb23ef5d7a568614bf9de8849713c13bb035230fadfe6a06314ff2dfec7b
PAYLOADS=/home/gene/p34-payloads/dump1123
IMAGE="$PAYLOADS/L3_dev1123_bank1_FW8817.bin"        # 88.17 bank1 image = payload of $CAB (upgrade target)
IMAGE_SIZE=31744
IMAGE_SHA=42ba39a96f7b1899f6b2f91b360fd3a34efd4dcfd1964f1a514c404c1e18c271
IMAGE10="/home/gene/p34-payloads/Hub/HubFW/GL3523-OTY50__LNV_P34WD-40_L3_FW8810.bin"   # 88.10 vendor image = payload of $CAB10 = bank1 at start
IMAGE10_SHA=cf5f204e7da65ba9045d0ff58f0ebad86feaaeefe3becb85cc6eafebe6599b85
IMAGE2="$PAYLOADS/L3_dev1123_bank2_FW8817.bin"          # 88.17 bank2 image (start state and end state)
BACKUP="$PAYLOADS/flash-1123-postF11a-full-262144.bin"   # the start state of this run (owner-run F11a post-write dump)
BACKUP_SHA=c809253f8392b790fef5a44f78938421a75ae17ff85acf9444eaa8a04caa8e0e
BACKUP_F10="$PAYLOADS/flash-1123-postF10-full-262144.bin"   # the pre-F11 flash state = the expected end state of this run
F10_SHA=8c44d6b1525c027553bb117b962c25d9c315eb2df698130d11d702f1c078afe2
RESTORE_SCRIPT="$(dirname "$(readlink -f "$0")")/g2-c05b-restore-1123.sh"   # the proven restore route (fwupdtool write of the 88.17 image)
ORIG="$PAYLOADS/flash-1123-full-262144.bin"              # Dump #1, before any write
ORIG_SHA=e2e48fc73791a41616e6f648ecdb843384319f3820e3b1f70773d69a0cfd127c
POST="$PAYLOADS/flash-1123-postF11b-full-262144.bin"
DUMP_SIZE=262144
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-F11B-1123.consumed"
LOCK="$STATE/.g2-f11b-1123.lock"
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

for c in flock python3 systemctl sha256sum awk gcab cmp tmux ss; do command -v "$c" >/dev/null || die "$c is missing"; done

# ---- one-run guard: first thing, before any check or prompt ----
# The marker is created only right before the update starts and is never removed by this script. Once it exists
# (even after Ctrl-C, timeout or a failed run) every later start aborts here; re-arming needs the owner to remove
# it by hand with a new authorisation.
CONSUMED=0
FINISHED=0
MON=
BUS=
DAEMON_PIDFILE=
HTTP_PID=
if [ "$PRE" = 0 ]; then
	[ -n "${TMUX:-}" ] || die "run this inside tmux (the dock power cycle can drop the network); the authorisation is not consumed"
	{ [ -e "$MARKER" ] || [ -L "$MARKER" ]; } && die "the F11b authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another F11b run holds the lock $LOCK"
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
	[ -n "$HTTP_PID" ] && kill "$HTTP_PID" 2>/dev/null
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
		&& grep -q '^\[USB\\VID_17EF&PID_1123\]' "$Qd/genesys.quirk" \
		&& grep -q '^\[USB\\VID_17EF&PID_4C42\]' "$Qd/genesys.quirk" \
		|| die "$Qd/genesys.quirk must hold exactly the 1123 and 4C42 entries"
done
grep -q '^Flags = strict-project-check,hid-transport,require-hid-proxy,single-hid-proxy,dual-image$' "$WQUIRKS/genesys.quirk" || die "1123 write Flags line differs"
grep -q '^RemoveDelay = 40000$' "$WQUIRKS/genesys.quirk" || die "RemoveDelay quirk missing"
grep -q '^Flags = strict-project-check,require-hid-proxy,single-hid-proxy$' "$DQUIRKS/genesys.quirk" || die "1123 dump Flags line differs"
# the write quirks must be the P34 entries of the F10 bundle, otherwise this run would not test the P34 quirk entries
qsec() { awk -v h="$2" '$0 == h { p = 1 } p && /^$/ { exit } p' "$1"; }
for h in '[USB\VID_17EF&PID_1123]' '[USB\VID_17EF&PID_4C42]'; do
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
chk "$CAB" "$CAB_SHA" "signed 88.17 cabinet (target)"
chk "$CAB10" "$CAB10_SHA" "signed 88.10 cabinet (start version, must not be downloaded)"
chk "$IMAGE" "$IMAGE_SHA" "88.17 image (target)"
chk "$IMAGE10" "$IMAGE10_SHA" "88.10 image (start)"
chk "$BACKUP" "$BACKUP_SHA" "post-F11a dump"
chk "$BACKUP_F10" "$F10_SHA" "post-F10 dump"
chk "$ORIG" "$ORIG_SHA" "Dump #1"
chk "$REF" "$REF_SHA" "baseline topology"
[ "$(stat -c %s "$IMAGE")" = "$IMAGE_SIZE" ] || die "image has the wrong size"
[ -f "$RESTORE_SCRIPT" ] || die "restore route script missing: $RESTORE_SCRIPT"
# metadata of the signed test remote (F09): checksums, and the two 1123 releases point at exactly the two cabinets above
( cd "$META" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "metadata checksum failed in $META"
python3 - "$META/hw.xml" "$PORT" "$CAB10_SHA" "$CAB_SHA" <<'PY' || die "the F09 metadata does not carry the expected 1123 releases (88.10 -> $CAB10_SHA, 88.17 -> $CAB_SHA, http://127.0.0.1:$PORT/)"
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
port, s10, s17 = sys.argv[2:5]
got = {}
for c in root.iter("component"):
    if ".L3." not in (c.findtext("id") or ""):
        continue
    for r in c.iter("release"):
        sha = [x.text for x in r.iter("checksum") if x.get("target") == "container" and len(x.text or "") == 64]
        got[r.get("version")] = (r.findtext("location"), sha[0] if sha else None)
exp = {"88.10": ("http://127.0.0.1:%s/p34-L3-1123-88.10.cab" % port, s10), "88.17": ("http://127.0.0.1:%s/p34-L3-1123-88.17.cab" % port, s17)}
sys.exit(0 if got == exp else 1)
PY
# start state: bank1 of the post-F11a dump holds the 88.10 image, bank2 the 88.17 image; the post-F10 dump is the expected end state
cmp -s -n "$IMAGE_SIZE" "$IMAGE10" "$BACKUP" || die "the post-F11a dump does not hold the 88.10 image in bank1"
cmp -s -i 32768:0 -n "$IMAGE_SIZE" "$BACKUP" "$IMAGE2" || die "the post-F11a dump does not hold the 88.17 image in bank2"
[ "$(stat -c %s "$BACKUP")" = "$DUMP_SIZE" ] || die "post-F11a dump has the wrong size"
cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$BACKUP_F10" || die "the post-F10 dump does not hold the 88.17 image in bank1"
cmp -s -i "$IMAGE_SIZE" -n "$((DUMP_SIZE - IMAGE_SIZE))" "$BACKUP" "$BACKUP_F10" || die "post-F11a and post-F10 dumps differ outside bank1"
{ [ -e "$POST" ] || [ -L "$POST" ]; } && die "$POST already exists"
# option names of this fwupdmgr (the update command; no --force / --allow-reinstall / --allow-older is used)
FH=$(cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdmgr update --help 2>&1)
for o in 'update' '--assume-yes' '--no-reboot-check' '--no-unreported-check' '--no-metadata-check' '--no-remote-check' '--no-device-prompt'; do
	printf '%s\n' "$FH" | grep -q -- "$o" || die "this fwupdmgr has no $o"
done
DH=$(cd "$DUMPB" && LD_LIBRARY_PATH="$DUMPB/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$DH" | grep -q '^  firmware-dump ' || die "the dump fwupdtool has no firmware-dump command"
# the local http server needs its port
ss -ltn 2>/dev/null | awk '{ print $4 }' | grep -q ":$PORT\$" && die "TCP port $PORT is already in use"

if [ "$PRE" = 1 ]; then
	OUT=$(mktemp -d /tmp/f04-preflight-XXXXXX)
else
	OUT=/home/gene/p34run/f11a-update1123-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$OUT" || die "cannot create $OUT"
fi
# cabinet content (file-only): payload equals the 88.17 image, metainfo carries the 1123 PROJECT GUID and 88.17; the start-version cabinet likewise for 88.10
mkdir -p "$OUT/cab" "$OUT/cab10" && gcab -x -C "$OUT/cab" "$CAB" >/dev/null 2>&1 && gcab -x -C "$OUT/cab10" "$CAB10" >/dev/null 2>&1 || die "cannot extract the cabinets"
cmp -s "$OUT/cab/firmware.bin" "$IMAGE" || die "the 88.17 cabinet payload differs from the 88.17 image"
cmp -s "$OUT/cab10/firmware.bin" "$IMAGE10" || die "the 88.10 cabinet payload differs from the 88.10 image"
grep -q "<firmware type=\"flashed\">$CAB_GUID</firmware>" "$OUT/cab/firmware.metainfo.xml" || die "cabinet metainfo lacks the 1123 PROJECT GUID"
grep -q "<firmware type=\"flashed\">$CAB_GUID</firmware>" "$OUT/cab10/firmware.metainfo.xml" || die "start-version cabinet metainfo lacks the 1123 PROJECT GUID"
grep -q "<release .*version=\"$TARGET_VER\"" "$OUT/cab/firmware.metainfo.xml" || die "cabinet release version is not $TARGET_VER"
grep -q "<release .*version=\"$HUB_VER\"" "$OUT/cab10/firmware.metainfo.xml" || die "start-version cabinet release version is not $HUB_VER"
# topology: before the write it must equal the baseline with 1123 and 1126 at bcdDevice $HUB_BCD; after the write it must equal the baseline (both at $TARGET_BCD)
LC_ALL=C sort "$REF" >"$OUT/topo-exp-post.txt"
sed -e "s/^$HUB_PATH 17ef:1123 bcdDevice=$TARGET_BCD\$/$HUB_PATH 17ef:1123 bcdDevice=$HUB_BCD/" -e "s/^2-4.1.2 17ef:1126 bcdDevice=$TARGET_BCD\$/2-4.1.2 17ef:1126 bcdDevice=$HUB_BCD/" "$OUT/topo-exp-post.txt" >"$OUT/topo-exp.txt"
[ "$(diff "$OUT/topo-exp.txt" "$OUT/topo-exp-post.txt" | grep -c '^[<>]')" = 4 ] || die "cannot derive the expected pre-upgrade topology from the baseline"
topo >"$OUT/topo-before.txt"
diff "$OUT/topo-exp.txt" "$OUT/topo-before.txt" >"$OUT/topo-start-diff.txt" \
	|| die "topology differs from the baseline, see $OUT/topo-start-diff.txt (power-cycle the dock and re-read the baseline)"
grep -q "^$HUB_PATH 17ef:1123 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1123 bcd $HUB_BCD"
grep -q "^$HID_PATH 17ef:4c42 " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:4c42"
# expected flash after the write: the start dump with bank1 (0x0, $IMAGE_SIZE bytes) replaced by the 88.17 image = the post-F10 dump
cp "$BACKUP" "$OUT/expected-post.bin" && chmod u+w "$OUT/expected-post.bin" && dd if="$IMAGE" of="$OUT/expected-post.bin" conv=notrunc status=none \
	&& [ "$(stat -c %s "$OUT/expected-post.bin")" = "$DUMP_SIZE" ] || die "cannot build the expected post-write flash"
[ "$(cmp -l "$BACKUP" "$OUT/expected-post.bin" | wc -l)" = 23338 ] || die "expected post-write flash differs from the start dump in an unexpected number of bytes (C05 measured 23338)"
[ "$(cmp -l "$BACKUP" "$OUT/expected-post.bin" | wc -l)" = 23338 ] || die "expected flash differs from the start dump in an unexpected number of bytes"
cmp -s "$OUT/expected-post.bin" "$BACKUP_F10" || die "the expected post-upgrade flash is not the post-F10 dump"
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: bundles, quirk dirs (write entries equal the F10 bundle's P34 entries), OnlyTrusted + test cert + uefi_capsule/uefi_recovery disabled, both cabinets (sha256, payload = image, PROJECT GUID, version), F09 metadata (checksums; 88.10 and 88.17 locations and sha256 = the two cabinets), start dump (post-F11a: bank1 = 88.10, bank2 = 88.17; expected end state = the post-F10 dump), Dump #1 sha, baseline sha256 and topology equal the baseline with 1123 and 1126 at bcdDevice $HUB_BCD, expected post-write flash (23338 bytes differ from the start dump, equals the post-F10 dump), fwupdmgr update options, restore route script present, TCP port $PORT free, host fwupd isolated, no post-write file exists. Nothing was sent to the dock."
	[ -n "${TMUX:-}" ] || echo "note: \$TMUX is empty; the real run requires tmux."
	exit 0
fi

HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(ps -C fwupd -o pid=,stat= 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
echo "fwupd=$(sha256sum "$BUNDLE/fwupd" | cut -c1-64) fwupdmgr=$(sha256sum "$BUNDLE/fwupdmgr" | cut -c1-64) dump-tool=$(sha256sum "$DUMPB/fwupdtool" | cut -c1-64) cab=$CAB_SHA image=$IMAGE_SHA script=$(sha256sum "$0" | cut -c1-64) hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved F11b: ONE fwupdmgr update 88.10 -> 88.17 of hub 17ef:1123 (HID 4c42) only, through the private daemon (OnlyTrusted=true, remote $REMOTE = local signed F09 metadata, cabinet $(basename "$CAB") sha256 $CAB_SHA served from 127.0.0.1:$PORT, image sha256 $IMAGE_SHA, uefi_capsule/uefi_recovery disabled, quirks for 1123 + 4C42 only). No --force, no --allow-reinstall. Expected: bank1 only, erase 0x0-0x7fff, write, read-back, one hub reset, bcdDevice 8817; bank2 and all flash above 0x7c00 unchanged. If it is interrupted, bank1 may stay invalid; recovery = full dock power cycle, then an external route with the 88.17 image ($(basename "$RESTORE_SCRIPT"); bank2 still holds 88.17). Not retried on any failure."
read -r -p "Dock fully power-cycled and topology re-read since the F11a post-write dump? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Is an off-host copy of $(basename "$BACKUP") (sha256 ${BACKUP_SHA:0:8}...) AND of $(basename "$ORIG") (Dump #1, ${ORIG_SHA:0:8}...) stored? Type BACKUPCOPIED: " a
[ "$a" = "BACKUPCOPIED" ] || die "no backup-copy confirmation"
read -r -p "Type WRITE-1123-F11B to send ONE upgrade: " a
[ "$a" = "WRITE-1123-F11B" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# the hub resets about 5 s after the write ends and may do so after the tool has exited: wait 8 s, then until the topology
# equals the expected one in 3 consecutive reads, at most REPLUG_MAX_S s. Sets WAIT_S, writes $1/topo-after.txt
wait_baseline() {
	local t=8 ok=0
	sleep 8
	while [ $t -lt "$REPLUG_MAX_S" ] && [ $ok -lt 3 ]; do
		topo >"$1/topo-after.txt"
		if diff -q "$OUT/topo-exp-post.txt" "$1/topo-after.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
		sleep 1
		t=$((t + 1))
	done
	WAIT_S=$t
	topo >"$1/topo-after.txt"
	diff "$OUT/topo-exp-post.txt" "$1/topo-after.txt" >"$1/topo-ref-after.diff" 2>&1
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
mkdir -p "$WORK/etc/fwupd/remotes.d" "$WORK/etc/pki/fwupd" "$WORK/etc/pki/fwupd-metadata" "$WORK/local" "$WORK/cache" "$WORK/state" "$OUT/serve" || die "cannot create $W"
cp "$BUNDLE/fwupd.conf" "$WORK/etc/fwupd/fwupd.conf" && cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$WORK/etc/pki/fwupd/" \
	&& cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$WORK/etc/pki/fwupd-metadata/" || die "cannot prepare the private sysconfdir"
cat >"$WORK/etc/fwupd/remotes.d/$REMOTE.conf" <<EOF || die "cannot write the remote config"
[fwupd Remote]
Enabled=true
Title=P34 F11b local signed test remote
Keyring=jcat
MetadataURI=http://127.0.0.1:$PORT/hw.xml.gz
FirmwareBaseURI=http://127.0.0.1:$PORT
ApprovalRequired=false
EOF
# the local server serves ONLY the two 1123 cabinets (copies, sha256 re-checked)
cp "$CAB" "$CAB10" "$OUT/serve/" && chmod 444 "$OUT/serve"/*.cab || die "cannot stage the cabinets"
[ "$(sha256sum "$OUT/serve/$(basename "$CAB")" | cut -c1-64)" = "$CAB_SHA" ] && [ "$(sha256sum "$OUT/serve/$(basename "$CAB10")" | cut -c1-64)" = "$CAB10_SHA" ] || die "staged cabinets differ"
[ "$(ls "$OUT/serve" | wc -l)" = 2 ] || die "the serve dir must hold exactly the two cabinets"

# only these fwupdmgr invocations are possible outside the single update below
fm() {
	case "$1" in
	--version | get-plugins | get-devices | get-history | get-remotes) ;;
	refresh)
		[ "$#" = 5 ] && [ "$2" = "--force" ] && [ "$3" = "$META/hw.xml.gz" ] && [ "$4" = "$META/hw.good.jcat" ] && [ "$5" = "$REMOTE" ] \
			|| { echo "refused: $*" >&2; return 2; } ;;
	get-releases | get-upgrades)
		[ "$#" -ge 2 ] && [[ "$2" =~ ^[0-9a-f]{40}$ ]] || { echo "refused device id: ${2:-}" >&2; return 2; } ;;
	*) echo "refused fwupdmgr sub-command: $1" >&2; return 2 ;;
	esac
	sudo env FWUPD_DBUS_SOCKET="$SOCK" LD_LIBRARY_PATH="$BUNDLE/lib" NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost timeout 120 "$BUNDLE/fwupdmgr" "$@" </dev/null
}

START=$(date +%s)
start_usbmon 1500 "$W/usbmon-ctl.txt" || die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
daemon_isolated || die "$DAEMON_MSG; the authorisation is not consumed"
[ "$(cat /sys/bus/usb/devices/$HUB_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HID_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HUB_PATH/busnum 2>&1)" = "$HUB_DEV $HID_DEV $BUS" ] \
	|| die "bus/devnum of the hub or its HID changed since pre-flight; the hub was not touched and the authorisation is not consumed"
topo | diff -q "$OUT/topo-before.txt" - >/dev/null \
	|| die "topology changed since pre-flight; the hub was not touched and the authorisation is not consumed"

# start the local http server (loopback only, the two cabinets only), then the private daemon (enumeration sends ISP_ENTER and flash reads, no write); the authorisation is consumed only after the checks below
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$OUT/serve" >"$W/www.log" 2>&1 &
HTTP_PID=$!
sleep 1
kill -0 "$HTTP_PID" 2>/dev/null || die "the local http server did not start; the hub was not touched and the authorisation is not consumed"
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

# pre-write gate (reads only): plugins as isolated, exactly one device with the 1123 GUID at 88.10, no UEFI device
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
rec(len(cand) == 1, "exactly one device carries the 1123 GUID %s (found %d)" % (guid, len(cand)))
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

# remote gate (no hub I/O): load the signed local test remote from the F09 files and check what the daemon offers to THIS device
fm refresh --force "$META/hw.xml.gz" "$META/hw.good.jcat" "$REMOTE" >"$W/refresh.txt" 2>&1
echo "refresh-rc=$? $(date -Is)" >>"$W/steps.txt"
fm get-remotes --json >"$W/get-remotes.json" 2>"$W/get-remotes.err"
fm get-releases "$DEVID" --json >"$W/releases-pre.json" 2>"$W/releases-pre.err"
fm get-upgrades "$DEVID" --json >"$W/upgrades-pre.json" 2>"$W/upgrades-pre.err"
cat >"$W/check-rel.py" <<'EOF'
import json, sys

mode, path, remote = sys.argv[1:4]
want = sys.argv[4:]  # "version[flag,flag]" entries that must be present, others must not exist when mode is exact


def rels(p):
    out = []
    try:
        d = json.load(open(p))
    except Exception:  # noqa: BLE001
        return out

    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                if k == "Releases" and isinstance(v, list):
                    out.extend(r for r in v if isinstance(r, dict) and "Version" in r)
                else:
                    walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)

    walk(d)
    return out


r = rels(path)
fails = 0


def rec(ok, msg):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + msg)


for x in r:
    print("INFO release %s remote=%s flags=%s" % (x.get("Version"), x.get("RemoteId"), x.get("Flags")))
rec(all(x.get("RemoteId") == remote for x in r), "every release comes from remote %s" % remote)
if mode == "pre-releases":  # at 88.10: 88.17 is the one and only upgrade, nothing is older, no downgrade
    up = [x for x in r if "is-upgrade" in (x.get("Flags") or [])]
    dn = [x for x in r if "is-downgrade" in (x.get("Flags") or [])]
    rec([x["Version"] for x in up] == ["88.17"], "exactly one upgrade release, 88.17: %s" % [x["Version"] for x in up])
    rec(up and "trusted-metadata" in (up[0].get("Flags") or []), "the upgrade release carries trusted-metadata")
    rec(not dn, "no downgrade release is offered at 88.10: %s" % [x["Version"] for x in dn])
    rec(sorted(x["Version"] for x in r) == ["88.10", "88.17"], "only the two 1123 releases are listed: %s" % sorted(x["Version"] for x in r))
elif mode == "pre-upgrades":
    rec([x["Version"] for x in r] == ["88.17"], "get-upgrades offers exactly 88.17 at 88.10: %s" % [x["Version"] for x in r])
elif mode == "post-upgrades":  # at 88.17 again: nothing newer
    rec(not r, "get-upgrades offers nothing at 88.17: %s" % [x["Version"] for x in r])
sys.exit(1 if fails else 0)
EOF
{
	echo "--- refresh (rc and output) ---"; cat "$W/refresh.txt"
	echo "--- remote gate ---"
	python3 "$W/check-rel.py" pre-releases "$W/releases-pre.json" "$REMOTE"; r1=$?
	python3 "$W/check-rel.py" pre-upgrades "$W/upgrades-pre.json" "$REMOTE"; r2=$?
	grep -Eq "\"Id\"[[:space:]]*:[[:space:]]*\"$REMOTE\"" "$W/get-remotes.json" && echo "PASS remote $REMOTE is configured" || { echo "FAIL remote $REMOTE is not listed"; r3=1; }
	[ "$r1" = 0 ] && [ "$r2" = 0 ] && [ "${r3:-0}" = 0 ]
} >"$W/check-remote.txt" 2>&1
RRC=$?
echo "remote-gate-rc=$RRC $(date -Is)" >>"$W/steps.txt"
if [ "$RRC" != 0 ]; then
	cat "$W/check-remote.txt"
	die "the remote gate failed (see $W/check-remote.txt); no write was sent and the authorisation is not consumed; the daemon only enumerated (ISP_ENTER and reads), power-cycle the dock before another try"
fi

# consume the authorisation; atomic create-exclusive, so a second start cannot pass
( set -C; printf 'consumed %s\nscript_sha256=%s\nimage_sha256=%s\ncab_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\ndevice_id=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$IMAGE_SHA" "$CAB_SHA" "$OUT" "$HUB_DEV" "$HID_DEV" "$DEVID" >"$MARKER" ) 2>/dev/null \
	|| die "cannot create the one-run marker $MARKER; fwupdmgr update was not started"
CONSUMED=1
echo "update-start $(date -Is)" >>"$W/steps.txt"
FLAGS="--assume-yes --no-reboot-check --no-unreported-check --no-metadata-check --no-remote-check --no-device-prompt"   # exactly the flags of g2-f11-offline.sh
echo "CMD fwupdmgr -v update $FLAGS $DEVID" >"$W/command.txt"
sudo env FWUPD_DBUS_SOCKET="$SOCK" LD_LIBRARY_PATH="$BUNDLE/lib" NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost \
	timeout 900 "$BUNDLE/fwupdmgr" -v update $FLAGS "$DEVID" </dev/null >"$W/fwupdmgr-update.log" 2>&1
WRC=$?
echo "exit=$WRC" >"$W/exit-code.txt"
echo "update-exited $WRC $(date -Is)" >>"$MARKER"
echo "update-exited $WRC $(date -Is)" >>"$W/steps.txt"
wait_baseline "$W"
# daemon's view after the replug (reads only), then stop the daemon
fm get-devices --json >"$W/get-devices-post.json" 2>"$W/get-devices-post.err"
fm get-releases "$DEVID" --json >"$W/releases-post.json" 2>"$W/releases-post.err"
fm get-upgrades "$DEVID" --json >"$W/upgrades-post.json" 2>"$W/upgrades-post.err"
fm get-history --json >"$W/get-history.json" 2>"$W/get-history.err"
fm get-history >"$W/get-history.txt" 2>&1
python3 "$W/check-rel.py" post-upgrades "$W/upgrades-post.json" "$REMOTE" >"$W/check-post-view.txt" 2>&1
POSTVIEW=$?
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
# every 4083 (erase/write) command must go to the 1123 HID device (devnum $HID_DEV) and to no other device
awk -v h="$HID_DEV" '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" && ($13 $14) ~ /^4083/ { split($4, a, ":"); if (a[3] + 0 != h + 0) n++ } END { print n + 0 }' "$W/usbmon-ctl.txt" >"$W/4083-other-device.txt"
N_OTHERDEV=$(cat "$W/4083-other-device.txt")
N_ENTER=$(pcw '^40810100')
N_RESET=$(pcw '^40810300')
N_EXIT=$(pcw '^40810200')
N_GET_TARGET=$(grep -c "GET /$(basename "$CAB") " "$W/www.log")
N_GET_RESTORE=$(grep -c "GET /$(basename "$CAB10") " "$W/www.log")
N_GET_OTHER=$(grep -c 'GET ' "$W/www.log")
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
# health gate (decides whether the post-write dump may run): fwupdmgr exit 0, hub and HID back, topology equals the baseline, daemon reads 88.17
WHEALTH=1
[ "$WRC" = 0 ] && [ ! -s "$W/topo-ref-after.diff" ] && [ "$POSTVER" = "$TARGET_VER" ] && WHEALTH=0
# evidence gate: the HID traffic that proves erase + program ran, only on the 1123 HID, and the remote download of exactly the 88.17 cabinet
WCOUNTS=1
[ "$N_ERASE" = 8 ] && [ "$N_WRITE" = 1 ] && [ "$N_OTHER" = 0 ] && [ "$N_OTHERDEV" = 0 ] && [ "$N_ENTER" -ge 1 ] && [ "$N_RESET" -ge 1 ] && [ "$N_EXIT" = 0 ] \
	&& [ "$N_GET_TARGET" = 1 ] && [ "$N_GET_RESTORE" = 0 ] && [ "$N_GET_OTHER" = 1 ] && WCOUNTS=0
{
	echo "command: $(cat "$W/command.txt")"
	echo "fwupdmgr update exit: $WRC (expected 0)"
	echo "replug wait: ${WAIT_S}s; topology vs the expected post-update topology (baseline, 1123 and 1126 at bcdDevice $TARGET_BCD): $(grep -c '^[<>]' "$W/topo-ref-after.diff") differing lines (expected 0)"
	echo "version in the daemon after the update: $POSTVER (expected $TARGET_VER); bcdDevice after: $(grep "^$HUB_PATH " "$W/topo-after.txt") (expected bcdDevice=$TARGET_BCD)"
	echo "--- fwupdmgr output (last lines) ---"
	tail -n 12 "$W/fwupdmgr-update.log" | cut -c1-200
	echo "--- remote download (local http server log: cabinet GETs; expect 88.17 once, 88.10 never, no other request) ---"
	echo "GET $(basename "$CAB"): $N_GET_TARGET   GET $(basename "$CAB10"): $N_GET_RESTORE   all GETs: $N_GET_OTHER"
	echo "--- engine path in the daemon log (trust, update, version) ---"
	grep -aEi 'trusted|reinstall|downgrad|older|Successfully|ReleaseVersion|update-state|UpdateState' "$W/daemon.log" | sort | uniq -c | head -15 | cut -c1-200
	echo "--- history (UpdateState / version / remote lines) ---"
	grep -aEi 'update state|state|version|plugin|remote' "$W/get-history.txt" | head -14 | cut -c1-200
	echo "--- daemon view after the replug (same daemon run, before the cold cycle) ---"
	cat "$W/check-post-view.txt"
	echo "kernel usb/xhci error lines (informational, the reset disconnects are expected): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$W/kernel-journal.txt")"
	echo "daemon log error/fail lines: $(grep -aEic 'error|fail' "$W/daemon.log")"
	echo "--- bank decision in the daemon log ---"
	grep -aEi 'bank[12]ver|BackupHubFwBank1|RunningBank|Bank2Addr|UpdateBank' "$W/daemon.log" | sort | uniq -c | head -12 | cut -c1-200
	echo "--- HID command payloads ---"
	echo "erase 4083 0120 s0 01 0000, s = 0..7 (expect 8): $N_ERASE"
	echo "write command 4083 0000 0000 ... (expect 1): $N_WRITE"
	echo "other 4083 payloads (expect 0): $N_OTHER   4083 sent to a device other than the 1123 HID (devnum $HID_DEV) (expect 0): $N_OTHERDEV"
	echo "ISP_ENTER 4081 0100 (>=1, enumeration counts too): $N_ENTER   reset 4081 0300 (expect >=1, normally 1): $N_RESET   ISP_EXIT 4081 0200 (expect 0): $N_EXIT"
	echo "flash reads c082 ....: $(pcw '^c082')"
	echo "WRITE HEALTH (fwupdmgr exit 0, topology = expected post-update, daemon reads $TARGET_VER): $([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITE EVIDENCE (8 erase + 1 write command on the 1123 HID only, no other 4083, >=1 reset, no ISP_EXIT, 88.17 cabinet downloaded once, nothing else): $([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL)"
	echo "DAEMON VIEW (after the upgrade nothing newer is offered by $REMOTE): $([ "$POSTVIEW" = 0 ] && echo PASS || echo FAIL)"
} >"$W/verdict.txt" 2>&1
echo "write-phase health=$([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL) evidence=$([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL) daemon-view=$([ "$POSTVIEW" = 0 ] && echo PASS || echo FAIL) $(date -Is)" >>"$MARKER"
cat "$W/verdict.txt"

if [ "$WHEALTH" != 0 ]; then
	( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
	echo "verdict-written $(date -Is)" >>"$MARKER"
	FINISHED=1
	echo "output dir: $OUT"
	echo "STOP: the write phase failed its health gate. Do NOT rerun and do NOT start the post-write dump. Power-cycle the dock, check that 1123 enumerates, report the output dir. Recovery if bank1 is invalid: external route with the 88.17 image ($(basename "$RESTORE_SCRIPT")); the pre-F11 dump is $BACKUP_F10."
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
	if diff -q "$OUT/topo-exp-post.txt" "$D/topo-before.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
	[ $ok -ge 3 ] && break
	sleep 2
done
if [ $ok -lt 3 ]; then
	diff "$OUT/topo-exp-post.txt" "$D/topo-before.txt" >"$D/topo-ref-before.diff" 2>&1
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
	firmware-dump "$D/flash-1123-post.bin" "$HUB_GUID" </dev/null >"$D/fwupdtool.log" 2>&1
DRC=$?
echo "exit=$DRC" >"$D/exit-code.txt"
echo "post-dump-tool-exited $DRC $(date -Is)" >>"$MARKER"
wait_baseline "$D"
stop_usbmon
sudo chown "$(id -u):$(id -g)" "$D/flash-1123-post.bin" 2>/dev/null
journalctl -k --since "@$DSTART" --no-pager >"$D/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$D/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$D/hid-set-report-heads.txt"
pcd() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$D/hid-set-report-heads.txt"; }
DSIZE=$(stat -c %s "$D/flash-1123-post.bin" 2>/dev/null || echo 0)
DSHA=$(sha256sum "$D/flash-1123-post.bin" 2>/dev/null | cut -c1-64)
DNONFF=$(tr -d '\377' <"$D/flash-1123-post.bin" 2>/dev/null | wc -c)
DFID=$(grep -cE 'Flash ID: +c8 40 12' "$D/fwupdtool.log")
D4083=$(pcd '^4083')
NDIFF=-1
if [ "$DSIZE" = "$DUMP_SIZE" ]; then
	NDIFF=$(cmp -l "$OUT/expected-post.bin" "$D/flash-1123-post.bin" 2>/dev/null | wc -l)
	cmp -l "$OUT/expected-post.bin" "$D/flash-1123-post.bin" 2>/dev/null | awk 'NR == 1 { f = $1 } { l = $1 } END { if (NR) printf "first differing offset (1-based) %d, last %d\n", f, l }' >"$D/cmp-summary.txt"
fi
NORIG=-1
[ "$DSIZE" = "$DUMP_SIZE" ] && NORIG=$(cmp -l "$ORIG" "$D/flash-1123-post.bin" 2>/dev/null | wc -l)
DHEALTH=1
[ "$DRC" = 0 ] && [ "$DSIZE" = "$DUMP_SIZE" ] && [ "$DFID" -ge 1 ] && [ "$DNONFF" -gt 0 ] && [ ! -s "$D/topo-ref-after.diff" ] && [ "$D4083" = 0 ] && DHEALTH=0
SAME=1
# preset criterion: bank1 head equals the 88.17 image and EVERYTHING else (gap 0x7c00-0x7fff, bank2 0x8000-0xffff, upper 0x10000-0x3ffff) equals the start dump
REST_N=$((DUMP_SIZE - IMAGE_SIZE))
[ "$DSIZE" = "$DUMP_SIZE" ] && cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1123-post.bin" \
	&& cmp -s -i "$IMAGE_SIZE" -n "$REST_N" "$BACKUP" "$D/flash-1123-post.bin" && SAME=0
reg() { # name offset length: differing bytes of that region against the start dump
	cmp -l -i "$2" -n "$3" "$BACKUP" "$D/flash-1123-post.bin" 2>/dev/null | wc -l | sed "s/^/$1: /"
}
{
	echo "post-write dump: exit $DRC (expected 0), size $DSIZE (expected $DUMP_SIZE), sha256 $DSHA"
	echo "non-FF bytes: $DNONFF (expected > 0)   'Flash ID: c8 40 12' lines: $DFID (expected >= 1)"
	echo "replug wait: ${WAIT_S}s; topology vs the expected post-update topology: $(grep -c '^[<>]' "$D/topo-ref-after.diff") differing lines (expected 0)"
	echo "HID SET_REPORT: ISP_ENTER $(pcd '^40810100'), reset $(pcd '^40810300'), erase/write 4083xxxx $D4083 (expected 0)"
	echo "kernel usb/xhci error lines (informational): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$D/kernel-journal.txt")"
	echo "bank1 head equals the 88.17 image: $(cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1123-post.bin" && echo yes || echo NO); everything after it (0x$(printf %x "$IMAGE_SIZE")-0x3ffff) equals the start dump: $(cmp -s -i "$IMAGE_SIZE" -n "$REST_N" "$BACKUP" "$D/flash-1123-post.bin" && echo yes || echo NO)"
	if [ "$DSIZE" = "$DUMP_SIZE" ]; then
		echo "differing bytes vs the start dump, per region (0 expected except bank1): $(reg bank1-0x0-0x7bff 0 "$IMAGE_SIZE") (expected 23338), $(reg gap-0x7c00-0x7fff "$IMAGE_SIZE" $((32768 - IMAGE_SIZE))), $(reg bank2-0x8000-0xffff 32768 32768), $(reg upper-0x10000-0x3ffff 65536 196608)"
	fi
	echo "information: differing bytes vs the expected post-write flash (start dump with the 88.17 image in bank1 = the post-F10 dump): $NDIFF $(cat "$D/cmp-summary.txt" 2>/dev/null) (0 = exactly as preset)"
	echo "information: differing bytes vs the ORIGINAL Dump #1 ($ORIG_SHA): $NORIG (the known post-C05 state already differs from it above 0x10000, see F11-C05-UPPER-PAGE-ANALYSIS.md)"
	echo "POST-DUMP HEALTH: $([ "$DHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITTEN RANGE (bank1 = 88.17 image, nothing else changed, incl. bank2 and the upper slots): $([ "$SAME" = 0 ] && echo PASS || echo FAIL)"
} >"$D/verdict.txt" 2>&1
cat "$D/verdict.txt"
if [ "$DHEALTH" = 0 ]; then
	cp -n "$D/flash-1123-post.bin" "$POST" && chmod 444 "$POST" \
		&& [ "$(sha256sum "$POST" | cut -c1-64)" = "$DSHA" ] \
		&& echo "copy kept outside the repo: $POST" \
		|| echo "WARNING: copy to $POST failed; the dump stays in $D"
fi
FINAL=FAIL
[ "$WHEALTH" = 0 ] && [ "$WCOUNTS" = 0 ] && [ "$POSTVIEW" = 0 ] && [ "$DHEALTH" = 0 ] && [ "$SAME" = 0 ] && FINAL=PASS
{
	echo "VERDICT 1123 F11b (fwupdmgr update 88.10 -> 88.17 through the private daemon from the signed local remote $REMOTE + cold cycle + post-write dump, written-range criterion): $FINAL"
	echo "claim boundary: ONE daemon/fwupdmgr-level update (OnlyTrusted=true, TEST certificate, signed local test remote over loopback http, no --force, no --allow-reinstall) onto 1123 88.10 -> 88.17, 8 erase + 1 write HID commands on the 1123 HID, flash as preset after a cold cycle. Not claimed: LVFS or release signing, which bank the hub boots, interrupted-write recovery, the host's ESRT isolation, 1122 and 1121, the cause of the earlier hub-side change of the upper flash slots. On FAIL or on any region other than bank1 changing: stop, no retry, save the output dir, assess recovery first."
} | tee "$OUT/verdict-final.txt"
echo "final-verdict $FINAL $(date -Is)" >>"$MARKER"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
echo "output dir: $OUT"
echo "Do NOT rerun. Anything other than PASS means: stop, power-cycle the dock, report."
[ "$FINAL" = PASS ]
