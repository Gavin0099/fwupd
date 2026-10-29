#!/bin/bash
# Offline test of g2-usbmon-check-v2.sh: v1 regression cases (synthetic), the REAL G2 Run #3 capture, and
# counter-examples derived from it. No hub, no sudo, no modprobe, nothing is written outside a temp dir.
#   bash test-g2-usbmon-check-v2.sh     exit 0 = all PASS (a missing real capture is SKIP and fails unless G2_ALLOW_SKIP=1)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="${G2_CHECKER:-$HERE/g2-usbmon-check-v2.sh}"
V1="$HERE/g2-run3-1123.sh"
RUNDIR="${G2_RUNDIR:-/home/gene/p34run/run1123-g2run3-20261022-181304}"
CAP="$RUNDIR/usbmon-ctl.txt"
CAP_SHA=f31b2554b4308e25cd620a6249d056dd48bdea0b53a5276b6baaf98dac10ab13
REAL_STATE=/home/gene/p34run
snap() { find "$REAL_STATE" -printf '%p %s %T@\n' 2>/dev/null | LC_ALL=C sort | sha256sum | cut -c1-64; }
SNAP0=$(snap)
T=$(mktemp -d /tmp/g2-usbmon-v2-test.XXXXXX)
echo "checker under test: $SRC sha256=$(sha256sum "$SRC" | cut -c1-64)"
echo "v1 script (unchanged, historical): $V1 sha256=$(sha256sum "$V1" | cut -c1-64)"

res() { echo "$1" >>"$T/res"; }
# run NAME EXPECTED_RC EXPECTED_TEXT|- FILE HUB HID BUS   (XARG is an optional fifth checker argument)
XARG=
run() {
	local name="$1" erc="$2" etext="$3" f="$4" out rc ok=1
	out=$(bash "$SRC" "$f" "$5" "$6" "$7" ${XARG:+"$XARG"} 2>&1); rc=$?
	[ "$rc" = "$erc" ] || ok=0
	if [ "$etext" != "-" ]; then printf '%s\n' "$out" | grep -qF -- "$etext" || ok=0; fi
	if [ "$ok" = 1 ]; then echo "PASS  $name (rc=$rc)"; res P; else echo "FAIL  $name (rc=$rc, expected $erc, text '$etext')"; res F; fi
	printf '%s\n' "$out" | sed 's/^/        | /'
}
# synthetic NAME ERC TEXT HUB HID BUS  (capture on stdin)
synthetic() { cat >"$T/$1.txt"; run "$1" "$2" "$3" "$T/$1.txt" "$4" "$5" "$6"; }

ENTER='ffff0001 100 S Co:1:004:0 s 40 81 0001 0000 0000 0'
RDS='ffff0002 101 S Ci:1:004:0 s c0 82 0502 0000 0001 1 <
ffff0003 102 S Ci:1:004:0 s c0 82 1d02 0000 0001 1 <
ffff0004 103 S Ci:1:004:0 s c0 82 4b01 0000 0001 1 <
ffff0005 104 S Ci:1:004:0 s c0 82 9001 0000 0004 4 <
ffff0006 105 S Ci:1:004:0 s c0 82 9f02 0000 0004 4 <'
HIDOK='ffff0007 106 S Ci:1:005:0 s 80 06 2200 0000 0040 64 <'
Z='00000000 00000000 00000000 00000000 00000000 00000000'
TOKTX="ffff0010 110 S Co:1:005:0 s 21 09 0300 0000 0040 64 = 80068003 00004000 $Z
ffff0010 111 C Co:1:005:0 0 64 >
ffff0010 112 S Ci:1:005:0 s a1 01 0300 0000 0040 64 <
ffff0010 113 C Ci:1:005:0 0 64 = 10034700 4c004900 20004800 49004400 0a033700 34003600 36000580 0901a101"

echo "== v1 regression cases on the v2 checker (synthetic, bus 1, hub-only captures, --hid-optional) =="
XARG=--hid-optional
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$HIDOK" | synthetic good 0 "INFO hub setup URBs 6, hid setup URBs 1" 4 5 1
printf '%s\n%s\n' "$ENTER" "$RDS" | sed 's/ c0 / C0 /' | synthetic uppercase-hex 0 - 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0008 107 C Ci:1:004:0 0 4 = 00000000' | synthetic callback-lines-not-counted 0 "hub setup URBs 6" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:1:004:0 s 40 83 0000 0000 0010 16 = 00' | synthetic write-0x83 1 "STOP hub vendor request not in allow-list: 40_83_0000" 4 5 1
printf '%s\n%s\n' "$ENTER" 'ffff0009 108 S Co:1:004:0 s 40 81 0000 0000 0000 0' | synthetic isp-exit 1 "40_81_0000" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$ENTER" "$RDS" | synthetic isp-enter-twice 1 "ISP_ENTER (40 81 0001) count is 2" 4 5 1
printf '%s\n' "$RDS" | synthetic isp-enter-missing 1 "ISP_ENTER (40 81 0001) count is 0" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Ci:1:004:0 s c0 82 aabb 0000 0004 4 <' | synthetic read-out-of-allow-list 1 "c0_82_aabb" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Ci:1:005:0 s c0 01 0000 0000 0004 4 <' | synthetic hid-vendor-read 1 "STOP hid vendor request" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:1:005:0 s 21 09 0200 0000 0001 1 = 00' | synthetic hid-other-set-report 1 "STOP hid SET_REPORT is not the validate_token request" 4 5 1
: | synthetic empty 2 "INCONCLUSIVE" 4 5 1
printf '%s\n' 'ffff0001 100 S Ii:1:006:1 -115:8 8 <' | synthetic only-other-device 2 "INCONCLUSIVE" 4 5 1
out=$(bash "$SRC" "$T/does-not-exist.txt" 4 5 1 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "PASS  missing-file (rc=2)"; res P; else echo "FAIL  missing-file (rc=$rc)"; res F; fi
out=$(bash "$SRC" "$T/x" 4 5 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "PASS  missing-bus-argument (rc=2)"; res P; else echo "FAIL  missing-bus-argument (rc=$rc)"; res F; fi
out=$(bash "$SRC" "$T/x" 4 five 1 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "PASS  non-numeric-devnum (rc=2)"; res P; else echo "FAIL  non-numeric-devnum (rc=$rc)"; res F; fi

echo "== other devices and buses are ignored, device mapping =="
OTHERS='ffff0101 200 S Ii:1:006:1 -115:8 8 <
ffff0102 201 S Co:1:006:0 s 40 83 0000 0000 0010 16 = 00
ffff0103 202 S Co:1:014:0 s 40 83 0000 0000 0010 16 = 00
ffff0104 203 S Co:1:104:0 s 40 83 0000 0000 0010 16 = 00
ffff0105 204 S Co:1:040:0 s 21 09 0200 0000 0001 1 = 00
ffff0106 205 S Co:2:004:0 s 40 83 0000 0000 0010 16 = 00
ffff0107 206 S Co:2:005:0 s 21 09 0200 0000 0001 1 = 00
ffff0108 207 S Co:1:004:2 s 40 83 0000 0000 0010 16 = 00'
printf '%s\n%s\n%s\n%s\n' "$ENTER" "$RDS" "$HIDOK" "$OTHERS" | synthetic others-and-other-bus-ignored 0 "hub setup URBs 6, hid setup URBs 1" 4 5 1
printf '%s\n' 'ffff0001 100 S Co:1:104:0 s 40 81 0001 0000 0000 0' 'ffff0002 101 S Ci:1:104:0 s c0 82 9f02 0000 0004 4 <' \
	'ffff0003 102 S Co:1:004:0 s 40 83 0000 0000 0010 16 = 00' | synthetic devnum-104 0 "hub setup URBs 2" 104 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:2:004:0 s 40 83 0000 0000 0010 16 = 00' | synthetic other-bus-same-devnum 0 - 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" 'ffff0009 108 S Co:2:004:0 s 40 83 0000 0000 0010 16 = 00' | synthetic same-write-on-the-watched-bus 1 "40_83_0000" 4 5 2

echo "== validate_token transaction, synthetic (HID transaction required) =="
XARG=
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$HIDOK" | synthetic hid-required-hub-only-capture 2 "no completed validate_token transaction" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$TOKTX" | synthetic token-wrong-hid-devnum 2 "no completed validate_token transaction" 4 6 1
XARG=--bogus
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$TOKTX" | synthetic unknown-fifth-argument 2 - 4 5 1
XARG=
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$TOKTX" | synthetic token-ok 0 "INFO hid validate_token transaction x1" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$TOKTX" | synthetic token-ok-note 0 "NOTE hid SET_REPORT data captured 32 of 64 bytes" 4 5 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$TOKTX" | synthetic token-on-wrong-devnums-swapped 1 "STOP" 5 4 1
printf '%s\n%s\n%s\n' "$ENTER" "$RDS" "$TOKTX" | sed 's/Co:1:005/Co:1:004/; s/Ci:1:005/Ci:1:004/' | synthetic token-sent-to-the-hub 1 "STOP SET_REPORT 21 09 sent to the hub" 4 5 1

echo "== REAL G2 Run #3 capture =="
if [ ! -r "$CAP" ]; then
	echo "SKIP  real capture not readable: $CAP"; res S
else
	echo "real capture sha256=$(sha256sum "$CAP" | cut -c1-64)"
	if [ "$(sha256sum "$CAP" | cut -c1-64)" = "$CAP_SHA" ]; then echo "PASS  real capture hash equals the recorded value"; res P; else echo "FAIL  real capture hash differs from $CAP_SHA"; res F; fi
	HUBD=$(sed -n 's/.*hub_devnum=\([0-9]*\).*/\1/p' "$RUNDIR/run-info.txt"); HIDD=$(sed -n 's/.*hid_devnum=\([0-9]*\).*/\1/p' "$RUNDIR/run-info.txt")
	BUSN=$(sed -n 's/.*bus=\([0-9]*\).*/\1/p' "$RUNDIR/run-info.txt")
	echo "mapping from run-info.txt: hub=$HUBD hid=$HIDD bus=$BUSN"
	[ "$HUBD $HIDD $BUSN" = "42 45 1" ] && { echo "PASS  mapping is 42 45 1"; res P; } || { echo "FAIL  mapping $HUBD $HIDD $BUSN"; res F; }
	pre() { # line N of the capture must contain TEXT, or the line-based mutations below mean nothing
		if sed -n "${1}p" "$CAP" | grep -qF -- "$2"; then res P; else echo "FAIL  capture line $1 does not contain '$2'"; res F; fi
	}
	pre 39 "S Co:1:045:0 s 21 09 0300 0000 0040 64 = 80068003 00004000"
	pre 40 "C Co:1:045:0 0 64 >"
	pre 41 "S Ci:1:045:0 s a1 01 0300 0000 0040 64 <"
	pre 42 "C Ci:1:045:0 0 64 = 10034700 4c004900 20004800 49004400"
	run real-capture-v2 0 "INFO hid validate_token transaction x1" "$CAP" "$HUBD" "$HIDD" "$BUSN"
	run real-capture-v2-note 0 "NOTE hid SET_REPORT data captured 32 of 64 bytes" "$CAP" "$HUBD" "$HIDD" "$BUSN"
	run real-capture-v2-counts 0 "INFO hub setup URBs 18, hid setup URBs 10, warnings 0" "$CAP" "$HUBD" "$HIDD" "$BUSN"
	# the unchanged v1 checker must still reproduce the original STOP, line for line
	v1out=$(bash "$V1" --check-usbmon "$CAP" "$HUBD" "$HIDD" 2>&1); v1rc=$?
	orig=$(grep -E '^(STOP|INFO|WARN|INCONCLUSIVE)' "$RUNDIR/verdict.txt")
	if [ "$v1rc" = 1 ] && [ "$v1out" = "$orig" ]; then echo "PASS  v1 on the real capture reproduces the original verdict.txt (rc=1, STOP kept)"; res P
	else echo "FAIL  v1 replay differs from the original verdict (rc=$v1rc)"; res F; fi
	printf '%s\n' "$v1out" | sed 's/^/        | /'

	echo "== counter-examples derived from the real capture =="
	mut() { # NAME ERC TEXT SED-EXPRESSION
		sed -e "$4" "$CAP" >"$T/$1.txt"
		if cmp -s "$CAP" "$T/$1.txt"; then echo "FAIL  $1: the mutation changed nothing"; res F; return; fi
		run "$1" "$2" "$3" "$T/$1.txt" "$HUBD" "$HIDD" "$BUSN"
	}
	app() { # NAME ERC TEXT LINES-TO-APPEND
		{ cat "$CAP"; printf '%s\n' "$4"; } >"$T/$1.txt"
		run "$1" "$2" "$3" "$T/$1.txt" "$HUBD" "$HIDD" "$BUSN"
	}
	mut wrong-payload-byte 1 "payload is not 80 06 80 03 00 00 40 00" '39s/= 80068003/= 80068004/'
	mut wrong-payload-wlength 1 "payload is not 80 06 80 03 00 00 40 00" '39s/= 80068003 00004000/= 80068003 00004100/'
	mut nonzero-padding 1 "padding is not zero" '39s/00000000$/00000001/'
	mut wrong-wvalue 1 "is not the validate_token request" '39s/ 21 09 0300 / 21 09 0200 /'
	mut wrong-windex 1 "is not the validate_token request" '39s/ 0300 0000 0040 64 / 0300 0001 0040 64 /'
	mut wrong-wlength 1 "is not the validate_token request" '39s/ 0040 64 = / 0020 32 = /'
	mut wrong-wlength-with-matching-len-field 1 "is not the validate_token request" '39s/ 0040 64 = / 0020 64 = /'
	mut wrong-len-field-with-matching-wlength 1 "is not the validate_token request" '39s/ 0040 64 = / 0040 32 = /'
	mut set-report-completion-error 1 "SET_REPORT completion is not status 0" '40s/ 0 64 >/ -32 0 >/'
	mut get-report-completion-error 1 "GET_REPORT completion is not status 0" '42s/ 0 64 = / -71 0 = /'
	mut get-report-wrong-token 1 "GET_REPORT reply is not the GLI HID token" '42s/= 10034700 4c004900 20004800 49004400/= 10034700 58005800 58005800 58005800/'
	mut missing-get-report 1 "is not followed by GET_REPORT" '41,42d'
	mut missing-get-report-capture-ends 1 "no GET_REPORT followed" '41,$d'
	mut capture-ends-before-set-completion 2 "capture ends before the hid validate_token transaction completes" '40,$d'
	mut capture-ends-before-get-completion 2 "capture ends before the hid validate_token transaction completes" '42,$d'
	mut get-report-wrong-wvalue 1 "is not followed by GET_REPORT" '41s/ a1 01 0300 / a1 01 0100 /'
	mut request-between-set-and-get 1 "before the SET_REPORT completion" '39a\
ffff89b64bfab3c0 3593053900 S Ci:1:045:0 s 80 06 0300 0000 0004 4 <'
	mut request-after-set-completion 1 "is not followed by GET_REPORT" '40a\
ffff89b64bfab3c0 3593054000 S Ci:1:045:0 s 80 06 0300 0000 0004 4 <'
	mut truncated-set-payload 2 "below the 8-byte setup" '39s/ = .*/ = 80068003/'
	mut set-payload-not-captured 2 "data was not captured" '39s/ = .*/ </'
	mut truncated-get-reply 2 "below the 16 needed for the token" '42s/ = .*/ = 10034700/'
	{ cat "$CAP"; sed -n 39,42p "$CAP"; } >"$T/duplicate-transaction.txt"
	run duplicate-transaction 1 "hid SET_REPORT count is 2" "$T/duplicate-transaction.txt" "$HUBD" "$HIDD" "$BUSN"
	app extra-set-report-0200 1 "STOP hid SET_REPORT is not the validate_token request" 'ffff89b64bfab3c0 3593059000 S Co:1:045:0 s 21 09 0200 0000 0001 1 = 00'
	app extra-get-report 1 "GET_REPORT without the preceding validate_token SET_REPORT" 'ffff89b64bfab3c0 3593059000 S Ci:1:045:0 s a1 01 0100 0000 0040 64 <'
	app hid-vendor-write 1 "STOP hid vendor request: 40_83_0000" 'ffff89b64bfab3c0 3593059000 S Co:1:045:0 s 40 83 0000 0000 0010 16 = 00'
	app hid-vendor-recipient-interface 1 "STOP hid vendor request: c1_01_0000" 'ffff89b64bfab3c0 3593059000 S Ci:1:045:0 s c1 01 0000 0000 0004 4 <'
	app hid-unlisted-class-request 1 "STOP hid request not in allow-list: 21_0b_0001" 'ffff89b64bfab3c0 3593059000 S Co:1:045:0 s 21 0b 0001 0000 0000 0'
	app hub-write-0x83 1 "STOP hub vendor request not in allow-list: 40_83_0000" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 83 0000 0000 0010 16 = 00'
	app hub-isp-exit 1 "40_81_0000" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 81 0000 0000 0000 0'
	app hub-second-isp-enter 1 "ISP_ENTER (40 81 0001) count is 2" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 81 0001 0000 0000 0'
	app hub-read-0xab01 1 "c0_82_ab01" 'ffff89b64bfab180 3593059000 S Ci:1:042:0 s c0 82 ab01 0000 0004 4 <'
	app hub-set-report 1 "SET_REPORT 21 09 sent to the hub" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 21 09 0300 0000 0040 64 = 80068003'
	app hub-port-feature-warn-only 0 "WARN hub non-vendor OUT request: 23_03_0004" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 23 03 0004 0001 0000 0'
	app other-bus-write-ignored 0 "INFO hid validate_token transaction x1" 'ffff89b64bfab180 3593059000 S Co:2:042:0 s 40 83 0000 0000 0010 16 = 00'
	run wrong-hid-devnum-argument 2 "no completed validate_token transaction" "$CAP" "$HUBD" 46 "$BUSN"
	run swapped-hub-and-hid-devnum 1 "STOP" "$CAP" "$HIDD" "$HUBD" "$BUSN"
	run wrong-bus-argument 2 "INCONCLUSIVE no control URB of the hub" "$CAP" "$HUBD" "$HIDD" 2
fi

echo "== real state untouched =="
t() { local d="$1"; shift; if "$@"; then echo "PASS  $d"; res P; else echo "FAIL  $d"; res F; fi; }
t "real state dir snapshot unchanged (marker, run dirs, logs)" bash -c "[ '$(snap)' = '$SNAP0' ]"
P=$(grep -c "^P" "$T/res"); F=$(grep -c "^F" "$T/res"); S=$(grep -c "^S" "$T/res")
echo "RESULT: $P PASS, $F FAIL, $S SKIP"
rm -rf "$T"
[ "$F" = 0 ] && { [ "$S" = 0 ] || [ "${G2_ALLOW_SKIP:-0}" = 1 ]; }
