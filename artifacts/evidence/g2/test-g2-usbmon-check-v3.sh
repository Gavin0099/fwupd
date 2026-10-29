#!/bin/bash
# Offline test of g2-usbmon-check-v3.sh: synthetic ordered-chain cases (field values taken from the real Run #3 capture), the REAL G2 Run #3
# capture and counter-examples derived from it. No hub, no sudo, no modprobe, nothing is written outside a temp dir.
#   bash test-g2-usbmon-check-v3.sh     exit 0 = all PASS (a missing real capture is SKIP and fails unless G2_ALLOW_SKIP=1)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="${G2_CHECKER:-$HERE/g2-usbmon-check-v3.sh}"
V2="$HERE/g2-usbmon-check-v2.sh"
RUNDIR="${G2_RUNDIR:-/home/gene/p34run/run1123-g2run3-20261022-181304}"
CAP="$RUNDIR/usbmon-ctl.txt"
CAP_SHA=f31b2554b4308e25cd620a6249d056dd48bdea0b53a5276b6baaf98dac10ab13
REAL_STATE=/home/gene/p34run
snap() { find "$REAL_STATE" -printf '%p %s %T@\n' 2>/dev/null | LC_ALL=C sort | sha256sum | cut -c1-64; }
SNAP0=$(snap)
T=$(mktemp -d /tmp/g2-usbmon-v3-test.XXXXXX)
echo "checker under test: $SRC sha256=$(sha256sum "$SRC" | cut -c1-64)"

res() { echo "$1" >>"$T/res"; }
# run NAME EXPECTED_RC EXPECTED_TEXT|- FILE HUB HID BUS   (XA = extra checker arguments, set before the call)
XA=()
run() {
  local name="$1" erc="$2" etext="$3" f="$4" out rc ok=1
  out=$(bash "$SRC" "$f" "$5" "$6" "$7" "${XA[@]}" 2>&1); rc=$?
  [ "$rc" = "$erc" ] || ok=0
  if [ "$etext" != "-" ]; then printf '%s\n' "$out" | grep -qF -- "$etext" || ok=0; fi
  if [ "$ok" = 1 ]; then echo "PASS  $name (rc=$rc)"; res P; else echo "FAIL  $name (rc=$rc, expected $erc, text '$etext')"; res F; fi
  printf '%s\n' "$out" | sed 's/^/        | /'
}
# synthetic NAME ERC TEXT HUB HID BUS  (capture on stdin)
synthetic() { cat >"$T/$1.txt"; run "$1" "$2" "$3" "$T/$1.txt" "$4" "$5" "$6"; }
# CLI error cases: NAME EXPECTED_RC EXPECTED_TEXT ARGS...
cli() {
  local name="$1" erc="$2" etext="$3" out rc; shift 3
  out=$(bash "$SRC" "$@" 2>&1); rc=$?
  if [ "$rc" = "$erc" ] && printf '%s\n' "$out" | grep -qF -- "$etext"; then echo "PASS  $name (rc=$rc)"; res P; else echo "FAIL  $name (rc=$rc, expected $erc, text '$etext')"; res F; printf '%s\n' "$out" | sed 's/^/        | /'; fi
}

# H BM BREQ WVAL WIDX WLEN [DATA [CSTATUS [CLEN]]]: hub (devnum 4, bus 1) control request and its completion; NOC=1 omits the completion
n=0
H() {
  local bm=$1 br=$2 wv=$3 wi=$4 wl=$5 data=${6:-} cs=${7:-0} cl=${8:-} wld dir=Co
  wld=$((16#$wl)); [ -n "$cl" ] || cl=$wld
  [ "${bm:0:1}" = c ] || [ "${bm:0:1}" = C ] && dir=Ci
  n=$((n + 1))
  if [ $dir = Ci ]; then printf 'ffff%04x %d S Ci:1:004:0 s %s %s %s %s %s %d <\n' $n $((n * 10)) "$bm" "$br" "$wv" "$wi" "$wl" "$wld"
  else printf 'ffff%04x %d S Co:1:004:0 s %s %s %s %s %s %d\n' $n $((n * 10)) "$bm" "$br" "$wv" "$wi" "$wl" "$wld"; fi
  [ "${NOC:-0}" = 1 ] && return
  if [ -n "$data" ]; then printf 'ffff%04x %d C %s:1:004:0 %s %s = %s\n' $n $((n * 10 + 5)) $dir "$cs" "$cl" "$data"
  elif [ $dir = Ci ]; then printf 'ffff%04x %d C Ci:1:004:0 %s %s >\n' $n $((n * 10 + 5)) "$cs" "$cl"
  else printf 'ffff%04x %d C Co:1:004:0 %s %s\n' $n $((n * 10 + 5)) "$cs" "$cl"; fi
}
ENTER() { H 40 81 0001 0000 0000; }
ST() { H c0 82 0502 0000 0001 "${1:-00}"; }
R1() { H c0 82 1d02 0000 0002 ffff; }
R2() { H c0 82 4b01 0000 0002 ff34; }
R3() { H c0 82 9001 0000 0002 c811; }
R4() { H c0 82 9f02 0000 0003 c84012; }
R5() { H c0 82 ab01 0000 0002 ffff; }
PLAIN() { ENTER; ST; R1; R2; R3; R4; }
HIDOK='ffff0100 900 S Ci:1:005:0 s 80 06 2200 0000 0040 64 <'
Z='00000000 00000000 00000000 00000000 00000000 00000000'
TOKTX="ffff0110 910 S Co:1:005:0 s 21 09 0300 0000 0040 64 = 80068003 00004000 $Z
ffff0110 911 C Co:1:005:0 0 64 >
ffff0110 912 S Ci:1:005:0 s a1 01 0300 0000 0040 64 <
ffff0110 913 C Ci:1:005:0 0 64 = 10034700 4c004900 20004800 49004400 0a033700 34003600 36000580 0901a101"

echo "== command line =="
cli missing-file 2 "not readable" "$T/does-not-exist.txt" 4 5 1
cli missing-bus-argument 2 "usage" "$T/x" 4 5
cli non-numeric-devnum 2 "decimal" "$T/x" 4 five 1
: >"$T/empty.txt"
cli unknown-option 2 "unknown option: --bogus" "$T/empty.txt" 4 5 1 --bogus
cli unknown-profile 2 "unknown profile: bogus" "$T/empty.txt" 4 5 1 --profile bogus
cli known-not-numeric 2 "--known needs" "$T/empty.txt" 4 5 1 --known 1,x
cli max-key-reads-not-numeric 2 "--max-key-reads needs" "$T/empty.txt" 4 5 1 --profile codesign --max-key-reads x
cli codesign-without-max-key-reads 2 "needs --max-key-reads" "$T/empty.txt" 4 5 1 --profile codesign
cli option-missing-value 2 "usage" "$T/empty.txt" 4 5 1 --known

echo "== plain profile: the ordered chain (hub-only synthetic captures, --hid-optional) =="
XA=(--hid-optional)
{ n=0; PLAIN; echo "$HIDOK"; } | synthetic good-chain 0 "INFO hub setup URBs 6, hid setup URBs 1" 4 5 1
{ n=0; ENTER; ST; R1; } | synthetic chip-named-by-first-candidate 0 "INFO hub vendor c0_82_1d02 x1" 4 5 1
{ n=0; PLAIN; } | sed 's/ c0 / C0 /' | synthetic uppercase-hex 0 - 4 5 1
{ n=0; ENTER; ST 01; ST; R1; } | synthetic status-retry-then-zero 0 "INFO hub flash status read returned 01" 4 5 1
{ n=0; ENTER; ST 01; ST 01; ST 01; ST 01; ST; R1; } | synthetic status-fifth-read-zero 0 - 4 5 1
{ n=0; ENTER; ST 01; ST 01; ST 01; ST 01; ST 01; ST; R1; } | synthetic status-sixth-read 1 "flash status read at an unexpected point or count" 4 5 1
{ n=0; PLAIN; ST; } | synthetic status-after-flash-id 1 "flash status read at an unexpected point or count" 4 5 1
{ n=0; ENTER; ST 01; R1; } | synthetic flash-id-before-status-zero 1 "before the flash status register read 00" 4 5 1
{ n=0; ENTER; R1; ST; } | synthetic flash-id-before-first-status 1 "before the flash status register read 00" 4 5 1
{ n=0; R1; ENTER; ST; } | synthetic flash-id-before-isp-enter 1 "flash-ID read before ISP_ENTER" 4 5 1
{ n=0; ST; ENTER; R1; } | synthetic status-before-isp-enter 1 "flash status read at an unexpected point or count" 4 5 1
{ n=0; ENTER; ST; R2; R1; } | synthetic flash-id-order-swapped 1 "out of order or repeated: c0_82_4b01_0000_0002 is candidate 2, expected 1" 4 5 1
{ n=0; ENTER; ST; R2; } | synthetic flash-id-first-read-is-candidate-2 1 "is candidate 2, expected 1" 4 5 1
{ n=0; ENTER; ST; R1; R3; } | synthetic flash-id-skips-candidate 1 "is candidate 3, expected 2" 4 5 1
{ n=0; ENTER; ST; R1; R1; } | synthetic flash-id-repeated 1 "is candidate 1, expected 2" 4 5 1
{ n=0; ENTER; ST; H c0 82 1d02 0000 0001 ff; } | synthetic flash-id-wrong-wlength 1 "not in the expected chain: c0_82_1d02_0000_0001" 4 5 1
{ n=0; ENTER; ST; H c0 82 1d02 0001 0002 ffff; } | synthetic flash-id-wrong-windex 1 "not in the expected chain: c0_82_1d02_0001_0002" 4 5 1
{ n=0; ENTER; ST; H c0 82 9f02 0000 0002 c840; } | synthetic flash-id-9f02-wrong-wlength 1 "not in the expected chain: c0_82_9f02_0000_0002" 4 5 1
{ n=0; ENTER; ST; H c0 82 aabb 0000 0002 ffff; } | synthetic flash-id-unlisted-wvalue 1 "not in the expected chain: c0_82_aabb_0000_0002" 4 5 1
{ n=0; ENTER; H c0 82 0502 0000 0002 0000; } | synthetic status-wrong-wlength 1 "not in the expected chain: c0_82_0502_0000_0002" 4 5 1
{ n=0; PLAIN; H 40 83 0000 0000 0010 00; } | synthetic write-0x83 1 "not in the expected chain: 40_83_0000_0000_0010" 4 5 1
{ n=0; PLAIN; H 40 81 0000 0000 0000; } | synthetic isp-exit 1 "not in the expected chain: 40_81_0000_0000_0000" 4 5 1
{ n=0; ENTER; ENTER; ST; R1; } | synthetic isp-enter-twice 1 "ISP_ENTER at an unexpected point or count" 4 5 1
{ n=0; PLAIN; ENTER; } | synthetic isp-enter-again-at-end 1 "ISP_ENTER at an unexpected point or count" 4 5 1
{ n=0; ST; R1; } | synthetic isp-enter-missing 1 "ISP_ENTER count is 0" 4 5 1
{ n=0; H 40 81 0001 0000 0001 00; ST; R1; } | synthetic isp-enter-wrong-wlength 1 "not in the expected chain: 40_81_0001_0000_0001" 4 5 1
{ n=0; H 40 81 0001 0001 0000; ST; R1; } | synthetic isp-enter-wrong-windex 1 "not in the expected chain: 40_81_0001_0001_0000" 4 5 1
{ n=0; PLAIN; } | sed '3s/ 1 <$/ 4 </' | synthetic len-field-differs-from-wlength 1 "length field 4 differs from wLength 0001" 4 5 1
{ n=0; H c0 71 0905 0000 0001 00; ENTER; ST; R1; } | synthetic codesign-auth-in-plain-profile 1 "codesign-branch hub request not in the plain chain: c0_71_0905_0000_0001" 4 5 1
{ n=0; H 40 a1 0001 0000 0000; ST; R1; } | synthetic codesign-enter-in-plain-profile 1 "codesign-branch hub request not in the plain chain: 40_a1_0001_0000_0000" 4 5 1
{ n=0; PLAIN; H c0 a2 1000 0000 0040 00; } | synthetic public-key-read-in-plain-profile 1 "codesign-branch hub request not in the plain chain: c0_a2_1000_0000_0040" 4 5 1
{ n=0; ENTER; ST; H c0 82 1d02 0000 0002 ffff -32 0; } | synthetic completion-error 1 "hub rdid completion status -32" 4 5 1
{ n=0; ENTER; ST; R1; R2; R3; H c0 82 9f02 0000 0003 c840 0 2; } | synthetic completion-short 1 "hub rdid completion length 2 differs from the requested 3" 4 5 1
{ n=0; H 40 81 0001 0000 0000 "" -71 0; ST; R1; } | synthetic enter-completion-error 1 "enter completion status -71" 4 5 1
{ n=0; ENTER; } | synthetic chain-ends-after-enter 2 "no flash status read after ISP_ENTER" 4 5 1
{ n=0; ENTER; ST 01; } | synthetic chain-ends-with-nonzero-status 2 "no flash-ID read" 4 5 1
{ n=0; ENTER; ST; NOC=1 R1; } | synthetic chain-ends-before-completion 2 "capture ends before the completion of the hub rdid request" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0120 920 S Co:1:004:0 s 21 09 0300 0000 0040 64 = 80068003'; } | synthetic hub-set-report 1 "SET_REPORT 21 09 sent to the hub" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0120 920 S Co:1:004:0 s 23 03 0004 0001 0000 0'; } | synthetic hub-port-feature-warn-only 0 "WARN hub non-vendor OUT request: 23_03_0004" 4 5 1
: | synthetic empty 2 "INCONCLUSIVE" 4 5 1
printf '%s\n' 'ffff0001 100 S Ii:1:006:1 -115:8 8 <' | synthetic only-other-device 2 "INCONCLUSIVE" 4 5 1

echo "== ab01 (SPI 0xAB: also Release from Deep Power-Down) =="
XA=(--hid-optional)
{ n=0; PLAIN; R5; } | synthetic ab01-default-stop 1 "flash-ID candidate ab01 is not enabled (--allow-ab01)" 4 5 1
XA=(--hid-optional --allow-ab01)
{ n=0; PLAIN; R5; } | synthetic ab01-allowed-fifth 0 "NOTE hub sent the fifth flash-ID candidate ab01" 4 5 1
{ n=0; PLAIN; R5; } | synthetic ab01-allowed-note-names-side-effect 0 "a flash state side effect is not excluded" 4 5 1
{ n=0; PLAIN; } | synthetic ab01-allowed-but-not-sent 0 - 4 5 1
{ n=0; ENTER; ST; R1; R5; } | synthetic ab01-allowed-but-skips-candidates 1 "is candidate 5, expected 2" 4 5 1
{ n=0; ENTER; ST; R5; } | synthetic ab01-allowed-as-first-read 1 "is candidate 5, expected 1" 4 5 1
{ n=0; PLAIN; R5; R5; } | synthetic ab01-allowed-twice 1 "is candidate 5, expected 6" 4 5 1
{ n=0; PLAIN; H c0 82 ab01 0000 0003 ffffff; } | synthetic ab01-allowed-wrong-wlength 1 "not in the expected chain: c0_82_ab01_0000_0003" 4 5 1
{ n=0; PLAIN; H c0 82 ab01 0001 0002 ffff; } | synthetic ab01-allowed-wrong-windex 1 "not in the expected chain: c0_82_ab01_0001_0002" 4 5 1
{ n=0; PLAIN; H 40 82 ab01 0000 0000; } | synthetic ab01-allowed-as-out-request 1 "not in the expected chain: 40_82_ab01_0000_0000" 4 5 1
{ n=0; PLAIN; H c0 82 ab02 0000 0002 ffff; } | synthetic ab01-allowed-other-wvalue 1 "not in the expected chain: c0_82_ab02_0000_0002" 4 5 1
{ n=0; PLAIN; R5; H c0 82 aabb 0000 0002 ffff; } | synthetic ab01-allowed-does-not-open-other-reads 1 "not in the expected chain: c0_82_aabb_0000_0002" 4 5 1
{ n=0; PLAIN; R5; ST; } | synthetic ab01-allowed-status-after 1 "flash status read at an unexpected point or count" 4 5 1

echo "== validate_token transaction (HID required by default) =="
XA=()
{ n=0; PLAIN; echo "$HIDOK"; } | synthetic hid-required-hub-only-capture 2 "no completed validate_token transaction" 4 5 1
{ n=0; PLAIN; echo "$TOKTX"; } | synthetic token-wrong-hid-devnum 2 "no completed validate_token transaction" 4 6 1
{ n=0; PLAIN; echo "$TOKTX"; } | synthetic token-ok 0 "INFO hid validate_token transaction x1" 4 5 1
{ n=0; PLAIN; echo "$TOKTX"; } | synthetic token-ok-note 0 "NOTE hid SET_REPORT data captured 32 of 64 bytes" 4 5 1
{ n=0; PLAIN; echo "$TOKTX"; } | synthetic token-on-devnums-swapped 1 "STOP" 5 4 1
{ n=0; PLAIN; echo "$TOKTX"; } | sed 's/Co:1:005/Co:1:004/; s/Ci:1:005/Ci:1:004/' | synthetic token-sent-to-the-hub 1 "STOP SET_REPORT 21 09 sent to the hub" 4 5 1
{ n=0; PLAIN; echo "$TOKTX" | sed 's/= 80068003/= 80068004/'; } | synthetic token-wrong-payload 1 "payload is not 80 06 80 03 00 00 40 00" 4 5 1
{ n=0; PLAIN; echo "$TOKTX" | sed 's/4c004900 20004800 49004400/58005800 58005800 58005800/'; } | synthetic token-wrong-reply 1 "reply is not the GLI HID token" 4 5 1
{ n=0; PLAIN; echo "$TOKTX" | sed '1s/ 00004000 00000000/ 00004000 00000001/'; } | synthetic token-nonzero-padding 1 "hid SET_REPORT padding is not zero" 4 5 1
{ n=0; PLAIN; echo "$TOKTX" | sed '1s/s 21 09 0300 0000 0040 64 =/s 21 09 0300 0000 0040 32 =/'; } | synthetic token-set-len-field-differs 1 "hid SET_REPORT is not the validate_token request" 4 5 1
{ n=0; PLAIN; echo 'ffff0150 950 S Ci:1:005:0 s a1 01 0300 0000 0040 64 <'; } | synthetic token-get-without-set 1 "hid GET_REPORT without the preceding validate_token SET_REPORT" 4 5 1
{ n=0; PLAIN; echo "$TOKTX" | head -1; } | synthetic token-capture-ends-after-set-submission 2 "capture ends before the hid validate_token transaction completes (state 1)" 4 5 1
{ n=0; PLAIN; echo "$TOKTX" | head -3; } | synthetic token-capture-ends-after-get-submission 2 "capture ends before the hid validate_token transaction completes (state 3)" 4 5 1
{ n=0; PLAIN; H 50 83 0000 0000 0010 00; } | synthetic vendor-bm-with-bit4-set 1 "not in the expected chain: 50_83_0000_0000_0010" 4 5 1
{ n=0; PLAIN; echo "$TOKTX"; echo "$TOKTX" | sed 's/ffff0110/ffff0120/'; } | synthetic token-set-twice 1 "hid SET_REPORT count is 2, expected at most 1" 4 5 1
{ n=0; PLAIN; echo 'ffff0140 940 S Co:1:005:0 s 40 83 0000 0000 0010 16 = 00'; echo "$TOKTX"; } | synthetic hid-vendor-request 1 "hid vendor request: 40_83_0000" 4 5 1
{ n=0; PLAIN; echo 'ffff0140 940 S Co:1:005:0 s 00 09 0001 0000 0000 0'; echo "$TOKTX"; } | synthetic hid-request-not-in-allow-list 1 "hid request not in allow-list: 00_09_0001" 4 5 1

echo "== codesign profile (structure only; key-read parameters are not derived offline) =="
XA=(--hid-optional --profile codesign --max-key-reads 2)
AUTH() { H c0 71 "${1:-0905}" 0000 0001 00; H c0 71 "${1:-0905}" "${2:-7e01}" 0001 "${3:-01}"; }
CENTER() { H 40 a1 0001 0000 0000; }
CST() { H c0 a2 0502 0000 0001 00; }
CR1() { H c0 a2 1d02 0000 0002 ffff; }
CR2() { H c0 a2 4b01 0000 0002 ff34; }
CR3() { H c0 a2 9001 0000 0002 c811; }
CR4() { H c0 a2 9f02 0000 0003 c84012; }
KEY() { H c0 a2 "${1:-1000}" "${2:-0000}" 0040 "$(printf '00%.0s' $(seq 64))"; }
CODESIGN() { AUTH; CENTER; CST; CR1; KEY; }
{ n=0; AUTH; CENTER; CST; CR1; KEY; } | synthetic cs-good-chain 0 "INFO checker g2-usbmon-check v3.0 profile codesign" 4 5 1
{ n=0; H c0 71 0905 0000 0001 00; NOC=1 H c0 71 0905 7e01 0001 01; CENTER; CST; CR1; KEY; } | synthetic cs-auth2-completion-missing 1 "ISP_ENTER without a completed authenticate pair" 4 5 1
{ n=0; CODESIGN; } | synthetic cs-good-chain-note 0 "NOTE codesign profile: 1 public-key read(s); page/address/length are not derived offline" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; KEY 1000 0000; KEY 1000 0040; } | synthetic cs-two-key-reads-at-limit 0 - 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; KEY 1000 0000; KEY 1000 0040; KEY 1000 0080; } | synthetic cs-key-reads-over-limit 1 "public-key read count 3 exceeds --max-key-reads 2" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; CR2; CR3; CR4; KEY; } | synthetic cs-four-flash-id-reads-then-key 0 - 4 5 1
{ n=0; CENTER; CST; CR1; KEY; } | synthetic cs-enter-without-authenticate 1 "ISP_ENTER at an unexpected point or count" 4 5 1
{ n=0; H c0 71 0905 0000 0001 00; CENTER; CST; CR1; KEY; } | synthetic cs-first-auth-only 1 "ISP_ENTER at an unexpected point or count" 4 5 1
{ n=0; AUTH 0905 7e01 00; CENTER; CST; CR1; KEY; } | synthetic cs-auth-reply-not-01 1 "authenticate reply is not 01: 00" 4 5 1
{ n=0; AUTH; AUTH; CENTER; CST; CR1; KEY; } | synthetic cs-auth-twice 1 "authenticate request out of order" 4 5 1
{ n=0; H c0 71 0905 7e01 0001 01; H c0 71 0905 0000 0001 00; CENTER; CST; CR1; KEY; } | synthetic cs-auth-pair-swapped 1 "authenticate request out of order" 4 5 1
{ n=0; H c0 71 0905 0000 0001 00; H c0 71 0a05 7e01 0001 01; CENTER; CST; CR1; KEY; } | synthetic cs-auth2-different-wvalue 1 "authenticate request out of order" 4 5 1
{ n=0; H c0 71 0905 0000 0001 00; H c0 71 0905 7e00 0001 01; CENTER; CST; CR1; KEY; } | synthetic cs-auth2-windex-low-byte-not-01 1 "authenticate request out of order" 4 5 1
{ n=0; H c0 71 0905 0001 0001 00; H c0 71 0905 7e01 0001 01; CENTER; CST; CR1; KEY; } | synthetic cs-auth1-windex-not-zero 1 "authenticate request out of order" 4 5 1
{ n=0; H c0 71 0905 0000 0002 0000; H c0 71 0905 7e01 0002 0001; CENTER; CST; CR1; KEY; } | synthetic cs-auth-wlength-2 1 "authenticate request at an unexpected point or length" 4 5 1
{ n=0; AUTH 1505; CENTER; CST; CR1; KEY; } | synthetic cs-auth-end-offset-too-large 1 "authenticate offsets outside" 4 5 1
{ n=0; AUTH 0900; CENTER; CST; CR1; KEY; } | synthetic cs-auth-start-offset-zero 1 "authenticate offsets outside" 4 5 1
{ n=0; AUTH 0505; CENTER; CST; CR1; KEY; } | synthetic cs-auth-end-not-above-start 1 "authenticate offsets outside" 4 5 1
{ n=0; AUTH 1415; CENTER; CST; CR1; KEY; } | synthetic cs-auth-start-offset-too-large 1 "authenticate offsets outside" 4 5 1
{ n=0; AUTH 1413; CENTER; CST; CR1; KEY; } | synthetic cs-auth-largest-valid-start 0 - 4 5 1
{ n=0; AUTH 1401; CENTER; CST; CR1; KEY; } | synthetic cs-auth-largest-valid-end 0 - 4 5 1
{ n=0; CENTER; AUTH; CST; CR1; KEY; } | synthetic cs-auth-after-enter 1 "ISP_ENTER at an unexpected point or count" 4 5 1
{ n=0; AUTH; H 40 81 0001 0000 0000; CST; CR1; KEY; } | synthetic cs-plain-enter-in-codesign-profile 1 "hub vendor request not in the expected chain: 40_81_0001_0000_0000" 4 5 1
{ n=0; AUTH; CENTER; H c0 82 0502 0000 0001 00; CR1; KEY; } | synthetic cs-plain-status-in-codesign-profile 1 "not in the expected chain: c0_82_0502" 4 5 1
{ n=0; AUTH; CENTER; CST; KEY; } | synthetic cs-key-read-before-flash-id 1 "codesign-branch hub request not in the codesign chain: c0_a2_1000_0000_0040" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; KEY 1001 0000; } | synthetic cs-key-read-wvalue-low-bits-set 1 "codesign-branch hub request not in the codesign chain: c0_a2_1001_0000_0040" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; KEY; CR4; } | synthetic cs-flash-id-after-key-read 1 "flash-ID read after the public-key reads" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; KEY; CST; } | synthetic cs-status-after-key-read 1 "flash status read at an unexpected point or count" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; H 40 a3 0000 0000 0010 00; } | synthetic cs-write-0xa3 1 "codesign-branch hub request not in the codesign chain: 40_a3_0000_0000_0010" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; H c0 a2 1000 0000 0000 ""; } | synthetic cs-key-read-wlength-0 1 "codesign-branch hub request not in the codesign chain: c0_a2_1000_0000_0000" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; } | synthetic cs-no-key-read 2 "no public-key read after the flash-ID reads" 4 5 1
{ n=0; AUTH; CENTER; } | synthetic cs-chain-ends-after-enter 2 "no flash status read after ISP_ENTER" 4 5 1
{ n=0; AUTH; CENTER; CST; CR1; R5; } | synthetic cs-ab01-default-stop 1 "not in the expected chain: c0_82_ab01" 4 5 1
XA=(--hid-optional --profile codesign --max-key-reads 2 --allow-ab01)
{ n=0; AUTH; CENTER; CST; CR1; CR2; CR3; CR4; H c0 a2 ab01 0000 0002 ffff; KEY; } | synthetic cs-ab01-allowed 0 "NOTE hub sent the fifth flash-ID candidate ab01" 4 5 1
XA=(--hid-optional --max-key-reads 2)
{ n=0; CODESIGN; } | synthetic max-key-reads-ignored-in-plain-profile 1 "codesign-branch hub request not in the plain chain" 4 5 1

echo "== other devnums on the bus (--whole-bus --known) =="
XA=(--hid-optional)
OTHERS='ffff0201 200 S Ii:1:006:1 -115:8 8 <
ffff0202 201 S Co:1:006:0 s 40 83 0000 0000 0010 16 = 00
ffff0203 202 S Co:1:014:0 s 40 83 0000 0000 0010 16 = 00
ffff0204 205 S Co:2:004:0 s 40 83 0000 0000 0010 16 = 00
ffff0205 206 S Co:1:004:2 s 40 83 0000 0000 0010 16 = 00'
{ n=0; PLAIN; echo "$OTHERS"; } | synthetic without-whole-bus-others-ignored 0 "hub setup URBs 6" 4 5 1
XA=(--hid-optional --whole-bus --known 1,3)
{ n=0; PLAIN; } | synthetic whole-bus-no-foreign-traffic 0 "INFO other devnums: known 0, unmapped 0, enumeration(devnum 0) 0" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Ci:1:003:0 s a3 00 0000 0001 0004 4 <' 'ffff0202 201 S Co:1:003:0 s 23 03 0004 0001 0000 0' 'ffff0203 202 S Ci:1:001:0 s 80 06 0100 0000 0012 18 <'; } | synthetic whole-bus-known-standard-and-class 0 "INFO other devnums: known 3, unmapped 0" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Co:1:003:0 s 40 83 0000 0000 0010 16 = 00'; } | synthetic whole-bus-vendor-to-known 1 "vendor request to known devnum 3: 40_83_0000" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Ci:1:003:0 s c0 82 9f02 0000 0003 3 <'; } | synthetic whole-bus-vendor-read-to-known 1 "vendor request to known devnum 3: c0_82_9f02" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Co:1:009:0 s 40 81 0001 0000 0000 0'; } | synthetic whole-bus-vendor-to-unmapped 1 "vendor request to unmapped devnum 9: 40_81_0001" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Ci:1:009:0 s 80 06 0100 0000 0012 18 <'; } | synthetic whole-bus-standard-from-unmapped 2 "devnum 9 is not in the mapping" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Co:1:000:0 s 00 05 002a 0000 0000 0'; } | synthetic whole-bus-enumeration-at-devnum-0 2 "enumeration traffic at devnum 0" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Co:2:009:0 s 40 83 0000 0000 0010 16 = 00' 'ffff0202 201 S Co:1:009:2 s 40 83 0000 0000 0010 16 = 00'; } | synthetic whole-bus-other-bus-and-endpoint-ignored 0 "unmapped 0" 4 5 1
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Co:1:007:0 s 21 09 0200 0000 0001 1 = 00'; } | synthetic whole-bus-unmapped-set-report 2 "devnum 7 is not in the mapping" 4 5 1
XA=(--hid-optional --whole-bus)
{ n=0; PLAIN; printf '%s\n' 'ffff0201 200 S Ci:1:003:0 s 80 06 0100 0000 0012 18 <'; } | synthetic whole-bus-without-known-list 2 "devnum 3 is not in the mapping" 4 5 1

echo "== REAL G2 Run #3 capture =="
XA=()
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
  pre 21 "S Co:1:042:0 s 40 81 0001 0000 0000 0"
  pre 22 "C Co:1:042:0 0 0"
  pre 23 "S Ci:1:042:0 s c0 82 0502 0000 0001 1 <"
  pre 24 "C Ci:1:042:0 0 1 = 00"
  pre 25 "S Ci:1:042:0 s c0 82 1d02 0000 0002 2 <"
  pre 27 "S Ci:1:042:0 s c0 82 4b01 0000 0002 2 <"
  pre 28 "C Ci:1:042:0 0 2 = ff34"
  pre 29 "S Ci:1:042:0 s c0 82 9001 0000 0002 2 <"
  pre 31 "S Ci:1:042:0 s c0 82 9f02 0000 0003 3 <"
  pre 32 "C Ci:1:042:0 0 3 = c84012"
  pre 39 "S Co:1:045:0 s 21 09 0300 0000 0040 64 = 80068003 00004000"
  pre 42 "C Ci:1:045:0 0 64 = 10034700 4c004900 20004800 49004400"
  run real-capture-v3 0 "INFO hid validate_token transaction x1" "$CAP" "$HUBD" "$HIDD" "$BUSN"
  run real-capture-v3-note 0 "NOTE hid SET_REPORT data captured 32 of 64 bytes" "$CAP" "$HUBD" "$HIDD" "$BUSN"
  run real-capture-v3-counts 0 "INFO hub setup URBs 18, hid setup URBs 10, warnings 0" "$CAP" "$HUBD" "$HIDD" "$BUSN"
  XA=(--whole-bus --known 1)
  run real-capture-v3-whole-bus-flag 0 "INFO other devnums: known 0, unmapped 0, enumeration(devnum 0) 0" "$CAP" "$HUBD" "$HIDD" "$BUSN"
  XA=(--profile codesign --max-key-reads 2)
  run real-capture-in-codesign-profile 1 "STOP ISP_ENTER count is 0, expected 1" "$CAP" "$HUBD" "$HIDD" "$BUSN"
  XA=()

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
  mut real-status-reads-nonzero 1 "before the flash status register read 00" '24s/ = 00$/ = 01/'
  mut real-status-completion-error 1 "status completion status -32" '24s/ 0 1 = 00$/ -32 0 >/'
  mut real-status-completion-short 1 "status completion length 0" '24s/ 0 1 = 00$/ 0 0 >/'
  mut real-enter-completion-error 1 "enter completion status -71" '22s/ 0 0$/ -71 0/'
  mut real-flash-id-reordered 1 "is candidate 2, expected 1" '25s/1d02/4b01/;27s/4b01/1d02/'
  mut real-flash-id-wrong-wlength 1 "not in the expected chain: c0_82_9f02_0000_0002" '31s/ 0003 3 </ 0002 2 </'
  mut real-flash-id-wrong-windex 1 "not in the expected chain: c0_82_9001_0001_0002" '29s/ 0000 0002 2 </ 0001 0002 2 </'
  mut real-flash-id-completion-short 1 "hub rdid completion length 2 differs from the requested 3" '32s/ 0 3 = c84012/ 0 2 = c840/'
  mut real-status-wrong-wvalue 1 "not in the expected chain: c0_82_0501" '23s/ 0502 / 0501 /'
  mut real-enter-wrong-wvalue 1 "not in the expected chain: 40_81_0002" '21s/ 0001 / 0002 /'
  { sed '27,28d' "$CAP"; } >"$T/real-flash-id-skips-4b01.txt"
  run real-flash-id-skips-4b01 1 "is candidate 3, expected 2" "$T/real-flash-id-skips-4b01.txt" "$HUBD" "$HIDD" "$BUSN"
  { sed '21,22d' "$CAP"; } >"$T/real-enter-removed.txt"
  run real-enter-removed 1 "flash status read at an unexpected point or count" "$T/real-enter-removed.txt" "$HUBD" "$HIDD" "$BUSN"
  app real-ab01-after-9f02-default 1 "flash-ID candidate ab01 is not enabled (--allow-ab01)" 'ffff89b64bfab180 3593059000 S Ci:1:042:0 s c0 82 ab01 0000 0002 2 <'
  XA=(--allow-ab01)
  app real-ab01-after-9f02-allowed 0 "NOTE hub sent the fifth flash-ID candidate ab01" 'ffff89b64bfab180 3593059000 S Ci:1:042:0 s c0 82 ab01 0000 0002 2 <
ffff89b64bfab180 3593059100 C Ci:1:042:0 0 2 = ffff'
  XA=()
  app hub-write-0x83 1 "not in the expected chain: 40_83_0000_0000_0010" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 83 0000 0000 0010 16 = 00'
  app hub-isp-exit 1 "not in the expected chain: 40_81_0000_0000_0000" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 81 0000 0000 0000 0'
  app hub-second-isp-enter 1 "ISP_ENTER at an unexpected point or count" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 81 0001 0000 0000 0'
  app hub-authenticate 1 "codesign-branch hub request not in the plain chain: c0_71_0905_0000_0001" 'ffff89b64bfab180 3593059000 S Ci:1:042:0 s c0 71 0905 0000 0001 1 <'
  app hub-isp-enter-a1 1 "codesign-branch hub request not in the plain chain: 40_a1_0001_0000_0000" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 40 a1 0001 0000 0000 0'
  app hub-flash-read-a2 1 "codesign-branch hub request not in the plain chain: c0_a2_1000_0000_0040" 'ffff89b64bfab180 3593059000 S Ci:1:042:0 s c0 a2 1000 0000 0040 64 <'
  app hub-set-report 1 "SET_REPORT 21 09 sent to the hub" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 21 09 0300 0000 0040 64 = 80068003'
  app hub-port-feature-warn-only 0 "WARN hub non-vendor OUT request: 23_03_0004" 'ffff89b64bfab180 3593059000 S Co:1:042:0 s 23 03 0004 0001 0000 0'
  app other-bus-write-ignored 0 "INFO hid validate_token transaction x1" 'ffff89b64bfab180 3593059000 S Co:2:042:0 s 40 83 0000 0000 0010 16 = 00'
  app other-devnum-vendor-ignored-without-whole-bus 0 "INFO hid validate_token transaction x1" 'ffff89b64bfab180 3593059000 S Co:1:046:0 s 40 83 0000 0000 0010 16 = 00'
  XA=(--whole-bus --known 1,3)
  app whole-bus-vendor-to-unmapped-devnum 1 "vendor request to unmapped devnum 46: 40_83_0000" 'ffff89b64bfab180 3593059000 S Co:1:046:0 s 40 83 0000 0000 0010 16 = 00'
  app whole-bus-vendor-to-known-devnum 1 "vendor request to known devnum 3: 40_83_0000" 'ffff89b64bfab180 3593059000 S Co:1:003:0 s 40 83 0000 0000 0010 16 = 00'
  app whole-bus-unmapped-standard-request 2 "devnum 46 is not in the mapping" 'ffff89b64bfab180 3593059000 S Ci:1:046:0 s 80 06 0100 0000 0012 18 <'
  app whole-bus-known-standard-request 0 "INFO other devnums: known 1, unmapped 0" 'ffff89b64bfab180 3593059000 S Ci:1:003:0 s 80 06 0100 0000 0012 18 <'
  XA=()
  # HID rules of v2.1 on the same capture
  mut get-report-wrong-token 1 "GET_REPORT reply is not the GLI HID token" '42s/= 10034700 4c004900 20004800 49004400/= 10034700 58005800 58005800 58005800/'
  mut wrong-payload-byte 1 "payload is not 80 06 80 03 00 00 40 00" '39s/= 80068003/= 80068004/'
  mut missing-get-report 1 "is not followed by GET_REPORT" '41,42d'
  mut truncated-set-payload 2 "below the 8-byte setup" '39s/ = .*/ = 80068003/'
  mut truncated-get-reply 2 "below the 16 needed for the token" '42s/ = .*/ = 10034700/'
  mut set-completion-error 1 "hid SET_REPORT completion is not status 0 / 64 bytes" '40s/:0 0 64/:0 -32 0/'
  mut get-completion-error 1 "hid GET_REPORT completion is not status 0 / 64 bytes with data" '42s/:0 0 64 = /:0 -71 64 = /'
  run wrong-hid-devnum-argument 2 "no completed validate_token transaction" "$CAP" "$HUBD" 46 "$BUSN"
  run swapped-hub-and-hid-devnum 1 "STOP" "$CAP" "$HIDD" "$HUBD" "$BUSN"
  run wrong-bus-argument 2 "INCONCLUSIVE no control URB of the hub" "$CAP" "$HUBD" "$HIDD" 2

  echo "== what the older v2.1 checker accepts on chain mutations (documents the gap v3 closes) =="
  v2rc() { # NAME EXPECTED_RC FILE
    out=$(bash "$V2" "$3" "$HUBD" "$HIDD" "$BUSN" 2>&1); rc=$?
    if [ "$rc" = "$2" ]; then echo "PASS  $1 (v2.1 rc=$rc)"; res P; else echo "FAIL  $1 (v2.1 rc=$rc, expected $2)"; res F; printf '%s\n' "$out" | sed 's/^/        | /'; fi
  }
  v2rc v2.1-accepts-flash-id-reordered 0 "$T/real-flash-id-reordered.txt"
  v2rc v2.1-accepts-flash-id-wrong-wlength 0 "$T/real-flash-id-wrong-wlength.txt"
  v2rc v2.1-accepts-status-read-nonzero 0 "$T/real-status-reads-nonzero.txt"
  v2rc v2.1-accepts-flash-id-wrong-windex 0 "$T/real-flash-id-wrong-windex.txt"
fi

echo "== real state untouched =="
t() { local d="$1"; shift; if "$@"; then echo "PASS  $d"; res P; else echo "FAIL  $d"; res F; fi; }
t "real state dir snapshot unchanged (marker, run dirs, logs)" bash -c "[ '$(snap)' = '$SNAP0' ]"
P=$(grep -c "^P" "$T/res"); F=$(grep -c "^F" "$T/res"); S=$(grep -c "^S" "$T/res")
echo "RESULT: $P PASS, $F FAIL, $S SKIP"
rm -rf "$T"
[ "$F" = 0 ] && { [ "$S" = 0 ] || [ "${G2_ALLOW_SKIP:-0}" = 1 ]; }
