#!/bin/bash
# G2 usbmon allow-list checker, version v2.1 (2026-10-27; v2.0 = commit 6e6f9e660, no HID-required rule). Offline analysis only: reads a usbmon text file,
# touches no device, needs no sudo.   bash g2-usbmon-check-v2.sh FILE HUB_DEVNUM HID_DEVNUM BUS
# exit 0 = PASS, 1 = STOP finding, 2 = inconclusive. Differences from the v1 checker embedded in g2-run3-1123.sh:
#   - only control URBs (EP0) of the given bus and devnum are looked at (v1 ignored the bus)
#   - the one HID transaction of the upstream validate_token() is allowed, exactly once, and only as a pair
#     SET_REPORT 21 09 0300 0000 0040 (payload 80 06 80 03 00 00 40 00, zero padded) + GET_REPORT a1 01 0300 0000 0040
#     answered with the UTF-16 string "GLI HID" at offset 2; any other SET_REPORT, GET_REPORT or vendor request stops
#   - other HID requests must be in the small standard list below; v1 ignored all of them
# usbmon text prints at most 32 data bytes per URB, so the 64-byte report is only seen up to byte 31 (NOTE line).
# The validate_token transaction must be present (else INCONCLUSIVE, e.g. a wrong HID_DEVNUM); the optional 5th
# argument --hid-optional drops that requirement and exists only for hub-only synthetic captures in the tests.
set -u

CHECKER_VERSION="g2-usbmon-check v2.1"
ALLOWED_HUB_VENDOR="40_81_0001 c0_82_0502 c0_82_1d02 c0_82_4b01 c0_82_9001 c0_82_9f02"
ALLOWED_HID_OTHER="80_08 80_06 81_06 21_0a"
TOKEN_SETUP="8006800300004000"
TOKEN_REPLY="47004c0049002000480049004400"

[ $# -eq 4 ] || [ $# -eq 5 ] || { echo "usage: $0 FILE HUB_DEVNUM HID_DEVNUM BUS [--hid-optional]" >&2; exit 2; }
HIDREQ=1
if [ $# -eq 5 ]; then
	[ "$5" = "--hid-optional" ] || { echo "INCONCLUSIVE unknown fifth argument: $5" >&2; exit 2; }
	HIDREQ=0
fi
for v in "$2" "$3" "$4"; do
	[[ "$v" =~ ^[0-9]+$ ]] || { echo "INCONCLUSIVE devnum and bus must be decimal numbers: $v" >&2; exit 2; }
done
[ -r "$1" ] || { echo "INCONCLUSIVE capture file is not readable: $1" >&2; exit 2; }

echo "INFO checker $CHECKER_VERSION"
awk -v hub="$2" -v hid="$3" -v bus="$4" -v hidreq="$HIDREQ" -v allowed="$ALLOWED_HUB_VENDOR" -v hidother="$ALLOWED_HID_OTHER" \
	-v tsetup="$TOKEN_SETUP" -v treply="$TOKEN_REPLY" '
function hexv(s,   i, c, v) {
	v = 0; s = tolower(s)
	for (i = 1; i <= length(s); i++) { c = index("0123456789abcdef", substr(s, i, 1)) - 1; if (c < 0) return -1; v = v * 16 + c }
	return v
}
function joindata(from,   i, s) { s = ""; for (i = from; i <= NF; i++) s = s tolower($i); return s }
function stop(m) { print "STOP " m; rc = 1 }
function inconc(m) { print "INCONCLUSIVE " m; if (rc == 0) rc = 2 }
BEGIN {
	n = split(allowed, a, " "); for (i = 1; i <= n; i++) ok[a[i]] = 1
	n = split(hidother, a, " "); for (i = 1; i <= n; i++) hok[a[i]] = 1
	rc = 0; state = 0
}
{
	if (split($4, p, ":") != 4 || p[2] + 0 != bus + 0 || p[4] != "0") next
	if (p[3] + 0 == hub + 0) who = "hub"; else if (p[3] + 0 == hid + 0) who = "hid"; else next
}
$3 == "S" && $5 == "s" {
	bm = hexv($6); req = tolower($6) "_" tolower($7) "_" tolower($8)
	vendor = (int(bm / 32) % 4 == 2); out = (int(bm / 128) == 0)
	if (who == "hub") {
		hubn++
		if (vendor) {
			vend[req]++
			if (!(req in ok)) stop("hub vendor request not in allow-list: " req)
		} else if (tolower($6) == "21" && tolower($7) == "09") {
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
	if (vend["40_81_0001"] != 1) stop("ISP_ENTER (40 81 0001) count is " vend["40_81_0001"] + 0 ", expected 1")
	if (state == 2) stop("hid SET_REPORT completed but no GET_REPORT followed")
	else if (state == 1 || state == 3) inconc("capture ends before the hid validate_token transaction completes (state " state ")")
	print "INFO hid validate_token transaction x" tokok + 0
	if (hidreq == 1 && tokok + 0 == 0 && rc == 0) inconc("no completed validate_token transaction of the hid device in the capture (wrong HID_DEVNUM or missing HID traffic)")
	if (hubn == 0) { print "INCONCLUSIVE no control URB of the hub in the capture"; rc = 2 }
	print "INFO hub setup URBs " hubn + 0 ", hid setup URBs " hidn + 0 ", warnings " warn + 0
	exit rc
}' "$1"
