#!/bin/bash
# G2 diagnostic run (after Run #4): ONE `fwupdtool --plugins genesys get-devices` against hub 17ef:1122 only, no retry.
# NOT AUTHORISED until the owner gives the written one-run authorisation (g2-run4-runbook-DRAFT.md section 7).
# Run as the normal user; only the tool and the usbmon reader go through sudo.
#   bash g2-run4-1122.sh                            full run
#   bash g2-run4-1122.sh --check-usbmon F H D B K   analysis only: file F, hub devnum H, HID devnum D, bus B, known devnums K (a,b,c)
set -u

HERE=$(dirname "$(readlink -f "$0")")
BUNDLE=/home/gene/p34run/bundle-diag-20261027
QUIRKS="$BUNDLE/quirks-g2run4"
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4.1
HID_PATH=1-4.1.5
HUB_BCD=8716
CHECKER="$HERE/g2-usbmon-check-v3.sh"
CHECKER_SHA=0e6d0e148e0ed46e61e54d565928abf61ba17d7b1c0ea10eb83f6cc207bca93b
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-DIAG1.consumed"
LOCK="$STATE/.g2-diag1.lock"

topo() {
	local d
	for d in /sys/bus/usb/devices/[0-9]*; do
		[ -f "$d/idVendor" ] || continue
		printf '%s %s:%s bcdDevice=%s\n' "$(basename "$d")" "$(cat "$d/idVendor")" \
			"$(cat "$d/idProduct")" "$(cat "$d/bcdDevice" 2>/dev/null)"
	done | LC_ALL=C sort
}

# frozen v3 checker, plain profile; exit 0 = PASS, 1 = STOP finding, 2 = inconclusive. Post-hoc: it cannot block a command.
check_usbmon() { # file hub_devnum hid_devnum bus known
	bash "$CHECKER" "$1" "$2" "$3" "$4" --profile plain --whole-bus --known "$5" --allow-ab01
}

if [ "${1:-}" = "--check-usbmon" ]; then
	check_usbmon "$2" "$3" "$4" "$5" "$6"
	exit $?
fi

die() { echo "ABORT: $*" >&2; exit 1; }

# The host fwupd daemon must not be able to touch the hub during the run. Fail-closed: it is isolated only
# when the unit is inactive/failed AND masked (so D-Bus activation cannot restart it) AND no fwupd process
# exists. The owner arranges this; this script never stops, masks or starts anything.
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
# The marker is created only right before fwupdtool starts and is never removed by this script. A
# pre-flight failure does not create it; once it exists (even after Ctrl-C, timeout or a failed run)
# every later start aborts here. Re-arming needs the owner to remove it by hand with a new authorisation.
CONSUMED=0
FINISHED=0
MON=
command -v flock >/dev/null || die "flock is missing"
[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the G2 diagnostic run authorisation is already consumed: $MARKER"
exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
flock -n 9 || die "another G2 diagnostic run holds the lock $LOCK"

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
( cd "$BUNDLE" && sha256sum -c SHA256SUMS.diag ) >/dev/null 2>&1 || die "bundle checksum failed"
( cd "$QUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "quirks-g2run4 checksum failed"
[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
	|| die "quirks-g2run4 holds unexpected files"
grep -q 'GenesysParentHubPid = 0x1121' "$QUIRKS/genesys.quirk" || die "parent PID quirk missing"
[ "$(grep -c '^\[USB' "$QUIRKS/genesys.quirk")" = 2 ] \
	&& grep -q '^\[USB\\VID_17EF&PID_1122\]' "$QUIRKS/genesys.quirk" \
	&& grep -q '^\[USB\\VID_17EF&PID_4C41\]' "$QUIRKS/genesys.quirk" \
	|| die "genesys.quirk must hold exactly the 1122 and 4C41 entries"
[ "$(sha256sum "$CHECKER" 2>/dev/null | cut -c1-64)" = "$CHECKER_SHA" ] || die "v3 checker missing or its hash differs"

OUT=/home/gene/p34run/run1122-diag1-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT/work" || die "cannot create $OUT"
topo >"$OUT/topo-before.txt"
grep -E '^[0-9].* [0-9a-f]{4}:[0-9a-f]{4} bcdDevice=' "$REF" | sed 's/ devnum=.*//' | LC_ALL=C sort >"$OUT/topo-ref.txt"
diff "$OUT/topo-ref.txt" "$OUT/topo-before.txt" >"$OUT/topo-ref-diff.txt" \
	|| die "topology differs from the G2 #1 baseline, see $OUT/topo-ref-diff.txt"
grep -q "^$HUB_PATH 17ef:1122 bcdDevice=$HUB_BCD\$" "$OUT/topo-before.txt" || die "hub $HUB_PATH is not 17ef:1122 bcd $HUB_BCD"
grep -q "^$HID_PATH 17ef:4c41 " "$OUT/topo-before.txt" || die "$HID_PATH is not 17ef:4c41"
HUB_DEV=$(cat /sys/bus/usb/devices/$HUB_PATH/devnum)
HID_DEV=$(cat /sys/bus/usb/devices/$HID_PATH/devnum)
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)
# every other device of the bus (root hub included) is "known" to the checker; new devnums after a re-enumeration are not
KNOWN=$(for d in /sys/bus/usb/devices/*; do
	[ -f "$d/busnum" ] && [ "$(cat "$d/busnum")" = "$BUS" ] || continue
	n=$(cat "$d/devnum")
	[ "$n" = "$HUB_DEV" ] || [ "$n" = "$HID_DEV" ] || echo "$n"
done | sort -n | paste -sd,)
{ echo "is-active: $(systemctl is-active fwupd 2>&1)"; echo "is-enabled: $(systemctl is-enabled fwupd 2>&1)"; echo "processes: $(pgrep -ax fwupd 2>&1 | tr '\n' '|')"; } >"$OUT/daemon-state.txt"
daemon_isolated || die "$DAEMON_MSG"
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS known=$KNOWN" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved G2 diagnostic run for hub 17ef:1122 (HID 4c41) only; ab01 accepted (option A); recovery = full dock power cycle. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the last run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Type RUN-G2-DIAG1 to send ONE get-devices: " a
[ "$a" = "RUN-G2-DIAG1" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# ---- run: the only step that talks to the hub ----
START=$(date +%s)
# whole bus, control URBs only: interrupt data of other devices (keystrokes) never reaches the disk
sudo sh -c "exec timeout 150 cat $USBMON/${BUS}u" \
	| awk '$4 ~ /^C[io]:/ { print; fflush() }' >"$OUT/usbmon-ctl.txt" &
MON=$!
sleep 2
# the capture must be running before the hub is touched; failing here does not consume the authorisation
kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null \
	|| die "usbmon capture is not running; the hub was not touched and the authorisation is not consumed"
# last look at the daemon before the first possibly hub-touching command (it could have been started since pre-flight)
daemon_isolated || die "$DAEMON_MSG"
# re-read bus/devnum and topology before the marker (they change on re-enumeration)
[ "$(cat /sys/bus/usb/devices/$HUB_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HID_PATH/devnum 2>&1) $(cat /sys/bus/usb/devices/$HUB_PATH/busnum 2>&1)" = "$HUB_DEV $HID_DEV $BUS" ] \
	|| die "bus/devnum of the hub or its HID changed since pre-flight; the hub was not touched and the authorisation is not consumed"
topo | diff -q "$OUT/topo-before.txt" - >/dev/null \
	|| die "topology changed since pre-flight; the hub was not touched and the authorisation is not consumed"
# consume the authorisation; atomic create-exclusive, so a second start cannot pass
( set -C; printf 'consumed %s\nscript_sha256=%s\nchecker_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\n' "$(date -Is)" \
	"$(sha256sum "$0" | cut -c1-64)" "$CHECKER_SHA" "$OUT" "$HUB_DEV" "$HID_DEV" >"$MARKER" ) 2>/dev/null \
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
	check_usbmon "$OUT/usbmon-ctl.txt" "$HUB_DEV" "$HID_DEV" "$BUS" "$KNOWN"
	echo "usbmon-check rc=$?"
} >"$OUT/verdict.txt" 2>&1
grep -E 'set_quirk_kv hub=|verify_hid_proxy hub=|HidProxyPid|ParentHubPid|hubhid not bound' "$OUT/fwupdtool.log" >"$OUT/diag-lines.txt"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
cat "$OUT/verdict.txt"
cat "$OUT/diag-lines.txt"
echo "output dir: $OUT"
echo "Do NOT rerun. Any STOP, topology diff or kernel error line means: stop, power-cycle the dock, report."
