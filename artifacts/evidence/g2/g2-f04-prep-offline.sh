#!/bin/bash
# P34WD-40 F04 prep, OFFLINE: no hardware, no usbmon, no sudo, nothing is sent to the dock.
#
# Builds /home/gene/p34run/bundle-f04-20261029 from the F02 bundle (same binaries, sha256 verified):
#   - fwupd.conf = the F02 conf + uefi_capsule and uefi_recovery disabled + OnlyTrusted=true.
#     upower, logind and linux_lockdown are NOT disabled. The host's fwupd config is not touched.
#   - pki/fwupd/ = a throw-away TEST certificate (the private key stays in $KEYDIR, never in the bundle).
#   - cabs/ = the six P34 CABs signed with `fwupdtool firmware-sign` (copies; the originals are untouched).
# Then it checks, in the build container (no USB there), with the F04 conf and a private daemon:
#   - payload (firmware.bin) and metainfo of every signed CAB are byte-identical to the original CAB
#   - signed CAB + test cert in pki -> trusted-payload + trusted-metadata; original CAB -> none;
#     signed CAB without the cert in pki -> none
#   - uefi_capsule / uefi_recovery are disabled, genesys is not
#   - the CAB GUIDs match only their own hub in the F02 get-devices evidence (target GUID pin)
# This is a TEST certificate: it does not show that LVFS-style release signing works.
#
#   bash g2-f04-prep-offline.sh
set -u

SRC=/home/gene/p34run/bundle-f02-20261029
CABS=/home/gene/p34-payloads/cab-c04
F02EV=/home/gene/p34run/f02-20261029-142732
OUT=/home/gene/p34run/bundle-f04-20261029
KEYDIR=/home/gene/p34run/f04-signing
CT=fwupd-p40w-cleanbuild-20261022
CB=/tmp/f04prep
CABLIST="p34-L1-1121-86.17.cab p34-L1-1121-86.24.cab p34-L2-1122-87.10.cab p34-L2-1122-87.16.cab p34-L3-1123-88.10.cab p34-L3-1123-88.17.cab"

die() { echo "ABORT: $*" >&2; exit 1; }
for c in docker gcab openssl sha256sum python3 sed; do command -v "$c" >/dev/null || die "$c is missing"; done
docker exec "$CT" true 2>/dev/null || die "container $CT is not running"
[ ! -e "$OUT" ] || die "$OUT already exists (the bundle is write-once; pick a new name)"
[ -d "$F02EV" ] || die "missing F02 evidence $F02EV"

( cd "$SRC" && sha256sum -c SHA256SUMS.f02 ) >/dev/null 2>&1 || die "F02 bundle checksum failed"
for f in $CABLIST; do
        [ -f "$CABS/$f" ] || die "missing CAB $CABS/$f"
        ( cd "$CABS" && cat SHA256SUMS SHA256SUMS.restore SHA256SUMS.restore1121 2>/dev/null \
                | sha256sum -c --ignore-missing 2>/dev/null | grep -qx "$f: OK" ) \
                || die "CAB $f does not match its sha256 in $CABS/SHA256SUMS*"
done
[ "$(grep -c '' "$SRC/fwupd.conf")" = 2 ] || die "unexpected F02 fwupd.conf shape (need [fwupd] + DisabledPlugins only)"

TMPH=$(mktemp -d /tmp/f04prep-host-XXXXXX)
cleanup() {
        docker exec "$CT" rm -rf "$CB" >/dev/null 2>&1
        rm -rf "$TMPH"
}
trap cleanup EXIT

# ---- bundle skeleton ----
mkdir -p "$OUT/pki/fwupd" "$OUT/cabs" || die "cannot create $OUT"
cp -r "$SRC/lib" "$SRC/quirks-f02" "$OUT/" || die "copy failed"
cp "$SRC/fwupd" "$SRC/fwupdmgr" "$SRC/fwupdtool" "$OUT/" || die "copy failed"
chmod -R u+w "$OUT"
sed -e '/^DisabledPlugins=/ s/$/;uefi_capsule;uefi_recovery/' "$SRC/fwupd.conf" >"$OUT/fwupd.conf" || die "conf failed"
echo "OnlyTrusted=true" >>"$OUT/fwupd.conf"

# ---- throw-away test key ----
if [ ! -f "$KEYDIR/key.pem" ]; then
        ( umask 077
          mkdir -p "$KEYDIR"
          openssl req -x509 -newkey rsa:3072 -nodes -keyout "$KEYDIR/key.pem" -out "$KEYDIR/cert.pem" -days 90 \
                  -subj "/O=P34WD-40 test only/CN=P34 F04 test signing key" \
                  -addext "keyUsage=digitalSignature" -addext "basicConstraints=CA:FALSE" >/dev/null 2>&1 ) \
                || die "openssl failed"
fi
cp "$KEYDIR/cert.pem" "$OUT/pki/fwupd/p34-f04-test.pem" || die "cert copy failed"

# ---- sign copies in the container ----
docker exec "$CT" sh -c "rm -rf $CB && mkdir -p $CB/orig $CB/signed $CB/local" || die "container dir"
docker cp "$KEYDIR/cert.pem" "$CT:$CB/cert.pem" >/dev/null || die "docker cp cert"
docker cp "$KEYDIR/key.pem" "$CT:$CB/key.pem" >/dev/null || die "docker cp key"
for f in $CABLIST; do
        docker cp "$CABS/$f" "$CT:$CB/orig/$f" >/dev/null || die "docker cp $f"
        docker cp "$CABS/$f" "$CT:$CB/signed/$f" >/dev/null || die "docker cp $f"
        docker exec "$CT" sh -c "B=/tmp/up-p34d-build; LD_LIBRARY_PATH=\$B/src:\$B/libfwupd:\$B/libfwupdplugin:\$B/subprojects/libxmlb/src \
                FWUPD_LOCALSTATEDIR=$CB/local \$B/src/fwupdtool firmware-sign $CB/signed/$f $CB/cert.pem $CB/key.pem" >/dev/null 2>&1 \
                || die "firmware-sign failed for $f"
        docker cp "$CT:$CB/signed/$f" "$OUT/cabs/$f" >/dev/null || die "docker cp out $f"
done
docker exec "$CT" rm -f "$CB/key.pem"

# ---- payload and metainfo identical to the originals ----
: >"$OUT/payload-compare.txt"
PAYLOAD_FAIL=0
for f in $CABLIST; do
        mkdir -p "$TMPH/o-$f" "$TMPH/s-$f"
        gcab -x -C "$TMPH/o-$f" "$CABS/$f" >/dev/null 2>&1 || die "gcab -x original $f"
        gcab -x -C "$TMPH/s-$f" "$OUT/cabs/$f" >/dev/null 2>&1 || die "gcab -x signed $f"
        for n in firmware.bin firmware.metainfo.xml; do
                a=$(sha256sum "$TMPH/o-$f/$n" | cut -c1-64)
                b=$(sha256sum "$TMPH/s-$f/$n" | cut -c1-64)
                if [ "$a" = "$b" ]; then r=PASS; else r=FAIL; PAYLOAD_FAIL=1; fi
                echo "$r $f $n sha256 $a" >>"$OUT/payload-compare.txt"
        done
        [ -s "$TMPH/s-$f/firmware.jcat" ] && echo "PASS $f firmware.jcat present (signed copy only)" >>"$OUT/payload-compare.txt" \
                || { echo "FAIL $f firmware.jcat missing"; PAYLOAD_FAIL=1; } >>"$OUT/payload-compare.txt"
        [ ! -e "$TMPH/o-$f/firmware.jcat" ] || { echo "FAIL $f original already had a jcat" >>"$OUT/payload-compare.txt"; PAYLOAD_FAIL=1; }
done

# ---- trust + plugin check in the container with the F04 conf ----
for d in trusted untrusted; do
        docker exec "$CT" sh -c "mkdir -p $CB/etc-$d/fwupd $CB/etc-$d/pki/fwupd" || die "container etc-$d"
        docker cp "$OUT/fwupd.conf" "$CT:$CB/etc-$d/fwupd/fwupd.conf" >/dev/null || die "docker cp conf"
done
docker cp "$OUT/pki/fwupd/p34-f04-test.pem" "$CT:$CB/etc-trusted/pki/fwupd/p34-f04-test.pem" >/dev/null || die "docker cp pem"
docker cp "$OUT/quirks-f02" "$CT:$CB/quirks" >/dev/null || die "docker cp quirks"

docker exec -i -e CB="$CB" "$CT" bash -s >"$OUT/trust-raw.txt" 2>"$OUT/trust-raw.err" <<'EOS'
B=/tmp/up-p34d-build
export LD_LIBRARY_PATH=$B/src:$B/libfwupd:$B/libfwupdplugin:$B/subprojects/libxmlb/src
cd "$CB" || exit 1
cat >flags.py <<'PY'
import json, sys
mode = sys.argv[1]
d = json.load(sys.stdin)
if mode == "plugins":
    for p in d.get("Plugins", []):
        print("PLUGIN", sys.argv[2], p["Name"], ",".join(sorted(p.get("Flags", []))) or "-")
else:
    cfg, kind, f = sys.argv[2:5]
    rel, guids = [], set()
    for e in d.get("Devices", []):
        guids |= set(e.get("Guid", []))
        rel += [r for r in e.get("Releases", []) if "Version" in r]
    if len(rel) != 1:
        print("DETAILS", cfg, kind, f, "ERROR releases=%d" % len(rel))
    else:
        r = rel[0]
        print("DETAILS", cfg, kind, f, r["Version"], ",".join(sorted(r.get("Flags", []) or [])) or "-", ",".join(sorted(guids)))
PY
run() {
        cfg=$1
        export FWUPD_DBUS_SOCKET=$CB/$cfg.sock FWUPD_SYSCONFDIR=$CB/etc-$cfg FWUPD_LOCALSTATEDIR=$CB/local \
                FWUPD_POLKIT_NOCHECK=1 FWUPD_DATADIR_QUIRKS=$CB/quirks
        $B/src/fwupd >$cfg.log 2>&1 &
        P=$!
        ok=0
        for _ in $(seq 1 60); do grep -q "ready for requests" $cfg.log && { ok=1; break; }; sleep 1; done
        [ $ok = 1 ] || echo "NODAEMON $cfg"
        if [ $ok = 1 ]; then
                timeout 60 $B/src/fwupdmgr get-plugins --json 2>/dev/null | python3 flags.py plugins $cfg
                for kind in orig signed; do
                        for c in $kind/*.cab; do
                                timeout 60 $B/src/fwupdmgr get-details "$CB/$c" --json 2>/dev/null \
                                        | python3 flags.py details $cfg $kind $(basename $c) || echo "DETAILS $cfg $kind $(basename $c) ERROR parse"
                        done
                done
        fi
        kill $P 2>/dev/null; wait $P 2>/dev/null
}
run trusted
run untrusted
EOS

cat >"$OUT/check-f04.py" <<'PY'
import json, os, sys

raw, f02, conf = sys.argv[1:4]
lines, fails = [], 0


def rec(ok, msg):
    global fails
    fails += 0 if ok else 1
    lines.append(("PASS " if ok else "FAIL ") + msg)


rows = [l.split() for l in open(raw).read().splitlines() if l.strip()]
rec(not any(r[0] == "NODAEMON" for r in rows), "private daemons started")

plugins = {(r[1], r[2]): set(r[3].split(",")) for r in rows if r[0] == "PLUGIN"}
for p in ("uefi_capsule", "uefi_recovery"):
    rec("disabled" in plugins.get(("trusted", p), set()), "plugin %s disabled by the F04 conf" % p)
rec("disabled" not in plugins.get(("trusted", "genesys"), {"disabled"}), "plugin genesys not disabled")

cfg_txt = open(conf).read()
dis = [l for l in cfg_txt.splitlines() if l.startswith("DisabledPlugins=")][0].split("=", 1)[1].split(";")
for p in ("upower", "logind", "linux_lockdown", "genesys"):
    rec(p not in dis, "%s is not in DisabledPlugins (left to the daemon's own defaults)" % p)
rec("OnlyTrusted=true" in cfg_txt.splitlines(), "OnlyTrusted=true in the F04 conf")

want = {"trusted-metadata", "trusted-payload"}
guids = {}
for r in rows:
    if r[0] != "DETAILS":
        continue
    cfg, kind, f = r[1:4]
    if r[4] == "ERROR":
        rec(False, "%s %s %s: %s" % (cfg, kind, f, " ".join(r[4:])))
        continue
    ver, flags = r[4], set(r[5].split(",")) - {"-"}
    exp = want if (cfg == "trusted" and kind == "signed") else set()
    rec(flags == exp, "%s %s %s v%s flags %s (expected %s)" % (cfg, kind, f, ver, sorted(flags), sorted(exp)))
    if cfg == "trusted" and kind == "signed":
        guids[f] = set(r[6].split(","))
n_details = sum(1 for r in rows if r[0] == "DETAILS")
rec(n_details == 24, "24 get-details results (2 configs x 2 kinds x 6 CABs), got %d" % n_details)

dev = json.load(open(os.path.join(f02, "get-devices.json")))["Devices"]
gen = [d for d in dev if d.get("Plugin") == "genesys"]
by_pid = {}
for pid in ("1121", "1122", "1123"):
    c = [d for d in gen if any(i.upper().startswith("USB\\VID_17EF&PID_" + pid) for i in d.get("InstanceIds", []))]
    by_pid[pid] = c[0]
for f, g in sorted(guids.items()):
    pid = f.split("-")[2]
    own = set(by_pid[pid]["Guid"])
    others = set()
    for d in dev:
        if d is not by_pid[pid]:
            others |= set(d.get("Guid", []))
    rec(bool(g & own) and not (g & others), "%s GUIDs hit only hub %s (F02 evidence)" % (f, pid))
t = by_pid["1123"]
lines.append("INFO F04 target 1123: DeviceId %s Version %s Guid %s" % (t["DeviceId"], t["Version"], t["Guid"]))
print("\n".join(lines))
sys.exit(1 if fails else 0)
PY
python3 "$OUT/check-f04.py" "$OUT/trust-raw.txt" "$F02EV" "$OUT/fwupd.conf" >"$OUT/check-f04.txt" 2>&1
CHECK_RC=$?

pass=1
[ "$CHECK_RC" = 0 ] && [ "$PAYLOAD_FAIL" = 0 ] && pass=0
{
        echo "F04 offline prep verdict: $([ "$pass" = 0 ] && echo PASS || echo FAIL)  $(date -Is)"
        echo "bundle=$OUT (nothing was sent to hardware; host fwupd config untouched)"
        echo "payload + metainfo identical to the original CABs (payload-compare.txt): $([ "$PAYLOAD_FAIL" = 0 ] && echo yes || echo NO)"
        echo "trust / plugin / GUID checks (check-f04.txt): $([ "$CHECK_RC" = 0 ] && echo all passed || echo SOME FAILED)"
        sed 's/^/    /' "$OUT/check-f04.txt"
        echo "signed CAB sha256 (new, differ from the originals):"
        ( cd "$OUT/cabs" && sha256sum *.cab ) | sed 's/^/    /'
        echo "NOT claimed: TEST certificate only (not LVFS release signing); nothing was installed; the hub-side bank/recovery behaviour of F04 is unverified; the UEFI isolation is checked in the container build, not against the host's ESRT."
} | tee "$OUT/F04-PREP-VERDICT.txt"

( cd "$OUT" && find . -type f ! -name 'SHA256SUMS.f04' -print0 | sort -z | xargs -0 sha256sum >SHA256SUMS.f04 )
chmod -R a-w "$OUT"
exit "$pass"
