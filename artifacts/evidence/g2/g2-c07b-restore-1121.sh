#!/bin/bash
# C07b: ONE cabinet install (`fwupdtool local-install --allow-reinstall`) of the 86.24 restore image onto hub 17ef:1121 only (GL3525, IC 352510,
# HID f00f, `hid-transport`), no retry, followed in the SAME script by a cold power cycle prompt and ONE read-only firmware-dump.
# Start state (C07 post-dump): bank1 86.17, bank2 86.24, the hub runs bank2 (hub_fw_status 0x32) and reports 86.24 (bcd 8624 on both halves).
# The release equals the reported version, hence --allow-reinstall. bank1 older than bank2 -> bank1 only: erase 0x0-0xafff (11 sectors), write,
# read-back, one hub reset (it drops the whole dock for a few seconds). Expected end state = the state after W3: both banks 86.24.
# The restore image is the 86.24 image reconstructed from bank2 (equals the bank1 written by W3 and the bank2 of the C07 post-dump).
# Pass criterion (preset): the whole flash equals the C07 post-dump (fixed read path) with bank1 (0x0, 0xb000 B) replaced by the 86.24 image,
# which is byte-equal to the post-W3 dump (checked in the pre-flight); bank1 and bank2 are reported separately.
# NOT AUTHORISED until the owner gives a written one-run authorisation (stated in the session); this script is never started by the
# agent. Run as the normal user inside tmux; only the tool and the usbmon reader go through sudo.
#   bash g2-c07b-restore-1121.sh                  full run
#   bash g2-c07b-restore-1121.sh --preflight-only reads only: all checks, no prompt, no marker, nothing sent to the dock
set -u

BUNDLE=/home/gene/p34run/bundle-fix2-20261028
REPO=/home/gene/proj/fwupd-p40w-tpv03a
WQUIRKS="$BUNDLE/quirks-g2w3write1121"   # write: 1121 and F00F entries, equal to the committed official ones (checked)
DQUIRKS="$BUNDLE/quirks-g2run7"          # post-write dump: the quirks Dump #4/#5 used
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4
HID_PATH=1-4.6
HUB_BCD=8624
BCD_OK="8624"   # both banks hold 86.24 after the restore; checked equal on both halves
# PID+IC+BONDING instance GUID of the 1121 hub (Run #7 log, also used by Dumps #4/#5 and W3); the cabinet matches the PROJECT GUID
HUB_GUID=acdfc70f-41ef-570f-9aae-6d2ad3179728
CAB_GUID=008d820f-ffc9-502d-8f25-f9313d04e8de
CAB=/home/gene/p34-payloads/cab-c04/p34-L1-1121-86.24.cab
CAB_SHA=acd784b89a01a2290e334ede31d87c4289743fb8933598da0b7da643b325a3e2
PAYLOADS=/home/gene/p34-payloads/dump1122-1121
IMAGE=/home/gene/p34-payloads/dump1122-1121/L1_dev1121_bank2_FW8624_reconstructed.bin
IMAGE_SIZE=45056
IMAGE_SHA=$(sha256sum "$IMAGE" 2>/dev/null | cut -c1-64)
IMAGE_SHA_EXP=1f38190f94988673b20808d7a7252615926c79ca477a8bd01da917f765fd929c
BACKUP="$PAYLOADS/flash-1121-postC07-full-262144.bin"   # 1121 after C07 (fixed read path, valid over the whole flash): the state this run starts from
BACKUP_SHA=115c72884307dea822725131dc444dc56388b4dd55618cd4967b1f851c50954f
W3DUMP="$PAYLOADS/flash-1121-postW3-full-262144.bin"   # the target state
W3DUMP_SHA=ccbdb27f95d74910457abea6b24dddf1c8e20e193088111e59503008c828a2cc
POST=/home/gene/p34-payloads/dump1122-1121/flash-1121-postC07b-full-262144.bin
DUMP_SIZE=262144
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-C07B-1121.consumed"
LOCK="$STATE/.g2-c07b-1121.lock"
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

# Fail-closed: isolated only when the unit is inactive/failed AND masked AND no fwupd process. The owner arranges this.
daemon_isolated() {
	local st en
	st=$(systemctl is-active fwupd 2>&1)
	en=$(systemctl is-enabled fwupd 2>&1)
	case "$st" in inactive | failed) ;; *) return 1 ;; esac
	case "$en" in masked | masked-runtime) ;; *) return 1 ;; esac
	pgrep -x fwupd >/dev/null && return 1
	return 0
}
DAEMON_MSG="host fwupd daemon is not isolated (needs: inactive and masked, no fwupd process); the owner must isolate it first; the hub was not touched"

# masks the bcdDevice of the 1121 (USB2) and 1124 (USB3) halves, which may legitimately report either bank after the write
mask() { sed -E 's/^([0-9]+-4 17ef:112[14] bcdDevice=)[0-9]{4}$/\1XXXX/'; }

# ---- one-run guard: first thing, before any check or prompt ----
# The marker is created only right before the write starts and is never removed by this script. Once it exists
# (even after Ctrl-C, timeout or a failed run) every later start aborts here; re-arming needs the owner to remove
# it by hand with a new authorisation.
CONSUMED=0
FINISHED=0
MON=
BUS=
command -v flock >/dev/null || die "flock is missing"
if [ "$PRE" = 0 ]; then
	[ -n "${TMUX:-}" ] || die "run this inside tmux (the dock power cycle can drop the network); the authorisation is not consumed"
	[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the C07b authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another C07b run holds the lock $LOCK"
fi

on_exit() {
	local rc=$?
	[ -n "$MON" ] && sudo -n pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
	[ "$CONSUMED" = 1 ] && [ "$FINISHED" != 1 ] && echo "ended-without-verdict rc=$rc $(date -Is)" >>"$MARKER"
	[ "$PRE" = 1 ] && [ -n "${OUT:-}" ] && rm -rf "$OUT"
	return 0
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ---- pre-flight: reads only, nothing is sent to the dock ----
( cd "$BUNDLE" && sha256sum -c SHA256SUMS.fix ) >/dev/null 2>&1 || die "bundle checksum failed"
for Qd in "$WQUIRKS" "$DQUIRKS"; do
	( cd "$Qd" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "$Qd checksum failed"
	[ "$(ls "$Qd" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
		|| die "$Qd holds unexpected files"
	[ "$(grep -c '^\[USB' "$Qd/genesys.quirk")" = 2 ] \
		&& grep -q '^\[USB\\VID_17EF&PID_1121\]' "$Qd/genesys.quirk" \
		&& grep -q '^\[USB\\VID_17EF&PID_F00F\]' "$Qd/genesys.quirk" \
		|| die "$Qd/genesys.quirk must hold exactly the 1121 and F00F entries"
	grep -q '^GenesysHidProxyPid = 0xF00F$' "$Qd/genesys.quirk" || die "$Qd: HID proxy PID quirk missing"
done
grep -q '^Flags = strict-project-check,hid-transport,require-hid-proxy,single-hid-proxy,dual-image$' "$WQUIRKS/genesys.quirk" || die "1121 write Flags line differs"
grep -q '^RemoveDelay = 40000$' "$WQUIRKS/genesys.quirk" || die "RemoveDelay quirk missing"
grep -q '^Flags = strict-project-check,hid-transport,require-hid-proxy,single-hid-proxy$' "$DQUIRKS/genesys.quirk" || die "1121 dump Flags line differs"
# the write quirks must be the committed official entries, otherwise this run would not test the official quirk file
qsec() { awk -v h="$2" '$0 == h { p = 1 } p && /^$/ { exit } p' "$1"; }
for h in '[USB\VID_17EF&PID_1121]' '[USB\VID_17EF&PID_F00F]'; do
	[ -n "$(qsec "$REPO/plugins/genesys/genesys.quirk" "$h")" ] \
		&& [ "$(qsec "$REPO/plugins/genesys/genesys.quirk" "$h")" = "$(qsec "$WQUIRKS/genesys.quirk" "$h")" ] \
		|| die "write quirk entry $h differs from the committed plugins/genesys/genesys.quirk"
done
[ "$(stat -c %s "$IMAGE" 2>/dev/null)" = "$IMAGE_SIZE" ] || die "image missing or wrong size: $IMAGE"
[ "$IMAGE_SHA" = "$IMAGE_SHA_EXP" ] || die "image sha256 differs: $IMAGE"
[ "$(sha256sum "$CAB" 2>/dev/null | cut -c1-64)" = "$CAB_SHA" ] || die "cabinet missing or its sha256 differs: $CAB"
[ "$(sha256sum "$BACKUP" 2>/dev/null | cut -c1-64)" = "$BACKUP_SHA" ] || die "pre-write dump (C07 post-dump) missing or its sha256 differs"
[ "$(sha256sum "$W3DUMP" 2>/dev/null | cut -c1-64)" = "$W3DUMP_SHA" ] || die "post-W3 dump missing or its sha256 differs"
cmp -s -i "0:$IMAGE_SIZE" -n "$IMAGE_SIZE" "$IMAGE" "$BACKUP" || die "bank2 of the C07 post-dump is not the 86.24 image"
[ "$(stat -c %s "$BACKUP")" = 262144 ] || die "pre-write dump has the wrong size"
cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$BACKUP" && die "the restore image equals the installed bank1: nothing to restore"
[ -e "$POST" ] || [ -L "$POST" ] && die "$POST already exists"
H=$(cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$H" | grep -q '^  local-install ' || die "this fwupdtool has no local-install command"
printf '%s\n' "$H" | grep -q '^  --allow-reinstall ' || die "this fwupdtool has no --allow-reinstall option"
printf '%s\n' "$H" | grep -q '^  firmware-dump ' || die "this fwupdtool has no firmware-dump command"

if [ "$PRE" = 1 ]; then
	OUT=$(mktemp -d /tmp/c07b-preflight-XXXXXX)
else
	OUT=/home/gene/p34run/c07b-restore1121-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$OUT" || die "cannot create $OUT"
fi
mkdir -p "$OUT/work" || die "cannot create $OUT/work"
# cabinet content (file-only): payload equals the restore image, metainfo carries the 1121 PROJECT GUID and version 86.24
command -v gcab >/dev/null || die "gcab is missing"
mkdir -p "$OUT/cab" && gcab -x -C "$OUT/cab" "$CAB" >/dev/null 2>&1 || die "cannot extract $CAB"
cmp -s "$OUT/cab/firmware.bin" "$IMAGE" || die "the cabinet payload differs from the restore image"
grep -q "<firmware type=\"flashed\">$CAB_GUID</firmware>" "$OUT/cab/firmware.metainfo.xml" || die "cabinet metainfo lacks the 1121 PROJECT GUID"
grep -q '<release .*version="86.24"' "$OUT/cab/firmware.metainfo.xml" || die "cabinet release version is not 86.24"
# file-only parse of the image with the bundle tool and the write quirks; no device is opened
( cd "$BUNDLE" && env CACHE_DIRECTORY="$OUT/work/pcache" STATE_DIRECTORY="$OUT/work/pstate" \
	FWUPD_LOCALSTATEDIR="$OUT/work/plocal" FWUPD_DATADIR_QUIRKS="$WQUIRKS" LD_LIBRARY_PATH="$BUNDLE/lib" \
	timeout 60 ./fwupdtool --plugins genesys firmware-parse "$IMAGE" genesys-usbhub ) >"$OUT/image-parse.txt" 2>&1 \
	|| die "firmware-parse of the image failed, see $OUT/image-parse.txt"
grep -q '<version_raw>0x8624</version_raw>' "$OUT/image-parse.txt" \
	&& grep -q '<mask_project_ic_type>352510</mask_project_ic_type>' "$OUT/image-parse.txt" \
	&& grep -q '<mask_project_code>7455</mask_project_code>' "$OUT/image-parse.txt" \
	|| die "image parse does not show 0x8624 / IC 352510 / project code 7455"

grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
topo >"$OUT/topo-before.txt"
diff "$OUT/topo-ref.txt" "$OUT/topo-before.txt" >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 baseline, see $OUT/topo-ref-diff.txt"
grep -q "^$HUB_PATH 17ef:1121 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1121 bcd $HUB_BCD"
grep -q "^$HID_PATH 17ef:f00f " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:f00f"
# expected topology after the write: the baseline with the bcdDevice of both halves of the hub (1121 on USB2, 1124 on USB3) masked
mask <"$OUT/topo-ref.txt" >"$OUT/topo-exp.txt"
[ "$(diff "$OUT/topo-ref.txt" "$OUT/topo-exp.txt" | grep -c '^<')" = 2 ] || die "cannot derive the expected topology"
# expected flash after the write: the C07 post-dump with bank1 (0x0, $IMAGE_SIZE bytes) replaced by the 86.24 image (equals the post-W3 dump)
cp "$BACKUP" "$OUT/expected-post.bin" && chmod u+w "$OUT/expected-post.bin" && dd if="$IMAGE" of="$OUT/expected-post.bin" conv=notrunc status=none \
	&& [ "$(stat -c %s "$OUT/expected-post.bin")" = 262144 ] || die "cannot build the expected post-write flash"
cmp -s "$OUT/expected-post.bin" "$W3DUMP" || die "the expected flash differs from the post-W3 dump"
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: bundle, both quirk dirs (write entries equal the committed genesys.quirk), cabinet sha256 and content (payload = restore image, PROJECT GUID, 86.24), restore image (parses as 0x8624 / 352510 / 7455, differs from the installed bank1, equals the installed bank2), expected topology derivable, start dump (C07 post-dump, fixed read path), expected post-write flash derivable and equal to the post-W3 dump, topology equals the baseline (bcd 8624), daemon isolated, no post-write file exists. Nothing was sent to the dock."
	exit 0
fi

HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(pgrep -ax fwupd 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) image=$IMAGE_SHA hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved C07b: ONE install of the 86.24 restore cabinet (sha256 $CAB_SHA, image sha256 $IMAGE_SHA) with fwupdtool local-install --allow-reinstall onto hub 17ef:1121 (HID f00f, hid-transport) only; installed: bank1 86.17, bank2 86.24, the hub runs bank2 and reports 86.24, so the release equals the reported version and bank1 only is written: it reads both banks, erases 0x0-0xafff, writes bank1, verifies and resets the hub once; that reset drops the whole dock (1122, 1123 and the USB3 halves) for a few seconds. If it passes, you power-cycle the dock and the script then runs ONE read-only firmware-dump of 1121 (one more hub reset) and compares the whole flash with the expected one. If the write is interrupted, bank1 may stay invalid; recovery = full dock power cycle (bank2 still holds 86.24), then an external route with the C07 post-dump. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the C07 post-dump? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Is an off-host copy of $(basename "$BACKUP") (sha256 ${BACKUP_SHA:0:8}...) stored? Type BACKUPCOPIED: " a
[ "$a" = "BACKUPCOPIED" ] || die "no backup-copy confirmation"
read -r -p "Type WRITE-1121-C07B to send ONE local-install: " a
[ "$a" = "WRITE-1121-C07B" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# the hub resets about 5 s after the read/write ends and may do so after the tool has exited (Dump #3 compared too early):
# wait 8 s, then until the topology equals the expected one in 3 consecutive reads, at most REPLUG_MAX_S s. Sets WAIT_S, writes $1/topo-after.txt
wait_baseline() {
	local t=8 ok=0
	sleep 8
	while [ $t -lt "$REPLUG_MAX_S" ] && [ $ok -lt 3 ]; do
		topo >"$1/topo-after.txt"
		if mask <"$1/topo-after.txt" | diff -q "$OUT/topo-exp.txt" - >/dev/null; then ok=$((ok + 1)); else ok=0; fi
		sleep 1
		t=$((t + 1))
	done
	WAIT_S=$t
	topo >"$1/topo-after.txt"
	mask <"$1/topo-after.txt" | diff "$OUT/topo-exp.txt" - >"$1/topo-ref-after.diff" 2>&1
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

# ================= phase 1: the write =================
W="$OUT/write"
mkdir -p "$W/work" || die "cannot create $W"
START=$(date +%s)
start_usbmon 1100 "$W/usbmon-ctl.txt" || die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
daemon_isolated || die "$DAEMON_MSG; the authorisation is not consumed"
[ "$(cat /sys/bus/usb/devices/$HUB_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HID_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HUB_PATH/busnum 2>&1)" = "$HUB_DEV $HID_DEV $BUS" ] \
	|| die "bus/devnum of the hub or its HID changed since pre-flight; the hub was not touched and the authorisation is not consumed"
topo | diff -q "$OUT/topo-before.txt" - >/dev/null \
	|| die "topology changed since pre-flight; the hub was not touched and the authorisation is not consumed"
# consume the authorisation; atomic create-exclusive, so a second start cannot pass
( set -C; printf 'consumed %s\nscript_sha256=%s\nimage_sha256=%s\ncab_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$IMAGE_SHA" "$CAB_SHA" "$OUT" "$HUB_DEV" "$HID_DEV" >"$MARKER" ) 2>/dev/null \
	|| die "cannot create the one-run marker $MARKER; fwupdtool was not started"
CONSUMED=1
sudo env CACHE_DIRECTORY="$W/work/cache" STATE_DIRECTORY="$W/work/state" \
	FWUPD_LOCALSTATEDIR="$W/work/local" FWUPD_DATADIR_QUIRKS="$WQUIRKS" \
	LD_LIBRARY_PATH="$BUNDLE/lib" timeout 900 "$BUNDLE/fwupdtool" -vv --plugins genesys \
	--allow-reinstall local-install "$CAB" "$HUB_GUID" </dev/null >"$W/fwupdtool.log" 2>&1
WRC=$?
echo "exit=$WRC" >"$W/exit-code.txt"
echo "write-tool-exited $WRC $(date -Is)" >>"$MARKER"
wait_baseline "$W"
stop_usbmon
journalctl -k --since "@$START" --no-pager >"$W/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$W/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$W/hid-set-report-heads.txt"
awk '$3 == "S" && $4 ~ /^Co:/ { print $6, $7, $8 }' "$W/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$W/co-requests.txt"
pcw() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$W/hid-set-report-heads.txt"; }
N_ERASE=$(pcw '^40830120[0-9a]0010000$')
N_WRITE=$(pcw '^408300000000')
N_OTHER=$(( $(pcw '^4083') - N_ERASE - N_WRITE ))
N_ENTER=$(pcw '^40810100')
N_RESET=$(pcw '^40810300')
N_EXIT=$(pcw '^40810200')
# health gate (decides whether the post-write dump may run): tool exit 0, hub and HID back, topology equals the expected one
# apart from the bcdDevice of the two halves of the hub, which must be equal and one of $BCD_OK
bcd_of() { grep "^$1 " "$2" | sed 's/.*bcdDevice=//'; }
bcd_ok() { [ -n "$1" ] && [ "$1" = "$2" ] && case " $BCD_OK " in *" $1 "*) true ;; *) false ;; esac; }
BCD2=$(bcd_of "$HUB_PATH" "$W/topo-after.txt")
BCD3=$(bcd_of "2-${HUB_PATH#*-}" "$W/topo-after.txt")
WHEALTH=1
[ "$WRC" = 0 ] && [ ! -s "$W/topo-ref-after.diff" ] && bcd_ok "$BCD2" "$BCD3" && WHEALTH=0
# evidence gate: the HID traffic that proves erase + program ran
WCOUNTS=1
[ "$N_ERASE" = 11 ] && [ "$N_WRITE" = 1 ] && [ "$N_OTHER" = 0 ] && [ "$N_ENTER" -ge 1 ] && [ "$N_RESET" -ge 1 ] && [ "$N_EXIT" = 0 ] && WCOUNTS=0
{
	echo "exit: $WRC (expected 0)"
	echo "replug wait: ${WAIT_S}s; topology vs expected: $(wc -l <"$W/topo-ref-after.diff") diff lines (expected 0)"
	echo "bcdDevice after: USB2 half $BCD2, USB3 half $BCD3 (before: $HUB_BCD; both banks hold 86.24 after the restore, so 8624 on both halves is expected)"
	echo "hub_fw_status in the write log (0x31 = bank1, 0x32 = bank2): $(grep -ahE 'hub_fw_status' "$W/fwupdtool.log" | sort | uniq -c | tr '\n' ';')"
	echo "--- engine path in the log (cabinet, reinstall, version) ---"
	grep -aEi 'downgrad|allow-older|older|install.*(release|cab)|version after|Successfully|new version|ReleaseVersion|local-install' "$W/fwupdtool.log" | sort | uniq -c | head -15 | cut -c1-200
	echo "kernel usb/xhci error lines (informational, the reset disconnects are expected): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$W/kernel-journal.txt")"
	echo "log error/fail lines: $(grep -aEic 'error|fail' "$W/fwupdtool.log")"
	echo "--- bank decision in the log ---"
	grep -aEi 'bank[12]ver|BackupHubFwBank1|RunningBank|Bank2Addr' "$W/fwupdtool.log" | sort | uniq -c | head -12 | cut -c1-200
	echo "--- HID command payloads ---"
	echo "erase 4083 0120 s0 01 0000, s = 0..a (expect 11): $N_ERASE"
	echo "write command 4083 0000 0000 ... (expect 1): $N_WRITE"
	echo "other 4083 payloads (expect 0): $N_OTHER"
	echo "ISP_ENTER 4081 0100 (>=1): $N_ENTER   reset 4081 0300 (expect >=1, normally 1): $N_RESET   ISP_EXIT 4081 0200 (expect 0): $N_EXIT"
	echo "flash reads c082 ....: $(pcw '^c082')"
	echo "WRITE HEALTH (exit 0, topology = expected, equal bcd on both halves): $([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITE EVIDENCE (11 erase + 1 write command, no other 4083, >=1 reset): $([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL)"
} >"$W/verdict.txt" 2>&1
echo "write-phase health=$([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL) evidence=$([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL) $(date -Is)" >>"$MARKER"
cat "$W/verdict.txt"

if [ "$WHEALTH" != 0 ]; then
	( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
	echo "verdict-written $(date -Is)" >>"$MARKER"
	FINISHED=1
	echo "output dir: $OUT"
	echo "STOP: the write phase failed its health gate. Do NOT rerun and do NOT start the post-write dump. Power-cycle the dock, check that 1121 enumerates, report the output dir. Recovery if bank1 is invalid: external route with $BACKUP."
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
	if mask <"$D/topo-before.txt" | diff -q "$OUT/topo-exp.txt" - >/dev/null; then ok=$((ok + 1)); else ok=0; fi
	[ $ok -ge 3 ] && break
	sleep 2
done
if [ $ok -lt 3 ]; then
	mask <"$D/topo-before.txt" | diff "$OUT/topo-exp.txt" - >"$D/topo-ref-before.diff" 2>&1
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
	LD_LIBRARY_PATH="$BUNDLE/lib" timeout 240 "$BUNDLE/fwupdtool" -vv --plugins genesys \
	firmware-dump "$D/flash-1121-post.bin" "$HUB_GUID" </dev/null >"$D/fwupdtool.log" 2>&1
DRC=$?
echo "exit=$DRC" >"$D/exit-code.txt"
echo "post-dump-tool-exited $DRC $(date -Is)" >>"$MARKER"
wait_baseline "$D"
stop_usbmon
sudo chown "$(id -u):$(id -g)" "$D/flash-1121-post.bin" 2>/dev/null
journalctl -k --since "@$DSTART" --no-pager >"$D/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$D/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$D/hid-set-report-heads.txt"
pcd() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$D/hid-set-report-heads.txt"; }
DSIZE=$(stat -c %s "$D/flash-1121-post.bin" 2>/dev/null || echo 0)
DSHA=$(sha256sum "$D/flash-1121-post.bin" 2>/dev/null | cut -c1-64)
DNONFF=$(tr -d '\377' <"$D/flash-1121-post.bin" 2>/dev/null | wc -c)
DFID=$(grep -cE 'Flash ID: +c8 40 12' "$D/fwupdtool.log")
D4083=$(pcd '^4083')
NDIFF=-1
B1=NO
B2=NO
if [ "$DSIZE" = "$DUMP_SIZE" ]; then
	NDIFF=$(cmp -l "$OUT/expected-post.bin" "$D/flash-1121-post.bin" 2>/dev/null | wc -l)
	cmp -l "$OUT/expected-post.bin" "$D/flash-1121-post.bin" 2>/dev/null | awk 'NR == 1 { f = $1 } { l = $1 } END { if (NR) printf "first differing offset (1-based) %d, last %d\n", f, l }' >"$D/cmp-summary.txt"
	cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1121-post.bin" && B1=yes
	cmp -s -i "$IMAGE_SIZE:$IMAGE_SIZE" -n "$IMAGE_SIZE" "$BACKUP" "$D/flash-1121-post.bin" && B2=yes
fi
DHEALTH=1
[ "$DRC" = 0 ] && [ "$DSIZE" = "$DUMP_SIZE" ] && [ "$DFID" -ge 1 ] && [ "$DNONFF" -gt 0 ] && [ ! -s "$D/topo-ref-after.diff" ] && [ "$D4083" = 0 ] && bcd_ok "$(bcd_of "$HUB_PATH" "$D/topo-after.txt")" "$(bcd_of "2-${HUB_PATH#*-}" "$D/topo-after.txt")" && DHEALTH=0
SAME=1
[ "$NDIFF" = 0 ] && SAME=0
{
	echo "post-write dump: exit $DRC (expected 0), size $DSIZE (expected $DUMP_SIZE), sha256 $DSHA"
	echo "non-FF bytes: $DNONFF (expected > 0)   'Flash ID: c8 40 12' lines: $DFID (expected >= 1)"
	echo "replug wait: ${WAIT_S}s; topology vs baseline: $(wc -l <"$D/topo-ref-after.diff") diff lines (expected 0)"
	echo "HID SET_REPORT: ISP_ENTER $(pcd '^40810100'), reset $(pcd '^40810300'), erase/write 4083xxxx $D4083 (expected 0)"
	echo "kernel usb/xhci error lines (informational): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$D/kernel-journal.txt")"
	echo "bank1 (0x0) equals the 86.24 image: $B1   bank2 (0xb000) equals the pre-write bank2 (86.24): $B2"
	echo "hub_fw_status in the dump log (0x31 = bank1, 0x32 = bank2): $(grep -ahE 'hub_fw_status' "$D/fwupdtool.log" | sort | uniq -c | tr '\n' ';')"
	echo "bcdDevice after the dump: USB2 half $(bcd_of "$HUB_PATH" "$D/topo-after.txt"), USB3 half $(bcd_of "2-${HUB_PATH#*-}" "$D/topo-after.txt") (information)"
	echo "compare of the whole flash with the expected flash (C07 post-dump $BACKUP_SHA with bank1 replaced by the 86.24 image): differing bytes $NDIFF (expected 0) $(cat "$D/cmp-summary.txt" 2>/dev/null)"
	echo "POST-DUMP HEALTH: $([ "$DHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WHOLE FLASH == EXPECTED: $([ "$SAME" = 0 ] && echo PASS || echo FAIL)"
} >"$D/verdict.txt" 2>&1
cat "$D/verdict.txt"
if [ "$DHEALTH" = 0 ]; then
	cp -n "$D/flash-1121-post.bin" "$POST" && chmod 444 "$POST" \
		&& [ "$(sha256sum "$POST" | cut -c1-64)" = "$DSHA" ] \
		&& echo "copy kept outside the repo: $POST" \
		|| echo "WARNING: copy to $POST failed; the dump stays in $D"
fi
FINAL=FAIL
[ "$WHEALTH" = 0 ] && [ "$WCOUNTS" = 0 ] && [ "$DHEALTH" = 0 ] && [ "$SAME" = 0 ] && FINAL=PASS
{
	echo "VERDICT 1121 C07b (cabinet reinstall of 86.24 into bank1 + cold cycle + post-write dump, whole-flash criterion): $FINAL"
	echo "claim boundary: one engine-level cabinet install (local-install --allow-reinstall, fwupdtool standalone, hid-transport, bundle quirks equal to the committed ones) of the 86.24 restore image into bank1 of 1121 (bank1 86.17 < bank2 86.24, hub running bank2), and the whole flash afterwards equal to the expected image (= the post-W3 state). Not claimed: upgrade direction, bank1-newer-than-bank2 branch, why the hub boots the higher bank, daemon/fwupdmgr path and the 40 s RemoveDelay there, ISP_EXIT / exit-isp-before-reset, interrupted-write recovery, LVFS or metadata signature flow."
} | tee "$OUT/verdict-final.txt"
echo "final-verdict $FINAL $(date -Is)" >>"$MARKER"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
echo "output dir: $OUT"
echo "Do NOT rerun. Anything other than PASS means: stop, power-cycle the dock, report."
[ "$FINAL" = PASS ]
