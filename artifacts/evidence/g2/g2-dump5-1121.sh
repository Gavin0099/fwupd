#!/bin/bash
# G2 Dump #5: ONE `fwupdtool firmware-dump` (whole 256 KB flash, read-only) of hub 17ef:1121 only. No retry.
# Follow-up of Dump #4: its image was skewed above 0x10000 (plugin read chunking crossed 64 KB, fixed in
# commit 6106ad647). Same read-only command, but the bundle is bundle-fix2-20261028 (libfwupdengine.so with the fix).
# Extra pass criterion: flash page 1 (first 0xff00 bytes) must differ from page 0 (Dump #4 had them identical).
# firmware-dump = detach (ISP_ENTER) -> read flash 0..0x40000 -> attach (one hub reset). No erase, no write.
# NOT AUTHORISED until the owner gives a written one-run authorisation; this script is never started by the agent.
# Run as the normal user; only the tool and the usbmon reader go through sudo.
#   bash g2-dump5-1121.sh                  full run
#   bash g2-dump5-1121.sh --preflight-only reads only: all checks, no prompt, no marker, nothing sent to the dock
set -u

BUNDLE=/home/gene/p34run/bundle-fix2-20261028
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
DUMP_SIZE=262144
PAYLOADS=/home/gene/p34-payloads/dump1122-1121
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-DUMP5-1121.consumed"
LOCK="$STATE/.g2-dump5-1121.lock"
PRE=0
[ "${1:-}" = "--preflight-only" ] && PRE=1

# sets N HUB_PATH HID_PATH HUB_PID HID_PID BCD GUID QUIRKS (PIDs upper case as in the quirk files)
spec() {
	case "$1" in
	1122)
		N=1122 HUB_PATH=1-4.1 HID_PATH=1-4.1.5 HUB_PID=1122 HID_PID=4C41 BCD=8716
		GUID=86123aec-72f8-5b77-94ff-d07116d47de3 # PID_1122&IC_352350&BONDING_0F, from the Run #6 log
		QUIRKS="$BUNDLE/quirks-g2run6"
		;;
	1121)
		N=1121 HUB_PATH=1-4 HID_PATH=1-4.6 HUB_PID=1121 HID_PID=F00F BCD=8624
		GUID=acdfc70f-41ef-570f-9aae-6d2ad3179728 # PID_1121&IC_352510&BONDING_F8, from the Run #7 log
		QUIRKS="$BUNDLE/quirks-g2run7"
		;;
	esac
}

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

# ---- one-run guard: first thing ----
# The marker is created only right before the first fwupdtool starts and is never removed by this script.
CONSUMED=0
FINISHED=0
MON=
BUS=
command -v flock >/dev/null || die "flock is missing"
if [ "$PRE" = 0 ]; then
	[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the G2 Dump #5 authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another G2 Dump #5 run holds the lock $LOCK"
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
grep -q "^29545fdafffa4525789058bb3443f073c9e0cd975a39635e7c3905ecf446b153  lib/libfwupdengine.so\$" "$BUNDLE/SHA256SUMS.fix" || die "bundle is not the fixed engine build"
( cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdtool --help 2>&1 | grep -q '^  firmware-dump ' ) \
	|| die "this fwupdtool has no firmware-dump command"
for h in 1121; do
	spec "$h"
	( cd "$QUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "$QUIRKS checksum failed"
	[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
		|| die "$QUIRKS holds unexpected files"
	[ "$(grep -c '^\[USB' "$QUIRKS/genesys.quirk")" = 2 ] \
		&& grep -q "^\[USB\\\\VID_17EF&PID_${HUB_PID}\]" "$QUIRKS/genesys.quirk" \
		&& grep -q "^\[USB\\\\VID_17EF&PID_${HID_PID}\]" "$QUIRKS/genesys.quirk" \
		|| die "$QUIRKS/genesys.quirk must hold exactly the $HUB_PID and $HID_PID entries"
	[ -e "$PAYLOADS/flash-$N-full-$DUMP_SIZE-fix64k.bin" ] && die "$PAYLOADS/flash-$N-full-$DUMP_SIZE-fix64k.bin already exists"
done

if [ "$PRE" = 1 ]; then
	OUT=$(mktemp -d /tmp/g2dump5-preflight-XXXXXX)
else
	OUT=/home/gene/p34run/dump1121-g2dump5-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$OUT" || die "cannot create $OUT"
fi
grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
topo >"$OUT/topo-start.txt"
diff "$OUT/topo-ref.txt" "$OUT/topo-start.txt" >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 baseline, see $OUT/topo-ref-diff.txt"
for h in 1121; do
	spec "$h"
	grep -q "^$HUB_PATH 17ef:${HUB_PID,,} bcdDevice=$BCD\$" "$OUT/topo-start.txt" || die "hub $HUB_PATH is not 17ef:${HUB_PID,,} bcd $BCD"
	grep -q "^$HID_PATH 17ef:${HID_PID,,} " "$OUT/topo-start.txt" || die "$HID_PATH is not 17ef:${HID_PID,,}"
done
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: bundle, the 1121 quirk dir, topology equals the baseline, daemon isolated, no destination file exists. Nothing was sent to the dock."
	exit 0
fi

echo "Authorisation: the owner approved G2 Dump #5: ONE read-only firmware-dump of hub 17ef:1121 (HID f00f). It sends ISP_ENTER, reads the whole flash and resets the hub once (attach); no erase, no write. The reset drops the whole dock for a few seconds. Recovery = full dock power cycle. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the last run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Type DUMP-1121 to send ONE firmware-dump of 1121: " a
[ "$a" = "DUMP-1121" ] || die "not confirmed"

sudo -v || die "sudo failed"
BUS=$(cat /sys/bus/usb/devices/1-4/busnum)
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# returns 0 = PASS, 1 = FAIL; prints the verdict
dump_phase() {
	local out start t ok pass=1 rc
	spec "$1"
	out="$OUT/$N"
	mkdir -p "$out/work" || return 1
	topo >"$out/topo-before.txt"
	diff -q "$OUT/topo-ref.txt" "$out/topo-before.txt" >/dev/null || { echo "ABORT: topology differs from the baseline before $N; hub not touched"; return 1; }
	daemon_isolated || { echo "ABORT: $DAEMON_MSG"; return 1; }
	sudo -v || { echo "ABORT: sudo failed; hub not touched"; return 1; }
	local hub_dev hid_dev
	hub_dev=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum) && hid_dev=$(cat /sys/bus/usb/devices/$HID_PATH/devnum) \
		|| { echo "ABORT: hub or HID path missing; hub not touched"; return 1; }
	echo "hub_devnum=$hub_dev hid_devnum=$hid_dev bus=$BUS tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64)" >"$out/run-info.txt"

	start=$(date +%s)
	# whole bus, control URBs only: interrupt data of other devices (keystrokes) never reaches the disk
	sudo sh -c "exec timeout 300 cat $USBMON/${BUS}u" | awk '$4 ~ /^C[io]:/ { print; fflush() }' >"$out/usbmon-ctl.txt" &
	MON=$!
	sleep 2
	kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null \
		|| { echo "ABORT: usbmon capture is not running; hub not touched"; return 1; }
	topo | diff -q "$out/topo-before.txt" - >/dev/null || { echo "ABORT: topology changed since the check; hub not touched"; return 1; }
	if [ ! -e "$MARKER" ]; then
		( set -C; printf 'consumed %s\nscript_sha256=%s\nout=%s\n' "$(date -Is)" "$(sha256sum "$0" | cut -c1-64)" "$OUT" >"$MARKER" ) 2>/dev/null \
			|| { echo "ABORT: cannot create the one-run marker $MARKER; fwupdtool not started"; return 1; }
		CONSUMED=1
	fi
	echo "phase-$N-start $(date -Is) hub_devnum=$hub_dev hid_devnum=$hid_dev" >>"$MARKER"

	sudo env CACHE_DIRECTORY="$out/work/cache" STATE_DIRECTORY="$out/work/state" \
		FWUPD_LOCALSTATEDIR="$out/work/local" FWUPD_DATADIR_QUIRKS="$QUIRKS" \
		LD_LIBRARY_PATH="$BUNDLE/lib" timeout 240 "$BUNDLE/fwupdtool" -vv --plugins genesys \
		firmware-dump "$out/flash-$N.bin" "$GUID" </dev/null >"$out/fwupdtool.log" 2>&1
	rc=$?
	echo "exit=$rc" >"$out/exit-code.txt"
	echo "phase-$N-tool-exited $rc $(date -Is)" >>"$MARKER"

	# the hub resets about 5 s after the read starts and may do so after the tool has exited (Dump #3 saw the baseline too early):
	# wait 8 s, then until the topology equals the baseline in 3 consecutive reads, at most 40 s
	sleep 8
	t=8
	ok=0
	while [ $t -lt 48 ] && [ $ok -lt 3 ]; do
		topo >"$out/topo-after.txt"
		if diff -q "$OUT/topo-ref.txt" "$out/topo-after.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
		sleep 1
		t=$((t + 1))
	done
	sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
	wait "$MON" 2>/dev/null
	MON=
	topo >"$out/topo-after.txt"
	diff "$OUT/topo-ref.txt" "$out/topo-after.txt" >"$out/topo-ref-after.diff" 2>&1
	sudo chown "$(id -u):$(id -g)" "$out/flash-$N.bin" 2>/dev/null
	journalctl -k --since "@$start" --no-pager >"$out/kernel-journal.txt" 2>&1
	awk '$3 == "S" && $4 ~ /^Co:/ { print $6, $7, $8 }' "$out/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$out/co-requests.txt"
	awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$out/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$out/hid-set-report-heads.txt"
	pc() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$out/hid-set-report-heads.txt"; }

	local size sha nonff flashid n4083 pagesdiffer
	size=$(stat -c %s "$out/flash-$N.bin" 2>/dev/null || echo 0)
	sha=$(sha256sum "$out/flash-$N.bin" 2>/dev/null | cut -c1-64)
	nonff=$(tr -d '\377' <"$out/flash-$N.bin" 2>/dev/null | wc -c)
	flashid=$(grep -cE 'Flash ID: +c8 40 12' "$out/fwupdtool.log")
	n4083=$(pc '^4083')
	cmp -s <(head -c 65280 "$out/flash-$N.bin") <(tail -c +65537 "$out/flash-$N.bin" | head -c 65280) && pagesdiffer=0 || pagesdiffer=1
	[ "$rc" = 0 ] && [ "$size" = "$DUMP_SIZE" ] && [ "$flashid" -ge 1 ] && [ "$nonff" -gt 0 ] \
		&& [ ! -s "$out/topo-ref-after.diff" ] && [ "$n4083" = 0 ] && [ "$pagesdiffer" = 1 ] && pass=0
	{
		echo "hub: $N  exit: $rc (expected 0)"
		echo "dump size: $size (expected $DUMP_SIZE)"
		echo "dump sha256: $sha"
		echo "non-FF bytes: $nonff (expected > 0)"
		echo "'Flash ID: c8 40 12' lines: $flashid (expected >= 1)"
		echo "first 0xff00 bytes of page 1 differ from page 0: $([ "$pagesdiffer" = 1 ] && echo yes || echo NO) (expected yes; Dump #4 had them identical)"
		echo "replug wait: ${t}s; topology vs baseline: $(wc -l <"$out/topo-ref-after.diff") diff lines (expected 0)"
		echo "HID SET_REPORT: ISP_ENTER $(pc '^40810100'), reset $(pc '^40810300'), erase/write 4083xxxx $n4083 (expected 0)"
		echo "kernel usb/xhci error lines (informational, the reset disconnects are expected): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$out/kernel-journal.txt")"
		echo "VERDICT $N: $([ "$pass" = 0 ] && echo PASS || echo FAIL)"
	} | tee "$out/verdict.txt"
	echo "phase-$N-verdict $([ "$pass" = 0 ] && echo PASS || echo FAIL) $(date -Is)" >>"$MARKER"
	if [ "$pass" = 0 ]; then
		mkdir -p "$PAYLOADS" && cp -n "$out/flash-$N.bin" "$PAYLOADS/flash-$N-full-$DUMP_SIZE-fix64k.bin" \
			&& chmod 444 "$PAYLOADS/flash-$N-full-$DUMP_SIZE-fix64k.bin" \
			&& [ "$(sha256sum "$PAYLOADS/flash-$N-full-$DUMP_SIZE-fix64k.bin" | cut -c1-64)" = "$sha" ] \
			&& echo "copy kept outside the repo: $PAYLOADS/flash-$N-full-$DUMP_SIZE-fix64k.bin" \
			|| echo "WARNING: copy to $PAYLOADS failed; the dump stays in $out"
	fi
	return $pass
}

dump_phase 1121
RC=$?
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
echo "output dir: $OUT"
echo "Do NOT rerun. Anything other than PASS, a topology diff or a wrong dump size means: stop, power-cycle the dock, report."
exit $RC
