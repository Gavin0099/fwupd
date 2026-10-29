#!/bin/bash
# G2 W2: ONE same-version firmware write (`fwupdtool install-blob --allow-reinstall`) to hub 17ef:1122 only, no retry,
# followed in the SAME script by a cold power cycle prompt and ONE read-only post-write firmware-dump with a byte compare.
# The image is bank1 (0x0, 0x7c00 B, 87.16) cut from the pre-write Dump #3 of 1122; 1122 has the same layout as 1123
# (352350, bank2 at 0x8000, 4 copies of the 0x8000 pattern, bank1/bank2 differ in 34 bytes from 0x1c0 plus the sum16).
# dual-image flow as in W1: bank1 version == bank2 version -> bank1 only: erase 8 sectors 0x0-0x7fff, blank check, write, read-back, one hub reset.
# A reset of 1122 also drops 1123 and its USB3 partner 1126 (and their HID devices) for a few seconds.
# NOT AUTHORISED until the owner gives a written one-run authorisation (stated in the session); this script is never started by the agent.
# Run as the normal user inside tmux; only the tool and the usbmon reader go through sudo.
#   bash g2-w2-write-verify-1122.sh                  full run
#   bash g2-w2-write-verify-1122.sh --preflight-only reads only: all checks, no prompt, no marker, nothing sent to the dock
set -u

BUNDLE=/home/gene/p34run/bundle-fix-20261027
WQUIRKS="$BUNDLE/quirks-g2w2write1122"   # write: W1 recipe for 1122 (dual-image, RemoveDelay)
DQUIRKS="$BUNDLE/quirks-g2run6"          # post-write dump: the quirks Dump #3 used
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4.1
HID_PATH=1-4.1.5
HUB_BCD=8716
# PID+IC+BONDING instance GUID of the 1122 hub (Run #6 log, also used by Dump #3)
HUB_GUID=86123aec-72f8-5b77-94ff-d07116d47de3
PAYLOADS=/home/gene/p34-payloads/dump1122-1121
IMAGE="$PAYLOADS/L2_dev1122_bank1_FW8716.bin"
IMAGE_SIZE=31744
IMAGE_SHA=46db77ac78228fcf3a06177f48132e3d4e695bf7ade35a560a234c9249c588cd
BACKUP="$PAYLOADS/flash-1122-full-262144.bin"
BACKUP_SHA=0b8ff597d24fe31cf45c38018b488cf37937062c0fd51a438bfd5240e8f37a9a
POST="$PAYLOADS/flash-1122-postW2-full-262144.bin"
DUMP_SIZE=262144
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-W2-1122.consumed"
LOCK="$STATE/.g2-w2-1122.lock"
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
	[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the G2 W2 authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another G2 W2 run holds the lock $LOCK"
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
		&& grep -q '^\[USB\\VID_17EF&PID_1122\]' "$Qd/genesys.quirk" \
		&& grep -q '^\[USB\\VID_17EF&PID_4C41\]' "$Qd/genesys.quirk" \
		|| die "$Qd/genesys.quirk must hold exactly the 1122 and 4C41 entries"
	grep -q '^GenesysParentHubPid = 0x1121$' "$Qd/genesys.quirk" || die "$Qd: parent PID quirk missing"
	grep -q '^GenesysHidProxyPid = 0x4C41$' "$Qd/genesys.quirk" || die "$Qd: HID proxy PID quirk missing"
done
grep -q '^Flags = strict-project-check,require-hid-proxy,single-hid-proxy,dual-image$' "$WQUIRKS/genesys.quirk" || die "1122 write Flags line differs"
grep -q '^RemoveDelay = 40000$' "$WQUIRKS/genesys.quirk" || die "RemoveDelay quirk missing"
grep -q '^Flags = strict-project-check,require-hid-proxy,single-hid-proxy$' "$DQUIRKS/genesys.quirk" || die "1122 dump Flags line differs"
[ "$(stat -c %s "$IMAGE" 2>/dev/null)" = "$IMAGE_SIZE" ] || die "image missing or wrong size: $IMAGE"
[ "$(sha256sum "$IMAGE" | cut -c1-64)" = "$IMAGE_SHA" ] || die "image sha256 differs"
[ "$(sha256sum "$BACKUP" 2>/dev/null | cut -c1-64)" = "$BACKUP_SHA" ] || die "pre-write dump missing or its sha256 differs"
cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$BACKUP" || die "the image is not the first $IMAGE_SIZE bytes of the pre-write dump"
[ -e "$POST" ] || [ -L "$POST" ] && die "$POST already exists"
H=$(cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$H" | grep -q '^  install-blob ' || die "this fwupdtool has no install-blob command"
printf '%s\n' "$H" | grep -q '^  --allow-reinstall ' || die "this fwupdtool has no --allow-reinstall option"
printf '%s\n' "$H" | grep -q '^  firmware-dump ' || die "this fwupdtool has no firmware-dump command"

if [ "$PRE" = 1 ]; then
	OUT=$(mktemp -d /tmp/g2w2-preflight-XXXXXX)
else
	OUT=/home/gene/p34run/w2write1122-g2w2-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$OUT" || die "cannot create $OUT"
fi
mkdir -p "$OUT/work" || die "cannot create $OUT/work"
# file-only parse of the image with the bundle tool and the write quirks; no device is opened
( cd "$BUNDLE" && env CACHE_DIRECTORY="$OUT/work/pcache" STATE_DIRECTORY="$OUT/work/pstate" \
	FWUPD_LOCALSTATEDIR="$OUT/work/plocal" FWUPD_DATADIR_QUIRKS="$WQUIRKS" LD_LIBRARY_PATH="$BUNDLE/lib" \
	timeout 60 ./fwupdtool --plugins genesys firmware-parse "$IMAGE" genesys-usbhub ) >"$OUT/image-parse.txt" 2>&1 \
	|| die "firmware-parse of the image failed, see $OUT/image-parse.txt"
grep -q '<version_raw>0x8716</version_raw>' "$OUT/image-parse.txt" \
	&& grep -q '<mask_project_ic_type>352350</mask_project_ic_type>' "$OUT/image-parse.txt" \
	&& grep -q '<mask_project_code>7466</mask_project_code>' "$OUT/image-parse.txt" \
	|| die "image parse does not show 0x8716 / IC 352350 / project code 7466"

grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
topo >"$OUT/topo-before.txt"
diff "$OUT/topo-ref.txt" "$OUT/topo-before.txt" >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 baseline, see $OUT/topo-ref-diff.txt"
grep -q "^$HUB_PATH 17ef:1122 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1122 bcd $HUB_BCD"
grep -q "^$HID_PATH 17ef:4c41 " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:4c41"
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: bundle, both quirk dirs, image (sha, size, equals the head of the pre-write dump, parses as 0x8716 / 352350 / 7466), topology equals the baseline, daemon isolated, no post-write file exists. Nothing was sent to the dock."
	exit 0
fi

HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(pgrep -ax fwupd 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) image=$IMAGE_SHA hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved G2 W2: ONE same-version write of the pre-write Dump #3 bank1 image (87.16, sha256 $IMAGE_SHA) to hub 17ef:1122 (HID 4c41) only, dual-bank flow. It reads both banks, erases 0x0-0x7fff, writes bank1, verifies and resets the hub once (1123 and 1126 drop with it). If it passes, you power-cycle the dock and the script then runs ONE read-only firmware-dump of 1122 (one more hub reset) and compares it with the pre-write dump. If the write is interrupted, bank1 may stay invalid; recovery = full dock power cycle, then an external route with the pre-write dump. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the last run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Is an off-host copy of $(basename "$BACKUP") (sha256 ${BACKUP_SHA:0:8}...) stored? Type BACKUPCOPIED: " a
[ "$a" = "BACKUPCOPIED" ] || die "no backup-copy confirmation"
read -r -p "Type WRITE-1122-W2 to send ONE install-blob: " a
[ "$a" = "WRITE-1122-W2" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# the hub resets about 5 s after the read/write ends and may do so after the tool has exited (Dump #3 compared too early):
# wait 8 s, then until the topology equals the baseline in 3 consecutive reads, at most REPLUG_MAX_S s. Sets WAIT_S, writes $1/topo-after.txt
wait_baseline() {
	local t=8 ok=0
	sleep 8
	while [ $t -lt "$REPLUG_MAX_S" ] && [ $ok -lt 3 ]; do
		topo >"$1/topo-after.txt"
		if diff -q "$OUT/topo-ref.txt" "$1/topo-after.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
		sleep 1
		t=$((t + 1))
	done
	WAIT_S=$t
	topo >"$1/topo-after.txt"
	diff "$OUT/topo-ref.txt" "$1/topo-after.txt" >"$1/topo-ref-after.diff" 2>&1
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
( set -C; printf 'consumed %s\nscript_sha256=%s\nimage_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$IMAGE_SHA" "$OUT" "$HUB_DEV" "$HID_DEV" >"$MARKER" ) 2>/dev/null \
	|| die "cannot create the one-run marker $MARKER; fwupdtool was not started"
CONSUMED=1
sudo env CACHE_DIRECTORY="$W/work/cache" STATE_DIRECTORY="$W/work/state" \
	FWUPD_LOCALSTATEDIR="$W/work/local" FWUPD_DATADIR_QUIRKS="$WQUIRKS" \
	LD_LIBRARY_PATH="$BUNDLE/lib" timeout 900 "$BUNDLE/fwupdtool" -vv --plugins genesys \
	--allow-reinstall install-blob "$IMAGE" "$HUB_GUID" </dev/null >"$W/fwupdtool.log" 2>&1
WRC=$?
echo "exit=$WRC" >"$W/exit-code.txt"
echo "write-tool-exited $WRC $(date -Is)" >>"$MARKER"
wait_baseline "$W"
stop_usbmon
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
# health gate (decides whether the post-write dump may run): tool exit 0, hub and HID back, topology (incl. bcdDevice 8716) equals the baseline
WHEALTH=1
[ "$WRC" = 0 ] && [ ! -s "$W/topo-ref-after.diff" ] && WHEALTH=0
# evidence gate: the HID traffic that proves erase + program ran
WCOUNTS=1
[ "$N_ERASE" = 8 ] && [ "$N_WRITE" = 1 ] && [ "$N_OTHER" = 0 ] && [ "$N_ENTER" -ge 1 ] && [ "$N_RESET" = 1 ] && [ "$N_EXIT" = 0 ] && WCOUNTS=0
{
	echo "exit: $WRC (expected 0)"
	echo "replug wait: ${WAIT_S}s; topology vs baseline: $(wc -l <"$W/topo-ref-after.diff") diff lines (expected 0; includes 1122 bcdDevice $HUB_BCD)"
	echo "bcdDevice after: $(grep "^$HUB_PATH " "$W/topo-after.txt") (before: $HUB_BCD)"
	echo "kernel usb/xhci error lines (informational, the reset disconnects are expected): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$W/kernel-journal.txt")"
	echo "log error/fail lines: $(grep -aEic 'error|fail' "$W/fwupdtool.log")"
	echo "--- bank decision in the log ---"
	grep -aEi 'bank[12]ver|BackupHubFwBank1|RunningBank|Bank2Addr' "$W/fwupdtool.log" | sort | uniq -c | head -12 | cut -c1-200
	echo "--- HID command payloads ---"
	echo "erase 4083 0120 s0 01 0000, s = 0..7 (expect 8): $N_ERASE"
	echo "write command 4083 0000 0000 ... (expect 1): $N_WRITE"
	echo "other 4083 payloads (expect 0): $N_OTHER"
	echo "ISP_ENTER 4081 0100 (>=1): $N_ENTER   reset 4081 0300 (expect 1): $N_RESET   ISP_EXIT 4081 0200 (expect 0): $N_EXIT"
	echo "flash reads c082 ....: $(pcw '^c082')"
	echo "WRITE HEALTH (exit 0, topology = baseline): $([ "$WHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITE EVIDENCE (8 erase + 1 write command, no other 4083, 1 reset): $([ "$WCOUNTS" = 0 ] && echo PASS || echo FAIL)"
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
	if diff -q "$OUT/topo-ref.txt" "$D/topo-before.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
	[ $ok -ge 3 ] && break
	sleep 2
done
if [ $ok -lt 3 ]; then
	diff "$OUT/topo-ref.txt" "$D/topo-before.txt" >"$D/topo-ref-before.diff" 2>&1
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
	NDIFF=$(cmp -l "$BACKUP" "$D/flash-1122-post.bin" 2>/dev/null | wc -l)
	cmp -l "$BACKUP" "$D/flash-1122-post.bin" 2>/dev/null | awk 'NR == 1 { f = $1 } { l = $1 } END { if (NR) printf "first differing offset (1-based) %d, last %d\n", f, l }' >"$D/cmp-summary.txt"
fi
DHEALTH=1
[ "$DRC" = 0 ] && [ "$DSIZE" = "$DUMP_SIZE" ] && [ "$DFID" -ge 1 ] && [ "$DNONFF" -gt 0 ] && [ ! -s "$D/topo-ref-after.diff" ] && [ "$D4083" = 0 ] && DHEALTH=0
SAME=1
[ "$NDIFF" = 0 ] && SAME=0
{
	echo "post-write dump: exit $DRC (expected 0), size $DSIZE (expected $DUMP_SIZE), sha256 $DSHA"
	echo "non-FF bytes: $DNONFF (expected > 0)   'Flash ID: c8 40 12' lines: $DFID (expected >= 1)"
	echo "replug wait: ${WAIT_S}s; topology vs baseline: $(wc -l <"$D/topo-ref-after.diff") diff lines (expected 0)"
	echo "HID SET_REPORT: ISP_ENTER $(pcd '^40810100'), reset $(pcd '^40810300'), erase/write 4083xxxx $D4083 (expected 0)"
	echo "kernel usb/xhci error lines (informational): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$D/kernel-journal.txt")"
	echo "compare with the pre-write dump ($BACKUP_SHA): differing bytes $NDIFF (expected 0) $(cat "$D/cmp-summary.txt" 2>/dev/null)"
	echo "POST-DUMP HEALTH: $([ "$DHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "POST-DUMP == PRE-DUMP: $([ "$SAME" = 0 ] && echo PASS || echo FAIL)"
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
	echo "VERDICT 1122 W2 (same-version write + cold cycle + post-write dump): $FINAL"
	echo "claim boundary: the same-version image cannot tell 'written' from 'unchanged' by the dump alone; the erase/program proof is the 8 erase + 1 write HID commands plus the plugin's own blank check and read-back verify (exit 0). Not claimed: cross-version update, interrupted-write recovery, which bank booted, LVFS CAB flow."
} | tee "$OUT/verdict-final.txt"
echo "final-verdict $FINAL $(date -Is)" >>"$MARKER"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
echo "output dir: $OUT"
echo "Do NOT rerun. Anything other than PASS means: stop, power-cycle the dock, report."
[ "$FINAL" = PASS ]
