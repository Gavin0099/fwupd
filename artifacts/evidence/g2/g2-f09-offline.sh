#!/bin/bash
# P34WD-40 F09, OFFLINE: local test remote, signed metadata, CAB -> GUID mapping. No hardware, no sudo,
# no host fwupd process, nothing is sent to any hub.
#
# Everything that loads a fwupd binary runs in the build container, which has no /dev/bus/usb and no
# /dev/hidraw* (checked below). The "remote" is a python http.server on 127.0.0.1 INSIDE the container.
#
#   A  metadata: one <component> per hub (L1/L2/L3, two releases each = the six real CABs) + one fake
#      component for the fwupd test-plugin device; location, container sha1/sha256 and sizes computed from
#      the real CAB files. Built from the CAB metainfo, so the GUID comes from the CAB, not from a table.
#   B  signing: `fwupdtool jcat-sign` (PKCS7) with the throw-away F04 test certificate. Refused:
#      wrong-key signature, tampered metadata (L2 GUID retargeted to the L3 GUID), checksum-only jcat.
#   C  private daemon, OnlyTrusted=true, remote p34-test (Keyring=jcat, cert only in pki/fwupd-metadata
#      for the metadata and pki/fwupd for the payload): good refresh, releases of the fake device,
#      update through the remote (download over http), tampered download refused, CAB signed with a
#      wrong key refused, metadata rollback to an older signature.
#   D  mapping check on the XML the daemon itself compiled: each real GUID -> exactly one component, with
#      exactly its own two releases and CAB files, no GUID shared, the fake device sees no P34 release.
#
# NOT covered: LVFS release signing (this is a TEST certificate), the real hubs' GUID matching at engine
# level (needs the hubs: see g2-f09-host-mapping.sh, run by the owner).
#
#   bash g2-f09-offline.sh
set -u

CT=fwupd-p40w-cleanbuild-20261022
BUNDLE=/home/gene/p34run/bundle-f04-20261029
KEYDIR=/home/gene/p34run/f04-signing
TS=$(date +%Y%m%d-%H%M%S)
OUT=/home/gene/p34run/f09-$TS
CB=/tmp/f09
B=/tmp/up-p34d-build
XB=$B/subprojects/libxmlb/src/xb-tool
FAKEGUID=b585990a-003e-5270-89d5-3705a17f9a43
PORT=18091
REALCABS="p34-L1-1121-86.17.cab p34-L1-1121-86.24.cab p34-L2-1122-87.10.cab p34-L2-1122-87.16.cab p34-L3-1123-88.10.cab p34-L3-1123-88.17.cab"

die() { echo "ABORT: $*" >&2; exit 1; }
for c in docker gcab openssl sha256sum python3 gzip; do command -v "$c" >/dev/null || die "$c is missing"; done
docker exec "$CT" true 2>/dev/null || die "container $CT is not running"
[ -d "$BUNDLE/cabs" ] && [ -f "$KEYDIR/key.pem" ] || die "missing bundle or key"
mkdir -p "$OUT" || die "cannot create $OUT"

TMPH=$(mktemp -d /tmp/f09-host-XXXXXX)
cleanup() {
	docker exec "$CT" rm -rf "$CB" >/dev/null 2>&1
	rm -rf "$TMPH"
}
trap cleanup EXIT

# ---------------- preflight ----------------
{
	echo "container: $CT"
	if docker exec "$CT" sh -c '[ ! -e /dev/bus/usb ] && ! ls /dev/hidraw* >/dev/null 2>&1'; then
		echo "PASS container has no /dev/bus/usb and no /dev/hidraw*"
	else
		echo "FAIL container exposes USB or hidraw nodes"
	fi
	for f in fwupd fwupdmgr fwupdtool; do
		a=$(sha256sum "$BUNDLE/$f" | cut -c1-64)
		b=$(docker exec "$CT" sha256sum $B/src/$f | cut -c1-64)
		[ "$a" = "$b" ] && echo "PASS container $f is the F04-F06 bundle binary ($a)" || echo "FAIL container $f differs from the bundle"
	done
	for f in $REALCABS; do
		( cd "$BUNDLE" && sha256sum -c SHA256SUMS.f04 --ignore-missing 2>/dev/null | grep -F "cabs/$f" | grep -q ": OK" ) \
			&& echo "PASS real signed CAB $f matches SHA256SUMS.f04" || echo "FAIL real signed CAB $f checksum"
	done
	docker exec "$CT" test -x "$XB" && echo "PASS xb-tool present" || echo "FAIL xb-tool missing"
} >"$OUT/preflight.txt"
grep -q '^FAIL' "$OUT/preflight.txt" && { cat "$OUT/preflight.txt"; die "preflight failed"; }

# ---------------- fake CABs (test-plugin device) ----------------
mkfake() { # name version   (signed later)
	local d="$TMPH/w-$1"
	mkdir -p "$d"
	printf 'F09 offline fake payload %s\n' "$1" >"$d/firmware.bin"
	cat >"$d/firmware.metainfo.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="firmware">
  <id>org.f09.fake</id>
  <name>F09 fake</name>
  <summary>F09 offline remote test</summary>
  <description>
    <p>F09 offline test CAB. It targets the fwupd test-plugin fake device only.</p>
  </description>
  <provides>
    <firmware type="flashed">$FAKEGUID</firmware>
  </provides>
  <url type="homepage">https://example.invalid/</url>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>LicenseRef-proprietary</project_license>
  <developer_name>F09</developer_name>
  <categories>
    <category>X-Device</category>
  </categories>
  <releases>
    <release urgency="medium" version="$2" date="2026-10-30">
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
	mkdir -p "$TMPH/g"
	( cd "$d" && gcab -c -n "$TMPH/g/f09-fake-$2.cab" firmware.bin firmware.metainfo.xml >/dev/null ) || die "gcab $1"
}
mkfake a 1.2.1
mkfake b 1.2.3
mkfake c 1.2.4
mkfake d 1.2.5

openssl req -x509 -newkey rsa:3072 -nodes -keyout "$TMPH/wrong-key.pem" -out "$TMPH/wrong-cert.pem" -days 2 \
	-subj "/O=F09 wrong signer/CN=not trusted" -addext "keyUsage=digitalSignature" \
	-addext "basicConstraints=CA:FALSE" >/dev/null 2>&1 || die "openssl wrong key"

docker exec "$CT" sh -c "rm -rf $CB && mkdir -p $CB/g $CB/www $CB/meta $CB/etc/fwupd/remotes.d $CB/etc/pki/fwupd $CB/etc/pki/fwupd-metadata $CB/local" || die "container dir"
for f in f09-fake-1.2.1 f09-fake-1.2.3 f09-fake-1.2.4 f09-fake-1.2.5; do
	docker cp "$TMPH/g/$f.cab" "$CT:$CB/g/$f.cab" >/dev/null || die "docker cp $f"
done
docker cp "$KEYDIR/cert.pem" "$CT:$CB/cert.pem" >/dev/null || die "docker cp cert"
docker cp "$KEYDIR/key.pem" "$CT:$CB/key.pem" >/dev/null || die "docker cp key"
docker cp "$TMPH/wrong-cert.pem" "$CT:$CB/wrong-cert.pem" >/dev/null || die "docker cp wrong cert"
docker cp "$TMPH/wrong-key.pem" "$CT:$CB/wrong-key.pem" >/dev/null || die "docker cp wrong key"
# 1.2.1 / 1.2.3 / 1.2.4 are signed with the test cert; 1.2.5 with the wrong key
docker exec "$CT" sh -c "export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src FWUPD_LOCALSTATEDIR=$CB/local; \
	cd $CB/g && for v in 1.2.1 1.2.3 1.2.4; do $B/src/fwupdtool firmware-sign f09-fake-\$v.cab ../cert.pem ../key.pem || exit 1; done && \
	$B/src/fwupdtool firmware-sign f09-fake-1.2.5.cab ../wrong-cert.pem ../wrong-key.pem" >"$OUT/sign-cabs.log" 2>&1 \
	|| die "firmware-sign failed (see $OUT/sign-cabs.log)"
for f in f09-fake-1.2.1 f09-fake-1.2.3 f09-fake-1.2.4 f09-fake-1.2.5; do
	docker cp "$CT:$CB/g/$f.cab" "$TMPH/g/$f.cab" >/dev/null || die "docker cp back $f"
done
for f in $REALCABS; do cp "$BUNDLE/cabs/$f" "$TMPH/g/$f" || die "copy $f"; done

# ---------------- A: metadata, built from the CAB metainfo ----------------
cat >"$OUT/build-metadata.py" <<'PY'
import gzip, hashlib, os, subprocess, sys, tempfile
import xml.etree.ElementTree as ET

gdir, outdir, base = sys.argv[1:4]
real = sorted(f for f in os.listdir(gdir) if f.startswith("p34-"))
fake = ["f09-fake-1.2.1.cab", "f09-fake-1.2.3.cab", "f09-fake-1.2.4.cab", "f09-fake-1.2.5.cab"]
variants = {"m1": real + fake[:2], "m2": real + fake[:3], "m3": real + fake, "hw": real}


def decorate(cab):
    d = tempfile.mkdtemp()
    subprocess.check_call(["gcab", "-x", "-C", d, os.path.join(gdir, cab)], stdout=subprocess.DEVNULL)
    root = ET.parse(d + "/firmware.metainfo.xml").getroot()
    rel = root.find("releases/release")
    data = open(os.path.join(gdir, cab), "rb").read()
    fw = open(d + "/firmware.bin", "rb").read()
    desc = rel.find("description")
    new = ET.Element("release", dict(rel.attrib))
    ET.SubElement(new, "location").text = base + "/" + cab
    for t in ("sha1", "sha256"):
        c = ET.SubElement(new, "checksum", {"type": t, "filename": cab, "target": "container"})
        c.text = hashlib.new(t, data).hexdigest()
    c = ET.SubElement(new, "checksum", {"type": "sha256", "filename": "firmware.bin", "target": "content"})
    c.text = hashlib.sha256(fw).hexdigest()
    ET.SubElement(new, "size", {"type": "installed"}).text = str(len(fw))
    ET.SubElement(new, "size", {"type": "download"}).text = str(len(data))
    if desc is not None:
        new.append(desc)
    return root, new


for name, cabs in variants.items():
    comps = {}
    for cab in cabs:
        root, rel = decorate(cab)
        cid = root.findtext("id")
        if cid not in comps:
            for r in root.findall("releases/release"):
                root.find("releases").remove(r)
            comps[cid] = root
        comps[cid].find("releases").append(rel)
    top = ET.Element("components", {"origin": "p34-f09-test", "version": "0.9"})
    for cid in sorted(comps):
        top.append(comps[cid])
    ET.indent(top)
    xml = ET.tostring(top, encoding="utf-8", xml_declaration=True)
    with open(os.path.join(outdir, name + ".xml.gz"), "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
            gz.write(xml)
    open(os.path.join(outdir, name + ".xml"), "wb").write(xml)

# tampered copy of m1: the L2 GUID is retargeted to the L3 GUID, nothing else changes
g2 = b"7ea0761a-9e0c-5879-b808-e8d9b8beafae"
g3 = b"9a0bece0-69e7-5489-a218-6645fb94f72d"
x = open(os.path.join(outdir, "m1.xml"), "rb").read()
assert x.count(g2) == 1 and x.count(g3) == 1
t = x.replace(g2, g3)
with open(os.path.join(outdir, "m1-tamper.xml.gz"), "wb") as raw:
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
        gz.write(t)
PY
mkdir -p "$TMPH/meta"
python3 "$OUT/build-metadata.py" "$TMPH/g" "$TMPH/meta" "http://127.0.0.1:$PORT" >"$OUT/build-metadata.log" 2>&1 || { cat "$OUT/build-metadata.log"; die "metadata build failed"; }
docker exec "$CT" sh -c "mkdir -p $CB/meta" || die "container meta"
for f in m1.xml.gz m2.xml.gz m3.xml.gz m1-tamper.xml.gz hw.xml.gz; do
	docker cp "$TMPH/meta/$f" "$CT:$CB/meta/$f" >/dev/null || die "docker cp $f"
done
mkdir -p "$OUT/metadata" && cp "$TMPH/meta/"*.xml "$OUT/metadata/"

# served files: all genuine CABs, except that 1.2.4 is served with one byte appended (tampered in transit)
for f in "$TMPH/g/"*.cab; do docker cp "$f" "$CT:$CB/www/$(basename "$f")" >/dev/null || die "docker cp www $f"; done
docker exec "$CT" sh -c "printf X >> $CB/www/f09-fake-1.2.4.cab" || die "tamper served 1.2.4"

# ---------------- B: signing in the container ----------------
docker exec "$CT" sh -c "export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src FWUPD_LOCALSTATEDIR=$CB/local; \
	cd $CB/meta && \
	T=$B/src/fwupdtool && \
	sumsig() { \$T jcat-self-sign \$1.jcat \$2 sha256 && \$T jcat-sign \$1.jcat \$2 \$3 \$4 pkcs7; } && \
	sumsig m1.good m1.xml.gz ../cert.pem ../key.pem && \
	sumsig m1.wrong m1.xml.gz ../wrong-cert.pem ../wrong-key.pem && \
	\$T jcat-self-sign m1.sum.jcat m1.xml.gz sha256 && \
	\$T jcat-sign m1.sigonly.jcat m1.xml.gz ../cert.pem ../key.pem pkcs7 && \
	sleep 2 && sumsig m2.good m2.xml.gz ../cert.pem ../key.pem && \
	sleep 2 && sumsig m3.good m3.xml.gz ../cert.pem ../key.pem && \
	sleep 2 && sumsig hw.good hw.xml.gz ../cert.pem ../key.pem; \
	rc=\$?; rm -f $CB/key.pem $CB/wrong-key.pem; exit \$rc" >"$OUT/sign-metadata.log" 2>&1 || die "jcat-sign failed (see $OUT/sign-metadata.log)"
docker exec "$CT" sh -c "export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src FWUPD_LOCALSTATEDIR=$CB/local; \
	cd $CB/meta && for j in m1.good m1.wrong m1.sum m1.sigonly m2.good m3.good hw.good; do echo \"== \$j\"; $B/src/fwupdtool jcat-info \$j.jcat 2>&1 | grep -v '^ *[A-Za-z0-9+/=]\{40,\}\$'; done" >"$OUT/jcat-info.txt" 2>&1

# ---------------- C: private daemon, local remote ----------------
cat "$BUNDLE/fwupd.conf" >"$TMPH/fwupd.conf" || die "conf copy"
printf 'TestDevices=true\n\n[test]\nWriteSupported=true\n' >>"$TMPH/fwupd.conf"
cat >"$TMPH/p34-test.conf" <<EOF
[fwupd Remote]
Enabled=true
Title=P34 F09 local test remote
Keyring=jcat
MetadataURI=http://127.0.0.1:$PORT/m1.xml.gz
FirmwareBaseURI=http://127.0.0.1:$PORT
ApprovalRequired=false
EOF
docker cp "$TMPH/fwupd.conf" "$CT:$CB/etc/fwupd/fwupd.conf" >/dev/null || die "docker cp conf"
docker cp "$TMPH/p34-test.conf" "$CT:$CB/etc/fwupd/remotes.d/p34-test.conf" >/dev/null || die "docker cp remote conf"
docker cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$CT:$CB/etc/pki/fwupd/p34-f04-test.pem" >/dev/null || die "docker cp pem"
docker cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$CT:$CB/etc/pki/fwupd-metadata/p34-f04-test.pem" >/dev/null || die "docker cp pem md"
docker cp "$BUNDLE/quirks-f02" "$CT:$CB/quirks" >/dev/null || die "docker cp quirks"
mkdir -p "$OUT/engine"
cp "$TMPH/fwupd.conf" "$OUT/engine/fwupd.conf.used"
cp "$TMPH/p34-test.conf" "$OUT/engine/p34-test.conf.used"

docker exec -i -e CB="$CB" -e FAKEGUID="$FAKEGUID" -e PORT="$PORT" -e XB="$XB" "$CT" bash -s >"$OUT/engine/raw.txt" 2>"$OUT/engine/raw.err" <<'EOS'
B=/tmp/up-p34d-build
export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src
export FWUPD_DBUS_SOCKET=$CB/f.sock FWUPD_SYSCONFDIR=$CB/etc FWUPD_LOCALSTATEDIR=$CB/local \
	FWUPD_POLKIT_NOCHECK=1 FWUPD_DATADIR_QUIRKS=$CB/quirks
cd "$CB" || exit 1
cat >dev.py <<'PY'
import json, os, sys
d = json.load(sys.stdin)
g = os.environ["FAKEGUID"]
if sys.argv[1] in ("id", "ver"):
    fake = [e for e in d.get("Devices", []) if g in e.get("Guid", []) and e.get("Plugin") == "test"]
    print((fake[0]["DeviceId"] if sys.argv[1] == "id" else fake[0]["Version"]) if fake else "NONE")
else:  # rel: the versions of every release in a get-releases / get-upgrades reply
    out = []
    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                if k == "Releases" and isinstance(v, list):
                    for r in v:
                        if isinstance(r, dict) and "Version" in r:
                            out.append(r["Version"] + "[" + ",".join(sorted(r.get("Flags", []) or [])) + "]")
                else:
                    walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(d)
    print(" ".join(sorted(out)) if out else "NONE")
PY
python3 -m http.server $PORT --bind 127.0.0.1 --directory $CB/www >www.log 2>&1 &
W=$!
touch start.marker
$B/src/fwupd --verbose >daemon.log 2>&1 &
P=$!
ok=0
for _ in $(seq 1 60); do grep -q "ready for requests" daemon.log && { ok=1; break; }; sleep 1; done
[ $ok = 1 ] || { echo "NODAEMON"; kill $P $W 2>/dev/null; exit 0; }
$B/src/fwupdmgr get-devices --json >devices0.json 2>devices0.err
DEV=$(python3 dev.py id <devices0.json)
echo "FAKE_ID $DEV"
ver() { $B/src/fwupdmgr get-devices --json 2>/dev/null | python3 dev.py ver; }
echo "FAKE_VER0 $(ver)"
$B/src/fwupdmgr get-remotes --json >remotes.json 2>remotes.err
echo "REMOTES_RC $?"
cache() { find "$CB/local" -path '*p34-test*' -type f 2>/dev/null | sort | tr '\n' ' '; }
echo "CACHE0 $(cache)"

# refresh FILE SIG: expect rc/ cache effect noted
refresh() { # name file sig
	n0=$(wc -l <daemon.log)
	timeout 90 $B/src/fwupdmgr refresh --force "meta/$2" "meta/$3" p34-test >"case-$1.out" 2>&1
	rc=$?
	n1=$(wc -l <daemon.log)
	sed -n "$((n0+1)),${n1}p" daemon.log >"case-$1.log"
	echo "REFRESH $1 rc=$rc rel=$(rels | tr ' ' '_')"
}
rels() { timeout 60 $B/src/fwupdmgr get-releases $DEV --json 2>/dev/null | python3 dev.py rel; }
upgs() { timeout 60 $B/src/fwupdmgr get-upgrades $DEV --json 2>/dev/null | python3 dev.py rel; }
update() { # name
	before=$(ver)
	n0=$(wc -l <daemon.log)
	timeout 120 $B/src/fwupdmgr update --assume-yes --no-reboot-check --no-history --no-metadata-check --no-remote-check $DEV >"case-$1.out" 2>&1
	rc=$?
	sleep 1
	n1=$(wc -l <daemon.log)
	sed -n "$((n0+1)),${n1}p" daemon.log >"case-$1.log"
	after=$(ver)
	phases=$(grep -cE 'install phase now (detach|write|attach|reload)|write_firmware\(test\)' "case-$1.log")
	echo "UPDATE $1 rc=$rc before=$before after=$after phases=$phases"
}

# B: refused metadata (nothing is installed yet)
refresh wrongkey m1.xml.gz m1.wrong.jcat
echo "CACHE_AFTER_WRONGKEY $(cache)"
refresh tamper m1-tamper.xml.gz m1.good.jcat
refresh checksum-only m1.xml.gz m1.sum.jcat
refresh signature-only m1.xml.gz m1.sigonly.jcat
refresh sig-is-metadata m1.xml.gz m1.xml.gz
echo "CACHE_AFTER_REFUSED $(cache)"
# C: the good one
refresh good-m1 m1.xml.gz m1.good.jcat
echo "CACHE_AFTER_GOOD $(cache)"
echo "RELS_M1 $(rels)"
$B/src/fwupdmgr get-releases $DEV --json >releases-m1.json 2>/dev/null
echo "UPGS_M1 $(upgs)"
update via-remote-m1
echo "RELS_M1_AFTER $(rels)"
echo "UPGS_M1_AFTER $(upgs)"
update noop-m1
# tampered download: metadata m2 offers 1.2.4, the served file has one extra byte
refresh good-m2 m2.xml.gz m2.good.jcat
echo "UPGS_M2 $(upgs)"
update tampered-download-m2
# CAB signed with a wrong key: metadata m3 offers 1.2.5 (hash matches the served file)
refresh good-m3 m3.xml.gz m3.good.jcat
echo "UPGS_M3 $(upgs)"
update wrongkey-cab-m3
# rollback: an older, correctly signed metadata after a newer one
refresh rollback-m1 m1.xml.gz m1.good.jcat
echo "UPGS_AFTER_ROLLBACK $(upgs)"
# every real GUID, asked as a device id: the daemon has no such device
for g in 008d820f-ffc9-502d-8f25-f9313d04e8de 7ea0761a-9e0c-5879-b808-e8d9b8beafae 9a0bece0-69e7-5489-a218-6645fb94f72d; do
	timeout 60 $B/src/fwupdmgr get-releases $g >"case-nodev-$g.out" 2>&1
	echo "REALGUID_AS_DEVICE $g rc=$?"
done
# the XML of every silo the daemon compiled
export_silos() { # prefix
	i=0
	for f in $(find / -xdev -newer start.marker -name '*.xmlb' 2>/dev/null | grep -v '^/proc'); do
		i=$((i+1))
		cp "$f" "$1-$i.xmlb"
		$XB export "$f" >"$1-$i.xml" 2>"$1-$i.err"
		echo "SILO $1-$i $f rc=$?"
	done
}
export_silos silo
# the hardware-mapping metadata (real releases only, signed after m3) must be accepted; its silo is exported separately
refresh good-hw hw.xml.gz hw.good.jcat
echo "RELS_HW $(rels)"
export_silos silo-hw
kill $P $W 2>/dev/null; wait $P $W 2>/dev/null
echo "DONE"
EOS
for f in $(docker exec "$CT" sh -c "ls $CB | grep -E '^(case-|releases-|daemon.log|devices0|remotes|silo-|www.log)'"); do
	docker cp "$CT:$CB/$f" "$OUT/engine/$f" >/dev/null 2>&1
done
# the metadata for the owner-run hardware mapping script (no private key anywhere)
mkdir -p "$OUT/hw-metadata"
for f in hw.xml.gz hw.good.jcat; do
	docker cp "$CT:$CB/meta/$f" "$OUT/hw-metadata/$f" >/dev/null || die "docker cp back $f"
done
cp "$TMPH/meta/hw.xml" "$OUT/hw-metadata/hw.xml"
( cd "$OUT/hw-metadata" && sha256sum hw.xml.gz hw.good.jcat hw.xml >SHA256SUMS )

# ---------------- D + verdict ----------------
cat >"$OUT/check-f09.py" <<'PY'
import json, os, re, sys
import xml.etree.ElementTree as ET

out, bundle = sys.argv[1:3]
raw = open(out + "/engine/raw.txt").read()
lines, fails = [], 0


def rec(ok, msg):
    global fails
    fails += 0 if ok else 1
    lines.append(("PASS " if ok else "FAIL ") + msg)


def get(prefix):
    return [l[len(prefix):].strip() for l in raw.splitlines() if l.startswith(prefix)]


def one(prefix):
    v = get(prefix)
    return v[0] if v else None


def kv(s):
    return dict(re.findall(r"(\w+)=(\S*)", s or ""))


rec("NODAEMON" not in raw and "DONE" in raw, "A0 private daemon ran all cases to DONE")
dev = one("FAKE_ID ")
rec(bool(dev) and dev != "NONE", "A1 the fake test-plugin device is visible (%s)" % dev)
rec(one("FAKE_VER0 ") == "1.2.2", "A2 fake device starts at 1.2.2 (%s)" % one("FAKE_VER0 "))
try:
    rem = json.load(open(out + "/engine/remotes.json"))
    r = [x for x in rem.get("Remotes", []) if x.get("Id") == "p34-test"]
    rec(len(r) == 1 and r[0].get("Enabled") is True and r[0].get("Kind") in ("download", "FWUPD_REMOTE_KIND_DOWNLOAD", 1, "1"),
        "A3 remote p34-test is loaded, enabled, kind download (%s)" % (r[0].get("Kind") if r else None))
    rec(len(r) == 1 and "jcat" in json.dumps(r[0]).lower(), "A4 remote uses the jcat keyring")
except Exception as e:
    rec(False, "A3 remotes.json unreadable: %s" % e)

# B: refused metadata
WHY = {"wrongkey": "signatures were required", "tamper": "checksum failure",
       "checksum-only": "signatures were required", "signature-only": "checksums were required",
       "sig-is-metadata": "Failed to update metadata"}
REFUSED = tuple(WHY)
for name in REFUSED:
    l = [x for x in get("REFRESH ") if x.startswith(name + " ")]
    d = kv(l[0]) if l else {}
    rec(bool(l) and d.get("rc") != "0", "B %s metadata refresh refused (%s)" % (name, l[0] if l else "missing"))
    cf = out + "/engine/case-%s.out" % name
    msg = open(cf).read().strip().replace("\n", " | ") if os.path.exists(cf) else ""
    rec(WHY[name] in msg, "B %s: refused for the expected reason '%s'" % (name, WHY[name]))
    lines.append("INFO   %s: %s" % (name, msg[-200:]))
rec("CACHE_AFTER_REFUSED" in raw and not (one("CACHE_AFTER_REFUSED ") or "").replace(one("CACHE0 ") or "", "").strip(),
    "B5 after the five refused refreshes the remote cache is unchanged (%r)" % one("CACHE_AFTER_REFUSED "))
for name in REFUSED:
    l = [x for x in get("REFRESH ") if x.startswith(name + " ")]
    rec(bool(l) and kv(l[0]).get("rel") == "NONE", "B6 after the refused %s refresh the fake device has no release (%s)" % (name, kv(l[0]).get("rel") if l else None))

# C: good metadata and install through the remote
l = [x for x in get("REFRESH ") if x.startswith("good-m1 ")]
rec(bool(l) and kv(l[0]).get("rc") == "0", "C1 good metadata m1 accepted (%s)" % (l[0] if l else "missing"))
rels = one("RELS_M1 ") or ""
rec(re.fullmatch(r"1\.2\.1\[\S*\] 1\.2\.3\[\S*\]", rels) is not None, "C2 the fake device's releases are exactly 1.2.1 and 1.2.3: %s" % rels)
rec("trusted-metadata" in rels, "C2b the releases carry trusted-metadata: %s" % rels)
upg = one("UPGS_M1 ") or ""
rec(upg.startswith("1.2.3[") and "1.2.1" not in upg, "C3 the only upgrade offered is 1.2.3 (older 1.2.1 is not): %s" % upg)
for ver in ("86.17", "86.24", "87.10", "87.16", "88.10", "88.17"):
    rec(ver not in rels and ver not in upg, "C4 P34 version %s is not offered to the fake device" % ver)
u = [x for x in get("UPDATE ") if x.startswith("via-remote-m1 ")]
d = kv(u[0]) if u else {}
rec(bool(u) and d.get("rc") == "0" and d.get("before") == "1.2.2" and d.get("after") == "1.2.3" and int(d.get("phases", "0")) > 0,
    "C5 update through the remote (http download, signed CAB): 1.2.2 -> 1.2.3 (%s)" % (u[0] if u else "missing"))
rec((one("UPGS_M1_AFTER ") or "") == "NONE", "C6 at 1.2.3 under m1 nothing is offered (older 1.2.1 not an update): %s" % one("UPGS_M1_AFTER "))
u = [x for x in get("UPDATE ") if x.startswith("noop-m1 ")]
d = kv(u[0]) if u else {}
rec(bool(u) and d.get("after") == "1.2.3" and d.get("phases") == "0", "C7 a second update changes nothing (%s)" % (u[0] if u else "missing"))
for case, up, vers, why in (("tampered-download-m2", "UPGS_M2 ", "1.2.4", "checksum invalid"),
                           ("wrongkey-cab-m3", "UPGS_M3 ", "1.2.5", "signature missing or not trusted")):
    rec((vers + "[") in (one(up) or ""), "C8 %s: the engine offers %s (%s)" % (case, vers, one(up)))
    u = [x for x in get("UPDATE ") if x.startswith(case + " ")]
    d = kv(u[0]) if u else {}
    rec(bool(u) and d.get("rc") != "0" and d.get("after") == "1.2.3" and d.get("phases") == "0",
        "C9 %s: refused before any install phase, device stays 1.2.3 (%s)" % (case, u[0] if u else "missing"))
    cf = out + "/engine/case-%s.out" % case
    txt = open(cf).read().replace("\r", "\n").strip().replace("\n", " ") if os.path.exists(cf) else ""
    rec(why in txt, "C9b %s: refused for the expected reason '%s'" % (case, why))
    lines.append("INFO   %s: %s" % (case, txt[-200:]))
l = [x for x in get("REFRESH ") if x.startswith("rollback-m1 ")]
d = kv(l[0]) if l else {}
rb = (one("UPGS_AFTER_ROLLBACK ") or "")
rec(bool(l), "C10 rollback to older signed metadata m1 attempted (%s)" % (l[0] if l else "missing"))
lines.append("INFO   rollback result rc=%s upgrades after: %s (rc!=0 or still 1.2.5 = refused; 1.2.3-only = accepted)" % (d.get("rc"), rb))
rec(d.get("rc") != "0" and "1.2.5[" in rb, "C10b an older signature does not replace newer metadata (rc!=0 and 1.2.5 still offered)")
cf = out + "/engine/case-rollback-m1.out"
rtxt = open(cf).read().strip().replace("\n", " ") if os.path.exists(cf) else ""
rec("older" in rtxt, "C10c rollback refused because the signing timestamp is older (%s)" % rtxt[-80:])
l = [x for x in get("REFRESH ") if x.startswith("good-hw ")]
rec(bool(l) and kv(l[0]).get("rc") == "0", "C10d the hardware-mapping metadata (real releases only) is accepted by the engine (%s)" % (l[0] if l else "missing"))
rec((one("RELS_HW ") or "") == "NONE", "C10e the fake device gets no release from the real-only metadata (%s)" % one("RELS_HW "))
for g in ("008d820f-ffc9-502d-8f25-f9313d04e8de", "7ea0761a-9e0c-5879-b808-e8d9b8beafae", "9a0bece0-69e7-5489-a218-6645fb94f72d"):
    l = [x for x in get("REALGUID_AS_DEVICE ") if x.startswith(g)]
    rec(bool(l) and kv(l[0]).get("rc") != "0", "C11 no daemon device owns real GUID %s (no hub attached in the container)" % g)

# D: mapping on the XML the daemon compiled
want = {
    "008d820f-ffc9-502d-8f25-f9313d04e8de": ("com.lenovo.P34WD40.L1.firmware", {"86.17": "p34-L1-1121-86.17.cab", "86.24": "p34-L1-1121-86.24.cab"}, "1121"),
    "7ea0761a-9e0c-5879-b808-e8d9b8beafae": ("com.lenovo.P34WD40.L2.firmware", {"87.10": "p34-L2-1122-87.10.cab", "87.16": "p34-L2-1122-87.16.cab"}, "1122"),
    "9a0bece0-69e7-5489-a218-6645fb94f72d": ("com.lenovo.P34WD40.L3.firmware", {"88.10": "p34-L3-1123-88.10.cab", "88.17": "p34-L3-1123-88.17.cab"}, "1123"),
}
silos = sorted(f for f in os.listdir(out + "/engine") if re.fullmatch(r"silo(-hw)?-\d+\.xml", f))
goods = []
for f in silos:
    try:
        t = ET.parse(out + "/engine/" + f).getroot()
    except ET.ParseError:
        continue
    if any(c.findtext("id") == "com.lenovo.P34WD40.L1.firmware" for c in t.iter("component")):
        goods.append((f, t))
rec(bool(goods), "D0 daemon-compiled silo(s) with the P34 components were exported (%s of %s)" % ([g[0] for g in goods], silos))
nofake = [g[0] for g in goods if not any(c.findtext("id") == "org.f09.fake" for c in g[1].iter("component"))]
rec(len(nofake) == 1 and len(goods) >= 2, "D0b exactly one real-only (hw) silo %s and at least one fake-bearing silo were exported" % nofake)
for good in goods:
    f, t = good
    comps = list(t.iter("component"))
    by_guid = {}
    for c in comps:
        for g in c.iter("firmware"):
            by_guid.setdefault((g.text or "").strip(), []).append(c)
    for g, (cid, rels_want, pid) in want.items():
        cs = by_guid.get(g, [])
        rec(len(cs) == 1 and cs[0].findtext("id") == cid, "D1 GUID %s (17EF:%s) -> exactly one component %s" % (g, pid, cid))
        if len(cs) != 1:
            continue
        rels = {r.get("version"): r for r in cs[0].iter("release")}
        rec(set(rels) == set(rels_want), "D2 %s has exactly the releases %s (found %s)" % (cid, sorted(rels_want), sorted(rels)))
        for v, cab in rels_want.items():
            r = rels.get(v)
            if r is None:
                continue
            loc = (r.findtext("location") or "")
            rec(loc.endswith("/" + cab) or loc == cab, "D3 %s %s -> location %s" % (cid, v, loc))
            cpath = bundle + "/cabs/" + cab
            import hashlib
            h = hashlib.sha256(open(cpath, "rb").read()).hexdigest()
            sums = [c.text for c in r.iter("checksum") if c.get("type") == "sha256" and c.get("target") == "container"]
            rec(h in sums, "D4 %s %s container sha256 equals the F04 signed CAB (%s)" % (cid, v, h[:16]))
    allg = [g for g in by_guid]
    rec(all(len(v) == 1 for v in by_guid.values()), "D5 no GUID is shared by two components (%d GUIDs)" % len(allg))
    p34 = [c for c in comps if (c.findtext("id") or "").startswith("com.lenovo.P34WD40.")]
    rec(len(p34) == 3, "D6 exactly three P34 components (%d)" % len(p34))
    for c in p34:
        gs = [(x.text or "").strip() for x in c.iter("firmware")]
        rec(len(gs) == 1 and gs[0] in want, "D7 %s has exactly one GUID, one of the three known" % c.findtext("id"))
    fk = [c for c in comps if c.findtext("id") == "org.f09.fake"]
    rec(len(fk) <= 1 and all([(x.text or "").strip() for x in c2.iter("firmware")] == ["b585990a-003e-5270-89d5-3705a17f9a43"] for c2 in fk),
        "D8 [%s] a fake component, if present, carries only the fake GUID (%d fake component(s))" % (f, len(fk)))
    locs = [(r.findtext("location") or "") for c in p34 for r in c.iter("release")]
    mism = [l for l in locs for g, (cid, rw, pid) in want.items()
            if "-%s-" % pid in l and not any(c.findtext("id") == cid and l.endswith(l) for c in p34)]
    for c in p34:
        cid = c.findtext("id")
        pid = [p for g2, (i2, r2, p) in want.items() if i2 == cid][0]
        rec(all(("-%s-" % pid) in (r.findtext("location") or "") for r in c.iter("release")), "D9 every release of %s points to a 17EF:%s CAB" % (cid, pid))
    rec(not mism, "D10 no hub CAB sits in another hub's component")

print("\n".join(lines))
print("RESULT", "FAIL" if fails else "PASS", "(%d failures)" % fails)
PY
python3 "$OUT/check-f09.py" "$OUT" "$BUNDLE" >"$OUT/F09-VERDICT.txt" 2>&1
cat "$OUT/F09-VERDICT.txt"
echo "evidence: $OUT"
