import json, re, sys

out, guid, ver, f02id = sys.argv[1:5]
fails = 0


def rec(ok, msg):
    global fails
    fails += 0 if ok else 1
    print(("PASS " if ok else "FAIL ") + msg)


plug = {}
cur = None
for ln in open(out + "/get-plugins.txt", errors="replace"):
    m = re.match(r"^([a-z0-9_]+):\s*$", ln)
    if m:
        cur = m.group(1)
        plug[cur] = ""
    elif cur:
        plug[cur] += ln
for p in ("uefi_capsule", "uefi_recovery"):
    rec(p in plug and "Disabled" in plug[p], "plugin %s is disabled" % p)
rec("genesys" in plug and "Disabled" not in plug["genesys"], "plugin genesys is enabled")
try:
    devs = json.load(open(out + "/get-devices-pre.json"))["Devices"]
except Exception as e:  # noqa: BLE001
    rec(False, "get-devices JSON unusable: %s" % e)
    sys.exit(1)
rec(not [d for d in devs if d.get("Plugin") in ("uefi_capsule", "uefi_recovery")], "no uefi_capsule / uefi_recovery device in the list")
for d in devs:
    print("INFO device %s %s %s %s" % (d.get("Plugin"), d.get("Name"), d.get("DeviceId"), d.get("Version")))
cand = [d for d in devs if guid in d.get("Guid", [])]
rec(len(cand) == 1, "exactly one device carries the 1123 GUID %s (found %d)" % (guid, len(cand)))
if len(cand) == 1:
    d = cand[0]
    rec(d.get("Plugin") == "genesys", "device plugin %r" % d.get("Plugin"))
    rec(d.get("Version") == ver, "device version %r (expected %s)" % (d.get("Version"), ver))
    rec("updatable" in d.get("Flags", []), "flags %s contain updatable" % d.get("Flags"))
    rec(not d.get("Problems"), "problems %s" % d.get("Problems", []))
    rec(re.fullmatch(r"[0-9a-f]{40}", d.get("DeviceId", "")) is not None, "DeviceId %s is a 40-hex id" % d.get("DeviceId"))
    print("INFO DeviceId %s (F02: %s, %s)" % (d.get("DeviceId"), f02id, "same" if d.get("DeviceId") == f02id else "different"))
    open(out + "/device-id.txt", "w").write(d.get("DeviceId", ""))
sys.exit(1 if fails else 0)
