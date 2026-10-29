#!/bin/bash
# P34WD-40 F10: daemon identification of the three Genesys hubs (1121, 1122, 1123) + CAB matching. READ-ONLY.
#
# What it does: starts the P34 `fwupd` daemon (bundle-f10-20261029, commit 82d1e2b1f) on a PRIVATE socket
# (no system D-Bus, the host fwupd stays masked), with only the genesys plugin and a quirk dir that holds
# only the six P34 entries. Then it runs `fwupdmgr --version`, `get-plugins`, `get-devices` and
# `get-details <cab>` for the six CABs, and stops the daemon. usbmon records every control transfer.
# What it does NOT do: no install, no activate, no firmware-dump, no erase/write, no retry. The only
# fwupdmgr sub-commands the script can run are the four above (whitelist in fm()).
# Enumeration (the plugin's setup) sends ISP_ENTER and CFI reads, exactly like the earlier
# `fwupdtool get-devices` runs. That is expected and reported; erase/write (HID 4083xxxx) and hub
# reset (HID 40810300) must be 0 and the USB topology must be unchanged.
#
# Run in tmux on the SSH session, as the normal user (only the daemon, fwupdmgr and the usbmon reader use sudo):
#   tmux new -s p34-g2 ; echo "$TMUX"        # must be non-empty
#   bash g2-f10-daemon-identify.sh --preflight-only   # reads only, nothing is sent to the dock, no tmux needed
#   bash g2-f10-daemon-identify.sh                    # the read-only run (asks for F10-READONLY)
set -u

BUNDLE=/home/gene/p34run/bundle-f10-20261029
QUIRKS="$BUNDLE/quirks-f10"
CABS=/home/gene/p34-payloads/cab-c04
USBMON=/sys/kernel/debug/usb/usbmon
STATE=/home/gene/p34run
LOCK="$STATE/.g2-f10.lock"
PRE=0
[ "${1:-}" = "--preflight-only" ] && PRE=1

# sets N HUB_PATH HID_PATH HUB_PID HID_PID BCD CABFILES (PIDs upper case as in the quirk files)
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
        # a defunct (zombie) process holds nothing; any other fwupd process is not isolated
        ps -C fwupd -o stat= | grep -qv '^Z' && return 1
        return 0
}
DAEMON_MSG="host fwupd daemon is not isolated (needs: inactive and masked, no fwupd process); the owner must isolate it first; the dock was not touched"

for c in flock python3 pgrep systemctl sha256sum awk; do command -v "$c" >/dev/null || die "$c is missing"; done
if [ "$PRE" = 0 ]; then
        [ -n "${TMUX:-}" ] || die "not inside tmux (run: tmux new -s p34-g2); the dock was not touched"
        exec 9>"$LOCK" || die "cannot open the lock file $LOCK"
        flock -n 9 || die "another F10 run holds the lock $LOCK"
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
        local rc=$?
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
[ "$(ls "$QUIRKS" | LC_ALL=C sort | tr '\n' ' ')" = "cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk " ] \
        || die "$QUIRKS holds unexpected files"
[ "$(grep -c '^\[USB' "$QUIRKS/genesys.quirk")" = 6 ] || die "$QUIRKS/genesys.quirk must hold exactly 6 entries"
for p in 1121 1122 1123; do
        awk -v h="[USB\\\\VID_17EF&PID_$p]" '$0 == h { f = 1 } f && /^Flags/ { print; exit }' "$QUIRKS/genesys.quirk" | grep -q 'hid-transport' \
                || die "$QUIRKS/genesys.quirk: $p lacks hid-transport (this run tests the 82d1e2b1f quirk)"
done
for h in $HUBS; do
        spec "$h"
        grep -q "^\[USB\\\\VID_17EF&PID_${HUB_PID}\]" "$QUIRKS/genesys.quirk" \
                && grep -q "^\[USB\\\\VID_17EF&PID_${HID_PID}\]" "$QUIRKS/genesys.quirk" \
                || die "genesys.quirk lacks the $HUB_PID / $HID_PID entry"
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
        OUT=$(mktemp -d /tmp/g2f10-preflight-XXXXXX)
else
        OUT=/home/gene/p34run/f10-get-devices-$(date +%Y%m%d-%H%M%S)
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
        echo "preflight OK: bundle sha256, 6-entry quirk dir, six CAB sha256, the three hubs and HIDs at the expected sysfs paths and bcdDevice (86.24 / 87.16 / 88.17), host fwupd isolated. Nothing was sent to the dock."
        [ -n "${TMUX:-}" ] || echo "note: \$TMUX is empty; the real run requires tmux."
        exit 0
fi

echo "F10: READ-ONLY. Starts the P34 daemon on a private socket with the genesys plugin only; enumeration sends ISP_ENTER and flash-ID reads to the three hubs (as the earlier get-devices runs did). It sends NO erase, write, activate, install or reset. Whole-dock power cycle is the recovery if anything looks wrong."
read -r -p "Type F10-READONLY to run: " a
[ "$a" = "F10-READONLY" ] || die "not confirmed"

sudo -v || die "sudo failed"
BUS=$(cat /sys/bus/usb/devices/1-4/busnum)
sudo test -r "$USBMON/${BUS}u" || die "usbmon not readable: sudo modprobe usbmon; sudo mount -t debugfs none /sys/kernel/debug"

WORK="$OUT/work"
SOCK="$WORK/fwupd.sock"
mkdir -p "$WORK/etc/fwupd" "$WORK/local" "$WORK/cache" "$WORK/state" || die "cannot create $WORK"
cp "$BUNDLE/fwupd.conf" "$WORK/etc/fwupd/fwupd.conf" || die "cannot copy fwupd.conf"
echo "bundle=$BUNDLE fwupd=$(sha256sum "$BUNDLE/fwupd" | cut -c1-64) script=$(sha256sum "$0" | cut -c1-64) bus=$BUS" >"$OUT/run-info.txt"

# only these four fwupdmgr invocations are possible
fm() {
        case "$1" in
        --version | get-plugins | get-devices) ;;
        get-details)
                [ "$#" -ge 2 ] || return 2
                case "$2" in "$CABS"/p34-L[123]-112[123]-*.cab) ;; *) echo "refused: $2" >&2; return 2 ;; esac ;;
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

if [ "$READY" = 1 ]; then
        fm --version >"$OUT/fwupdmgr-version.txt" 2>&1
        fm get-plugins >"$OUT/get-plugins.txt" 2>&1
        fm get-devices --json >"$OUT/get-devices.json" 2>"$OUT/get-devices.err"
        echo "get-devices-rc=$?" >>"$OUT/steps.txt"
        fm get-devices >"$OUT/get-devices.txt" 2>&1
        for h in $HUBS; do
                spec "$h"
                for f in $CABFILES; do
                        fm get-details "$CABS/$f" --json >"$OUT/details-$f.json" 2>"$OUT/details-$f.err"
                        echo "get-details-$f-rc=$?" >>"$OUT/steps.txt"
                done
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
HUBS = [  # pid, sysfs bcdDevice, cab files with the version each carries
    ("1121", "8624", [("p34-L1-1121-86.17.cab", "86.17"), ("p34-L1-1121-86.24.cab", "86.24")]),
    ("1122", "8716", [("p34-L2-1122-87.10.cab", "87.10"), ("p34-L2-1122-87.16.cab", "87.16")]),
    ("1123", "8817", [("p34-L3-1123-88.10.cab", "88.10"), ("p34-L3-1123-88.17.cab", "88.17")]),
]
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


devs = load("get-devices.json")
found = {}
if "Devices" not in devs:
    rec(False, "get-devices.json has no Devices: %s" % json.dumps(devs)[:200])
else:
    gen = [d for d in devs["Devices"] if d.get("Plugin") == "genesys"]
    rec(True, "get-devices: %d device(s) in total, %d with plugin genesys" % (len(devs["Devices"]), len(gen)))
    for pid, bcd, _ in HUBS:
        want = "USB\\VID_17EF&PID_" + pid
        cand = [d for d in gen if any(i.upper().startswith(want) for i in d.get("InstanceIds", []))]
        if len(cand) != 1:
            rec(False, "hub %s: %d genesys device(s) with instance id %s (need exactly 1); genesys devices: %s"
                % (pid, len(cand), want, [d.get("Name") for d in gen]))
            continue
        d = cand[0]
        found[pid] = d
        ver = d.get("Version")
        rec(ver == bcd[:2] + "." + bcd[2:], "hub %s: Version %r vs sysfs bcdDevice %s" % (pid, ver, bcd))
        flags = d.get("Flags", [])
        rec("updatable" in flags, "hub %s: Flags %s" % (pid, flags))
        rec(not d.get("Problems"), "hub %s: Problems %s" % (pid, d.get("Problems", [])))
        lines.append("INFO hub %s: DeviceId %s Guid %s" % (pid, d.get("DeviceId"), d.get("Guid")))

for pid, bcd, cabs in HUBS:
    for cab, cabver in cabs:
        det = load("details-%s.json" % cab)
        if "Devices" not in det or not det["Devices"]:
            rec(False, "%s: no usable get-details JSON: %s" % (cab, json.dumps(det)[:200]))
            continue
        cab_guids = set()
        cab_versions = set()
        for e in det["Devices"]:
            cab_guids |= set(e.get("Guid", []))
            for r in e.get("Releases", []):
                if "Version" in r:
                    cab_versions.add(r["Version"])
        rec(cab_versions == {cabver}, "%s: release version(s) %s, expected %s" % (cab, sorted(cab_versions), cabver))
        hit = [p for p, d in found.items() if cab_guids & set(d.get("Guid", []))]
        rec(hit == [pid], "%s: matches hub(s) %s, expected only [%s] (cab guid %s)" % (cab, hit, pid, sorted(cab_guids)))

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
        echo "F10 verdict: $([ "$pass" = 0 ] && echo PASS || echo FAIL)  $(date -Is)"
        echo "out=$OUT"
        echo "daemon ready on the private socket: $([ "$DAEMON_OK" = 1 ] && echo yes || echo NO)"
        echo "identification + CAB matching (check.txt): $([ "$CHECK_RC" = 0 ] && echo all checks passed || echo SOME FAILED)"
        sed 's/^/    /' "$OUT/check.txt"
        echo "topology after = before (3 stable reads): $([ "$TOPO_OK" = 1 ] && echo yes || echo NO, see topo-final.txt)"
        echo "HID SET_REPORT: ISP_ENTER $NENTER (informational), reset 40810300 $NRESET (expected 0), erase/write 4083xxxx $N4083 (expected 0), distinct heads $NHEADS"
        echo "What this shows: with hid-transport on all three hubs (82d1e2b1f quirk) the setup/enumeration of 1121, 1122 and 1123 works through the private daemon (Version = bcdDevice, updatable, no Problems). Setup only, no flash write."
        echo "NOT claimed: no firmware was written or verified; this does not show that an update through the daemon works (F04-F06)."
} | tee "$OUT/F10-VERDICT.txt"
FINISHED=1
exit "$pass"
