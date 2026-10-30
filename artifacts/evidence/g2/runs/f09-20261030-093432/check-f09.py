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
