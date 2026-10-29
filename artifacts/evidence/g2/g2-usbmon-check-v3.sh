#!/bin/bash
# G2 usbmon call-chain checker, version v3.0 (2026-10-27). Offline analysis only: reads a usbmon text file, touches no device, needs no sudo.
#   bash g2-usbmon-check-v3.sh FILE HUB_DEVNUM HID_DEVNUM BUS [--profile plain|codesign] [--allow-ab01] [--whole-bus] [--known N[,N...]] [--max-key-reads N] [--hid-optional]
# exit 0 = PASS, 1 = STOP finding, 2 = inconclusive. v2.1 (g2-usbmon-check-v2.sh) is unchanged and stays the Run #3 replay reference.
# Differences from v2.1:
#   - hub vendor requests are an ORDERED chain with exact bmRequestType/bRequest/wValue/wIndex/wLength, counts and completions, taken from
#     fu_genesys_usbhub_device_enter_isp_mode()/set_isp_mode()/cfi_setup() in plugins/genesys/fu-genesys-usbhub-device.c:
#       plain:     40 81 0001 (once) -> c0 82 0502 (1..5, the last answered 00) -> c0 82 {1d02,4b01,9001,9f02[,ab01]} as an in-order prefix
#       codesign:  c0 71 pair (authenticate) -> 40 a1 0001 -> c0 a2 0502 -> c0 a2 RDID prefix -> c0 a2 public-key reads (at most --max-key-reads)
#   - c0 82 ab01 (SPI 0xAB: also Release from Deep Power-Down) is STOP unless --allow-ab01; allowed only as the fifth read, with a NOTE
#   - the codesign profile needs --max-key-reads because the key-read page/address/length are not derived offline
#   - --whole-bus: other devnums on the bus are classified as known (--known), devnum 0 (enumeration) or unmapped; vendor requests to
#     any of them stop, unmapped or enumeration traffic is INCONCLUSIVE; without --whole-bus other devnums are ignored as in v2.1
#   - the HID validate_token rules of v2.1 are unchanged. usbmon text prints at most 32 data bytes per URB, so only 32 of the 64 report bytes are seen.
set -u

CHECKER_VERSION="g2-usbmon-check v3.0"
ALLOWED_HID_OTHER="80_08 80_06 81_06 21_0a"
TOKEN_SETUP="8006800300004000"
TOKEN_REPLY="47004c0049002000480049004400"

usage() { echo "usage: $0 FILE HUB_DEVNUM HID_DEVNUM BUS [--profile plain|codesign] [--allow-ab01] [--whole-bus] [--known N,N] [--max-key-reads N] [--hid-optional]" >&2; exit 2; }
bad() { echo "INCONCLUSIVE $1" >&2; exit 2; }
[ $# -ge 4 ] || usage
FILE=$1; HUB=$2; HID=$3; BUS=$4; shift 4
PROFILE=plain; HIDREQ=1; AB01=0; WHOLE=0; KNOWN=""; MAXKEY=""
while [ $# -gt 0 ]; do
	case "$1" in
	--hid-optional) HIDREQ=0 ;;
	--allow-ab01) AB01=1 ;;
	--whole-bus) WHOLE=1 ;;
	--profile) [ $# -ge 2 ] || usage; PROFILE=$2; shift
		[ "$PROFILE" = plain ] || [ "$PROFILE" = codesign ] || bad "unknown profile: $PROFILE" ;;
	--known) [ $# -ge 2 ] || usage; KNOWN=$2; shift
		[[ "$KNOWN" =~ ^[0-9]+(,[0-9]+)*$ ]] || bad "--known needs comma separated decimal devnums: $KNOWN" ;;
	--max-key-reads) [ $# -ge 2 ] || usage; MAXKEY=$2; shift
		[[ "$MAXKEY" =~ ^[0-9]+$ ]] || bad "--max-key-reads needs a decimal number: $MAXKEY" ;;
	*) bad "unknown option: $1" ;;
	esac
	shift
done
for v in "$HUB" "$HID" "$BUS"; do
	[[ "$v" =~ ^[0-9]+$ ]] || bad "devnum and bus must be decimal numbers: $v"
done
if [ "$PROFILE" = codesign ] && [ -z "$MAXKEY" ]; then bad "the codesign profile needs --max-key-reads N (key-read parameters are not derived offline)"; fi
[ -r "$FILE" ] || bad "capture file is not readable: $FILE"

echo "INFO checker $CHECKER_VERSION profile $PROFILE"
awk -v hub="$HUB" -v hid="$HID" -v bus="$BUS" -v hidreq="$HIDREQ" -v profile="$PROFILE" -v ab01="$AB01" -v whole="$WHOLE" \
	-v known="$KNOWN" -v maxkey="${MAXKEY:-0}" -v hidother="$ALLOWED_HID_OTHER" -v tsetup="$TOKEN_SETUP" -v treply="$TOKEN_REPLY" '
function hexv(s,   i, c, v) {
	v = 0; s = tolower(s)
	for (i = 1; i <= length(s); i++) { c = index("0123456789abcdef", substr(s, i, 1)) - 1; if (c < 0) return -1; v = v * 16 + c }
	return v
}
function joindata(from,   i, s) { s = ""; for (i = from; i <= NF; i++) s = s tolower($i); return s }
function stop(m) { print "STOP " m; rc = 1 }
function inconc(m) { print "INCONCLUSIVE " m; if (rc == 0) rc = 2 }
# one hub vendor submission: classify it against the ordered chain, remember its tag for the completion check
function hubvend(   key, wl, w, lo, hi, i, m, kind) {
	req = tolower($6) "_" tolower($7) "_" tolower($8)
	key = req "_" tolower($9) "_" tolower($10)
	vend[req]++
	wl = hexv($10)
	if (wl != $11 + 0) { stop("hub vendor request length field " $11 " differs from wLength " $10 ": " key); return }
	kind = ""; m = 0
	for (i = 1; i <= 5; i++) if (key == rdkey[i]) m = i
	if (key == k_enter) {
		if (hst == 0 && enter == 0 && (profile == "plain" || authstage == 2)) { enter = 1; hst = 1; kind = "enter" }
		else stop("ISP_ENTER at an unexpected point or count (" key ", count " enter + 0 ", state " hst ", authenticate stage " authstage + 0 ")")
	} else if (key == k_status) {
		if (hst == 1 && nstat < 5 && rdn == 0) { nstat++; kind = "status" }
		else stop("flash status read at an unexpected point or count (" key ", reads " nstat + 0 ", state " hst ")")
	} else if (m > 0) {
		if (hst < 1) stop("flash-ID read before ISP_ENTER: " key)
		else if (hst > 2) stop("flash-ID read after the public-key reads: " key)
		else if (!statusok) stop("flash-ID read before the flash status register read 00: " key)
		else if (m != rdn + 1) stop("flash-ID reads out of order or repeated: " key " is candidate " m ", expected " rdn + 1)
		else if (m == 5 && ab01 != 1) stop("flash-ID candidate ab01 is not enabled (--allow-ab01): SPI 0xAB can also release deep power-down: " key)
		else { rdn++; hst = 2; kind = "rdid"; if (m == 5) print "NOTE hub sent the fifth flash-ID candidate ab01 (SPI 0xAB: also Release from Deep Power-Down); a flash state side effect is not excluded" }
	} else if (profile == "codesign" && tolower($6) == "c0" && tolower($7) == "71") {
		w = tolower($8); hi = hexv(substr(w, 1, 2)); lo = hexv(substr(w, 3, 2))
		if (hst != 0 || tolower($10) != "0001") stop("authenticate request at an unexpected point or length: " key)
		else if (lo < 1 || lo > 19 || hi < lo + 1 || hi > 20) stop("authenticate offsets outside start 1..0x13 / end start+1..0x14: " key)
		else if (authstage == 0 && tolower($9) == "0000") { authstage = 1; authw = w; kind = "auth1" }
		else if (authstage == 1 && w == authw && substr(tolower($9), 3, 2) == "01") { authstage = 2; kind = "auth2" }
		else stop("authenticate request out of order, or wValue/wIndex not as expected: " key)
	} else if (profile == "codesign" && tolower($6) == "c0" && tolower($7) == "a2" && hexv(substr(tolower($8), 2, 3)) == 0 && hst >= 2 && tolower($10) != "0000") {
		nkey++; hst = 3; kind = "key"
		if (nkey > maxkey + 0) stop("public-key read count " nkey " exceeds --max-key-reads " maxkey ": " key)
	} else if (tolower($7) == "71" || tolower($7) == "a1" || tolower($7) == "a2" || tolower($7) == "a3") {
		stop("codesign-branch hub request not in the " profile " chain: " key)
	} else stop("hub vendor request not in the expected chain: " key)
	if (kind != "") { htag[$1] = kind; hlen[$1] = wl }
}
BEGIN {
	n = split(hidother, a, " "); for (i = 1; i <= n; i++) hok[a[i]] = 1
	n = split(known, a, ","); for (i = 1; i <= n; i++) kn[a[i] + 0] = 1
	sw = (profile == "codesign") ? "a1" : "81"; rd = (profile == "codesign") ? "a2" : "82"
	k_enter = "40_" sw "_0001_0000_0000"; k_status = "c0_" rd "_0502_0000_0001"
	rdkey[1] = "c0_" rd "_1d02_0000_0002"; rdkey[2] = "c0_" rd "_4b01_0000_0002"; rdkey[3] = "c0_" rd "_9001_0000_0002"
	rdkey[4] = "c0_" rd "_9f02_0000_0003"; rdkey[5] = "c0_" rd "_ab01_0000_0002"
	rc = 0; state = 0; hst = 0
}
{
	if (split($4, p, ":") != 4 || p[2] + 0 != bus + 0 || p[4] != "0") next
	if (p[3] + 0 == hub + 0) who = "hub"; else if (p[3] + 0 == hid + 0) who = "hid"
	else if (whole == 1) who = "foreign"; else next
}
$3 == "S" && $5 == "s" {
	bm = hexv($6); req = tolower($6) "_" tolower($7) "_" tolower($8)
	vendor = (int(bm / 32) % 4 == 2); out = (int(bm / 128) == 0)
	if (who == "foreign") {
		dv = p[3] + 0
		if (dv == 0) fk = "enumeration"; else if (dv in kn) fk = "known"; else fk = "unmapped"
		fcount[fk]++
		if (vendor) stop("vendor request to " fk " devnum " dv ": " req)
		else if (fk == "enumeration") fenum++
		else if (fk == "unmapped") unm[dv] = 1
		next
	}
	if (who == "hub") {
		hubn++
		if (vendor) hubvend()
		else if (tolower($6) == "21" && tolower($7) == "09") {
			stop("SET_REPORT 21 09 sent to the hub: " req)
		} else if (out) {
			print "WARN hub non-vendor OUT request: " req; warn++
		}
		next
	}
	hidn++
	isset = (tolower($6) == "21" && tolower($7) == "09"); isget = (tolower($6) == "a1" && tolower($7) == "01")
	if (state == 1) { stop("hid request " req " before the SET_REPORT completion"); state = 0 }
	else if (state == 3) { stop("hid GET_REPORT has no completion before the next request: " req); state = 0 }
	else if (state == 2) {
		if (isget && tolower($8) == "0300" && tolower($9) == "0000" && tolower($10) == "0040" && $11 == "64") { state = 3; gettag = $1; next }
		stop("hid SET_REPORT is not followed by GET_REPORT a1 01 0300 0000 0040: " req); state = 0
	}
	if (vendor) { stop("hid vendor request: " req); next }
	if (isset) {
		setrep++
		if (setrep > 1) stop("hid SET_REPORT count is " setrep ", expected at most 1")
		if (!(tolower($8) == "0300" && tolower($9) == "0000" && tolower($10) == "0040" && $11 == "64")) {
			stop("hid SET_REPORT is not the validate_token request (wValue wIndex wLength len): " req " " $9 " " $10 " " $11); next
		}
		if ($12 != "=") { inconc("hid SET_REPORT data was not captured"); state = 1; settag = $1; next }
		d = joindata(13); nb = length(d) / 2
		if (nb < 8) { inconc("hid SET_REPORT data truncated to " nb " of 64 bytes, below the 8-byte setup"); state = 1; settag = $1 }
		else if (substr(d, 1, 16) != tsetup) stop("hid SET_REPORT payload is not 80 06 80 03 00 00 40 00: " substr(d, 1, 16))
		else if (substr(d, 17) !~ /^0*$/) stop("hid SET_REPORT padding is not zero in the captured bytes")
		else {
			if (nb < 64) print "NOTE hid SET_REPORT data captured " nb " of 64 bytes (usbmon text limit): bytes 8.." nb - 1 " are zero, the rest is not observable"
			state = 1; settag = $1
		}
		next
	}
	if (isget) { stop("hid GET_REPORT without the preceding validate_token SET_REPORT: " req); next }
	if (!(substr(req, 1, 5) in hok)) stop("hid request not in allow-list: " req)
}
$3 == "C" && who == "hub" && ($1 in htag) {
	k = htag[$1]; el = hlen[$1]; delete htag[$1]
	if ($5 != "0") { stop("hub " k " completion status " $5 " (expected 0)"); next }
	if ($6 + 0 != el) { stop("hub " k " completion length " $6 " differs from the requested " el); next }
	if (k == "status") {
		if ($7 == "=" && joindata(8) == "00") statusok = 1; else { statusok = 0; print "INFO hub flash status read returned " (($7 == "=") ? joindata(8) : "no data") }
	} else if (k == "auth2") {
		if ($7 == "=" && joindata(8) == "01") authok = 1; else stop("authenticate reply is not 01: " (($7 == "=") ? joindata(8) : "no data"))
	}
}
$3 == "C" && who == "hid" {
	if (state == 1 && $1 == settag) {
		if (p[1] == "Co" && $5 == "0" && $6 == "64") state = 2
		else { stop("hid SET_REPORT completion is not status 0 / 64 bytes: " $5 " " $6); state = 0 }
	} else if (state == 3 && $1 == gettag) {
		if (p[1] != "Ci" || $5 != "0" || $6 != "64" || $7 != "=") { stop("hid GET_REPORT completion is not status 0 / 64 bytes with data: " $5 " " $6 " " $7); state = 0; next }
		d = joindata(8)
		if (length(d) / 2 < 16) { inconc("hid GET_REPORT data truncated to " length(d) / 2 " bytes, below the 16 needed for the token"); state = 0; next }
		if (substr(d, 5, 28) != treply) stop("hid GET_REPORT reply is not the GLI HID token: " substr(d, 5, 28))
		else tokok++
		state = 0
	}
}
END {
	for (r in vend) print "INFO hub vendor " r " x" vend[r]
	if (enter != 1) stop("ISP_ENTER count is " enter + 0 ", expected 1")
	else {
		if (profile == "codesign" && authok != 1) stop("ISP_ENTER without a completed authenticate pair")
		if (nstat == 0) inconc("hub chain incomplete: no flash status read after ISP_ENTER")
		else if (rdn == 0) inconc("hub chain incomplete: no flash-ID read (status register read 00 not seen or capture cut)")
		if (profile == "codesign" && rdn > 0 && nkey == 0) inconc("hub chain incomplete: no public-key read after the flash-ID reads")
		if (profile == "codesign" && nkey > 0) print "NOTE codesign profile: " nkey " public-key read(s); page/address/length are not derived offline, only wValue low 12 bits 0 and the count limit are checked"
	}
	for (t in htag) { inconc("capture ends before the completion of the hub " htag[t] " request"); break }
	if (state == 2) stop("hid SET_REPORT completed but no GET_REPORT followed")
	else if (state == 1 || state == 3) inconc("capture ends before the hid validate_token transaction completes (state " state ")")
	print "INFO hid validate_token transaction x" tokok + 0
	if (hidreq == 1 && tokok + 0 == 0 && rc == 0) inconc("no completed validate_token transaction of the hid device in the capture (wrong HID_DEVNUM or missing HID traffic)")
	if (whole == 1) {
		print "INFO other devnums: known " fcount["known"] + 0 ", unmapped " fcount["unmapped"] + 0 ", enumeration(devnum 0) " fcount["enumeration"] + 0
		if (fenum > 0) inconc("enumeration traffic at devnum 0: a device was (re)enumerated during the capture")
		for (u in unm) inconc("devnum " u " is not in the mapping (--known); its traffic cannot be classified")
	}
	if (hubn == 0) { print "INCONCLUSIVE no control URB of the hub in the capture"; rc = 2 }
	print "INFO hub setup URBs " hubn + 0 ", hid setup URBs " hidn + 0 ", warnings " warn + 0
	exit rc
}' "$FILE"
