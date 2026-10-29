#!/bin/bash
# C07 post-write dump: ONE read-only firmware-dump of hub 17ef:1121 after the C07 cabinet downgrade (86.24 -> 86.17). The C07
# write run (c07write1121-c07-20261029-094744) sent 11 erase + 1 write + 1 reset, the engine read-back verify passed, the hub came
# back with the expected topology, but fwupdtool exited 1 with "device version not updated on success, 86.17 != 86.24" because the
# hub still reports 8624 (bcdDevice of both halves). The write health gate (exit 0) therefore stopped the run before its own dump.
# This script reads the flash to show what the two banks really hold. Preset criterion (the same as C07): the whole flash equals
# the pre-write dump (1121 after W3, fixed read path) with bank1 (0x0, 0xb000 B) replaced by the 86.17 image.
# Reads only: no write command is sent; the hub resets once about 5 s after the dump (the whole dock drops for a few seconds).
# NOT AUTHORISED until the owner gives a written one-run authorisation; never started by the agent. Run as the normal user
# inside tmux; only the tool and the usbmon reader go through sudo.
#   bash g2-c07-postdump-1121.sh [--preflight-only]
set -u

BUNDLE=/home/gene/p34run/bundle-fix2-20261028
DQUIRKS="$BUNDLE/quirks-g2run7"          # the quirks Dump #4/#5 used
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4
HID_PATH=1-4.6
BCD_OK="8617 8624"
HUB_GUID=acdfc70f-41ef-570f-9aae-6d2ad3179728
PAYLOADS=/home/gene/p34-payloads/dump1122-1121
IMAGE=/home/gene/p34-payloads/Hub/HubFW/GL3525-OVY1L_LNV_P34WD_L1_FW8617.bin
IMAGE_SIZE=45056
IMAGE_SHA=$(sha256sum "$IMAGE" 2>/dev/null | cut -c1-64)
IMAGE_SHA_EXP=bea58f416ae7e8b046fb2cf90a42bad29d7d18c791fcd432a297d1995359fa5c
BACKUP="$PAYLOADS/flash-1121-postW3-full-262144.bin"
BACKUP_SHA=ccbdb27f95d74910457abea6b24dddf1c8e20e193088111e59503008c828a2cc
POST="$PAYLOADS/flash-1121-postC07-full-262144.bin"
DUMP_SIZE=262144
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-C07DUMP-1121.consumed"
LOCK="$STATE/.g2-c07dump-1121.lock"
REPLUG_MAX_S=100
PREV=/home/gene/p34run/c07write1121-c07-20261029-094744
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

# masks the bcdDevice of the 1121 (USB2) and 1124 (USB3) halves
mask() { sed -E 's/^([0-9]+-4 17ef:112[14] bcdDevice=)[0-9]{4}$/\1XXXX/'; }
bcd_of() { grep "^$1 " "$2" | sed 's/.*bcdDevice=//'; }
bcd_ok() { [ -n "$1" ] && [ "$1" = "$2" ] && case " $BCD_OK " in *" $1 "*) true ;; *) false ;; esac; }

# ---- one-run guard: first thing, before any check or prompt ----
CONSUMED=0
FINISHED=0
MON=
BUS=
command -v flock >/dev/null || die "flock is missing"
if [ "$PRE" = 0 ]; then
	[ -n "${TMUX:-}" ] || die "run this inside tmux; the authorisation is not consumed"
	[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the C07 post-dump authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another C07 post-dump run holds the lock $LOCK"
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
( cd "$DQUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "$DQUIRKS checksum failed"
[ "$(ls "$DQUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
	|| die "$DQUIRKS holds unexpected files"
[ "$(grep -c '^\[USB' "$DQUIRKS/genesys.quirk")" = 2 ] \
	&& grep -q '^\[USB\\VID_17EF&PID_1121\]' "$DQUIRKS/genesys.quirk" \
	&& grep -q '^\[USB\\VID_17EF&PID_F00F\]' "$DQUIRKS/genesys.quirk" \
	|| die "$DQUIRKS/genesys.quirk must hold exactly the 1121 and F00F entries"
grep -q '^GenesysHidProxyPid = 0xF00F$' "$DQUIRKS/genesys.quirk" || die "HID proxy PID quirk missing"
grep -q '^Flags = strict-project-check,hid-transport,require-hid-proxy,single-hid-proxy$' "$DQUIRKS/genesys.quirk" || die "1121 dump Flags line differs"
[ "$IMAGE_SHA" = "$IMAGE_SHA_EXP" ] && [ "$(stat -c %s "$IMAGE" 2>/dev/null)" = "$IMAGE_SIZE" ] || die "image missing, wrong size or sha256: $IMAGE"
[ "$(sha256sum "$BACKUP" 2>/dev/null | cut -c1-64)" = "$BACKUP_SHA" ] || die "pre-write dump missing or its sha256 differs"
[ "$(stat -c %s "$BACKUP")" = "$DUMP_SIZE" ] || die "pre-write dump has the wrong size"
[ -e "$POST" ] || [ -L "$POST" ] && die "$POST already exists"
[ -s "$PREV/write/verdict.txt" ] && [ -s "$PREV/write/fwupdtool.log" ] || die "the C07 write run output is missing: $PREV"
H=$(cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$H" | grep -q '^  firmware-dump ' || die "this fwupdtool has no firmware-dump command"

if [ "$PRE" = 1 ]; then
	OUT=$(mktemp -d /tmp/c07dump-preflight-XXXXXX)
else
	OUT=/home/gene/p34run/c07postdump1121-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$OUT" || die "cannot create $OUT"
fi
mkdir -p "$OUT/work" || die "cannot create $OUT/work"

grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
mask <"$OUT/topo-ref.txt" >"$OUT/topo-exp.txt"
[ "$(diff "$OUT/topo-ref.txt" "$OUT/topo-exp.txt" | grep -c '^<')" = 2 ] || die "cannot derive the expected topology"
topo >"$OUT/topo-before.txt"
mask <"$OUT/topo-before.txt" | diff "$OUT/topo-exp.txt" - >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 baseline (bcd of the 1121/1124 halves masked), see $OUT/topo-ref-diff.txt"
bcd_ok "$(bcd_of "$HUB_PATH" "$OUT/topo-before.txt")" "$(bcd_of "2-${HUB_PATH#*-}" "$OUT/topo-before.txt")" || die "bcdDevice of the 1121/1124 halves differs or is not in: $BCD_OK"
grep -q "^$HID_PATH 17ef:f00f " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:f00f"
# expected flash: the pre-write dump with bank1 (0x0, $IMAGE_SIZE bytes) replaced by the 86.17 image
cp "$BACKUP" "$OUT/expected-post.bin" && chmod u+w "$OUT/expected-post.bin" && dd if="$IMAGE" of="$OUT/expected-post.bin" conv=notrunc status=none \
	&& [ "$(stat -c %s "$OUT/expected-post.bin")" = "$DUMP_SIZE" ] || die "cannot build the expected post-write flash"
cmp -s "$OUT/expected-post.bin" "$PREV/expected-post.bin" || die "the expected flash differs from the one the C07 write run derived"
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: bundle, dump quirk dir, vendor image sha256, pre-write dump (after W3), C07 write run output present, expected flash equal to the one of the write run, topology equals the baseline with the bcd of the 1121/1124 halves masked (now $(bcd_of "$HUB_PATH" "$OUT/topo-before.txt")), daemon isolated, no post-dump file exists. Nothing was sent to the dock."
	exit 0
fi

HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(pgrep -ax fwupd 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) image=$IMAGE_SHA hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS prev=$PREV" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved ONE read-only fwupdtool firmware-dump of hub 17ef:1121 (HID f00f, hid-transport) after the C07 write run: it reads the whole 256 KB flash (no erase, no write), then the hub resets once about 5 s later and the whole dock drops for a few seconds. The result is compared with the expected flash (pre-write dump $BACKUP_SHA with bank1 replaced by the 86.17 image). Not retried on any failure."
read -r -p "Dock fully power-cycled and the baseline re-read since the C07 write run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Type DUMP-1121-C07 to send ONE read-only firmware-dump: " a
[ "$a" = "DUMP-1121-C07" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# the hub resets about 5 s after the read ends: wait 8 s, then until the masked topology equals the expected one in 3 consecutive reads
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

start_usbmon() { # $1 = timeout s, $2 = output file; whole bus, control URBs only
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

D="$OUT/post"
mkdir -p "$D/work" || die "cannot create $D"
daemon_isolated || die "$DAEMON_MSG; the authorisation is not consumed"
topo | diff -q "$OUT/topo-before.txt" - >/dev/null || die "topology changed since pre-flight; the hub was not touched and the authorisation is not consumed"
DSTART=$(date +%s)
start_usbmon 300 "$D/usbmon-ctl.txt" || die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
( set -C; printf 'consumed %s\nscript_sha256=%s\nout=%s\nprev=%s\nhub_devnum=%s hid_devnum=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$OUT" "$PREV" "$HUB_DEV" "$HID_DEV" >"$MARKER" ) 2>/dev/null \
	|| die "cannot create the one-run marker $MARKER; fwupdtool was not started"
CONSUMED=1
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
[ "$DRC" = 0 ] && [ "$DSIZE" = "$DUMP_SIZE" ] && [ "$DFID" -ge 1 ] && [ "$DNONFF" -gt 0 ] && [ ! -s "$D/topo-ref-after.diff" ] && [ "$D4083" = 0 ] \
	&& bcd_ok "$(bcd_of "$HUB_PATH" "$D/topo-after.txt")" "$(bcd_of "2-${HUB_PATH#*-}" "$D/topo-after.txt")" && DHEALTH=0
SAME=1
[ "$NDIFF" = 0 ] && SAME=0
{
	echo "post-write dump: exit $DRC (expected 0), size $DSIZE (expected $DUMP_SIZE), sha256 $DSHA"
	echo "non-FF bytes: $DNONFF (expected > 0)   'Flash ID: c8 40 12' lines: $DFID (expected >= 1)"
	echo "replug wait: ${WAIT_S}s; topology vs baseline (bcd of 1121/1124 masked): $(wc -l <"$D/topo-ref-after.diff") diff lines (expected 0)"
	echo "HID SET_REPORT: ISP_ENTER $(pcd '^40810100'), reset $(pcd '^40810300'), erase/write 4083xxxx $D4083 (expected 0)"
	echo "kernel usb/xhci error lines (informational): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$D/kernel-journal.txt")"
	echo "bank1 (0x0) equals the 86.17 image: $B1   bank2 (0xb000) equals the pre-write bank2 (86.24): $B2"
	echo "bcdDevice before the dump: USB2 half $(bcd_of "$HUB_PATH" "$OUT/topo-before.txt"), USB3 half $(bcd_of "2-${HUB_PATH#*-}" "$OUT/topo-before.txt"); after: USB2 half $(bcd_of "$HUB_PATH" "$D/topo-after.txt"), USB3 half $(bcd_of "2-${HUB_PATH#*-}" "$D/topo-after.txt") (information)"
	echo "compare of the whole flash with the expected flash (pre-write dump $BACKUP_SHA with bank1 replaced by the 86.17 image): differing bytes $NDIFF (expected 0) $(cat "$D/cmp-summary.txt" 2>/dev/null)"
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
[ "$DHEALTH" = 0 ] && [ "$SAME" = 0 ] && FINAL=PASS
{
	echo "VERDICT 1121 C07 post-write dump (whole-flash criterion): $FINAL"
	echo "claim boundary: one read-only dump of 1121 after the C07 cabinet install (the install itself ended with fwupdtool exit 1: the hub kept reporting 8624). Shows what the two banks hold; not claimed: which bank the hub boots, the upgrade direction, bank1-newer-than-bank2 branch, daemon/fwupdmgr path and RemoveDelay there, ISP_EXIT / exit-isp-before-reset, interrupted-write recovery, LVFS flow."
} | tee "$OUT/verdict-final.txt"
echo "final-verdict $FINAL $(date -Is)" >>"$MARKER"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
echo "output dir: $OUT"
echo "Do NOT rerun. Anything other than PASS means: stop, power-cycle the dock, report."
[ "$FINAL" = PASS ]
