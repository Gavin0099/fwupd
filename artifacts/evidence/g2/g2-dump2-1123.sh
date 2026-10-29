#!/bin/bash
# G2 Dump #2: ONE `fwupdtool firmware-dump` (whole 256 KB flash, read-only) of hub 17ef:1123 only, no retry, after the W1 write.
# Same method and quirk bundle as Dump #1 (g2-dump1-1123.sh); the new dump is compared byte for byte with the Dump #1 file.
# firmware-dump = detach (ISP_ENTER) -> read flash 0..0x40000 -> attach (one hub reset). No erase, no write.
# NOT AUTHORISED until the owner gives a written one-run authorisation; this script is never started by the agent.
# Run as the normal user; only the tool and the usbmon reader go through sudo.
set -u

BUNDLE=/home/gene/p34run/bundle-fix-20261027
QUIRKS="$BUNDLE/quirks-g2dump1123"
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4.1.2
HID_PATH=1-4.1.2.4
HUB_BCD=8817
HUB_GUID=902a9f13-d633-5b5a-8b97-38f577769599
DUMP_SIZE=262144
BANK_SIZE=31744
BANK2_OFF=32768
PAYLOADS=/home/gene/p34-payloads/dump1123
DUMP1="$PAYLOADS/flash-1123-full-262144.bin"
DUMP1_SHA=e2e48fc73791a41616e6f648ecdb843384319f3820e3b1f70773d69a0cfd127c
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-DUMP2-1123.consumed"
LOCK="$STATE/.g2-dump2-1123.lock"

topo() {
	local d
	for d in /sys/bus/usb/devices/[0-9]*; do
		[ -f "$d/idVendor" ] || continue
		printf '%s %s:%s bcdDevice=%s\n' "$(basename "$d")" "$(cat "$d/idVendor")" \
			"$(cat "$d/idProduct")" "$(cat "$d/bcdDevice" 2>/dev/null)"
	done | LC_ALL=C sort
}

die() { echo "ABORT: $*" >&2; exit 1; }

# Fail-closed: the host fwupd daemon is isolated only when inactive/failed AND masked AND no fwupd process.
# The owner arranges this; this script never stops, masks or starts anything.
daemon_isolated() {
	local st en
	st=$(systemctl is-active fwupd 2>&1)
	en=$(systemctl is-enabled fwupd 2>&1)
	case "$st" in inactive | failed) ;; *) return 1 ;; esac
	case "$en" in masked | masked-runtime) ;; *) return 1 ;; esac
	pgrep -x fwupd >/dev/null && return 1
	return 0
}
DAEMON_MSG="host fwupd daemon is not isolated (needs: inactive and masked, no fwupd process); the owner must isolate it first; the hub was not touched and the authorisation is not consumed"

# ---- one-run guard: first thing, before any check or prompt ----
# The marker is created only right before fwupdtool starts and is never removed by this script. Once it exists
# (even after Ctrl-C, timeout or a failed run) every later start aborts here; re-arming needs the owner to remove
# it by hand with a new authorisation.
CONSUMED=0
FINISHED=0
MON=
BUS=
command -v flock >/dev/null || die "flock is missing"
[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the G2 Dump #2 authorisation is already consumed: $MARKER"
exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
flock -n 9 || die "another G2 Dump #2 run holds the lock $LOCK"

on_exit() {
	local rc=$?
	[ -n "$MON" ] && sudo -n pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
	[ "$CONSUMED" = 1 ] && [ "$FINISHED" != 1 ] && echo "ended-without-verdict rc=$rc $(date -Is)" >>"$MARKER"
	return 0
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ---- pre-flight: reads only, nothing is sent to the dock ----
( cd "$BUNDLE" && sha256sum -c SHA256SUMS.fix ) >/dev/null 2>&1 || die "bundle checksum failed"
( cd "$QUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "quirks-g2dump1123 checksum failed"
[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
	|| die "quirks-g2dump1123 holds unexpected files"
grep -q 'GenesysParentHubPid = 0x1122' "$QUIRKS/genesys.quirk" || die "parent PID quirk missing"
[ "$(grep -c '^\[USB' "$QUIRKS/genesys.quirk")" = 2 ] \
	&& grep -q '^\[USB\\VID_17EF&PID_1123\]' "$QUIRKS/genesys.quirk" \
	&& grep -q '^\[USB\\VID_17EF&PID_4C42\]' "$QUIRKS/genesys.quirk" \
	|| die "genesys.quirk must hold exactly the 1123 and 4C42 entries"
[ "$(sha256sum "$DUMP1" 2>/dev/null | cut -c1-64)" = "$DUMP1_SHA" ] || die "Dump #1 file missing or its sha256 differs"
( cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdtool --help 2>&1 | grep -q '^  firmware-dump ' ) \
	|| die "this fwupdtool has no firmware-dump command"

OUT=/home/gene/p34run/dump1123-g2dump2-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT/work" || die "cannot create $OUT"
topo >"$OUT/topo-before.txt"
grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
diff "$OUT/topo-ref.txt" "$OUT/topo-before.txt" >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 #1 baseline, see $OUT/topo-ref-diff.txt"
grep -q "^$HUB_PATH 17ef:1123 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1123 bcd $HUB_BCD"
grep -q "^$HID_PATH 17ef:4c42 " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:4c42"
HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(pgrep -ax fwupd 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
daemon_isolated || die "$DAEMON_MSG"
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved G2 Dump #2: ONE read-only firmware-dump of hub 17ef:1123 (HID 4c42) only, after the W1 write. It sends ISP_ENTER, reads the whole flash and then resets the hub once (attach); no erase, no write. The dump is compared with the Dump #1 file. Recovery = full dock power cycle. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the last run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Type DUMP2-1123 to send ONE firmware-dump: " a
[ "$a" = "DUMP2-1123" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# ---- run: the only step that talks to the hub ----
START=$(date +%s)
# whole bus, control URBs only: interrupt data of other devices (keystrokes) never reaches the disk
sudo sh -c "exec timeout 700 cat $USBMON/${BUS}u" \
	| awk '$4 ~ /^C[io]:/ { print; fflush() }' >"$OUT/usbmon-ctl.txt" &
MON=$!
sleep 2
# the capture must be running before the hub is touched; failing here does not consume the authorisation
kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null \
	|| die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
daemon_isolated || die "$DAEMON_MSG"
[ "$(cat /sys/bus/usb/devices/$HUB_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HID_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HUB_PATH/busnum 2>&1)" = "$HUB_DEV $HID_DEV $BUS" ] \
	|| die "bus/devnum of the hub or its HID changed since pre-flight; the hub was not touched and the authorisation is not consumed"
topo | diff -q "$OUT/topo-before.txt" - >/dev/null \
	|| die "topology changed since pre-flight; the hub was not touched and the authorisation is not consumed"
# consume the authorisation; atomic create-exclusive, so a second start cannot pass
( set -C; printf 'consumed %s\nscript_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$OUT" "$HUB_DEV" "$HID_DEV" >"$MARKER" ) 2>/dev/null \
	|| die "cannot create the one-run marker $MARKER; fwupdtool was not started"
CONSUMED=1
sudo env CACHE_DIRECTORY="$OUT/work/cache" STATE_DIRECTORY="$OUT/work/state" \
	FWUPD_LOCALSTATEDIR="$OUT/work/local" FWUPD_DATADIR_QUIRKS="$QUIRKS" \
	LD_LIBRARY_PATH="$BUNDLE/lib" timeout 600 "$BUNDLE/fwupdtool" -vv --plugins genesys \
	firmware-dump "$OUT/flash-1123.bin" "$HUB_GUID" </dev/null \
	>"$OUT/fwupdtool.log" 2>&1
echo "exit=$?" >"$OUT/exit-code.txt"
echo "tool-exited $(cat "$OUT/exit-code.txt") $(date -Is)" >>"$MARKER"
sleep 2
sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
wait "$MON" 2>/dev/null

# ---- post-run: observation only ----
sudo chown "$(id -u):$(id -g)" "$OUT/flash-1123.bin" 2>/dev/null
topo >"$OUT/topo-after.txt"
diff "$OUT/topo-before.txt" "$OUT/topo-after.txt" >"$OUT/topo-before-after.diff" 2>&1
journalctl -k --since "@$START" --no-pager >"$OUT/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ { print $6, $7, $8 }' "$OUT/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$OUT/co-requests.txt"
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$OUT/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$OUT/hid-set-report-heads.txt"
pc() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$OUT/hid-set-report-heads.txt"; }
NEW="$OUT/flash-1123.bin"
{
	echo "exit: $(cat "$OUT/exit-code.txt") (expected exit=0)"
	echo "dump size: $(stat -c %s "$NEW" 2>&1) (expected $DUMP_SIZE)"
	echo "dump #2 sha256: $(sha256sum "$NEW" 2>&1 | cut -c1-64)"
	echo "dump #1 sha256: $DUMP1_SHA"
	if [ "$(stat -c %s "$NEW" 2>/dev/null)" = "$DUMP_SIZE" ]; then
		if cmp -s "$DUMP1" "$NEW"; then
			echo "COMPARE: IDENTICAL to Dump #1 (all $DUMP_SIZE bytes)"
		else
			cmp -l "$DUMP1" "$NEW" >"$OUT/cmp-l.txt" 2>&1
			echo "COMPARE: DIFFERENT, $(wc -l <"$OUT/cmp-l.txt") differing bytes (list in cmp-l.txt; offsets are 1-based decimal)"
			echo "  in bank1 (0-$((BANK_SIZE - 1))): $(awk -v n="$BANK_SIZE" '$1 <= n' "$OUT/cmp-l.txt" | wc -l)"
			echo "  in bank2 ($BANK2_OFF-$((BANK2_OFF + BANK_SIZE - 1))): $(awk -v a="$BANK2_OFF" -v n="$BANK_SIZE" '$1 > a && $1 <= a + n' "$OUT/cmp-l.txt" | wc -l)"
			echo "  elsewhere: $(awk -v a="$BANK2_OFF" -v n="$BANK_SIZE" '$1 > n && !($1 > a && $1 <= a + n)' "$OUT/cmp-l.txt" | wc -l)"
			echo "  first 10 differing offsets:"
			head -10 "$OUT/cmp-l.txt"
		fi
	fi
	echo "topology diff lines: $(wc -l <"$OUT/topo-before-after.diff")"
	echo "kernel usb/xhci error lines: $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$OUT/kernel-journal.txt")"
	echo "--- HID command payloads (advisory counts, classify by hand) ---"
	echo "4083 payloads, erase or write (expect 0): $(pc '^4083')"
	echo "ISP_ENTER 4081 0100 (>=1): $(pc '^40810100')   reset 4081 0300 (expect 1): $(pc '^40810300')   ISP_EXIT 4081 0200 (expect 0): $(pc '^40810200')"
	echo "flash reads c082 ....: $(pc '^c082')"
	echo "co-requests (count bmRequestType bRequest wValue):"
	cat "$OUT/co-requests.txt"
} >"$OUT/verdict.txt" 2>&1
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
cat "$OUT/verdict.txt"
echo "output dir: $OUT"
echo "Do NOT rerun. A wrong dump size, a topology diff other than the 1123 hub and its HID re-enumerating, any 4083 payload or a kernel error line means: stop, power-cycle the dock, report."
