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
