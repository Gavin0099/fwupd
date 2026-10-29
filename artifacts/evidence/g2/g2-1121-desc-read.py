#!/usr/bin/env python3
"""G2 1121 descriptor probe (DRAFT, not authorised to run on hardware).

Sends only standard GET_DESCRIPTOR(STRING) control reads through usbfs
USBDEVFS_CONTROL. Opens the usbfs node but never claims an interface, detaches a
driver, resets, selects a configuration, or sends a class/vendor request.
Without --execute nothing is opened (dry run).
"""
import argparse
import ctypes
import fcntl
import os
import re
import sys

SYSFS_ROOT = "/sys/bus/usb/devices"
DEV_ROOT = "/dev/bus/usb"
EXPECT = {"idVendor": "17ef", "idProduct": "1121", "bcdDevice": "8624"}
BM_REQUEST_TYPE = 0x80  # device-to-host, standard, device recipient
GET_DESCRIPTOR = 0x06
DT_STRING = 0x03
LANGID = 0x0409
STR_LEN = 64
SETS = {"minimal": (0x86,), "identity": (0x81, 0x86, 0x8A)}
SNAP_ATTRS = ("busnum", "devnum", "idVendor", "idProduct", "bcdDevice",
              "bConfigurationValue", "authorized", "speed")
CODESIGN = {"0": "unsupported", "1": "scaler", "2": "fw", "3": "master",
            "4": "reserved", "5": "hw"}
HID_ISP = {"0": "unsupported", "1": "support", "2": "codesign-n-reset"}


class CtrlTransfer(ctypes.Structure):
    _fields_ = [("bRequestType", ctypes.c_uint8), ("bRequest", ctypes.c_uint8),
                ("wValue", ctypes.c_uint16), ("wIndex", ctypes.c_uint16),
                ("wLength", ctypes.c_uint16), ("timeout", ctypes.c_uint32),
                ("data", ctypes.c_void_p)]


# _IOWR('U', 0, struct usbdevfs_ctrltransfer)
USBDEVFS_CONTROL = (3 << 30) | (ctypes.sizeof(CtrlTransfer) << 16) | (ord("U") << 8) | 0


class Abort(Exception):
    def __init__(self, code, msg):
        super().__init__(msg)
        self.code = code


def plan(set_name):
    return [(BM_REQUEST_TYPE, GET_DESCRIPTOR, (DT_STRING << 8) | idx, LANGID, STR_LEN)
            for idx in SETS[set_name]]


def read_attr(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return None


def identify(name, sysfs_root):
    if not re.fullmatch(r"\d+-\d+(\.\d+)*", name):
        raise Abort(2, "bad sysfs name %r" % name)
    base = os.path.join(sysfs_root, name)
    for key, want in EXPECT.items():
        value = read_attr(os.path.join(base, key))
        if value != want:
            raise Abort(3, "%s=%r, expected %r" % (key, value, want))
    busnum = read_attr(os.path.join(base, "busnum"))
    devnum = read_attr(os.path.join(base, "devnum"))
    if busnum is None or devnum is None or not busnum.isdigit() or not devnum.isdigit():
        raise Abort(3, "busnum/devnum unreadable")
    if name.split("-")[0] != busnum:
        raise Abort(3, "busnum %s does not match %s" % (busnum, name))
    return int(busnum), int(devnum)


def snapshot(name, sysfs_root):
    bus, _, path = name.partition("-")
    pat = re.compile(r"%s-%s([.:].*)?" % (re.escape(bus), re.escape(path.split(".")[0])))
    lines = []
    for entry in sorted(os.listdir(sysfs_root)):
        if not pat.fullmatch(entry):
            continue
        d = os.path.join(sysfs_root, entry)
        attrs = " ".join("%s=%s" % (a, read_attr(os.path.join(d, a))) for a in SNAP_ATTRS)
        drv = os.path.join(d, "driver")
        drv_name = os.path.basename(os.readlink(drv)) if os.path.islink(drv) else "-"
        lines.append("%s %s driver=%s" % (entry, attrs, drv_name))
    return lines


def control_in(fd, req, allowed, timeout_ms):
    """The only place that talks to the device."""
    if req not in allowed:
        raise Abort(5, "request %r is not in the plan" % (req,))
    bm, br, wv, wi, wl = req
    buf = ctypes.create_string_buffer(wl)
    ct = CtrlTransfer(bm, br, wv, wi, wl, timeout_ms, ctypes.addressof(buf))
    n = fcntl.ioctl(fd, USBDEVFS_CONTROL, ct)
    return bytes(buf.raw[:n])


def decode_string(raw):
    if len(raw) < 2 or raw[1] != DT_STRING or raw[0] > len(raw) or raw[0] % 2:
        raise Abort(6, "not a string descriptor: %s" % raw.hex())
    return raw[2:raw[0]].decode("utf-16-le")


def parse_vendor(text):
    if len(text) < 31:
        return "vendor-support string too short (%d chars); plugin would ignore it" % len(text)
    return "version=%s codesign_check=%s(%s) hid_isp=%s(%s)" % (
        text[0:2], text[10], CODESIGN.get(text[10], "?"), text[15], HID_ISP.get(text[15], "?"))


def run(name, set_name, out_dir, timeout_ms, execute, sysfs_root=SYSFS_ROOT,
        dev_root=DEV_ROOT, out=sys.stdout):
    reqs = plan(set_name)
    for r in reqs:
        out.write("planned: bm=%02x req=%02x wValue=%04x wIndex=%04x wLength=%d\n" % r)
    bus, devnum = identify(name, sysfs_root)
    before = snapshot(name, sysfs_root)
    if not execute:
        out.write("dry run: identity ok (bus %d dev %d), nothing opened\n" % (bus, devnum))
        return 0
    try:
        os.makedirs(out_dir)  # refuses an existing directory
    except OSError as e:
        raise Abort(2, "cannot create %s: %s" % (out_dir, e))
    node = os.path.join(dev_root, "%03d" % bus, "%03d" % devnum)
    results = []
    code = 0
    try:
        fd = os.open(node, os.O_RDWR)
    except OSError as e:
        raise Abort(4, "cannot open %s: %s" % (node, e))
    try:
        for req in reqs:
            if identify(name, sysfs_root) != (bus, devnum):
                code = 3
                results.append("STOP identity changed before %04x" % req[2])
                break
            try:
                raw = control_in(fd, req, reqs, timeout_ms)
                text = decode_string(raw)
            except OSError as e:
                code = 5
                results.append("STOP %04x: %s" % (req[2], e))
                break  # STOP-ON-FAILURE
            except Abort as e:
                code = e.code
                results.append("STOP %04x: %s" % (req[2], e))
                break  # STOP-ON-FAILURE
            line = "%04x raw=%s text=%r" % (req[2], raw.hex(), text)
            if req[2] & 0xFF == 0x86:
                line += " " + parse_vendor(text)
            results.append(line)
    finally:
        os.close(fd)
    after = snapshot(name, sysfs_root)
    if after != before and code == 0:
        code = 7
        results.append("STOP baseline changed")
    for fname, lines in (("result.txt", results), ("snapshot-before.txt", before),
                         ("snapshot-after.txt", after)):
        with open(os.path.join(out_dir, fname), "w") as f:
            f.write("\n".join(lines) + "\n")
    out.write("\n".join(results) + "\nexit %d\n" % code)
    return code


def verify_usbmon(path, bus, devnum, set_name):
    """Post-hoc check: the target device saw only the planned reads."""
    want = {"%04x" % r[2] for r in plan(set_name)}
    tag = ":%d:%03d:" % (bus, devnum)
    sent, submitted, done, problems, seen = {}, [], set(), [], 0
    with open(path) as f:
        for ln in f:
            tok = ln.split()
            if len(tok) < 5 or tag not in tok[3]:
                continue
            seen += 1
            ev, typ = tok[2], tok[3].split(":")[0]
            if typ == "Ii":
                continue  # kernel hub-status polling
            if typ != "Ci":
                problems.append("unexpected transfer %s: %s" % (typ, ln.strip()))
            elif ev == "S":
                if tok[4] != "s" or len(tok) < 11:
                    problems.append("unparsable setup: %s" % ln.strip())
                elif tok[5:11] == ["80", "06", tok[7], "0409", "0040", "64"] and tok[7][:2] == "03" \
                        and tok[7][2:] in {w[2:] for w in want} and tok[7] not in submitted:
                    sent[tok[0]] = tok[7]
                    submitted.append(tok[7])
                else:
                    problems.append("unexpected request: %s" % ln.strip())
            elif ev == "C":
                if tok[0] not in sent:
                    problems.append("completion without planned submit: %s" % ln.strip())
                elif tok[4] != "0" or len(tok) < 6 or int(tok[5]) <= 0:
                    problems.append("failed completion: %s" % ln.strip())
                else:
                    done.add(sent[tok[0]])
            else:
                problems.append("unexpected event: %s" % ln.strip())
    if seen == 0:
        problems.append("no lines for bus %d dev %03d" % (bus, devnum))
    missing = want - done
    if missing and not problems:
        problems.append("planned reads not completed: %s" % sorted(missing))
    return problems


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--sysfs-name", help="e.g. 1-4.1")
    ap.add_argument("--set", choices=sorted(SETS), default="minimal")
    ap.add_argument("--out", help="new result directory (required with --execute)")
    ap.add_argument("--timeout-ms", type=int, default=1000)
    ap.add_argument("--execute", action="store_true", help="really open the node and read")
    ap.add_argument("--verify-usbmon", metavar="FILE")
    ap.add_argument("--bus", type=int)
    ap.add_argument("--devnum", type=int)
    a = ap.parse_args(argv)
    try:
        if a.verify_usbmon:
            if a.bus is None or a.devnum is None:
                raise Abort(2, "--bus and --devnum are required")
            problems = verify_usbmon(a.verify_usbmon, a.bus, a.devnum, a.set)
            print("\n".join(problems) if problems else "usbmon check: PASS")
            return 1 if problems else 0
        if not a.sysfs_name or not 100 <= a.timeout_ms <= 5000 or (a.execute and not a.out):
            raise Abort(2, "need --sysfs-name, timeout 100..5000, and --out with --execute")
        return run(a.sysfs_name, a.set, a.out, a.timeout_ms, a.execute)
    except Abort as e:
        print("ABORT %d: %s" % (e.code, e), file=sys.stderr)
        return e.code


if __name__ == "__main__":
    sys.exit(main())
