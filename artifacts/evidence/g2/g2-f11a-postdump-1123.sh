#!/bin/bash
# P34WD-40 F11a post-write check: ONE read-only firmware-dump of hub 17ef:1123 after the consumed F11a downgrade (88.17 -> 88.10), after a
# cold power cycle, compared with the expected flash (start dump with the 88.10 image in bank1 and everything else unchanged).
# Why this script exists: the F11a run stopped at its own write health gate (write evidence PASS, daemon view PASS, daemon reads 88.10). The gate
# failed only because the expected post-write topology changed the 1123 hub (17ef:1123) to bcdDevice 8810 but not its USB3 half
# (17ef:1126, same chip, 2-4.1.2), which also reports 8810 (the C05 run had the same topology effect). This script expects BOTH.
# Reads only: no write command is sent; the hub resets once about 5 s after the dump. NOT AUTHORISED until the owner gives a written
# one-run authorisation; never started by the agent. Run as the normal user inside tmux.
#   bash g2-f11a-postdump-1123.sh /home/gene/p34run/f11a-downgrade1123-<ts> [--preflight-only]
set -u

RUN=${1:-}
PRE=0
[ "${2:-}" = "--preflight-only" ] && PRE=1
DUMPB=/home/gene/p34run/bundle-fix2-20261028
DQUIRKS="$DUMPB/quirks-g2dump1123"
REF=/home/gene/p34run/f04-baseline-20261029-152326.txt
REF_SHA=869959e1327a56bf578c141d612d0e50c70bb27e81f2745c610a479b89ba05be
HUB_PATH=1-4.1.2
HID_PATH=1-4.1.2.4
HUB_BCD=8817
TARGET_BCD=8810
HUB_GUID=902a9f13-d633-5b5a-8b97-38f577769599
PAYLOADS=/home/gene/p34-payloads/dump1123
IMAGE="/home/gene/p34-payloads/Hub/HubFW/GL3523-OTY50__LNV_P34WD-40_L3_FW8810.bin"
IMAGE_SIZE=31744
IMAGE_SHA=cf5f204e7da65ba9045d0ff58f0ebad86feaaeefe3becb85cc6eafebe6599b85
BACKUP="$PAYLOADS/flash-1123-postF10-full-262144.bin"
BACKUP_SHA=8c44d6b1525c027553bb117b962c25d9c315eb2df698130d11d702f1c078afe2
ORIG="$PAYLOADS/flash-1123-full-262144.bin"
ORIG_SHA=e2e48fc73791a41616e6f648ecdb843384319f3820e3b1f70773d69a0cfd127c
POST="$PAYLOADS/flash-1123-postF11a-full-262144.bin"
DUMP_SIZE=262144
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
F11A_MARKER="$STATE/G2-F11A-1123.consumed"
MARKER="$STATE/G2-F11A-POSTDUMP-1123.consumed"
LOCK="$STATE/.g2-f11a-postdump-1123.lock"
REPLUG_MAX_S=100

topo() {
	local d
	for d in /sys/bus/usb/devices/[0-9]*; do
		[ -f "$d/idVendor" ] || continue
		printf '%s %s:%s bcdDevice=%s\n' "$(basename "$d")" "$(cat "$d/idVendor")" \
			"$(cat "$d/idProduct")" "$(cat "$d/bcdDevice" 2>/dev/null)"
	done | LC_ALL=C sort
}
die() { echo "ABORT: $*" >&2; exit 1; }
daemon_isolated() {
	local st en
	st=$(systemctl is-active fwupd 2>&1)
	en=$(systemctl is-enabled fwupd 2>&1)
	case "$st" in inactive | failed) ;; *) return 1 ;; esac
	case "$en" in masked | masked-runtime) ;; *) return 1 ;; esac
	ps -C fwupd -o stat= | grep -qv '^Z' && return 1
	return 0
}
chk() { [ "$(sha256sum "$1" 2>/dev/null | cut -c1-64)" = "$2" ] || die "$3: missing or sha256 differs ($1)"; }

for c in flock systemctl sha256sum awk cmp tmux; do command -v "$c" >/dev/null || die "$c is missing"; done
[ -d "$RUN/write" ] || die "usage: $0 <F11a run dir> [--preflight-only]"

CONSUMED=0
FINISHED=0
MON=
BUS=
if [ "$PRE" = 0 ]; then
	[ -n "${TMUX:-}" ] || die "run this inside tmux; the authorisation is not consumed"
	{ [ -e "$MARKER" ] || [ -L "$MARKER" ]; } && die "the post-dump authorisation is already consumed: $MARKER"
	exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
	flock -n 9 || die "another post-dump run holds the lock $LOCK"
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

# ---- pre-flight: reads only ----
( cd "$DUMPB" && sha256sum -c SHA256SUMS.fix ) >/dev/null 2>&1 || die "dump bundle checksum failed"
( cd "$DQUIRKS" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "$DQUIRKS checksum failed"
grep -q '^Flags = strict-project-check,require-hid-proxy,single-hid-proxy$' "$DQUIRKS/genesys.quirk" || die "1123 dump Flags line differs"
chk "$IMAGE" "$IMAGE_SHA" "88.10 image"
chk "$BACKUP" "$BACKUP_SHA" "start dump"
chk "$ORIG" "$ORIG_SHA" "Dump #1"
chk "$REF" "$REF_SHA" "baseline topology"
[ "$(stat -c %s "$BACKUP")" = "$DUMP_SIZE" ] || die "start dump size"
[ ! -e "$POST" ] || die "$POST already exists"
# the consumed F11a run: write evidence and daemon view PASS, daemon read 88.10, hub bcd 8810, and the ONLY health difference is the 1126 half
V="$RUN/write/verdict.txt"
grep -q '^WRITE EVIDENCE .*: PASS$' "$V" || die "F11a write evidence is not PASS"
grep -q '^DAEMON VIEW .*: PASS$' "$V" || die "F11a daemon view is not PASS"
grep -q '^version in the daemon after the downgrade: 88.10 ' "$V" || die "F11a daemon did not read 88.10"
grep -q "write-phase health=FAIL evidence=PASS daemon-view=PASS" "$F11A_MARKER" || die "F11a marker does not show the expected write-phase result"
[ -s "$RUN/write/topo-ref-after.diff" ] || die "F11a topo diff missing"
[ "$(cat "$RUN/write/topo-ref-after.diff")" = "$(printf '11c11\n< 2-4.1.2 17ef:1126 bcdDevice=8817\n---\n> 2-4.1.2 17ef:1126 bcdDevice=8810')" ] \
	|| die "the F11a topology difference is not exactly the 1126 line"
# expected topology after the downgrade: baseline with 1123 AND its USB3 half 1126 at bcdDevice 8810
OUT=$(mktemp -d /tmp/f11a-postdump-XXXXXX) || die "cannot create a temp dir"
LC_ALL=C sort "$REF" >"$OUT/topo-exp.txt"
sed -e "s/^$HUB_PATH 17ef:1123 bcdDevice=$HUB_BCD\$/$HUB_PATH 17ef:1123 bcdDevice=$TARGET_BCD/" \
	-e "s/^2-4.1.2 17ef:1126 bcdDevice=$HUB_BCD\$/2-4.1.2 17ef:1126 bcdDevice=$TARGET_BCD/" "$OUT/topo-exp.txt" >"$OUT/topo-exp-post.txt"
[ "$(diff "$OUT/topo-exp.txt" "$OUT/topo-exp-post.txt" | grep -c '^[<>]')" = 4 ] || die "cannot derive the expected post-downgrade topology"
topo >"$OUT/topo-now.txt"
diff "$OUT/topo-exp-post.txt" "$OUT/topo-now.txt" >"$OUT/topo-now.diff" || die "topology differs from the expected post-downgrade topology, see $OUT/topo-now.diff"
[ -f "$RUN/expected-post.bin" ] || die "$RUN/expected-post.bin is missing"
cp "$BACKUP" "$OUT/expected-post.bin" && chmod u+w "$OUT/expected-post.bin" && dd if="$IMAGE" of="$OUT/expected-post.bin" conv=notrunc status=none || die "cannot build the expected flash"
cmp -s "$OUT/expected-post.bin" "$RUN/expected-post.bin" || die "expected flash differs from the F11a one"
DH=$(cd "$DUMPB" && LD_LIBRARY_PATH="$DUMPB/lib" ./fwupdtool --help 2>&1)
printf '%s\n' "$DH" | grep -q '^  firmware-dump ' || die "the dump fwupdtool has no firmware-dump command"
daemon_isolated || die "host fwupd daemon is not isolated (inactive + masked, no fwupd process); the hub was not touched"

if [ "$PRE" = 1 ]; then
	echo "preflight OK: dump bundle and quirks, image/start dump/Dump #1/baseline sha256, F11a verdict (write evidence PASS, daemon view PASS, daemon 88.10, only the 1126 line differed), expected topology with 1123 and 1126 at $TARGET_BCD equals the current one, expected flash equals the F11a one, host fwupd isolated, no post file. Nothing was sent to the dock."
	[ -n "${TMUX:-}" ] || echo "note: \$TMUX is empty; the real run requires tmux."
	exit 0
fi

OUT_FINAL=/home/gene/p34run/f11a-postdump1123-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT_FINAL" && cp "$OUT"/*.txt "$OUT"/topo-now.diff "$OUT_FINAL/" && cp "$OUT/expected-post.bin" "$OUT_FINAL/" || die "cannot create $OUT_FINAL"
rm -rf "$OUT"
OUT=$OUT_FINAL
echo "f11a-run=$RUN script=$(sha256sum "$0" | cut -c1-64) dump-tool=$(sha256sum "$DUMPB/fwupdtool" | cut -c1-64)" >"$OUT/run-info.txt"
BUS=$(cat /sys/bus/usb/devices/$HUB_PATH/busnum)

echo "Authorisation: the owner approved ONE read-only firmware-dump of hub 17ef:1123 after a cold power cycle (no write command). The hub resets once about 5 s after the dump."
read -r -p "Dock fully power-cycled (all power and the USB link removed ~10 s) and back? Type COLDCYCLED: " a
[ "$a" = "COLDCYCLED" ] || die "no cold-cycle confirmation; nothing was sent"
sudo -v || die "sudo failed"
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable"
echo "consumed $(date -Is) f11a-run=$RUN out=$OUT" >"$MARKER" || die "cannot create the marker"
CONSUMED=1

# wait until the topology equals the expected one in 3 consecutive reads, at most REPLUG_MAX_S s. Sets WAIT_S, writes $1/topo-after.txt
wait_baseline() {
	local t=8 ok=0
	sleep 8
	while [ $t -lt "$REPLUG_MAX_S" ] && [ $ok -lt 3 ]; do
		topo >"$1/topo-after.txt"
		if diff -q "$OUT/topo-exp-post.txt" "$1/topo-after.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
		sleep 1
		t=$((t + 1))
	done
	WAIT_S=$t
	topo >"$1/topo-after.txt"
	diff "$OUT/topo-exp-post.txt" "$1/topo-after.txt" >"$1/topo-ref-after.diff" 2>&1
}
start_usbmon() { # $1 = timeout s, $2 = output file; control URBs only
	sudo sh -c "exec timeout $1 cat $USBMON/${BUS}u" | awk '$4 ~ /^C[io]:/ { print; fflush() }' >"$2" &
	MON=$!
	sleep 2
	kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null
}
stop_usbmon() {
	sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
	wait "$MON" 2>/dev/null
	MON=
}

D="$OUT/post"
mkdir -p "$D/work" || die "cannot create $D"
ok=0
for _ in $(seq 1 60); do
	topo >"$D/topo-before.txt"
	if diff -q "$OUT/topo-exp-post.txt" "$D/topo-before.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
	[ $ok -ge 3 ] && break
	sleep 2
done
if [ $ok -lt 3 ]; then
	diff "$OUT/topo-exp-post.txt" "$D/topo-before.txt" >"$D/topo-ref-before.diff" 2>&1
	echo "post-dump-skipped: topology after the power cycle $(date -Is)" >>"$MARKER"
	FINISHED=1
	echo "STOP: topology does not equal the expected post-downgrade topology after the power cycle (see $D/topo-ref-before.diff); the dump was NOT run. Report."
	exit 1
fi
daemon_isolated || { echo "STOP: host fwupd is not isolated; the dump was NOT run"; echo "post-dump-skipped: daemon $(date -Is)" >>"$MARKER"; FINISHED=1; exit 1; }

DSTART=$(date +%s)
start_usbmon 300 "$D/usbmon-ctl.txt" || { echo "STOP: usbmon capture is not running; the dump was NOT run"; echo "post-dump-skipped: usbmon $(date -Is)" >>"$MARKER"; FINISHED=1; exit 1; }
echo "post-dump-start $(date -Is)" >>"$MARKER"
sudo env CACHE_DIRECTORY="$D/work/cache" STATE_DIRECTORY="$D/work/state" \
	FWUPD_LOCALSTATEDIR="$D/work/local" FWUPD_DATADIR_QUIRKS="$DQUIRKS" \
	LD_LIBRARY_PATH="$DUMPB/lib" timeout 240 "$DUMPB/fwupdtool" -vv --plugins genesys \
	firmware-dump "$D/flash-1123-post.bin" "$HUB_GUID" </dev/null >"$D/fwupdtool.log" 2>&1
DRC=$?
echo "exit=$DRC" >"$D/exit-code.txt"
echo "post-dump-tool-exited $DRC $(date -Is)" >>"$MARKER"
wait_baseline "$D"
stop_usbmon
sudo chown "$(id -u):$(id -g)" "$D/flash-1123-post.bin" 2>/dev/null
journalctl -k --since "@$DSTART" --no-pager >"$D/kernel-journal.txt" 2>&1
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$D/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$D/hid-set-report-heads.txt"
pcd() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$D/hid-set-report-heads.txt"; }
DSIZE=$(stat -c %s "$D/flash-1123-post.bin" 2>/dev/null || echo 0)
DSHA=$(sha256sum "$D/flash-1123-post.bin" 2>/dev/null | cut -c1-64)
DNONFF=$(tr -d '\377' <"$D/flash-1123-post.bin" 2>/dev/null | wc -c)
DFID=$(grep -cE 'Flash ID: +c8 40 12' "$D/fwupdtool.log")
D4083=$(pcd '^4083')
NDIFF=-1
[ "$DSIZE" = "$DUMP_SIZE" ] && NDIFF=$(cmp -l "$OUT/expected-post.bin" "$D/flash-1123-post.bin" 2>/dev/null | wc -l)
NORIG=-1
[ "$DSIZE" = "$DUMP_SIZE" ] && NORIG=$(cmp -l "$ORIG" "$D/flash-1123-post.bin" 2>/dev/null | wc -l)
DHEALTH=1
[ "$DRC" = 0 ] && [ "$DSIZE" = "$DUMP_SIZE" ] && [ "$DFID" -ge 1 ] && [ "$DNONFF" -gt 0 ] && [ ! -s "$D/topo-ref-after.diff" ] && [ "$D4083" = 0 ] && DHEALTH=0
SAME=1
REST_N=$((DUMP_SIZE - IMAGE_SIZE))
[ "$DSIZE" = "$DUMP_SIZE" ] && cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1123-post.bin" \
	&& cmp -s -i "$IMAGE_SIZE" -n "$REST_N" "$BACKUP" "$D/flash-1123-post.bin" && SAME=0
reg() { # name offset length: differing bytes of that region against the start dump
	cmp -l -i "$2" -n "$3" "$BACKUP" "$D/flash-1123-post.bin" 2>/dev/null | wc -l | sed "s/^/$1: /"
}
{
	echo "post-write dump: exit $DRC (expected 0), size $DSIZE (expected $DUMP_SIZE), sha256 $DSHA"
	echo "non-FF bytes: $DNONFF (expected > 0)   'Flash ID: c8 40 12' lines: $DFID (expected >= 1)"
	echo "replug wait: ${WAIT_S}s; topology vs the expected post-downgrade topology (1123 and 1126 at $TARGET_BCD): $(grep -c '^[<>]' "$D/topo-ref-after.diff") differing lines (expected 0)"
	echo "HID SET_REPORT: ISP_ENTER $(pcd '^40810100'), reset $(pcd '^40810300'), erase/write 4083xxxx $D4083 (expected 0)"
	echo "kernel usb/xhci error lines (informational): $(grep -Eic 'usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)' "$D/kernel-journal.txt")"
	echo "bank1 head equals the 88.10 image: $(cmp -s -n "$IMAGE_SIZE" "$IMAGE" "$D/flash-1123-post.bin" && echo yes || echo NO); everything after it (0x$(printf %x "$IMAGE_SIZE")-0x3ffff) equals the start dump: $(cmp -s -i "$IMAGE_SIZE" -n "$REST_N" "$BACKUP" "$D/flash-1123-post.bin" && echo yes || echo NO)"
	if [ "$DSIZE" = "$DUMP_SIZE" ]; then
		echo "differing bytes vs the start dump, per region (0 expected except bank1): $(reg bank1-0x0-0x7bff 0 "$IMAGE_SIZE") (expected 23338), $(reg gap-0x7c00-0x7fff "$IMAGE_SIZE" $((32768 - IMAGE_SIZE))), $(reg bank2-0x8000-0xffff 32768 32768), $(reg upper-0x10000-0x3ffff 65536 196608)"
	fi
	echo "information: differing bytes vs the expected post-write flash: $NDIFF (0 = exactly as preset)"
	echo "information: differing bytes vs the ORIGINAL Dump #1 ($ORIG_SHA): $NORIG (the known post-C05 state already differs above 0x10000, see F11-C05-UPPER-PAGE-ANALYSIS.md)"
	echo "POST-DUMP HEALTH: $([ "$DHEALTH" = 0 ] && echo PASS || echo FAIL)"
	echo "WRITTEN RANGE (bank1 = 88.10 image, nothing else changed, incl. bank2 and the upper slots): $([ "$SAME" = 0 ] && echo PASS || echo FAIL)"
} >"$D/verdict.txt" 2>&1
cat "$D/verdict.txt"
if [ "$DHEALTH" = 0 ]; then
	cp -n "$D/flash-1123-post.bin" "$POST" && chmod 444 "$POST" \
		&& [ "$(sha256sum "$POST" | cut -c1-64)" = "$DSHA" ] \
		&& echo "copy kept outside the repo: $POST" \
		|| echo "WARNING: copy to $POST failed; the dump stays in $D"
fi
FINAL=FAIL
[ "$DHEALTH" = 0 ] && [ "$SAME" = 0 ] && FINAL=PASS
{
	echo "VERDICT 1123 F11a post-write dump after a cold cycle (written-range criterion; the write phase itself: evidence PASS, daemon view PASS, health gate FAIL only because of the 1126 topology line): $FINAL"
	echo "claim boundary: flash content of 1123 after ONE daemon-level downgrade 88.17 -> 88.10 and a cold cycle. Not claimed: the upgrade back (F11b), LVFS or release signing, which bank the hub boots, interrupted-write recovery, the host's ESRT isolation, 1122 and 1121, the cause of the earlier hub-side change of the upper flash slots. On FAIL: stop, no retry, no F11b, save the output dir."
} | tee "$OUT/verdict-final.txt"
echo "final-verdict $FINAL $(date -Is)" >>"$MARKER"
( cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum >SHA256SUMS )
FINISHED=1
echo "output dir: $OUT"
[ "$FINAL" = PASS ]
