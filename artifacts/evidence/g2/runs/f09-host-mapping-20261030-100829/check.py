import json, os, sys

out = sys.argv[1]
HUBS = [  # pid, sysfs bcdDevice, {release version: cab file}
    ("1121", "8624", {"86.17": "p34-L1-1121-86.17.cab", "86.24": "p34-L1-1121-86.24.cab"}),
    ("1122", "8716", {"87.10": "p34-L2-1122-87.10.cab", "87.16": "p34-L2-1122-87.16.cab"}),
    ("1123", "8817", {"88.10": "p34-L3-1123-88.10.cab", "88.17": "p34-L3-1123-88.17.cab"}),
]
ALLCABS = {c for _, _, m in HUBS for c in m.values()}
lines, fails = [], 0


def rec(ok, msg):
    global fails
    if not ok:
        fails += 1
    lines.append(("PASS " if ok else "FAIL ") + msg)


def load(p):
    try:
        with open(os.path.join(out, p)) as f:
            return json.load(f)
    except Exception as e:  # noqa: BLE001
        return {"_error": str(e)}


def rels(d):
    r = []

    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                if k == "Releases" and isinstance(v, list):
                    r.extend(i for i in v if isinstance(i, dict))
                else:
                    walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(d)
    return r


steps = open(os.path.join(out, "steps.txt")).read()
rec("refresh-rc=0" in steps.split(), "H0 the signed local metadata was accepted by the daemon (%s)" % [s for s in steps.split() if s.startswith("refresh-rc")])
rem = load("get-remotes-after.json")
rm = [r for r in rem.get("Remotes", []) if r.get("Id") == "p34-test"]
rec(len(rm) == 1 and rm[0].get("Enabled") is True, "H0b remote p34-test is enabled after the refresh (%s)" % ([(r.get("Id"), r.get("Enabled")) for r in rem.get("Remotes", [])]))

devs = load("get-devices.json")
gen = [d for d in devs.get("Devices", []) if d.get("Plugin") == "genesys"]
rec(len(gen) >= 3, "H1 at least three genesys devices (%d: hubs plus their HID/monitor children)" % len(gen))
for pid, bcd, want in HUBS:
    cand = [d for d in gen if any(i.upper().startswith("USB\\VID_17EF&PID_" + pid) for i in d.get("InstanceIds", []))]
    rec(len(cand) == 1, "H2 hub %s: exactly one genesys device with its instance id" % pid)
    if len(cand) != 1:
        continue
    ver = cand[0].get("Version")
    rec(ver == bcd[:2] + "." + bcd[2:], "H3 hub %s: Version %r == sysfs bcdDevice %s" % (pid, ver, bcd))
    rr = rels(load("releases-%s.json" % pid))
    vers = sorted(r.get("Version") for r in rr)
    rec(vers == sorted(want), "H4 hub %s: get-releases offers exactly %s (got %s)" % (pid, sorted(want), vers))
    for r in rr:
        v = r.get("Version")
        locs = [os.path.basename(x) for x in r.get("Locations", [])]
        rec(r.get("RemoteId") == "p34-test", "H5 hub %s %s: RemoteId %s" % (pid, v, r.get("RemoteId")))
        rec(locs == [want.get(v)], "H6 hub %s %s: CAB %s (expected %s)" % (pid, v, locs, want.get(v)))
        rec(not (set(locs) & (ALLCABS - set(want.values()))), "H7 hub %s %s: no CAB of another hub" % (pid, v))
    cur = bcd[:2] + "." + bcd[2:]
    for r in rr:
        fl = r.get("Flags", []) or []
        if r.get("Version") != cur:
            rec("is-downgrade" in fl and "is-upgrade" not in fl, "H8 hub %s %s: relative to %s it is a downgrade (flags %s)" % (pid, r.get("Version"), cur, fl))
    up = rels(load("upgrades-%s.json" % pid))
    rec(not up, "H9 hub %s: no upgrade offered, it already runs the newest release (%s)" % (pid, [u.get("Version") for u in up]))

print("\n".join(lines))
sys.exit(1 if fails else 0)
