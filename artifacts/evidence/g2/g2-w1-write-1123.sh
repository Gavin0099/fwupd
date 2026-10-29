#!/bin/bash
# G2 W1: ONE same-version firmware write (`fwupdtool install-blob --allow-reinstall`) to hub 17ef:1123 only, no retry.
# The image is the byte-identical bank1 of Dump #1 (88.17). dual-bank flow: prepare() reads both bank versions;
# bank1 newer than bank2 -> bank1 is copied to bank2 first, otherwise bank1 only (expected here: 0x8817 in both banks).
# Then: erase 8 sectors 0x0-0x7fff, blank check, write, read-back, one hub reset (attach).
# NOT AUTHORISED until the owner gives a written one-run authorisation (stated in the session); this script is never started by the agent.
# Run as the normal user; only the tool and the usbmon reader go through sudo.
set -u

BUNDLE=/home/gene/p34run/bundle-fix-20261027
QUIRKS="$BUNDLE/quirks-g2w1write1123"
REF=/home/gene/p34run/run1123-20261022-101239/before.txt
HUB_PATH=1-4.1.2
HID_PATH=1-4.1.2.4
HUB_BCD=8817
# PID+IC+BONDING instance GUID of the 1123 hub (G2 #3 log, also used by Dump #1)
HUB_GUID=902a9f13-d633-5b5a-8b97-38f577769599
PAYLOADS=/home/gene/p34-payloads/dump1123
IMAGE="$PAYLOADS/L3_dev1123_bank1_FW8817.bin"
IMAGE_SIZE=31744
IMAGE_SHA=42ba39a96f7b1899f6b2f91b360fd3a34efd4dcfd1964f1a514c404c1e18c271
BACKUP="$PAYLOADS/flash-1123-full-262144.bin"
BACKUP_SHA=e2e48fc73791a41616e6f648ecdb843384319f3820e3b1f70773d69a0cfd127c
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
MARKER="$STATE/G2-W1-1123.consumed"
LOCK="$STATE/.g2-w1-1123.lock"
REPLUG_WAIT_S=90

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
[ -e "$MARKER" ] || [ -L "$MARKER" ] && die "the G2 W1 authorisation is already consumed: $MARKER"
exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
flock -n 9 || die "another G2 W1 run holds the lock $LOCK"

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
( cd "$QUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "quirks-g2w1write1123 checksum failed"
[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "SHA256SUMS cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
        || die "quirks-g2w1write1123 holds unexpected files"
Q="$QUIRKS/genesys.quirk"
[ "$(grep -c '^\[USB' "$Q")" = 2 ] \
        && grep -q '^\[USB\\VID_17EF&PID_1123\]' "$Q" \
        && grep -q '^\[USB\\VID_17EF&PID_4C42\]' "$Q" \
        || die "genesys.quirk must hold exactly the 1123 and 4C42 entries"
grep -q '^Flags = strict-project-check,require-hid-proxy,single-hid-proxy,dual-image$' "$Q" || die "1123 Flags line differs"
grep -q '^GenesysParentHubPid = 0x1122$' "$Q" || die "parent PID quirk missing"
grep -q '^RemoveDelay = 40000$' "$Q" || die "RemoveDelay quirk missing"
[ "$(stat -c %s "$IMAGE" 2>/dev/null)" = "$IMAGE_SIZE" ] || die "image missing or wrong size: $IMAGE"
[ "$(sha256sum "$IMAGE" | cut -c1-64)" = "$IMAGE_SHA" ] || die "image sha256 differs"
[ "$(sha256sum "$BACKUP" 2>/dev/null | cut -c1-64)" = "$BACKUP_SHA" ] || die "Dump #1 backup missing or its sha256 differs"
H=$(cd "$BUNDLE" && LD_LIBRARY_PATH="$BUNDLE/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$H" | grep -q '^  install-blob ' || die "this fwupdtool has no install-blob command"
printf '%s\n' "$H" | grep -q '^  --allow-reinstall ' || die "this fwupdtool has no --allow-reinstall option"

OUT=/home/gene/p34run/w1write1123-g2w1-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT/work" || die "cannot create $OUT"
# file-only parse of the image with the bundle tool and the W1 quirks; no device is opened
( cd "$BUNDLE" && env CACHE_DIRECTORY="$OUT/work/pcache" STATE_DIRECTORY="$OUT/work/pstate" \
        FWUPD_LOCALSTATEDIR="$OUT/work/plocal" FWUPD_DATADIR_QUIRKS="$QUIRKS" LD_LIBRARY_PATH="$BUNDLE/lib" \
        timeout 60 ./fwupdtool --plugins genesys firmware-parse "$IMAGE" genesys-usbhub ) >"$OUT/image-parse.txt" 2>&1 \
        || die "firmware-parse of the image failed, see $OUT/image-parse.txt"
grep -q '<version_raw>0x8817</version_raw>' "$OUT/image-parse.txt" \
        && grep -q '<mask_project_ic_type>352350</mask_project_ic_type>' "$OUT/image-parse.txt" \
        && grep -q '<mask_project_code>7466</mask_project_code>' "$OUT/image-parse.txt" \
        || die "image parse does not show 0x8817 / IC 352350 / project code 7466"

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
echo "tool=$(sha256sum "$BUNDLE/fwupdtool" | cut -c1-64) image=$IMAGE_SHA hub_devnum=$HUB_DEV hid_devnum=$HID_DEV bus=$BUS" >"$OUT/run-info.txt"

echo "Authorisation: the owner approved G2 W1: ONE same-version write of the Dump #1 bank1 image (88.17, sha256 $IMAGE_SHA) to hub 17ef:1123 (HID 4c42) only, dual-bank flow. It reads both banks, erases 0x0-0x7fff, writes bank1, verifies and resets the hub once. If it is interrupted, bank1 may stay invalid; recovery = full dock power cycle, then an external route with the Dump #1 file. Not retried on any failure."
read -r -p "Dock fully power-cycled and baseline re-read since the last run? Type POWERCYCLED: " a
[ "$a" = "POWERCYCLED" ] || die "no power-cycle confirmation"
read -r -p "Is an off-host copy of $(basename "$BACKUP") (sha256 ${BACKUP_SHA:0:8}...) stored? Type BACKUPCOPIED: " a
[ "$a" = "BACKUPCOPIED" ] || die "no backup-copy confirmation"
read -r -p "Type WRITE-1123-W1 to send ONE install-blob: " a
[ "$a" = "WRITE-1123-W1" ] || die "not confirmed"

sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

# ---- run: the only step that talks to the hub ----
START=$(date +%s)
# whole bus, control URBs only: interrupt data of other devices (keystrokes) never reaches the disk
sudo sh -c "exec timeout 1100 cat $USBMON/${BUS}u" \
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
( set -C; printf 'consumed %s\nscript_sha256=%s\nimage_sha256=%s\nout=%s\nhub_devnum=%s hid_devnum=%s\n' "$(date -Is)" \
        "$(sha256sum "$0" | cut -c1-64)" "$IMAGE_SHA" "$OUT" "$HUB_DEV" "$HID_DEV" >"$MARKER" ) 2>/dev/null \
        || die "cannot create the one-run marker $MARKER; fwupdtool was not started"
CONSUMED=1
sudo env CACHE_DIRECTORY="$OUT/work/cache" STATE_DIRECTORY="$OUT/work/state" \
        FWUPD_LOCALSTATEDIR="$OUT/work/local" FWUPD_DATADIR_QUIRKS="$QUIRKS" \
        LD_LIBRARY_PATH="$BUNDLE/lib" timeout 900 "$BUNDLE/fwupdtool" -vv --plugins genesys \
        --allow-reinstall install-blob "$IMAGE" "$HUB_GUID" </dev/null \
        >"$OUT/fwupdtool.log" 2>&1
echo "exit=$?" >"$OUT/exit-code.txt"
TOOL_END=$(date +%s)
echo "tool-exited $(cat "$OUT/exit-code.txt") $(date -Is)" >>"$MARKER"

# ---- post-run: observation only ----
# wait (read-only) for the hub and its HID to come back; the time is recorded, nothing is sent
BACK=no
for _ in $(seq 1 $((REPLUG_WAIT_S / 2))); do
        if [ -e "/sys/bus/usb/devices/$HUB_PATH/idVendor" ] && [ -e "/sys/bus/usb/devices/$HID_PATH/idVendor" ]; then BACK=yes; break; fi
        sleep 2
done
BACK_S=$(( $(date +%s) - TOOL_END ))
sleep 2
sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
wait "$MON" 2>/dev/null
topo >"$OUT/topo-after.txt"
diff "$OUT/topo-before.txt" "$OUT/topo-after.txt" >"$OUT/topo-before-after.diff" 2>&1
journalctl -k --since "@$START" --no-pager >"$OUT/kernel-journal.txt" 2>&1
# first 8 bytes of every host-to-device HID SET_REPORT (class request 21 09), counted; advisory, classified by hand
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$OUT/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$OUT/hid-set-report-heads.txt"
awk '$3 == "S" && $4 ~ /^Co:/ { print $6, $7, $8 }' "$OUT/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$OUT/co-requests.txt"
pc() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$OUT/hid-set-report-heads.txt"; }
{
        echo "exit: $(cat "$OUT/exit-code.txt") (expected 0)"
        echo "hub and HID back after the run: $BACK, $BACK_S s after the tool exited (waited up to $REPLUG_WAIT_S s)"
        echo "bcdDevice after: $(grep "^$HUB_PATH " "$OUT/topo-after.txt") (before: $HUB_BCD)"
        echo "topology diff lines: $(wc -l <"$OUT/topo-before-after.diff")"
        echo "kernel usb/xhci error lines: $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$OUT/kernel-journal.txt")"
        echo "log error/fail lines: $(grep -aEic 'error|fail' "$OUT/fwupdtool.log")"
        echo "--- bank decision in the log (UpdateBank / BackupHubFwBank1 / bank versions) ---"
        grep -aEi 'bank' "$OUT/fwupdtool.log" | head -20 | cut -c1-200
        echo "--- HID command payloads (advisory counts, classify by hand) ---"
        echo "erase 4083 0120 s0 01 0000, s = 0..7 (expect 8): $(pc '^40830120[0-7]0010000$')"
        echo "write command 4083 0000 0000 ... (expect 1 if one chunk): $(pc '^408300000000')"
        echo "other 4083 payloads (expect 0): $(( $(pc '^4083') - $(pc '^40830120[0-7]0010000$') - $(pc '^408300000000') ))"
        echo "ISP_ENTER 4081 0100 (>=1): $(pc '^40810100')   reset 4081 0300 (expect 1): $(pc '^40810300')   ISP_EXIT 4081 0200 (expect 0): $(pc '^40810200')"
        echo "flash reads c082 ....: $(pc '^c082')"
        echo "--- last log lines ---"
        tail -n 12 "$OUT/fwupdtool.log" | cut -c1-200
} >"$OUT/verdict.txt" 2>&1
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
echo "verdict-written $(date -Is)" >>"$MARKER"
FINISHED=1
cat "$OUT/verdict.txt"
echo "output dir: $OUT"
echo "Do NOT rerun. rc other than 0, a hub or HID that did not come back, a topology diff other than the 1123 hub and its HID re-enumerating, or a kernel error line means: stop, power-cycle the dock, report. No hash comparison was made; optional follow-up (separate authorisation): read-only Dump #2 and a cold power cycle."
