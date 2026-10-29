#!/bin/bash
# P34WD-40 F08-A, OFFLINE error-condition checks. No hardware, no sudo, no host fwupd process.
#
# Everything that loads a fwupd binary runs in the build container, which has no /dev/bus/usb and
# no /dev/hidraw* (checked below), so no hub can be reached from there. The host only reads files.
#
#   A  plugin self-tests (P34 tip): identity/GUID/IC, bank refusal incl. FORCE/ALLOW_OLDER, real images
#   B  engine, private daemon + the fwupd test-plugin fake device (OnlyTrusted=true, F04 conf + 2 lines):
#        B1 unsigned / payload-tampered / metadata-tampered / wrong-key CABs refused, also with all flags
#        B2 the six real P34 CABs are never offered to a device with another GUID
#        B3 positive control (signed CAB installs), older version refused without ALLOW_OLDER, allowed with
#   C  F06 kernel journal: every one of the "11 xHCI lines" classified against topology and reset time
#   D  code order: refusal comes before ISP_ENTER (plugin) and before any install phase (engine)
#
#   bash g2-f08a-offline.sh
set -u

CT=fwupd-p40w-cleanbuild-20261022
BUNDLE=/home/gene/p34run/bundle-f04-20261029
KEYDIR=/home/gene/p34run/f04-signing
F06=/home/gene/p34run/f06-install1121-20261029-161036
WT=/home/gene/proj/fwupd-up-p34
TS=$(date +%Y%m%d-%H%M%S)
OUT=/home/gene/p34run/f08a-$TS
CB=/tmp/f08a
B=/tmp/up-p34d-build
FAKEGUID=b585990a-003e-5270-89d5-3705a17f9a43
REALCABS="p34-L1-1121-86.17.cab p34-L1-1121-86.24.cab p34-L2-1122-87.10.cab p34-L2-1122-87.16.cab p34-L3-1123-88.10.cab p34-L3-1123-88.17.cab"

die() { echo "ABORT: $*" >&2; exit 1; }
for c in docker gcab openssl sha256sum python3 sed git; do command -v "$c" >/dev/null || die "$c is missing"; done
docker exec "$CT" true 2>/dev/null || die "container $CT is not running"
[ -d "$BUNDLE/cabs" ] && [ -f "$KEYDIR/key.pem" ] && [ -d "$F06" ] || die "missing bundle, key or F06 evidence"
mkdir -p "$OUT/engine" || die "cannot create $OUT"

TMPH=$(mktemp -d /tmp/f08a-host-XXXXXX)
cleanup() {
	docker exec "$CT" rm -rf "$CB" >/dev/null 2>&1
	rm -rf "$TMPH"
}
trap cleanup EXIT

# ---------------- preflight: no USB anywhere the tools run ----------------
{
	echo "container: $CT"
	if docker exec "$CT" sh -c '[ ! -e /dev/bus/usb ] && ! ls /dev/hidraw* >/dev/null 2>&1'; then
		echo "PASS container has no /dev/bus/usb and no /dev/hidraw*"
	else
		echo "FAIL container exposes USB or hidraw nodes"
	fi
	for f in plugins/genesys/fu-genesys-usbhub-device.c plugins/genesys/fu-genesys-usbhub-device.h plugins/genesys/fu-self-test.c; do
		a=$(git -C "$WT" show HEAD:$f | sha256sum | cut -c1-64)
		b=$(docker exec "$CT" sha256sum /tmp/up-p40-source/$f | cut -c1-64)
		[ "$a" = "$b" ] && echo "PASS source $f equals P34 tip $(git -C "$WT" rev-parse --short HEAD)" \
			|| echo "FAIL source $f differs from the P34 tip"
	done
	for f in fwupd fwupdmgr fwupdtool; do
		a=$(sha256sum "$BUNDLE/$f" | cut -c1-64)
		b=$(docker exec "$CT" sha256sum $B/src/$f | cut -c1-64)
		[ "$a" = "$b" ] && echo "PASS container $f is the F04-F06 bundle binary ($a)" \
			|| echo "FAIL container $f differs from the bundle"
	done
	for f in $REALCABS; do
		( cd "$BUNDLE" && sha256sum -c SHA256SUMS.f04 --ignore-missing 2>/dev/null | grep -F "cabs/$f" | grep -q ": OK" ) \
			&& echo "PASS real signed CAB $f matches SHA256SUMS.f04" \
			|| echo "FAIL real signed CAB $f checksum"
	done
} >"$OUT/preflight.txt"
grep -q '^FAIL' "$OUT/preflight.txt" && { cat "$OUT/preflight.txt"; die "preflight failed"; }

# ---------------- A: plugin self-tests ----------------
docker exec "$CT" sh -c "cd /tmp/up-p40-build/plugins/genesys && \
	G_TEST_SRCDIR=/tmp/up-p40-source/plugins/genesys G_TEST_BUILDDIR=/tmp/up-p40-build/plugins/genesys \
	FWUPD_GENESYS_P34_IMAGES=/tmp/c03 ./genesys-self-test --tap" >"$OUT/plugin-selftest.tap" 2>&1
echo "self-test exit: $?" >>"$OUT/plugin-selftest.tap"

# ---------------- B: engine, fake device ----------------
mkfake() { # name version
	local d="$TMPH/w-$1"
	mkdir -p "$d"
	printf 'F08A offline fake payload %s\n' "$1" >"$d/firmware.bin"
	cat >"$d/firmware.metainfo.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="firmware">
  <id>org.f08a.fake.$1</id>
  <name>F08-A fake</name>
  <summary>F08-A offline engine test</summary>
  <description>
    <p>F08-A offline test CAB. It targets the fwupd test-plugin fake device only.</p>
  </description>
  <provides>
    <firmware type="flashed">$FAKEGUID</firmware>
  </provides>
  <url type="homepage">https://example.invalid/</url>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>LicenseRef-proprietary</project_license>
  <developer_name>F08A</developer_name>
  <categories>
    <category>X-Device</category>
  </categories>
  <releases>
    <release urgency="medium" version="$2" date="2026-10-29">
      <checksum filename="firmware.bin" target="content"/>
      <description>
        <p>Fake release $2.</p>
      </description>
    </release>
  </releases>
  <requires>
    <id compare="ge" version="2.0.0">org.freedesktop.fwupd</id>
  </requires>
  <custom>
    <value key="LVFS::VersionFormat">triplet</value>
    <value key="LVFS::UpdateProtocol">com.acme.test</value>
  </custom>
</component>
EOF
	( cd "$d" && gcab -c -n "$TMPH/$1.cab" firmware.bin firmware.metainfo.xml >/dev/null ) || die "gcab $1"
}
mkfake unsigned-up 1.2.3
mkfake signed-up 1.2.3
mkfake signed-dn 1.2.1
mkfake wrongkey-up 1.2.3

# wrong signer: a second throw-away key, whose cert is never put into the daemon's pki
openssl req -x509 -newkey rsa:3072 -nodes -keyout "$TMPH/wrong-key.pem" -out "$TMPH/wrong-cert.pem" -days 2 \
	-subj "/O=F08A wrong signer/CN=not trusted" -addext "keyUsage=digitalSignature" \
	-addext "basicConstraints=CA:FALSE" >/dev/null 2>&1 || die "openssl wrong key"

docker exec "$CT" sh -c "rm -rf $CB && mkdir -p $CB/cabs $CB/real $CB/etc/fwupd $CB/etc/pki/fwupd $CB/local" || die "container dir"
for f in signed-up signed-dn wrongkey-up unsigned-up; do
	docker cp "$TMPH/$f.cab" "$CT:$CB/cabs/$f.cab" >/dev/null || die "docker cp $f"
done
docker cp "$KEYDIR/cert.pem" "$CT:$CB/cert.pem" >/dev/null || die "docker cp cert"
docker cp "$KEYDIR/key.pem" "$CT:$CB/key.pem" >/dev/null || die "docker cp key"
docker cp "$TMPH/wrong-cert.pem" "$CT:$CB/wrong-cert.pem" >/dev/null || die "docker cp wrong cert"
docker cp "$TMPH/wrong-key.pem" "$CT:$CB/wrong-key.pem" >/dev/null || die "docker cp wrong key"
docker exec "$CT" sh -c "export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src FWUPD_LOCALSTATEDIR=$CB/local; \
	cd $CB/cabs && $B/src/fwupdtool firmware-sign signed-up.cab ../cert.pem ../key.pem && \
	$B/src/fwupdtool firmware-sign signed-dn.cab ../cert.pem ../key.pem && \
	$B/src/fwupdtool firmware-sign wrongkey-up.cab ../wrong-cert.pem ../wrong-key.pem; \
	rm -f $CB/key.pem $CB/wrong-key.pem" >"$OUT/engine/sign.log" 2>&1 || die "firmware-sign failed (see $OUT/engine/sign.log)"

# tampered copies of the signed CAB: change one thing after signing
docker cp "$CT:$CB/cabs/signed-up.cab" "$TMPH/signed-up.cab" >/dev/null || die "docker cp back"
mkdir -p "$TMPH/x" && ( cd "$TMPH/x" && gcab -x -C . ../signed-up.cab >/dev/null ) || die "gcab -x"
[ -s "$TMPH/x/firmware.jcat" ] || die "signed CAB has no jcat"
mkdir -p "$TMPH/tp" "$TMPH/tm"
cp "$TMPH/x/"* "$TMPH/tp/"; cp "$TMPH/x/"* "$TMPH/tm/"
printf 'X' >>"$TMPH/tp/firmware.bin"
sed -i 's/F08-A offline test CAB/F08-A OFFLINE test CAB/' "$TMPH/tm/firmware.metainfo.xml"
cmp -s "$TMPH/x/firmware.metainfo.xml" "$TMPH/tm/firmware.metainfo.xml" && die "metainfo tamper had no effect"
( cd "$TMPH/tp" && gcab -c -n "$TMPH/tamper-payload.cab" firmware.bin firmware.metainfo.xml firmware.jcat >/dev/null ) || die "gcab tp"
( cd "$TMPH/tm" && gcab -c -n "$TMPH/tamper-meta.cab" firmware.bin firmware.metainfo.xml firmware.jcat >/dev/null ) || die "gcab tm"
for f in tamper-payload tamper-meta; do
	docker cp "$TMPH/$f.cab" "$CT:$CB/cabs/$f.cab" >/dev/null || die "docker cp $f"
done
for f in $REALCABS; do
	docker cp "$BUNDLE/cabs/$f" "$CT:$CB/real/$f" >/dev/null || die "docker cp real $f"
done

# daemon config: the F04 conf (OnlyTrusted=true) + TestDevices (fake device) + the test plugin's write switch
cat "$BUNDLE/fwupd.conf" >"$TMPH/fwupd.conf" || die "conf copy"
printf 'TestDevices=true\n\n[test]\nWriteSupported=true\n' >>"$TMPH/fwupd.conf"
docker cp "$TMPH/fwupd.conf" "$CT:$CB/etc/fwupd/fwupd.conf" >/dev/null || die "docker cp conf"
docker cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$CT:$CB/etc/pki/fwupd/p34-f04-test.pem" >/dev/null || die "docker cp pem"
docker cp "$BUNDLE/quirks-f02" "$CT:$CB/quirks" >/dev/null || die "docker cp quirks"
cp "$TMPH/fwupd.conf" "$OUT/engine/fwupd.conf.used"

docker exec -i -e CB="$CB" -e FAKEGUID="$FAKEGUID" -e REALCABS="$REALCABS" "$CT" bash -s >"$OUT/engine/raw.txt" 2>"$OUT/engine/raw.err" <<'EOS'
B=/tmp/up-p34d-build
export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src
export FWUPD_DBUS_SOCKET=$CB/f.sock FWUPD_SYSCONFDIR=$CB/etc FWUPD_LOCALSTATEDIR=$CB/local \
	FWUPD_POLKIT_NOCHECK=1 FWUPD_DATADIR_QUIRKS=$CB/quirks
cd "$CB" || exit 1
cat >dev.py <<'PY'
import json, sys, os
d = json.load(sys.stdin)
g = os.environ["FAKEGUID"]
fake = [e for e in d.get("Devices", []) if g in e.get("Guid", []) and e.get("Plugin") == "test"]
if sys.argv[1] == "id":
    print(fake[0]["DeviceId"] if fake else "NONE")
elif sys.argv[1] == "ver":
    print(fake[0]["Version"] if fake else "NONE")
else:
    print("DEVS", len(d.get("Devices", [])), "fake", len(fake),
          "genesys", sum(1 for e in d.get("Devices", []) if e.get("Plugin") == "genesys"),
          "vid17ef", sum(1 for e in d.get("Devices", []) if "17EF" in json.dumps(e).upper() and e.get("Plugin") != "test"))
PY
$B/src/fwupd --verbose >daemon.log 2>&1 &
P=$!
ok=0
for _ in $(seq 1 60); do grep -q "ready for requests" daemon.log && { ok=1; break; }; sleep 1; done
[ $ok = 1 ] || { echo "NODAEMON"; kill $P 2>/dev/null; exit 0; }
$B/src/fwupdmgr get-devices --json >devices0.json 2>devices0.err
echo "$(python3 dev.py summary <devices0.json)"
DEV=$(python3 dev.py id <devices0.json)
echo "FAKE_ID $DEV"
echo "FAKE_VER0 $(python3 dev.py ver <devices0.json)"

ver() { $B/src/fwupdmgr get-devices --json 2>/dev/null | python3 dev.py ver; }
# the details (trust flags) of every CAB, to show what the engine sees
for c in cabs/*.cab; do
	n=$(basename $c .cab)
	f=$($B/src/fwupdmgr get-details "$CB/$c" --json 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin)
r=[x for e in d.get("Devices",[]) for x in e.get("Releases",[]) if "Version" in x]
print(r[0]["Version"], ",".join(sorted(r[0].get("Flags",[]) or [])) or "-") if r else print("NONE -")')
	echo "DETAILS $n $f"
done
# one install attempt; records rc, the device version before/after and the install phases in the daemon log
try() { # case-name expect-note args...
	name=$1; shift
	before=$(ver)
	n0=$(wc -l <daemon.log)
	timeout 120 $B/src/fwupdmgr install --assume-yes --no-reboot-check --no-history "$@" >"case-$name.out" 2>&1
	rc=$?
	sleep 1
	n1=$(wc -l <daemon.log)
	sed -n "$((n0+1)),${n1}p" daemon.log >"case-$name.log"
	after=$(ver)
	phases=$(grep -cE 'install phase now (detach|write|attach|reload)|write_firmware\(test\)' "case-$name.log")
	echo "CASE $name rc=$rc before=$before after=$after phases=$phases"
}
ALL="--force --allow-older --allow-reinstall"
# B1: untrusted CABs (device 1.2.2, the CABs are 1.2.3)
try unsigned cabs/unsigned-up.cab
try unsigned-allflags $ALL cabs/unsigned-up.cab
try unsigned-id $ALL cabs/unsigned-up.cab $DEV
try tamper-payload cabs/tamper-payload.cab
try tamper-payload-allflags $ALL cabs/tamper-payload.cab $DEV
try tamper-meta cabs/tamper-meta.cab
try tamper-meta-allflags $ALL cabs/tamper-meta.cab $DEV
try wrongkey cabs/wrongkey-up.cab
try wrongkey-allflags $ALL cabs/wrongkey-up.cab $DEV
# B2: the real P34 CABs (trusted, signed with the test cert) against a device with another GUID
for f in $REALCABS; do
	try real-$f real/$f
	try real-id-$f $ALL real/$f $DEV
done
# B3: positive control, then older version
try control-signed-up cabs/signed-up.cab $DEV
try older-refused cabs/signed-dn.cab $DEV
try older-refused-force --force cabs/signed-dn.cab $DEV
try older-allowed --allow-older cabs/signed-dn.cab $DEV
kill $P 2>/dev/null; wait $P 2>/dev/null
echo "DONE"
EOS
for f in $(docker exec "$CT" sh -c "ls $CB | grep -E '^(case-|daemon.log|devices0)'"); do
	docker cp "$CT:$CB/$f" "$OUT/engine/$f" >/dev/null 2>&1
done

# ---------------- C: the "11 xHCI lines" of F06 ----------------
python3 - "$F06" >"$OUT/xhci-classification.txt" 2>&1 <<'PY'
import re, sys, collections
d = sys.argv[1]
base = {}
for l in open(d + "/topo-before.txt"):
    p = l.split()
    if p and (p[0].startswith("1-4") or p[0].startswith("2-4")):
        base[p[0]] = p[1]
print("INFO baseline nodes under 1-4*/2-4*: %d" % len(base))
cats = [
    ("DISCONNECT", r"usb (\S+): USB disconnect, device number|r8152-cfgselector (\S+): USB disconnect"),
    ("ENUM", r"usb (\S+): (new (high-speed|full-speed|SuperSpeed) USB device number|New USB device (found|strings)|Product:|Manufacturer:|SerialNumber:)"),
    ("HUB", r"hub \S+: (USB hub found|\d+ ports detected)"),
    ("HID", r"hid-generic .*USB HID"),
    ("BENIGN", r"not running at top speed|Int endpoint with wBytesPerInterval|r8152-cfgselector \S+: reset SuperSpeed|r8152 \S+ \S+: (Stop submitting intr|renamed from)"),
]
fails = 0
def rec(ok, m):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + m)
for phase, log in (("write", "write/kernel-journal.txt"), ("post", "post/kernel-journal.txt")):
    lines = [re.sub(r"^(\w+ \d+ [\d:]+) \S+ kernel: ", r"\1 ", l.rstrip("\n")) for l in open(d + "/" + log)]
    # the journal wraps long lines at 80 columns: re-join continuation lines
    joined = []
    for l in lines:
        if re.match(r"^\w{3} \d+ \d\d:\d\d:\d\d ", l):
            joined.append(l)
        elif joined:
            joined[-1] += l
    disc, new, other = {}, {}, []
    counted = 0
    pat = re.compile(r"usb .*(error|reset|disconnect|cannot|fail)|xhci.*(error|halt|died)", re.I)
    for l in joined:
        # the F06 verdict counter, as it was written
        if pat.search(l):
            counted += 1
        m = re.search(r"(\d\d:\d\d:\d\d) usb (\S+): USB disconnect", l) or re.search(r"(\d\d:\d\d:\d\d) r8152-cfgselector (\S+): USB disconnect", l)
        if m:
            disc[m.group(2)] = m.group(1)
            continue
        m = re.search(r"(\d\d:\d\d:\d\d) usb (\S+): New USB device found, idVendor=(\w+), idProduct=(\w+)", l)
        if m:
            new[m.group(2)] = (m.group(1), "%s:%s" % (m.group(3), m.group(4)))
            continue
        if not any(re.search(p, l) for _, p in cats):
            other.append(l)
    rec(counted == 11, "%s: the F06 counter pattern matches %d lines (F06 verdict said 11)" % (phase, counted))
    rec(set(disc) == set(base), "%s: disconnect set == baseline dock tree (%d nodes): %s" % (phase, len(disc), "equal" if set(disc) == set(base) else "DIFF " + str(set(disc) ^ set(base))))
    rec(len(set(disc.values())) == 1, "%s: all disconnects within one second (%s) = one reset event" % (phase, sorted(set(disc.values()))))
    rec(set(new) == set(base), "%s: re-enumerated node set == baseline (%d nodes)" % (phase, len(new)))
    rec(all(new[k][1].replace(":", ":") == base[k] for k in new if k in base), "%s: every node re-enumerated with its baseline VID:PID" % phase)
    bad = [l for l in joined if re.search(r"error -\d+|unable to enumerate|device descriptor read|Cannot enable|disabled by hub|xhci_hcd.*(died|halt|error|fail)|HC died|Timeout while waiting", l, re.I)]
    rec(not bad, "%s: no enumeration/xHCI failure lines (error -71, descriptor read, unable to enumerate, HC died ...)" % phase)
    rec(not other, "%s: every kernel line is classified (disconnect, enumeration, hub, HID bind, benign)" % phase)
    for l in other:
        print("  UNCLASSIFIED " + l)
    tmax = max(disc.values())
    late = [k for k, v in new.items() if v[0] < tmax]
    rec(not late, "%s: re-enumeration starts at or after the disconnect second" % phase)
    # reset event time: the daemon/tool log (UTC) shows the reset/replug in the same local second
    logf = d + ("/write/daemon.log" if phase == "write" else "/post/fwupdtool.log")
    secs = set()
    for l in open(logf, errors="replace"):
        m = re.match(r"(\d\d):(\d\d:\d\d)\.\d+ .*(removed /sys/devices/pci\S+/usb\d/1-4/|waiting \d+ms for replug)", l)
        if m:
            secs.add("%02d:%s" % ((int(m.group(1)) + 8) % 24, m.group(2)))
    rec(tmax in secs, "%s: disconnect second %s coincides with the daemon/tool log's reset/replug records (local time = UTC+8)" % (phase, tmax))
hs = {p: open(d + "/%s/hid-set-report-heads.txt" % p).read() for p in ("write", "post")}
print("INFO hid-set-report heads present for both phases: %s" % all(hs.values()))
print("RESULT", "FAIL" if fails else "PASS", "(%d failures)" % fails)
PY

# ---------------- D: code order ----------------
python3 - "$WT" >"$OUT/code-order.txt" 2>&1 <<'PY'
import re, subprocess, sys
wt = sys.argv[1]
def show(p):
    return subprocess.check_output(["git", "-C", wt, "show", "HEAD:" + p], text=True).splitlines()
fails = 0
def rec(ok, m):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + m)
src = show("plugins/genesys/fu-genesys-usbhub-device.c")
start = next(i for i, l in enumerate(src) if l.startswith("fu_genesys_usbhub_device_write_firmware("))
body = src[start:start + 200]
def first(pat):
    return next((start + i + 1 for i, l in enumerate(body) if not l.strip().startswith(("/*", "*", "//")) and re.search(pat, l)), None)
a, b, c, e = first(r"ensure_hid_proxy\("), first(r"check_update_bank\("), first(r"enter_isp_mode\("), first(r"_update_firmware\(")
print("INFO write_firmware: ensure_hid_proxy L%s, check_update_bank L%s, enter_isp_mode L%s, first erase/write L%s" % (a, b, c, e))
rec(bool(a and b and c and e and a < b < c < e), "plugin write_firmware order: ensure_hid_proxy < check_update_bank < enter_isp_mode < first erase/write call (non-comment lines)")
rec(bool(a and c) and not any(re.search(r"\bflags\b", l) for l in src[start + 6:c - 1] if not l.strip().startswith(("/*", "*", "//"))), "write_firmware: no use of the install-flags parameter before ISP_ENTER (refusal cannot be bypassed by FORCE/ALLOW_OLDER)")
eng = show("src/fu-engine-installer.c")
idx = {k: next((i + 1 for i, l in enumerate(eng) if re.search(p, l)), None) for k, p in
       (("version", r"fu_release_check_version\("), ("requirements", r"fu_engine_requirements_check\("), ("trust", r"fu_engine_check_trust\("))}
print("INFO fu-engine-installer.c: version L%(version)s requirements L%(requirements)s trust L%(trust)s" % idx)
rec(all(idx.values()), "engine installer checks version, requirements and trust while building the release list")
e2 = show("src/fu-engine.c")
t = next(i + 1 for i, l in enumerate(e2) if l.startswith("fu_engine_check_trust("))
body2 = "\n".join(e2[t:t + 25])
rec("OnlyTrusted" in body2 and "TRUSTED_PAYLOAD" in body2 and "TRUSTED_METADATA" in body2 and "flags" not in body2.lower().replace("release_has_flag", ""),
    "fu_engine_check_trust (src/fu-engine.c L%d) needs trusted payload AND metadata and takes no install flags" % t)
print("RESULT", "FAIL" if fails else "PASS", "(%d failures)" % fails)
PY

# ---------------- verdict ----------------
python3 - "$OUT" >"$OUT/verdict.txt" 2>&1 <<'PY'
import re, sys
out = sys.argv[1]
fails = 0
def rec(ok, m):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + m)
rd = lambda p: open(out + "/" + p, errors="replace").read()

pre = rd("preflight.txt")
rec("FAIL" not in pre, "preflight: no USB/hidraw in the container, sources = P34 tip, binaries = bundle, real CAB checksums")

tap = rd("plugin-selftest.tap")
ok = dict((m.group(2), m.group(1) == "ok") for m in re.finditer(r"^(ok|not ok) \d+ (/fwupd/genesys/\S+)", tap, re.M))
n_ok = sum(ok.values())
rec(len(ok) == 33 and n_ok == 33 and "self-test exit: 0" in tap, "A: genesys self-test on the P34 tip: %d/%d ok, exit 0 (with the real images)" % (n_ok, len(ok)))
def need(label, names):
    miss = [n for n in names if not ok.get("/fwupd/genesys/" + n)]
    rec(not miss, "%s -> %s%s" % (label, ", ".join(names), "  MISSING/FAILED: " + ",".join(miss) if miss else ""))
need("item 2 identity (GUID/PROJECT/IC)", ["project-compatibility/matrix", "project-compatibility/ic-mismatch", "project-compatibility/missing-data",
     "identity/cross-model", "identity/unknown-identity", "identity/check-firmware-not-relaxed", "p34/real-images"])
need("item 3 1122/1123 older image not blocked by the plugin", ["p34/update-bank", "p34/real-images"])
need("item 4 1121 bank rule incl. FORCE/ALLOW_OLDER and banks not read", ["p34/bank-runs-target", "p34/update-bank", "p34/update-bank-flags"])
need("item 5 refusal before ISP_ENTER", ["p34/update-bank-flags", "hid-proxy/missing"])

raw = rd("engine/raw.txt")
rec("NODAEMON" not in raw and "DONE" in raw, "B: private daemon started and all cases ran in the container")
m = re.search(r"DEVS (\d+) fake (\d+) genesys (\d+) vid17ef (\d+)", raw)
rec(bool(m) and m.group(2) == "1" and m.group(3) == "0" and m.group(4) == "0", "B: the daemon sees the fake device only: no genesys device, no 17EF device (%s)" % (m.group(0) if m else "no line"))
conf = rd("engine/fwupd.conf.used")
rec("TestDevices=true" in conf and "OnlyTrusted=true" in conf, "B: conf = F04 conf (OnlyTrusted=true) + TestDevices + [test] WriteSupported")
det = {l.split()[1]: set(l.split()[3].split(",")) for l in raw.splitlines() if l.startswith("DETAILS ")}
both = {"trusted-payload", "trusted-metadata"}
rec(both <= det.get("signed-up", set()) and both <= det.get("signed-dn", set()), "B1: signed CABs carry trusted-payload + trusted-metadata (positive control)")
rec(not (det.get("unsigned-up", {"x"}) & both) and not (det.get("wrongkey-up", {"x"}) & both), "B1: unsigned and wrong-key CABs carry no trust flag")
rec(not both <= det.get("tamper-payload", both), "B1: payload-tampered CAB lost a trust flag (flags %s)" % sorted(det.get("tamper-payload", [])))
rec(not both <= det.get("tamper-meta", both), "B1: metadata-tampered CAB lost a trust flag (flags %s)" % sorted(det.get("tamper-meta", [])))
cases = {}
for l in raw.splitlines():
    m = re.match(r"CASE (\S+) rc=(\d+) before=(\S+) after=(\S+) phases=(\d+)", l)
    if m:
        cases[m.group(1)] = (int(m.group(2)), m.group(3), m.group(4), int(m.group(5)))
def msg(n):
    return " ".join(rd("engine/case-%s.out" % n).split("\n")[-3:]).strip()
untrusted = [n for n in cases if re.match(r"(unsigned|tamper-payload|tamper-meta|wrongkey)", n)]
rec(len(untrusted) == 9, "B1: 9 untrusted cases ran (unsigned, payload-tampered, metadata-tampered, wrong key; with and without all flags), got %d" % len(untrusted))
for n in untrusted:
    rc, b, a, ph = cases[n]
    o = rd("engine/case-%s.out" % n)
    good = rc != 0 and b == a == "1.2.2" and ph == 0 and "signature missing or not trusted" in o and "Unknown option" not in o
    rec(good, "B1 %-26s rc=%d version %s->%s install phases %d, 'signature missing or not trusted'" % (n, rc, b, a, ph))
real = [n for n in cases if n.startswith("real-")]
rec(len(real) == 12, "B2: 12 real-CAB cases ran (6 CABs, with and without device id and all flags), got %d" % len(real))
for n in real:
    rc, b, a, ph = cases[n]
    rec(rc != 0 and b == a and ph == 0 and "Unknown option" not in rd("engine/case-%s.out" % n), "B2 %-34s rc=%d version %s->%s phases %d: %s" % (n, rc, b, a, ph, msg(n)[-60:]))
rc, b, a, ph = cases.get("control-signed-up", (9, "", "", 0))
rec(rc == 0 and b == "1.2.2" and a == "1.2.3" and ph >= 3, "B3 control: a signed CAB installs through the same daemon (version %s->%s, install phases %d), so the zero phases above are a real signal" % (b, a, ph))
for n in ("older-refused", "older-refused-force"):
    rc, b, a, ph = cases.get(n, (0, "", "x", 1))
    rec(rc != 0 and b == a and ph == 0 and "older than installed" in rd("engine/case-%s.out" % n), "B3 %-20s older CAB refused without ALLOW_OLDER, also with --force: %s" % (n, msg(n)[-45:]))
rc, b, a, ph = cases.get("older-allowed", (9, "", "", 0))
rec(rc == 0 and b != a and ph >= 3, "B3 older-allowed: --allow-older lets the older CAB through (version %s->%s, phases %d)" % (b, a, ph))

rec("RESULT PASS" in rd("xhci-classification.txt"), "C: all 11+11 F06 kernel lines classified against topology, reset time and re-enumeration (xhci-classification.txt)")
rec("RESULT PASS" in rd("code-order.txt"), "D: code order, plugin bank refusal before ISP_ENTER; engine trust/version/requirements while building the release list (code-order.txt)")
print("RESULT", "FAIL" if fails else "PASS", "(%d failures)" % fails)
PY
cat "$OUT/verdict.txt"
echo "out: $OUT"
