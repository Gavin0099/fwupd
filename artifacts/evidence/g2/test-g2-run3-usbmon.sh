#!/bin/bash
# Offline test of the usbmon checker (g2-run3-1123.sh --check-usbmon) on SYNTHETIC captures in the
# kernel-doc text format (Documentation/usb/usbmon.rst: tag timestamp event pipe 's' bmRT bReq wValue wIndex wLength len).
# No hub, no modprobe, no live capture, no sudo. The synthetic data only shows the checker's logic; it is
# not evidence about real hub traffic.   bash test-g2-run3-usbmon.sh   exit 0 = all PASS
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="${G2_SRC:-$HERE/g2-run3-1123.sh}"
REAL_STATE=/home/gene/p34run
snap() { find "$REAL_STATE" -printf '%p %s %T@\n' 2>/dev/null | LC_ALL=C sort | sha256sum | cut -c1-64; }
SNAP0=$(snap)
T=$(mktemp -d /tmp/g2-usbmon-test.XXXXXX)
: 
: 
echo "script under test: $SRC sha256=$(sha256sum "$SRC" | cut -c1-64)"

# check NAME EXPECTED_RC EXPECTED_TEXT|- HUB HID  (capture body on stdin)
check() {
	local name="$1" erc="$2" etext="$3" hub="$4" hid="$5" f="$T/$1.txt" out rc ok=1
	cat >"$f"
	out=$(bash "$SRC" --check-usbmon "$f" "$hub" "$hid" 2>&1)
	rc=$?
	[ "$rc" = "$erc" ] || ok=0
	if [ "$etext" != "-" ]; then printf '%s\n' "$out" | grep -qF -- "$etext" || ok=0; fi
	if [ "$ok" = 1 ]; then echo "PASS  $name (rc=$rc)"; echo P >>"$T/res"; else echo "FAIL  $name (rc=$rc, expected $erc, text '$etext')"; echo F >>"$T/res"; fi
	printf '%s\n' "$out" | sed 's/^/        | /'
}

ENTER='ffff0001 100 S Co:1:004:0 s 40 81 0001 0000 0000 0'
RDS='ffff0002 101 S Ci:1:004:0 s c0 82 0502 0000 0001 1 <
ffff0003 102 S Ci:1:004:0 s c0 82 1d02 0000 0001 1 <
ffff0004 103 S Ci:1:004:0 s c0 82 4b01 0000 0001 1 <
ffff0005 104 S Ci:1:004:0 s c0 82 9001 0000 0004 4 <
ffff0006 105 S Ci:1:004:0 s c0 82 9f02 0000 0004 4 <'
HIDOK='ffff0007 106 S Ci:1:005:0 s 80 06 2200 0000 0040 64 <'

echo "== allowed traffic =="
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$HIDOK" | check good 0 "INFO hub setup URBs 6, hid setup URBs 1" 4 5
printf '%s\n%s\n' "$ENTER" "$RDS" | sed 's/ c0 / C0 /; s/ 40 81 / 40 81 /' | check uppercase-hex 0 - 4 5
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0008 107 C Ci:1:004:0 0 4 = 00000000' | check callback-lines-not-counted 0 "hub setup URBs 6" 4 5

echo "== STOP findings =="
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:1:004:0 s 40 83 0000 0000 0010 16 = 00' | check write-0x83 1 "STOP hub vendor request not in allow-list: 40_83_0000" 4 5
printf '%s\n%s\n' "$ENTER" 'ffff0009 108 S Co:1:004:0 s 40 81 0000 0000 0000 0' | check isp-exit 1 "40_81_0000" 4 5
printf '%s\n%s\n%s\n' "$ENTER" "$ENTER" "$RDS" | check isp-enter-twice 1 "ISP_ENTER (40 81 0001) count is 2" 4 5
printf '%s\n' "$RDS" | check isp-enter-missing 1 "ISP_ENTER (40 81 0001) count is 0" 4 5
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Ci:1:004:0 s c0 82 aabb 0000 0004 4 <' | check read-out-of-allow-list 1 "c0_82_aabb" 4 5
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:1:005:0 s 21 09 0200 0000 0001 1 = 00' | check hid-set-report 1 "STOP hid vendor request or SET_REPORT" 4 5
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Ci:1:005:0 s c0 01 0000 0000 0004 4 <' | check hid-vendor-read 1 "STOP hid vendor request" 4 5

echo "== inconclusive =="
: | check empty 2 "INCONCLUSIVE" 4 5
printf '%s\n' 'ffff0001 100 S Ii:1:006:1 -115:8 8 <' | check only-other-device 2 "INCONCLUSIVE" 4 5
out=$(bash "$SRC" --check-usbmon "$T/does-not-exist.txt" 4 5 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "PASS  missing-file (rc=2)"; echo P >>"$T/res"; else echo "FAIL  missing-file (rc=$rc)"; echo F >>"$T/res"; fi

echo "== other devices ignored, devnum mapping =="
# other devices (006 keyboard interrupt, 014/104/040 lookalike devnums) may do anything: not the hub, not its HID
OTHERS='ffff0101 200 S Ii:1:006:1 -115:8 8 <
ffff0102 201 S Co:1:006:0 s 40 83 0000 0000 0010 16 = 00
ffff0103 202 S Co:1:014:0 s 40 83 0000 0000 0010 16 = 00
ffff0104 203 S Co:1:104:0 s 40 83 0000 0000 0010 16 = 00
ffff0105 204 S Co:1:040:0 s 21 09 0200 0000 0001 1 = 00'
printf '%s\n%s\n%s\n%s\n' "$ENTER" "$RDS" "$HIDOK" "$OTHERS" | check others-ignored 0 "hub setup URBs 6, hid setup URBs 1" 4 5
# hub devnum >= 100: pipe field ':104:0' is the hub, ':004:0' lookalike is not
printf '%s\n' 'ffff0001 100 S Co:1:104:0 s 40 81 0001 0000 0000 0' 'ffff0002 101 S Ci:1:104:0 s c0 82 9f02 0000 0004 4 <' \
	'ffff0003 102 S Co:1:004:0 s 40 83 0000 0000 0010 16 = 00' | check devnum-104 0 "hub setup URBs 2" 104 5
# same devnum, other bus in a 0u-style file: not separated by the checker (the run reads one bus file ${BUS}u); safe direction
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:2:004:0 s 40 83 0000 0000 0010 16 = 00' | check other-bus-same-devnum-limitation 1 "40_83_0000" 4 5
# unpadded devnum argument is padded to the 3-digit usbmon field
printf '%s\n%s\n' "$ENTER" "$RDS" | check devnum-argument-unpadded 0 - 4 5

echo "== real state untouched =="
t() { local d="$1"; shift; if "$@"; then echo "PASS  $d"; echo P >>"$T/res"; else echo "FAIL  $d"; echo F >>"$T/res"; fi; }
t "real marker absent after --check-usbmon runs" bash -c "[ ! -e $REAL_STATE/G2-RUN3.consumed ] && [ ! -L $REAL_STATE/G2-RUN3.consumed ]"
t "real lock absent" bash -c "[ ! -e $REAL_STATE/.g2-run3.lock ]"
t "real state dir snapshot unchanged" bash -c "[ '$(snap)' = '$SNAP0' ]"
P=$(grep -c "^P" "$T/res"); F=$(grep -c "^F" "$T/res"); echo "RESULT: $P PASS, $F FAIL"
rm -rf "$T"
[ "$F" = 0 ]
