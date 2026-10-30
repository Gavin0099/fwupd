#!/bin/bash
# P34WD-40 F11 prerequisite P1, OFFLINE: downgrade of a fake device through the signed local test remote.
# No hardware, no sudo, no host fwupd process, nothing is sent to any hub. Derived from g2-f09-offline.sh
# (same container, same bundle binaries, same F04 test certificate, same http-served remote shape).
#
# What it answers for the F11a plan (1123 88.17 -> 88.10 through the daemon and the remote):
#   E1  the daemon offers the older release as a DOWNGRADE (is-downgrade) and the newer one as an upgrade;
#   E2  without the downgrade command an older release is refused (no ALLOW_OLDER, no --force): "older than installed";
#   E3  `fwupdmgr downgrade <id>` (no --force, no --disable-ssl-strict) installs from remote p34-test over http,
#       signed CAB, and the device goes down; the daemon log shows the remote download and the allow-older flag;
#   E4  after the downgrade the remote offers the previous version as the upgrade (the F11b path), `update` goes back;
#   E5  a downgrade target signed with a wrong key is refused before any install phase (OnlyTrusted=true);
#   E6  a downgrade target whose served file is altered in transit is refused before any install phase;
#   E7  the daemon never saw a P34 release for the fake device (GUID separation, as F09 D).
#
# NOT covered (stated in the verdict): the real hub GUID/version selection (needs the hub), the plugin write
# path, bank logic (plugin self-test and C05/C05b cover those), LVFS signing.
#
#   bash g2-f11-offline.sh
set -u

CT=fwupd-p40w-cleanbuild-20261022
BUNDLE=/home/gene/p34run/bundle-f04-20261029
KEYDIR=/home/gene/p34run/f04-signing
TS=$(date +%Y%m%d-%H%M%S)
OUT=/home/gene/p34run/f11-offline-$TS
CB=/tmp/f11
B=/tmp/up-p34d-build
FAKEGUID=b585990a-003e-5270-89d5-3705a17f9a43
PORT=18091
REALCABS="p34-L1-1121-86.17.cab p34-L1-1121-86.24.cab p34-L2-1122-87.10.cab p34-L2-1122-87.16.cab p34-L3-1123-88.10.cab p34-L3-1123-88.17.cab"

die() { echo "ABORT: $*" >&2; exit 1; }
for c in docker gcab openssl sha256sum python3 gzip; do command -v "$c" >/dev/null || die "$c is missing"; done
docker exec "$CT" true 2>/dev/null || die "container $CT is not running"
[ -d "$BUNDLE/cabs" ] && [ -f "$KEYDIR/key.pem" ] || die "missing bundle or key"
mkdir -p "$OUT" || die "cannot create $OUT"

TMPH=$(mktemp -d /tmp/f11-host-XXXXXX)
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
} >"$OUT/preflight.txt"
grep -q '^FAIL' "$OUT/preflight.txt" && { cat "$OUT/preflight.txt"; die "preflight failed"; }

# ---------------- fake CABs (test-plugin device) ----------------
mkfake() { # version
	local d="$TMPH/w-$1"
	mkdir -p "$d" "$TMPH/g"
	# the test plugin takes the device version from a decimal number at the start of the payload
	python3 -c 'import sys; a,b,c=map(int,sys.argv[1].split(".")); print((a<<24)|(b<<16)|c, end="")' "$1" >"$d/firmware.bin"
	cat >"$d/firmware.metainfo.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="firmware">
  <id>org.f09.fake</id>
  <name>F11 fake</name>
  <summary>F11 offline downgrade test</summary>
  <description>
    <p>F11 offline test CAB. It targets the fwupd test-plugin fake device only.</p>
  </description>
  <provides>
    <firmware type="flashed">$FAKEGUID</firmware>
  </provides>
  <url type="homepage">https://example.invalid/</url>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>LicenseRef-proprietary</project_license>
  <developer_name>F11</developer_name>
  <categories>
    <category>X-Device</category>
  </categories>
  <releases>
    <release urgency="medium" version="$1" date="2026-10-30">
      <checksum filename="firmware.bin" target="content"/>
      <description>
        <p>Fake release $1.</p>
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
	( cd "$d" && gcab -c -n "$TMPH/g/f09-fake-$1.cab" firmware.bin firmware.metainfo.xml >/dev/null ) || die "gcab $1"
}
# device starts at 1.2.2. 1.2.1 and 1.2.3: good signature; 1.2.0: wrong-key signature
for v in 1.2.1 1.2.3 1.2.0; do mkfake $v; done

openssl req -x509 -newkey rsa:3072 -nodes -keyout "$TMPH/wrong-key.pem" -out "$TMPH/wrong-cert.pem" -days 2 \
	-subj "/O=F11 wrong signer/CN=not trusted" -addext "keyUsage=digitalSignature" \
	-addext "basicConstraints=CA:FALSE" >/dev/null 2>&1 || die "openssl wrong key"

docker exec "$CT" sh -c "rm -rf $CB && mkdir -p $CB/g $CB/www $CB/meta $CB/etc/fwupd/remotes.d $CB/etc/pki/fwupd $CB/etc/pki/fwupd-metadata $CB/local" || die "container dir"
for v in 1.2.1 1.2.3 1.2.0; do
	docker cp "$TMPH/g/f09-fake-$v.cab" "$CT:$CB/g/f09-fake-$v.cab" >/dev/null || die "docker cp $v"
done
docker cp "$KEYDIR/cert.pem" "$CT:$CB/cert.pem" >/dev/null || die "docker cp cert"
docker cp "$KEYDIR/key.pem" "$CT:$CB/key.pem" >/dev/null || die "docker cp key"
docker cp "$TMPH/wrong-cert.pem" "$CT:$CB/wrong-cert.pem" >/dev/null || die "docker cp wrong cert"
docker cp "$TMPH/wrong-key.pem" "$CT:$CB/wrong-key.pem" >/dev/null || die "docker cp wrong key"
docker exec "$CT" sh -c "export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src FWUPD_LOCALSTATEDIR=$CB/local; \
	cd $CB/g && for v in 1.2.1 1.2.3; do $B/src/fwupdtool firmware-sign f09-fake-\$v.cab ../cert.pem ../key.pem || exit 1; done && \
	$B/src/fwupdtool firmware-sign f09-fake-1.2.0.cab ../wrong-cert.pem ../wrong-key.pem" >"$OUT/sign-cabs.log" 2>&1 \
	|| die "firmware-sign failed (see $OUT/sign-cabs.log)"
for v in 1.2.1 1.2.3 1.2.0; do
	docker cp "$CT:$CB/g/f09-fake-$v.cab" "$TMPH/g/f09-fake-$v.cab" >/dev/null || die "docker cp back $v"
done
for f in $REALCABS; do cp "$BUNDLE/cabs/$f" "$TMPH/g/$f" || die "copy $f"; done

# ---------------- metadata, built from the CAB metainfo ----------------
cat >"$OUT/build-metadata.py" <<'PY'
import gzip, hashlib, os, subprocess, sys, tempfile
import xml.etree.ElementTree as ET

gdir, outdir, base = sys.argv[1:4]
real = sorted(f for f in os.listdir(gdir) if f.startswith("p34-"))
fk = lambda v: "f09-fake-%s.cab" % v
variants = {"d1": real + [fk("1.2.1"), fk("1.2.3")],   # good: one downgrade (1.2.1), one upgrade (1.2.3)
            "d2": real + [fk("1.2.0"), fk("1.2.3")],   # the only older release is signed with a wrong key
            "d3": real + [fk("1.2.1"), fk("1.2.3")]}   # as d1; the served 1.2.1 file is altered in transit before E6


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
    top = ET.Element("components", {"origin": "p34-f11-test", "version": "0.9"})
    for cid in sorted(comps):
        top.append(comps[cid])
    ET.indent(top)
    xml = ET.tostring(top, encoding="utf-8", xml_declaration=True)
    with open(os.path.join(outdir, name + ".xml.gz"), "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz:
            gz.write(xml)
    open(os.path.join(outdir, name + ".xml"), "wb").write(xml)
PY
mkdir -p "$TMPH/meta"
python3 "$OUT/build-metadata.py" "$TMPH/g" "$TMPH/meta" "http://127.0.0.1:$PORT" >"$OUT/build-metadata.log" 2>&1 || { cat "$OUT/build-metadata.log"; die "metadata build failed"; }
for f in d1.xml.gz d2.xml.gz d3.xml.gz; do
	docker cp "$TMPH/meta/$f" "$CT:$CB/meta/$f" >/dev/null || die "docker cp $f"
done
mkdir -p "$OUT/metadata" && cp "$TMPH/meta/"*.xml "$OUT/metadata/"

# served files: every genuine CAB (the engine script alters the served 1.2.1 before E6)
for f in "$TMPH/g/"*.cab; do docker cp "$f" "$CT:$CB/www/$(basename "$f")" >/dev/null || die "docker cp www $f"; done

# signing: rising timestamps, so each later metadata is newer than the one before (no rollback refusal)
docker exec "$CT" sh -c "export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src FWUPD_LOCALSTATEDIR=$CB/local; \
	cd $CB/meta && T=$B/src/fwupdtool && \
	sumsig() { \$T jcat-self-sign \$1.jcat \$2 sha256 && \$T jcat-sign \$1.jcat \$2 \$3 \$4 pkcs7; } && \
	sumsig d1.good d1.xml.gz ../cert.pem ../key.pem && \
	sleep 2 && sumsig d2.good d2.xml.gz ../cert.pem ../key.pem && \
	sleep 2 && sumsig d3.good d3.xml.gz ../cert.pem ../key.pem; \
	rc=\$?; rm -f $CB/key.pem $CB/wrong-key.pem; exit \$rc" >"$OUT/sign-metadata.log" 2>&1 || die "jcat-sign failed (see $OUT/sign-metadata.log)"

# ---------------- private daemon, local remote ----------------
cat "$BUNDLE/fwupd.conf" >"$TMPH/fwupd.conf" || die "conf copy"
printf 'TestDevices=true\n\n[test]\nWriteSupported=true\n' >>"$TMPH/fwupd.conf"
cat >"$TMPH/p34-test.conf" <<EOF
[fwupd Remote]
Enabled=true
Title=P34 F11 local test remote
Keyring=jcat
MetadataURI=http://127.0.0.1:$PORT/d1.xml.gz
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

docker exec -i -e CB="$CB" -e FAKEGUID="$FAKEGUID" -e PORT="$PORT" "$CT" bash -s >"$OUT/engine/raw.txt" 2>"$OUT/engine/raw.err" <<'EOS'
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
else:  # rel: version[flags] of every release in a get-releases / get-upgrades / get-downgrades reply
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
rels() { timeout 60 $B/src/fwupdmgr get-releases $DEV --json 2>/dev/null | python3 dev.py rel; }
ups() { timeout 60 $B/src/fwupdmgr get-upgrades $DEV --json 2>/dev/null | python3 dev.py rel; }
downs() { r=$(rels | tr ' ' '\n' | grep 'is-downgrade'); echo "${r:-NONE}" | tr '\n' ' ' | sed 's/ $//'; }
refresh() { # name file sig
	timeout 90 $B/src/fwupdmgr refresh --force "meta/$2" "meta/$3" p34-test >"case-$1.out" 2>&1
	echo "REFRESH $1 rc=$?"
}
# run CASE COMMAND...: one fwupdmgr command, daemon log slice, before/after version and install phases
FLAGS="--assume-yes --no-reboot-check --no-unreported-check --no-metadata-check --no-remote-check --no-device-prompt"
run() { # case sub-command args...
	c=$1; shift
	echo "CMD $c fwupdmgr $*"
	before=$(ver)
	n0=$(wc -l <daemon.log)
	timeout 120 $B/src/fwupdmgr "$@" >"case-$c.out" 2>&1
	rc=$?
	sleep 1
	n1=$(wc -l <daemon.log)
	sed -n "$((n0+1)),${n1}p" daemon.log >"case-$c.log"
	after=$(ver)
	phases=$(grep -cE 'install phase now (detach|write|attach|reload)|write_firmware\(test\)' "case-$c.log")
	echo "RUN $c rc=$rc before=$before after=$after phases=$phases"
}

refresh good-d1 d1.xml.gz d1.good.jcat
echo "RELS_D1 $(rels)"
$B/src/fwupdmgr get-releases $DEV --json >releases-d1.json 2>/dev/null
echo "DOWNS_D1 $(downs)"
echo "UPS_D1 $(ups)"
# E2: an older release without the downgrade command is refused
run refuse-install-older install $FLAGS $DEV 1.2.1
# E3: the downgrade
run downgrade-ok downgrade $FLAGS $DEV
echo "UPS_AFTER_DOWN $(ups)"
echo "DOWNS_AFTER_DOWN $(downs)"
# E4: back up through the remote
run update-back update $FLAGS $DEV
echo "DOWNS_AFTER_UP $(downs)"
echo "UPS_AFTER_UP $(ups)"
# E5: wrong-key downgrade target
refresh good-d2 d2.xml.gz d2.good.jcat
echo "DOWNS_D2 $(downs)"
run downgrade-wrongkey downgrade $FLAGS $DEV
# E6: downgrade target altered in transit
refresh good-d3 d3.xml.gz d3.good.jcat
printf X >>"$CB/www/f09-fake-1.2.1.cab"
echo "DOWNS_D3 $(downs)"
run downgrade-altered downgrade $FLAGS $DEV
echo "FAKE_VER_END $(ver)"
kill $P $W 2>/dev/null; wait $P $W 2>/dev/null
echo "DONE"
EOS
for f in $(docker exec "$CT" sh -c "ls $CB | grep -E '^(case-|daemon.log|devices0|remotes|www.log|releases-)'"); do
	docker cp "$CT:$CB/$f" "$OUT/engine/$f" >/dev/null 2>&1
done

# ---------------- verdict ----------------
cat >"$OUT/check-f11.py" <<'PY'
import os, re, sys

out = sys.argv[1]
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


def run(case):
    l = [x for x in get("RUN ") if x.startswith(case + " ")]
    return kv(l[0]) if l else {}


def txt(path):
    p = out + "/engine/" + path
    return open(p, errors="replace").read().replace("\r", "\n") if os.path.exists(p) else ""


rec("NODAEMON" not in raw and "DONE" in raw, "A0 private daemon ran all cases to DONE")
conf = open(out + "/engine/fwupd.conf.used").read()
rec(re.search(r"^OnlyTrusted\s*=\s*true", conf, re.M) is not None, "A1 OnlyTrusted=true in the daemon configuration")
rec(one("FAKE_VER0 ") == "1.2.2", "A2 fake device starts at 1.2.2 (%s)" % one("FAKE_VER0 "))
l = [x for x in get("REFRESH ") if x.startswith("good-d1 ")]
rec(bool(l) and kv(l[0]).get("rc") == "0", "A3 signed metadata d1 accepted (%s)" % (l[0] if l else "missing"))

d = one("DOWNS_D1 ") or ""
rec(re.fullmatch(r"1\.2\.1\[\S*is-downgrade\S*\]", d) is not None, "E1a the only downgrade offered is 1.2.1 and it carries is-downgrade: %s" % d)
rec("trusted-metadata" in d, "E1b the downgrade release carries trusted-metadata: %s" % d)
u = one("UPS_D1 ") or ""
rec(u.startswith("1.2.3[") and "1.2.1" not in u and "is-downgrade" not in u, "E1c the only upgrade offered is 1.2.3, not flagged as downgrade: %s" % u)
try:
    import json
    rj = json.load(open(out + "/engine/releases-d1.json"))
    rr = []
    def walk(x):
        if isinstance(x, dict):
            if "Version" in x and "RemoteId" in x:
                rr.append((x["Version"], x["RemoteId"]))
            for v in x.values():
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(rj)
    rec(len(rr) == 2 and all(r[1] == "p34-test" for r in rr), "E1d both releases come from remote p34-test (%s)" % rr)
except Exception as e:
    rec(False, "E1d releases-d1.json unreadable: %s" % e)

r = run("refuse-install-older")
rec(bool(r) and r.get("rc") != "0" and r.get("after") == "1.2.2" and r.get("phases") == "0",
    "E2a install of the older 1.2.1 without the downgrade command: refused, no install phase, device stays 1.2.2 (%s)" % r)
t = txt("case-refuse-install-older.out")
rec("older than installed" in t, "E2b refused for the expected reason 'older than installed'")
lines.append("INFO   E2: " + t.strip().replace("\n", " | ")[-200:])

r = run("downgrade-ok")
rec(bool(r) and r.get("rc") == "0" and r.get("before") == "1.2.2" and r.get("after") == "1.2.1" and int(r.get("phases", "0")) > 0,
    "E3a downgrade command: exit 0, 1.2.2 -> 1.2.1, install phases ran (%s)" % r)
www = txt("www.log")
rec(len(re.findall(r"GET /f09-fake-1\.2\.1\.cab ", www)) >= 2, "E3b the remote http server served f09-fake-1.2.1.cab for the refused install and for the downgrade (%d GETs)" % len(re.findall(r"GET /f09-fake-1\.2\.1\.cab ", www)))
cmds = get("CMD ")
rec(any(c.startswith("downgrade-ok fwupdmgr downgrade ") for c in cmds), "E3c the downgrade used the downgrade command: %s" % [c for c in cmds if c.startswith("downgrade-ok ")])
rec(not any(re.search(r"--force|--disable-ssl-strict|--allow-older|--allow-reinstall|--ignore", c) for c in cmds), "E3d no command of the run carried --force, --disable-ssl-strict, --allow-older, --allow-reinstall or --ignore-* (%d commands)" % len(cmds))
rec(r.get("rc") == "0" and run("refuse-install-older").get("rc") != "0", "E3e the same release 1.2.1 is refused by the install command and accepted by the downgrade command (only the downgrade command adds ALLOW_OLDER; src/fu-cli.c fu_cli_downgrade, src/fu-release.c)")
lines.append("INFO   E3 client output: " + txt("case-downgrade-ok.out").strip().replace("\n", " | ")[-240:])

rec((one("UPS_AFTER_DOWN ") or "").startswith("1.2.3["), "E4a after the downgrade the remote offers 1.2.3 as the upgrade: %s" % one("UPS_AFTER_DOWN "))
rec((one("DOWNS_AFTER_DOWN ") or "") == "NONE", "E4b at the lowest release no further downgrade is offered: %s" % one("DOWNS_AFTER_DOWN "))
r = run("update-back")
rec(bool(r) and r.get("rc") == "0" and r.get("before") == "1.2.1" and r.get("after") == "1.2.3" and int(r.get("phases", "0")) > 0,
    "E4c update back through the remote: 1.2.1 -> 1.2.3 (%s)" % r)
rec(re.fullmatch(r"1\.2\.1\[\S*is-downgrade\S*\]", one("DOWNS_AFTER_UP ") or "") is not None,
    "E4d at 1.2.3 the older 1.2.1 is again only a downgrade: %s" % one("DOWNS_AFTER_UP "))

for case, dn, why in (("downgrade-wrongkey", "DOWNS_D2 ", "signature missing or not trusted"),
                      ("downgrade-altered", "DOWNS_D3 ", "checksum invalid")):
    v = "1.2.0" if "wrongkey" in case else "1.2.1"
    rec((v + "[") in (one(dn) or ""), "E5/6 %s: the engine offers %s as the downgrade (%s)" % (case, v, one(dn)))
    r = run(case)
    rec(bool(r) and r.get("rc") != "0" and r.get("after") == "1.2.3" and r.get("phases") == "0",
        "E5/6 %s: refused before any install phase, device stays 1.2.3 (%s)" % (case, r))
    t = txt("case-%s.out" % case)
    rec(why in t, "E5/6 %s: refused for the expected reason '%s'" % (case, why))
    lines.append("INFO   %s: %s" % (case, t.strip().replace("\n", " | ")[-240:]))
rec(one("FAKE_VER_END ") == "1.2.3", "E5/6 end state of the fake device 1.2.3 (%s)" % one("FAKE_VER_END "))

# E7: no P34 release for the fake device
for k in ("DOWNS_D1 ", "UPS_D1 ", "RELS_D1 "):
    v = one(k) or ""
    rec(not any(x in v for x in ("86.17", "86.24", "87.10", "87.16", "88.10", "88.17")), "E7 %s shows no P34 version for the fake device (%s)" % (k.strip(), v))

print("\n".join(lines))
print("RESULT", "FAIL" if fails else "PASS", "(%d failures)" % fails)
PY
python3 "$OUT/check-f11.py" "$OUT" >"$OUT/F11-OFFLINE-VERDICT.txt" 2>&1
cat "$OUT/F11-OFFLINE-VERDICT.txt"
echo "evidence: $OUT"
