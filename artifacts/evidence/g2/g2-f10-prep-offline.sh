#!/bin/bash
# P34WD-40 F10 prep, OFFLINE: no hardware, no usbmon, no sudo, nothing is sent to the dock.
#
# Builds /home/gene/p34run/bundle-f10-20261029 for the hid-transport check of 1122 and 1123 (commit 82d1e2b1f).
# Commit 82d1e2b1f changes only plugins/genesys/genesys.quirk (data, read at run time through FWUPD_DATADIR_QUIRKS)
# and plugins/genesys/fu-self-test.c (not part of the daemon). So the F04 binaries, libs, conf, test cert and signed
# CABs are reused byte for byte; only the quirk directory is new. The new genesys.quirk is the F02 one with the
# 1122 and 1123 Flags lines taken from the commit, and every entry is compared with the commit's file.
#
#   bash g2-f10-prep-offline.sh
set -u

SRC=/home/gene/p34run/bundle-f04-20261029
OUT=/home/gene/p34run/bundle-f10-20261029
REPO=/home/gene/proj/fwupd-up-p34
COMMIT=82d1e2b1f

die() { echo "ABORT: $*" >&2; exit 1; }
for c in git python3 sha256sum cmp; do command -v "$c" >/dev/null || die "$c is missing"; done
[ ! -e "$OUT" ] || die "$OUT already exists (the bundle is write-once; pick a new name)"
( cd "$SRC" && sha256sum -c SHA256SUMS.f04 ) >/dev/null 2>&1 || die "F04 bundle checksum failed"
git -C "$REPO" cat-file -e "$COMMIT^{commit}" || die "commit $COMMIT not found"
git -C "$REPO" diff --quiet "$COMMIT" HEAD -- . || echo "note: $REPO HEAD differs from $COMMIT (informational)"
[ "$(git -C "$REPO" diff --name-only 8ba50d583 "$COMMIT" | LC_ALL=C sort | tr '\n' ' ')" = "plugins/genesys/fu-self-test.c plugins/genesys/genesys.quirk " ] \
	|| die "$COMMIT changes more than fu-self-test.c and genesys.quirk since 8ba50d583: the F04 binaries would not be enough"

mkdir -p "$OUT" || die "cannot create $OUT"
cp -r "$SRC/lib" "$SRC/cabs" "$SRC/pki" "$OUT/" || die "copy failed"
cp "$SRC/fwupd" "$SRC/fwupdmgr" "$SRC/fwupdtool" "$SRC/fwupd.conf" "$OUT/" || die "copy failed"
mkdir -p "$OUT/quirks-f10" && cp "$SRC/quirks-f02/cfi.quirk" "$SRC/quirks-f02/genesys-usbhub-fwbank.quirk" "$OUT/quirks-f10/" || die "quirk copy failed"
chmod -R u+w "$OUT"

git -C "$REPO" show "$COMMIT:plugins/genesys/genesys.quirk" >"$OUT/commit-genesys.quirk.tmp" || die "git show failed"
python3 - "$SRC/quirks-f02/genesys.quirk" "$OUT/commit-genesys.quirk.tmp" "$OUT/quirks-f10/genesys.quirk" <<'EOF' || die "quirk build failed"
import re, sys

def sections(text):
    out, cur = {}, None
    for line in text.splitlines():
        m = re.match(r'\[(USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})\]$', line)
        if m:
            cur = m.group(1)
            out[cur] = []
        elif cur is not None:
            if line.strip() == "" or line.startswith("#"):
                cur = None
            else:
                out[cur].append(line)
    return out

f02 = open(sys.argv[1]).read()
commit = open(sys.argv[2]).read()
cs = sections(commit)
want = ["USB\\VID_17EF&PID_1121", "USB\\VID_17EF&PID_1122", "USB\\VID_17EF&PID_1123",
        "USB\\VID_17EF&PID_F00F", "USB\\VID_17EF&PID_4C41", "USB\\VID_17EF&PID_4C42"]
for w in want:
    assert w in cs, w
fs = sections(f02)
assert sorted(fs) == sorted(want), sorted(fs)
lines = f02.splitlines()
new, cur = [], None
for line in lines:
    m = re.match(r'\[(USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})\]$', line)
    if m:
        cur = m.group(1)
    elif line.strip() == "" or line.startswith("#"):
        cur = None
    elif cur in ("USB\\VID_17EF&PID_1122", "USB\\VID_17EF&PID_1123") and line.startswith("Flags = "):
        line = [l for l in cs[cur] if l.startswith("Flags = ")][0]
    new.append(line)
new[0] = "# F10: the P34WD-40 entries of plugins/genesys/genesys.quirk at 82d1e2b1f (hid-transport on 1121, 1122 and 1123); other Genesys entries are left out so no other hub is touched"
res = "\n".join(new) + "\n"
open(sys.argv[3], "w").write(res)
ns = sections(res)
for w in want:
    assert ns[w] == cs[w], ("entry differs from the commit", w, ns[w], cs[w])
print("quirk entries equal to the commit:", len(want))
EOF
rm -f "$OUT/commit-genesys.quirk.tmp"
# per-hub write quirk dirs (hub + its HID only, so no other hub is touched), cut from the F10 quirk file
python3 - "$OUT/quirks-f10" "$SRC/quirks-f02" <<'EOF2' || die "per-hub quirk dirs failed"
import hashlib, os, re, sys
q, old = sys.argv[1], sys.argv[2]
text = open(os.path.join(q, "genesys.quirk")).read()
secs, cur = {}, None
for line in text.splitlines():
    m = re.match(r'\[(USB\\VID_17EF&PID_[0-9A-F]{4})\]$', line)
    if m:
        cur = m.group(1)
        secs[cur] = [line]
    elif cur is not None:
        if line.strip() == "" or line.startswith("#"):
            cur = None
        else:
            secs[cur].append(line)
for hub, hid in (("1122", "4C41"), ("1123", "4C42")):
    d = q + "-" + hub
    os.makedirs(d)
    body = "# F10 isolation: only hub %s and its HID %s, from the 82d1e2b1f quirk entries\n\n" % (hub, hid)
    body += "\n".join(secs["USB\\VID_17EF&PID_" + hub]) + "\n\n" + "\n".join(secs["USB\\VID_17EF&PID_" + hid]) + "\n"
    open(os.path.join(d, "genesys.quirk"), "w").write(body)
    for f in ("cfi.quirk", "genesys-usbhub-fwbank.quirk"):
        open(os.path.join(d, f), "wb").write(open(os.path.join(q, f), "rb").read())
    with open(os.path.join(d, "SHA256SUMS"), "w") as o:
        for f in ("cfi.quirk", "genesys-usbhub-fwbank.quirk", "genesys.quirk"):
            o.write("%s  %s\n" % (hashlib.sha256(open(os.path.join(d, f), "rb").read()).hexdigest(), f))
print("per-hub quirk dirs written")
EOF2
grep -c '^Flags = .*hid-transport' "$OUT/quirks-f10/genesys.quirk" | grep -qx 3 || die "expected hid-transport on exactly three Flags lines"
for p in 1122 1123; do
	awk -v h="[USB\\\\VID_17EF&PID_$p]" '$0 == h { f = 1 } f && /^Flags/ { print; exit }' "$OUT/quirks-f10/genesys.quirk" | grep -q 'hid-transport' || die "$p lacks hid-transport"
done
( cd "$OUT" && find . -type f ! -name 'SHA256SUMS.f10' | LC_ALL=C sort | xargs sha256sum >SHA256SUMS.f10 ) || die "checksum failed"
chmod -R a-w "$OUT"
echo "binaries, libs, conf, pki and cabs equal to F04:"
( cd "$SRC" && sha256sum fwupd fwupdmgr fwupdtool fwupd.conf lib/* cabs/* pki/fwupd/* ) | ( cd "$OUT" && sha256sum -c --quiet - ) && echo "  yes"
echo "quirk diff F04 -> F10 (genesys.quirk):"
diff "$SRC/quirks-f02/genesys.quirk" "$OUT/quirks-f10/genesys.quirk"
echo "bundle: $OUT"
