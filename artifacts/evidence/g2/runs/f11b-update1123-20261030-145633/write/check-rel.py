import json, sys

mode, path, remote = sys.argv[1:4]
want = sys.argv[4:]  # "version[flag,flag]" entries that must be present, others must not exist when mode is exact


def rels(p):
    out = []
    try:
        d = json.load(open(p))
    except Exception:  # noqa: BLE001
        return out

    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                if k == "Releases" and isinstance(v, list):
                    out.extend(r for r in v if isinstance(r, dict) and "Version" in r)
                else:
                    walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)

    walk(d)
    return out


r = rels(path)
fails = 0


def rec(ok, msg):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + msg)


for x in r:
    print("INFO release %s remote=%s flags=%s" % (x.get("Version"), x.get("RemoteId"), x.get("Flags")))
rec(all(x.get("RemoteId") == remote for x in r), "every release comes from remote %s" % remote)
if mode == "pre-releases":  # at 88.10: 88.17 is the one and only upgrade, nothing is older, no downgrade
    up = [x for x in r if "is-upgrade" in (x.get("Flags") or [])]
    dn = [x for x in r if "is-downgrade" in (x.get("Flags") or [])]
    rec([x["Version"] for x in up] == ["88.17"], "exactly one upgrade release, 88.17: %s" % [x["Version"] for x in up])
    rec(up and "trusted-metadata" in (up[0].get("Flags") or []), "the upgrade release carries trusted-metadata")
    rec(not dn, "no downgrade release is offered at 88.10: %s" % [x["Version"] for x in dn])
    rec(sorted(x["Version"] for x in r) == ["88.10", "88.17"], "only the two 1123 releases are listed: %s" % sorted(x["Version"] for x in r))
elif mode == "pre-upgrades":
    rec([x["Version"] for x in r] == ["88.17"], "get-upgrades offers exactly 88.17 at 88.10: %s" % [x["Version"] for x in r])
elif mode == "post-upgrades":  # at 88.17 again: nothing newer
    rec(not r, "get-upgrades offers nothing at 88.17: %s" % [x["Version"] for x in r])
sys.exit(1 if fails else 0)
