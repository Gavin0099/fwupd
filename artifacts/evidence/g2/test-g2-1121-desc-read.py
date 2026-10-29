#!/usr/bin/env python3
"""Offline tests for g2-1121-desc-read.py. No real usbfs node or sysfs is touched.

Run:       python3 test-g2-1121-desc-read.py
Mutation:  python3 test-g2-1121-desc-read.py --mutants
TOOL=<path> selects the tool under test (used by the mutation run).
"""
import ctypes
import errno
import importlib.util
import io
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.environ.get("TOOL", os.path.join(HERE, "g2-1121-desc-read.py"))
spec = importlib.util.spec_from_file_location("tool", TOOL)
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

FAKE_FD = 999

# Payload 0x261..0x27f of the 88.10 image; Run #3 read the same string from live 1123.
VENDOR_ASCII = b"030010000000000" + b"1000" + b"\x00" + b"0" * 11


def str_desc(ascii_bytes):
    body = ascii_bytes.decode("latin-1").encode("utf-16-le")
    return bytes([len(body) + 2, 3]) + body


VENDOR_DESC = str_desc(VENDOR_ASCII)
STATIC_DESC = str_desc(b"8746610335235074661033523508716")
PROJECT_DESC = str_desc(b"LNV_P34WD40_L20")


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text + "\n")


def build_sysfs(root, pid="1121", bcd="8624", vid="17ef", devnum="53"):
    for name, p, b, d in (("1-4", pid, bcd, devnum), ("1-4.1", "1122", "8716", "54"),
                          ("1-4.1.2", "1123", "8817", "55")):
        base = os.path.join(root, name)
        for k, v in (("busnum", "1"), ("devnum", d), ("idVendor", vid), ("idProduct", p),
                     ("bcdDevice", b), ("bConfigurationValue", "1"), ("authorized", "1"),
                     ("speed", "480")):
            write(os.path.join(base, k), v)
    os.makedirs(os.path.join(root, "1-4:1.0"))


class Fake:
    """Replaces os.open/os.close/fcntl.ioctl for the fake fd only."""

    def __init__(self, replies, hook=None):
        self.replies, self.hook, self.ops, self.reqs = replies, hook, [], []

    def os_open(self, real, path, flags, *a, **k):
        if str(path).startswith("/dev/bus/usb"):
            raise AssertionError("real usbfs path opened: %s" % path)
        if str(path).startswith(self.devroot):
            self.ops.append(("open", path, flags))
            if isinstance(self.open_error, OSError):
                raise self.open_error
            return FAKE_FD
        return real(path, flags, *a, **k)

    def os_close(self, real, fd):
        if fd == FAKE_FD:
            self.ops.append(("close",))
            return None
        return real(fd)

    def ioctl(self, fd, req, arg=0, *a):
        if fd != FAKE_FD or not isinstance(arg, tool.CtrlTransfer):
            raise AssertionError("unexpected ioctl fd=%r req=%r" % (fd, req))
        rec = (req, arg.bRequestType, arg.bRequest, arg.wValue, arg.wIndex,
               arg.wLength, arg.timeout)
        self.ops.append(("ioctl",) + rec)
        self.reqs.append(rec)
        if self.hook:
            self.hook(len(self.reqs))
        reply = self.replies.get(arg.wValue, OSError(errno.EPIPE, "no reply scripted"))
        if isinstance(reply, OSError):
            raise reply
        ctypes.memmove(arg.data, reply, len(reply))
        return len(reply)


class ToolTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.sysfs = os.path.join(self.tmp, "sys")
        self.dev = os.path.join(self.tmp, "dev")
        os.makedirs(self.dev)
        self.out = os.path.join(self.tmp, "out")
        self.addCleanup(shutil.rmtree, self.tmp)

    def go(self, set_name="minimal", replies=None, execute=True, hook=None, open_error=None,
           out=None):
        build = getattr(self, "built", False)
        if not build:
            build_sysfs(self.sysfs)
        fake = Fake(replies if replies is not None else {0x0381: STATIC_DESC,
                                                         0x0386: VENDOR_DESC,
                                                         0x038A: PROJECT_DESC}, hook)
        fake.devroot, fake.open_error = self.dev, open_error
        real_open, real_close = os.open, os.close
        buf = io.StringIO()
        with mock.patch.object(os, "open", lambda p, f, *a, **k: fake.os_open(real_open, p, f, *a, **k)), \
                mock.patch.object(os, "close", lambda fd: fake.os_close(real_close, fd)), \
                mock.patch.object(tool.fcntl, "ioctl", fake.ioctl):
            try:
                code = tool.run("1-4", set_name, out or self.out, 1000, execute,
                                self.sysfs, self.dev, buf)
            except tool.Abort as e:
                code = e.code
        return code, fake, buf.getvalue()

    # request shape: expected values come from the USB 2.0 spec, not from the tool
    def test_ioctl_number_matches_kernel_header(self):
        if ctypes.sizeof(tool.CtrlTransfer) != 24:
            self.skipTest("not a 64-bit layout")
        self.assertEqual(tool.USBDEVFS_CONTROL, 0xC0185500)

    def test_minimal_sends_exactly_one_string_read(self):
        code, fake, out = self.go()
        self.assertEqual(code, 0, out)
        node = os.path.join(self.dev, "001", "053")
        self.assertEqual(fake.ops, [("open", node, os.O_RDWR),
                                    ("ioctl", 0xC0185500, 0x80, 0x06, 0x0386, 0x0409, 64, 1000),
                                    ("close",)])
        with open(os.path.join(self.out, "result.txt")) as f:
            result = f.read()
        self.assertIn("codesign_check=0(unsupported)", result)
        self.assertIn("hid_isp=1(support)", result)

    def test_identity_set_order(self):
        code, fake, _ = self.go("identity")
        self.assertEqual(code, 0)
        self.assertEqual([r[3] for r in fake.reqs], [0x0381, 0x0386, 0x038A])
        self.assertTrue(all(r[1:3] == (0x80, 0x06) and r[4:6] == (0x0409, 64) for r in fake.reqs))

    def test_dry_run_opens_nothing(self):
        code, fake, out = self.go(execute=False)
        self.assertEqual((code, fake.ops), (0, []))
        self.assertIn("dry run", out)
        self.assertFalse(os.path.exists(self.out))

    def test_request_outside_plan_is_refused(self):
        fake = Fake({})
        with mock.patch.object(tool.fcntl, "ioctl", fake.ioctl):
            with self.assertRaises(tool.Abort) as cm:
                tool.control_in(FAKE_FD, (0xC0, 0xA2, 0x9F02, 0, 3), tool.plan("minimal"), 1000)
        self.assertEqual((cm.exception.code, fake.ops), (5, []))

    def test_identity_mismatch_sends_nothing(self):
        for kw in ({"pid": "1122"}, {"bcd": "8716"}, {"vid": "0bda"}, {"bcd": "8610"}):
            with self.subTest(kw=kw):
                shutil.rmtree(self.sysfs, ignore_errors=True)
                build_sysfs(self.sysfs, **kw)
                self.built = True
                code, fake, _ = self.go()
                self.assertEqual((code, fake.ops), (3, []))
        self.built = False

    def test_bad_name_and_missing_node(self):
        build_sysfs(self.sysfs)
        for name, want in (("../x", 2), ("1-9.9", 3)):
            with self.subTest(name=name):
                with self.assertRaises(tool.Abort) as cm:
                    tool.identify(name, self.sysfs)
                self.assertEqual(cm.exception.code, want)

    def test_error_stops_without_retry(self):
        replies = {0x0381: STATIC_DESC, 0x0386: OSError(errno.ETIMEDOUT, "timeout")}
        code, fake, _ = self.go("identity", replies)
        self.assertEqual(code, 5)
        self.assertEqual([r[3] for r in fake.reqs], [0x0381, 0x0386])
        self.assertEqual(fake.ops[-1], ("close",))

    def test_non_string_reply_stops(self):
        replies = {0x0381: b"\x12\x01\x00\x02" + b"\x00" * 14, 0x0386: VENDOR_DESC}
        code, fake, _ = self.go("identity", replies)
        self.assertEqual((code, len(fake.reqs)), (6, 1))

    def test_baseline_change_after_read_is_reported(self):
        def hook(n):
            write(os.path.join(self.sysfs, "1-4", "authorized"), "0")
        code, fake, _ = self.go(hook=hook)
        self.assertEqual(code, 7)

    def test_child_hub_change_after_read_is_reported(self):
        def hook(n):
            write(os.path.join(self.sysfs, "1-4.1", "bConfigurationValue"), "0")
        code, fake, _ = self.go(hook=hook)
        self.assertEqual(code, 7)

    def test_identity_change_between_reads_stops(self):
        def hook(n):
            write(os.path.join(self.sysfs, "1-4", "devnum"), "60")
        code, fake, _ = self.go("identity", hook=hook)
        self.assertEqual((code, len(fake.reqs)), (3, 1))

    def test_existing_out_dir_refused_before_open(self):
        os.makedirs(self.out)
        code, fake, _ = self.go()
        self.assertEqual((code, fake.ops), (2, []))

    def test_open_denied_sends_nothing(self):
        code, fake, _ = self.go(open_error=PermissionError(errno.EACCES, "denied"))
        self.assertEqual(code, 4)
        self.assertEqual([o[0] for o in fake.ops], ["open"])

    def test_parse_vendor(self):
        self.assertEqual(tool.decode_string(VENDOR_DESC), VENDOR_ASCII.decode())
        self.assertIn("codesign_check=0(unsupported) hid_isp=1(support)",
                      tool.parse_vendor(tool.decode_string(VENDOR_DESC)))
        self.assertIn("hw", tool.parse_vendor("0300100000" + "5" + "0000" + "2" + "0" * 15))
        self.assertIn("too short", tool.parse_vendor("0300"))

    def test_static_source_has_one_ioctl_and_no_other_transport(self):
        with open(TOOL) as f:
            src = f.read()
        self.assertEqual(src.count("fcntl.ioctl("), 1)
        for bad in ("subprocess", "socket", "os.system", "CLAIMINTERFACE", "DISCONNECT",
                    "SETCONFIGURATION", "SETINTERFACE", "SUBMITURB", "os.write", "usb.core"):
            self.assertNotIn(bad, src)


GOOD = [
    "ffff8 1 S Ci:1:042:0 s 80 06 0386 0409 0040 64 <",
    "ffff8 2 C Ci:1:042:0 0 64 = 40033000 33003000",
    "ffff9 3 S Ii:1:042:1 -115:2048 4 <",
]


class UsbmonTest(unittest.TestCase):
    def check(self, lines, bus=1, dev=42, set_name="minimal"):
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as f:
            f.write("\n".join(lines) + "\n")
        self.addCleanup(os.unlink, f.name)
        return tool.verify_usbmon(f.name, bus, dev, set_name)

    def test_pass_and_other_device_ignored(self):
        self.assertEqual(self.check(GOOD + ["ffffa 4 S Co:1:043:0 s 40 81 0001 0000 0000 0"]), [])

    def test_unplanned_traffic_fails(self):
        for bad in ("ffff8 5 S Ci:1:042:0 s c0 a2 9f02 0000 0003 3 <",
                    "ffff8 5 S Co:1:042:0 s 40 81 0001 0000 0000 0",
                    "ffff8 5 S Ci:1:042:0 s 80 06 0300 0000 0004 4 <",
                    "ffff8 5 S Bo:1:042:2 -115 64 = 00",
                    "ffff8 5 S Ci:1:042:0 s 80 06 0386 0409 0040 64 <"):
            with self.subTest(bad=bad):
                self.assertTrue(self.check(GOOD + [bad]))

    def test_failed_missing_and_empty(self):
        self.assertTrue(self.check([GOOD[0], "ffff8 2 C Ci:1:042:0 -32 0"]))
        self.assertTrue(self.check([GOOD[0], "ffff8 2 C Ci:1:042:0 -71 4 = 00000000"]))
        self.assertTrue(self.check([GOOD[0]]))
        self.assertTrue(any("no lines" in p for p in self.check(GOOD, dev=44)))

    def test_identity_set_needs_all_reads(self):
        self.assertTrue(self.check(GOOD, set_name="identity"))


def run_mutants():
    with open(TOOL) as f:
        src = f.read()
    mutants = [
        ('BM_REQUEST_TYPE = 0x80', 'BM_REQUEST_TYPE = 0xC0'),
        ('GET_DESCRIPTOR = 0x06', 'GET_DESCRIPTOR = 0x08'),
        ('(ord("U") << 8) | 0', '(ord("U") << 8) | 20'),
        ('        if value != want:', '        if False:'),
        ('break  # STOP-ON-FAILURE', 'continue  # STOP-ON-FAILURE'),
        ('    if req not in allowed:', '    if False:'),
        ('    if not execute:', '    if False:'),
        ('    if after != before and code == 0:', '    if False:'),
        ('if typ == "Ii":', 'if typ in ("Ii", "Co"):'),
        ('    if seen == 0:', '    if False:'),
        ('tok[4] != "0" or len(tok) < 6', 'False'),
    ]
    survived = 0
    for i, (old, new) in enumerate(mutants, 1):
        assert old in src, "mutant %d pattern missing: %s" % (i, old)
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "g2-1121-desc-read.py")
            with open(path, "w") as f:
                f.write(src.replace(old, new))
            r = subprocess.run([sys.executable, os.path.abspath(__file__)],
                               env=dict(os.environ, TOOL=path), capture_output=True)
        killed = r.returncode != 0
        survived += not killed
        print("mutant %2d %-8s %s" % (i, "KILLED" if killed else "SURVIVED", old.strip()))
    print("%d of %d killed" % (len(mutants) - survived, len(mutants)))
    return 1 if survived else 0


if __name__ == "__main__":
    if "--mutants" in sys.argv:
        sys.exit(run_mutants())
    unittest.main()
