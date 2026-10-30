#!/bin/bash
# P34WD-40 F09 (host part): metadata -> real hub mapping through the P34 daemon. OWNER-RUN, READ-ONLY.
#
# Question answered: when the local signed test remote "p34-test" (metadata hw.xml.gz, real P34 releases only,
# signed with the throw-away F04 test cert) is loaded, does the daemon offer to each REAL hub (1121, 1122, 1123)
# exactly the releases of its own CAB pair, and never a release of another hub?
# The metadata and its signature were built and engine-tested offline by g2-f09-offline.sh
# (artifacts/evidence/g2/runs/f09-*/); here the same metadata meets the real devices.
#
# What it does: starts the P34 `fwupd` daemon (bundle-f10-20261029, commit 82d1e2b1f) on a PRIVATE socket (no system
# D-Bus, host fwupd stays masked) with only the genesys plugin and the six P34 quirk entries, loads the local remote
# from files (`refresh <file> <sig> p34-test`, no network), then runs get-devices, get-remotes and, per hub,
# get-releases and get-upgrades. usbmon records every control transfer.
# What it does NOT do: no install, no activate, no firmware-dump, no erase/write, no reset, no download, no retry.
# The only fwupdmgr sub-commands possible are the whitelisted ones in fm().
# Enumeration (the plugin's setup) sends ISP_ENTER and CFI reads, as in the F10 run. Erase/write (HID 4083xxxx) and
# hub reset (HID 40810300) must stay at 0 and the USB topology must be unchanged.
#
# Not covered even when this passes: real LVFS release signing (the cert is a throw-away test cert), a real
# update/downgrade through the daemon, anything about the hub state after a write.
#
# Run in tmux on the SSH session, as the normal user (only the daemon, fwupdmgr and the usbmon reader use sudo):
#   tmux new -s p34-g2 ; echo "$TMUX"          # must be non-empty
#   bash g2-f09-host-mapping.sh --preflight-only    # reads only, nothing is sent to the dock, no tmux needed
#   bash g2-f09-host-mapping.sh                     # the read-only run (asks for F09-READONLY)
set -u

BUNDLE=/home/gene/p34run/bundle-f10-20261029
QUIRKS="$BUNDLE/quirks-f10"
CABS=/home/gene/p34-payloads/cab-c04
META=/home/gene/p34run/f09-20261030-093432/hw-metadata
REMOTE=p34-test
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
LOCK="$STATE/.g2-f09.lock"
PRE=0
[ "${1:-}" = "--preflight-only" ] && PRE=1

# sets N HUB_PATH HID_PATH HUB_PID HID_PID BCD (PIDs upper case as in the quirk files)
spec() {
        case "$1" in
        1121) N=1121 HUB_PATH=1-4 HID_PATH=1-4.6 HUB_PID=1121 HID_PID=F00F BCD=8624
                CABFILES="p34-L1-1121-86.17.cab p34-L1-1121-86.24.cab" ;;
        1122) N=1122 HUB_PATH=1-4.1 HID_PATH=1-4.1.5 HUB_PID=1122 HID_PID=4C41 BCD=8716
                CABFILES="p34-L2-1122-87.10.cab p34-L2-1122-87.16.cab" ;;
        1123) N=1123 HUB_PATH=1-4.1.2 HID_PATH=1-4.1.2.4 HUB_PID=1123 HID_PID=4C42 BCD=8817
                CABFILES="p34-L3-1123-88.10.cab p34-L3-1123-88.17.cab" ;;
        esac
}
HUBS="1121 1122 1123"

topo() {
        local d
        for d in /sys/bus/usb/devices/[0-9]*; do
                [ -f "$d/idVendor" ] || continue
                printf '%s %s:%s bcdDevice=%s\n' "$(basename "$d")" "$(cat "$d/idVendor")" \
                        "$(cat "$d/idProduct")" "$(cat "$d/bcdDevice" 2>/dev/null)"
        done | LC_ALL=C sort
}

die() { echo "ABORT: $*" >&2; exit 1; }

# Fail-closed: isolated only when the unit is inactive/failed AND masked AND no fwupd process.
daemon_isolated() {
        local st en
        st=$(systemctl is-active fwupd 2>&1)
        en=$(systemctl is-enabled fwupd 2>&1)
        case "$st" in inactive | failed) ;; *) return 1 ;; esac
        case "$en" in masked | masked-runtime) ;; *) return 1 ;; esac
        ps -C fwupd -o stat= | grep -qv '^Z' && return 1
        return 0
}
DAEMON_MSG="host fwupd daemon is not isolated (needs: inactive and masked, no fwupd process); the owner must isolate it first; the dock was not touched"

for c in flock python3 pgrep systemctl sha256sum awk; do command -v "$c" >/dev/null || die "$c is missing"; done
if [ "$PRE" = 0 ]; then
        [ -n "${TMUX:-}" ] || die "not inside tmux (run: tmux new -s p34-g2); the dock was not touched"
        exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
        flock -n 9 || die "another F09 run holds the lock $LOCK"
fi

MON=
BUS=
DAEMON_PIDFILE=
FINISHED=0
stop_daemon() {
        [ -n "$DAEMON_PIDFILE" ] && [ -s "$DAEMON_PIDFILE" ] || return 0
        local p
        p=$(cat "$DAEMON_PIDFILE")
        sudo -n kill -TERM "$p" 2>/dev/null
        for _ in $(seq 1 20); do
                sudo -n kill -0 "$p" 2>/dev/null || return 0
                sleep 1
        done
        sudo -n kill -KILL "$p" 2>/dev/null
}
on_exit() {
        stop_daemon
        [ -n "$MON" ] && sudo -n pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
        [ "$PRE" = 1 ] && [ -n "${OUT:-}" ] && rm -rf "$OUT"
        return 0
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ---- pre-flight: reads only, nothing is sent to the dock ----
( cd "$BUNDLE" && sha256sum -c SHA256SUMS.f10 ) >/dev/null 2>&1 || die "bundle checksum failed"
( cd "$META" && sha256sum -c SHA256SUMS ) >/dev/null 2>&1 || die "metadata checksum failed in $META"
[ -f "$BUNDLE/pki/fwupd/p34-f04-test.pem" ] || die "missing the F04 test certificate in the bundle"
[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
        || die "$QUIRKS holds unexpected files"
[ "$(grep -c '^\[USB' "$QUIRKS/genesys.quirk")" = 6 ] || die "$QUIRKS/genesys.quirk must hold exactly 6 entries"
for p in 1121 1122 1123; do
        awk -v h="[USB\\\\VID_17EF&PID_$p]" '$0 == h { f = 1 } f && /^Flags/ { print; exit }' "$QUIRKS/genesys.quirk" | grep -q 'hid-transport' \
                || die "$QUIRKS/genesys.quirk: $p lacks hid-transport"
done
grep -q '^DisabledPlugins=' "$BUNDLE/fwupd.conf" || die "fwupd.conf has no DisabledPlugins"
! tr ';=' '\n\n' <"$BUNDLE/fwupd.conf" | grep -qx genesys || die "fwupd.conf would disable the genesys plugin"
for h in $HUBS; do
        spec "$h"
        for f in $CABFILES; do
                [ -f "$CABS/$f" ] || die "missing CAB $CABS/$f"
                ( cd "$CABS" && cat SHA256SUMS SHA256SUMS.restore SHA256SUMS.restore1121 2>/dev/null \
                        | sha256sum -c --ignore-missing 2>/dev/null | grep -qx "$f: OK" ) \
                        || die "CAB $f is not covered by a matching sha256 in $CABS/SHA256SUMS*"
        done
done

if [ "$PRE" = 1 ]; then
        OUT=$(mktemp -d /tmp/g2f09-preflight-XXXXXX)
else
        OUT=/home/gene/p34run/f09-host-mapping-$(date +%Y%m%d-%H%M%S)
        mkdir -p "$OUT" || die "cannot create $OUT"
fi
topo >"$OUT/topo-start.txt"
for h in $HUBS; do
        spec "$h"
        grep -q "^$HUB_PATH 17ef:${HUB_PID,,} bcdDevice=$BCD\$" "$OUT/topo-start.txt" \
                || die "hub $HUB_PATH is not 17ef:${HUB_PID,,} with bcdDevice $BCD (see $OUT/topo-start.txt)"
        grep -q "^$HID_PATH 17ef:${HID_PID,,} " "$OUT/topo-start.txt" || die "$HID_PATH is not 17ef:${HID_PID,,}"
done
daemon_isolated || die "$DAEMON_MSG"

if [ "$PRE" = 1 ]; then
        echo "preflight OK: bundle and metadata sha256, 6-entry quirk dir, six CAB sha256, the three hubs and HIDs at the expected sysfs paths and bcdDevice (86.24 / 87.16 / 88.17), host fwupd isolated. Nothing was sent to the dock."
        [ -n "${TMUX:-}" ] || echo "note: \$TMUX is empty; the real run requires tmux."
        exit 0
fi

echo "F09 host mapping: READ-ONLY. Starts the P34 daemon on a private socket with the genesys plugin only and the local remote $REMOTE (files, no network); enumeration sends ISP_ENTER and flash-ID reads to the three hubs (as the F10 run did). It sends NO erase, write, activate, install or reset. Whole-dock power cycle is the recovery if anything looks wrong."
read -r -p "Type F09-READONLY to run: " a
[ "$a" = "F09-READONLY" ] || die "not confirmed"

sudo -v || die "sudo failed"
BUS=$(cat /sys/bus/usb/devices/1-4/busnum)
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

WORK="$OUT/work"
SOCK="$WORK/fwupd.sock"
mkdir -p "$WORK/etc/fwupd/remotes.d" "$WORK/etc/pki/fwupd" "$WORK/etc/pki/fwupd-metadata" "$WORK/local" "$WORK/cache" "$WORK/state" \
        || die "cannot create $WORK"
cp "$BUNDLE/fwupd.conf" "$WORK/etc/fwupd/fwupd.conf" || die "cannot copy fwupd.conf"
cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$WORK/etc/pki/fwupd/" || die "cannot copy cert"
cp "$BUNDLE/pki/fwupd/p34-f04-test.pem" "$WORK/etc/pki/fwupd-metadata/" || die "cannot copy cert (metadata)"
cat >"$WORK/etc/fwupd/remotes.d/$REMOTE.conf" <<EOF
[fwupd Remote]
Enabled=true
Title=P34 F09 local test remote
Keyring=jcat
MetadataURI=http://127.0.0.1:18091/hw.xml.gz
FirmwareBaseURI=http://127.0.0.1:18091
ApprovalRequired=false
EOF
echo "bundle=$BUNDLE fwupd=$(sha256sum "$BUNDLE/fwupd" | cut -c1-64) meta=$META script=$(sha256sum "$0" | cut -c1-64) bus=$BUS" >"$OUT/run-info.txt"

# only these fwupdmgr invocations are possible
fm() {
        case "$1" in
        --version | get-plugins | get-devices | get-remotes) ;;
        refresh)
                [ "$#" = 5 ] && [ "$2" = "--force" ] && [ "$3" = "$META/hw.xml.gz" ] \
                        && [ "$4" = "$META/hw.good.jcat" ] && [ "$5" = "$REMOTE" ] || { echo "refused: $*" >&2; return 2; } ;;
        get-releases | get-upgrades)
                [ "$#" -ge 2 ] || return 2
                case "$2" in *[!0-9a-f]* | "") echo "refused device id: $2" >&2; return 2 ;; esac
                [ "${#2}" = 40 ] || { echo "refused device id length: $2" >&2; return 2; } ;;
        *) echo "refused fwupdmgr sub-command: $1" >&2; return 2 ;;
        esac
        sudo env FWUPD_DBUS_SOCKET="$SOCK" LD_LIBRARY_PATH="$BUNDLE/lib" \
                timeout 120 "$BUNDLE/fwupdmgr" "$@" </dev/null
}

topo >"$OUT/topo-before.txt"
diff -q "$OUT/topo-start.txt" "$OUT/topo-before.txt" >/dev/null || die "topology changed after the pre-flight; dock not touched"
daemon_isolated || die "$DAEMON_MSG"

# whole bus, control URBs only: interrupt data of other devices (keystrokes) never reaches the disk
sudo sh -c "exec timeout 300 cat $USBMON/${BUS}u" | awk '$4 ~ /^C[io]:/ { print; fflush() }' >"$OUT/usbmon-ctl.txt" &
MON=$!
sleep 2
kill -0 "$MON" 2>/dev/null && pgrep -f "cat $USBMON/${BUS}u" >/dev/null \
        || die "usbmon capture is not running; dock not touched"

DAEMON_PIDFILE="$OUT/daemon.pid"
echo "daemon-start $(date -Is)" >"$OUT/steps.txt"
sudo sh -c 'echo $$ >"$0"; exec "$@"' "$DAEMON_PIDFILE" \
        env FWUPD_DBUS_SOCKET="$SOCK" FWUPD_POLKIT_NOCHECK=1 FWUPD_SYSCONFDIR="$WORK/etc" \
        FWUPD_LOCALSTATEDIR="$WORK/local" FWUPD_DATADIR_QUIRKS="$QUIRKS" \
        CACHE_DIRECTORY="$WORK/cache" STATE_DIRECTORY="$WORK/state" \
        LD_LIBRARY_PATH="$BUNDLE/lib" "$BUNDLE/fwupd" -vv >"$OUT/daemon.log" 2>&1 &
READY=0
for _ in $(seq 1 120); do
        grep -q 'ready for requests' "$OUT/daemon.log" 2>/dev/null && { READY=1; break; }
        grep -q 'Failed to load daemon' "$OUT/daemon.log" 2>/dev/null && break
        sleep 1
done
echo "daemon-ready=$READY $(date -Is)" >>"$OUT/steps.txt"

# the device id of the genesys device with the given PID in get-devices.json ("" when not exactly one)
devid() {
        python3 - "$OUT/get-devices.json" "$1" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    print(""); sys.exit(0)
w = "USB\\VID_17EF&PID_" + sys.argv[2]
c = [x for x in d.get("Devices", []) if x.get("Plugin") == "genesys" and any(i.upper().startswith(w) for i in x.get("InstanceIds", []))]
print(c[0]["DeviceId"] if len(c) == 1 else "")
PY
}

if [ "$READY" = 1 ]; then
        fm --version >"$OUT/fwupdmgr-version.txt" 2>&1
        fm get-plugins >"$OUT/get-plugins.txt" 2>&1
        fm get-devices --json >"$OUT/get-devices.json" 2>"$OUT/get-devices.err"
        echo "get-devices-rc=$?" >>"$OUT/steps.txt"
        fm get-remotes --json >"$OUT/get-remotes-before.json" 2>"$OUT/get-remotes-before.err"
        fm refresh --force "$META/hw.xml.gz" "$META/hw.good.jcat" "$REMOTE" >"$OUT/refresh.txt" 2>&1
        echo "refresh-rc=$?" >>"$OUT/steps.txt"
        fm get-remotes --json >"$OUT/get-remotes-after.json" 2>"$OUT/get-remotes-after.err"
        for h in $HUBS; do
                id=$(devid "$h")
                echo "device-id-$h=${id:-NONE}" >>"$OUT/steps.txt"
                [ -n "$id" ] || continue
                fm get-releases "$id" --json >"$OUT/releases-$h.json" 2>"$OUT/releases-$h.err"
                echo "get-releases-$h-rc=$?" >>"$OUT/steps.txt"
                fm get-upgrades "$id" --json >"$OUT/upgrades-$h.json" 2>"$OUT/upgrades-$h.err"
                echo "get-upgrades-$h-rc=$?" >>"$OUT/steps.txt"
        done
fi

stop_daemon
echo "daemon-stopped $(date -Is)" >>"$OUT/steps.txt"
# the dock must look like before: wait until the topology equals the start in 3 consecutive reads, at most 40 s
ok=0
for _ in $(seq 1 20); do
        topo >"$OUT/topo-after.txt"
        if diff -q "$OUT/topo-start.txt" "$OUT/topo-after.txt" >/dev/null; then ok=$((ok + 1)); else ok=0; fi
        [ "$ok" -ge 3 ] && break
        sleep 2
done
sleep 1
sudo pkill -f "cat $USBMON/${BUS}u" 2>/dev/null
MON=
sudo chown -R "$(id -u):$(id -g)" "$OUT" 2>/dev/null

awk '$3 == "S" && $4 ~ /^Co:/ { print $6, $7, $8 }' "$OUT/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$OUT/co-requests.txt"
awk '$3 == "S" && $4 ~ /^Co:/ && $6 == "21" && $7 == "09" { print $13 $14 }' "$OUT/usbmon-ctl.txt" | sort | uniq -c | sort -rn >"$OUT/hid-set-report-heads.txt"
pc() { awk -v re="$1" '$2 ~ re { n += $1 } END { print n + 0 }' "$OUT/hid-set-report-heads.txt"; }
N4083=$(pc '^4083')
NENTER=$(pc '^40810100')
NRESET=$(pc '^40810300')
NHEADS=$(wc -l <"$OUT/hid-set-report-heads.txt")

cat >"$OUT/check.py" <<'EOF'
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
EOF
python3 "$OUT/check.py" "$OUT" >"$OUT/check.txt" 2>&1
CHECK_RC=$?

topo >"$OUT/topo-final.txt"
TOPO_OK=1
diff -q "$OUT/topo-start.txt" "$OUT/topo-final.txt" >/dev/null || TOPO_OK=0
DAEMON_OK=0
[ "$READY" = 1 ] && DAEMON_OK=1
[ "$READY" = 1 ] && grep -qE 'Failed to load daemon' "$OUT/daemon.log" && DAEMON_OK=0

pass=1
[ "$DAEMON_OK" = 1 ] && [ "$CHECK_RC" = 0 ] && [ "$TOPO_OK" = 1 ] && [ "$N4083" = 0 ] && [ "$NRESET" = 0 ] && pass=0
{
        echo "F09 host mapping verdict: $([ "$pass" = 0 ] && echo PASS || echo FAIL)  $(date -Is)"
        echo "out=$OUT"
        echo "daemon ready on the private socket: $([ "$DAEMON_OK" = 1 ] && echo yes || echo NO)"
        echo "metadata -> real hub mapping (check.txt): $([ "$CHECK_RC" = 0 ] && echo all checks passed || echo SOME FAILED)"
        sed 's/^/    /' "$OUT/check.txt"
        echo "topology after = before (3 stable reads): $([ "$TOPO_OK" = 1 ] && echo yes || echo NO, see topo-final.txt)"
        echo "HID SET_REPORT: ISP_ENTER $NENTER (informational), reset 40810300 $NRESET (expected 0), erase/write 4083xxxx $N4083 (expected 0), distinct heads $NHEADS"
        if [ "$pass" = 0 ]; then
                echo "What this shows: the daemon's engine, with the signed local metadata, offers each real hub exactly its own two CABs and nothing of another hub; no hub received a write."
        else
                echo "What this shows: nothing about the mapping; see the FAIL lines and daemon.log. Write check still applies: erase/write $N4083, reset $NRESET."
        fi
        echo "NOT claimed: real LVFS release signing (test cert); an install, upgrade or downgrade through the daemon; any state after a write."
} | tee "$OUT/F09-HOST-VERDICT.txt"
FINISHED=1
exit "$pass"
