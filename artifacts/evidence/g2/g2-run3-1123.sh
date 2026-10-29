#!/bin/bash
# G2 Run #3: ONE `fwupdtool --plugins genesys get-devices` against hub 17ef:1123 only, no retry.
# NOT AUTHORISED until the owner says so for this run. Run as the normal user; only the tool and the
# usbmon reader go through sudo. See g2-run3-runbook.md for the stop conditions and recovery.
#   bash g2-run3-1123.sh                      full run
#   bash g2-run3-1123.sh --check-usbmon F H D analysis only: usbmon file F, hub devnum H, HID devnum D
set -u

BUNDLE=/home/gene/p34run/bundle
QUIRKS="$BUNDLE/quirks-g2run3"
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4.1.2
HID_PATH=1-4.1.2.4
HUB_BCD=8817
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-RUN3.consumed"
LOCK="$STATE/.g2-run3.lock"

# hub requests allowed by the setup chain (bmRequestType bRequest wValue); anything else is a STOP
ALLOWED_HUB_VENDOR="40_81_0001 c0_82_0502 c0_82_1d02 c0_82_4b01 c0_82_9001 c0_82_9f02"

topo() {
	local d
	for d in /sys/bus/usb/devices/[0-9]*; do
		[ -f "$d/idVendor" ] || continue
		printf '%s %s:%s bcdDevice=%s\n' "$(basename "$d")" "$(cat "$d/idVendor")" \
			"$(cat "$d/idProduct")" "$(cat "$d/bcdDevice" 2>/dev/null)"
	done | LC_ALL=C sort
}

# prints one verdict line per finding; exit 0 = PASS, 1 = STOP finding, 2 = inconclusive
check_usbmon() { # file hub_devnum hid_devnum
	local f="$1" hub hid
	hub=$(printf '%03d' "$2")
	hid=$(printf '%03d' "$3")
	awk -v hub=":$hub:0" -v hid=":$hid:0" -v allowed="$ALLOWED_HUB_VENDOR" '
	BEGIN { n = split(allowed, a, " "); for (i = 1; i <= n; i++) ok[a[i]] = 1; rc = 0 }
	$3 == "S" && $5 == "s" {
		pipe = $4; req = tolower($6) "_" tolower($7) "_" tolower($8)
		t = tolower(substr($6, 1, 1)); vendor = (t == "4" || t == "c"); out = (index("01234567", t) > 0)
		if (index(pipe, hub)) {
			hubn++
			if (vendor) {
				vend[req]++
				if (!(req in ok)) { print "STOP hub vendor request not in allow-list: " req; rc = 1 }
			} else if (out) {
				print "WARN hub non-vendor OUT request: " req; warn++
			}
		} else if (index(pipe, hid)) {
			hidn++
			if (vendor || (tolower($6) == "21" && tolower($7) == "09")) {
				print "STOP hid vendor request or SET_REPORT: " req; rc = 1
			}
		}
	}
	END {
		for (r in vend) print "INFO hub vendor " r " x" vend[r]
		if (vend["40_81_0001"] != 1) { print "STOP ISP_ENTER (40 81 0001) count is " vend["40_81_0001"] + 0 ", expected 1"; rc = 1 }
		if (hubn == 0) { print "INCONCLUSIVE no control URB of the hub in the capture"; rc = 2 }
		print "INFO hub setup URBs " hubn + 0 ", hid setup URBs " hidn + 0 ", warnings " warn + 0
		exit rc
	}' "$f"
}

if [ "${1:-}" = "--check-usbmon" ]; then
	check_usbmon "$2" "$3" "$4"
	exit $?
fi

die() { echo "ABORT: $*" >&2; exit 1; }

# The host fwupd daemon must not be able to touch the hub during the run. Fail-closed: it is isolated only
# when the unit is inactive/failed AND masked (so D-Bus activation cannot restart it) AND no fwupd process
# exists. The owner arranges this (see the runbook); this script never stops, masks or starts anything.
daemon_isolated() {
	local st en
	st=$(systemctl is-active fwupd 2>&1)
	en=$(systemctl is-enabled fwupd 2>&1)
	case "$st" in inactive | failed) ;; *) return 1 ;; esac
	case "$en" in masked | masked-runtime) ;; *) return 1 ;; esac
	pgrep -x fwupd >/dev/null && return 1
	return 0
}
DAEMON_MSG="host fwupd daemon is not isolated (needs: inactive and masked, no fwupd process); the owner must isolate it first, see the runbook; the hub was not touched and the authorisation is not consumed"

# ---- one-run guard: first thing, before any check or prompt ----
# The marker is created only right before fwupdtool starts and is never removed by this script. A
# pre-flight failure does not create it; once it exists (even after Ctrl-C, timeout or a failed run)
# every later start aborts here. Re-arming needs the owner to remove it by hand with a new authorisation.
CONSUMED=0
FINISHED=0
MON=
command -v flock >/dev/null || die "flock is missing"
[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the G2 Run #3 authorisation is already consumed: $MARKER"
exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
flock -n 9 || die "another G2 Run #3 holds the lock $LOCK"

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
( cd "$BUNDLE" && sha256sum -c ../SHA256SUMS ) >/dev/null 2>&1 || die "bundle checksum failed"
( cd "$QUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "quirks-g2run3 checksum failed"
[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
	|| die "quirks-g2run3 holds unexpected files"
grep -q 'GenesysParentHubPid = 0x1122' "$QUIRKS/genesys.quirk" || die "parent PID quirk missing"

OUT=/home/gene/p34run/run1123-g2run3-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT/work" || die "cannot create $OUT"
topo >"$OUT/topo-before.txt"
grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
diff "$OUT/topo-ref.txt" "$OUT/topo-before.txt" >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 #1 baseline, see $OUT/topo-ref-diff.txt"
grep -q "^$HUB_PATH 17ef:1123 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1123 bcd $HUB_BCD"
HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(pgrep -ax fwupd 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
daemon_isolated || die "$DAEMON_MSG"
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved G2 Run #3 for hub 17ef:1123 only. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the last run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Type RUN-G2-3 to send ONE get-devices: " a
[ "$a" = "RUN-G2-3" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# ---- run: the only step that talks to the hub ----
START=$(date +%s)
# only control URBs of the hub and its HID reach the disk; other devices' interrupt data (keystrokes) never do
sudo sh -c "exec timeout 150 cat $USBMON/${BUS}u" \
	| awk -v h=":$(printf '%03d' "$HUB_DEV"):0" -v d=":$(printf '%03d' "$HID_DEV"):0" \
		'index($4, h) || index($4, d) { print; fflush() }' >"$OUT/usbmon-ctl.txt" &
MON=$!
sleep 2
# the capture must be running before the hub is touched; failing here does not consume the authorisation
kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null \
	|| die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
# last look at the daemon before the first possibly hub-touching command (it could have been started since pre-flight)
daemon_isolated || die "$DAEMON_MSG"
# the capture filter was built from the pre-flight bus/devnum values; re-read them (they change on re-enumeration)
# and the topology now, before the marker, so a change since pre-flight cannot send the tool to a hub we do not watch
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
	LD_LIBRARY_PATH="$BUNDLE/lib" timeout 120 "$BUNDLE/fwupdtool" -vv --plugins genesys get-devices \
	>"$OUT/fwupdtool.log" 2>&1
echo "exit=$?" >"$OUT/exit-code.txt"
echo "tool-exited $(cat "$OUT/exit-code.txt") $(date -Is)" >>"$MARKER"
sleep 2
sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
wait "$MON" 2>/dev/null

# ---- post-run: observation only ----
topo >"$OUT/topo-after.txt"
diff "$OUT/topo-before.txt" "$OUT/topo-after.txt" >"$OUT/topo-before-after.diff" 2>&1
journalctl -k --since "@$START" --no-pager >"$OUT/kernel-journal.txt" 2>&1
{
	echo "exit: $(cat "$OUT/exit-code.txt")"
	echo "topology diff lines: $(wc -l <"$OUT/topo-before-after.diff")"
	echo "kernel usb/xhci error lines: $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$OUT/kernel-journal.txt")"
	echo "log: $(grep -E 'ignoring: failed to setup|CFI: ' "$OUT/fwupdtool.log" | head -3 | tr '\n' '|')"
	check_usbmon "$OUT/usbmon-ctl.txt" "$HUB_DEV" "$HID_DEV"
	echo "usbmon-check rc=$?"
} >"$OUT/verdict.txt" 2>&1
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
cat "$OUT/verdict.txt"
echo "output dir: $OUT"
echo "Do NOT rerun. Any STOP, topology diff or kernel error line means: stop, power-cycle, report."
