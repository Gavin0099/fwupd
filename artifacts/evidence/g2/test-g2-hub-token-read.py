#!/usr/bin/env python3
"""Offline tests for g2-hub-token-read.py. No real usbfs node or sysfs is touched.

Run:       python3 test-g2-hub-token-read.py
Mutation:  python3 test-g2-hub-token-read.py --mutants
TOOL=<path> selects the tool under test (used by the mutation run).
"""
import contextlib
import ctypes
import errno
import importlib.util
import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.environ.get("TOOL", os.path.join(HERE, "g2-hub-token-read.py"))
spec = importlib.util.spec_from_file_location("tok", TOOL)
tok = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tok)


def str_desc(ascii_bytes):
    body = ascii_bytes.decode("latin-1").encode("utf-16-le")
    return bytes([len(body) + 2, 3]) + body


REPLIES = {
    0x0380: str_desc(b"GL 3.0 Hub"),
    0x0382: str_desc(b"0123456789abcdef0123456789abcde"),
    0x0383: str_desc(b"fedcba98765432100123456789abcde"),
}
WANT_REQS = [(0x80, 0x06, 0x0380, 0x0409, 64), (0x80, 0x06, 0x0382, 0x0409, 64),
             (0x80, 0x06, 0x0383, 0x0409, 64)]


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text + "\n")


def build_sysfs(root, hubs):
    """hubs: {sysfs_name: (pid, bcd, devnum)}"""
    for name, (pid, bcd, devnum) in hubs.items():
        base = os.path.join(root, name)
        for k, v in (("busnum", "1"), ("devnum", devnum), ("idVendor", "17ef"),
                     ("idProduct", pid), ("bcdDevice", bcd), ("bConfigurationValue", "1"),
                     ("authorized", "1"), ("speed", "480")):
            write(os.path.join(base, k), v)
    os.makedirs(os.path.join(root, "1-4:1.0"))


HUBS = {"1-4": ("1121", "8624", "53"), "1-4.1": ("1122", "8716", "54")}


class TokenTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.sysfs = os.path.join(self.tmp, "sys")
        self.dev = os.path.join(self.tmp, "dev")
        build_sysfs(self.sysfs, HUBS)
        for devnum in ("053", "054"):
            write(os.path.join(self.dev, "001", devnum), "node")
        self.out = os.path.join(self.tmp, "out")
        self.reqs = []
        self.mod = tok.load_frozen()

    def go(self, args, replies=None):
        replies = REPLIES if replies is None else replies

        def fake_ioctl(fd, req, arg=0, *a):
            self.reqs.append((arg.bRequestType, arg.bRequest, arg.wValue, arg.wIndex,
                              arg.wLength))
            reply = replies.get(arg.wValue, OSError(errno.EPIPE, "no reply"))
            if isinstance(reply, OSError):
                raise reply
            ctypes.memmove(arg.data, reply, len(reply))
            return len(reply)

        buf = io.StringIO()
        err = io.StringIO()
        with mock.patch.object(self.mod.fcntl, "ioctl", fake_ioctl), \
                contextlib.redirect_stdout(buf), contextlib.redirect_stderr(err):
            code = tok.main(args, mod=self.mod, sysfs_root=self.sysfs, dev_root=self.dev, out=buf)
        return code, buf.getvalue(), err.getvalue()

    def base(self, target="1121", name="1-4", *extra):
        return ["--target", target, "--sysfs-name", name] + list(extra)

    def result(self):
        with open(os.path.join(self.out, "result.txt")) as f:
            return f.read().splitlines()

    def test_dry_run_plans_three_reads_and_opens_nothing(self):
        code, out, _ = self.go(self.base())
        self.assertEqual(code, 0)
        self.assertEqual(out.count("planned:"), 3)
        self.assertIn("nothing opened", out)
        self.assertEqual(self.reqs, [])
        self.assertFalse(os.path.exists(self.out))

    def test_execute_1121_sends_exactly_the_three_reads(self):
        code, out, _ = self.go(self.base("1121", "1-4", "--execute", "--out", self.out))
        self.assertEqual(code, 0, out)
        self.assertEqual(self.reqs, WANT_REQS)
        res = self.result()
        self.assertEqual(len(res), 3)
        self.assertIn("text='GL 3.0 Hub'", res[0])
        self.assertIn("0123456789abcdef0123456789abcde", res[1])
        for f in ("snapshot-before.txt", "snapshot-after.txt"):
            self.assertTrue(os.path.exists(os.path.join(self.out, f)))

    def test_execute_1122(self):
        code, out, _ = self.go(self.base("1122", "1-4.1", "--execute", "--out", self.out))
        self.assertEqual(code, 0, out)
        self.assertEqual(self.reqs, WANT_REQS)

    def test_target_must_match_the_node(self):
        code, _, err = self.go(self.base("1122", "1-4", "--execute", "--out", self.out))
        self.assertEqual(code, 3)
        self.assertIn("idProduct", err)
        self.assertEqual(self.reqs, [])
        self.assertFalse(os.path.exists(self.out))

    def test_wrong_bcd_is_refused(self):
        write(os.path.join(self.sysfs, "1-4", "bcdDevice"), "8617")
        code, _, err = self.go(self.base("1121", "1-4", "--execute", "--out", self.out))
        self.assertEqual(code, 3)
        self.assertIn("bcdDevice", err)
        self.assertEqual(self.reqs, [])

    def test_bad_sysfs_name_is_refused(self):
        code, _, err = self.go(self.base("1121", "../etc", "--execute", "--out", self.out))
        self.assertEqual(code, 2)
        self.assertEqual(self.reqs, [])

    def test_stops_on_first_failed_read(self):
        replies = dict(REPLIES)
        replies[0x0382] = OSError(errno.EPIPE, "stall")
        code, out, _ = self.go(self.base("1121", "1-4", "--execute", "--out", self.out), replies)
        self.assertEqual(code, 5)
        self.assertEqual(self.reqs, WANT_REQS[:2])
        self.assertTrue(self.result()[-1].startswith("STOP 0382"))

    def test_non_string_reply_stops(self):
        replies = dict(REPLIES)
        replies[0x0380] = bytes([4, 1, 0x41, 0x00])
        code, _, _ = self.go(self.base("1121", "1-4", "--execute", "--out", self.out), replies)
        self.assertEqual(code, 6)
        self.assertEqual(self.reqs, WANT_REQS[:1])

    def test_undecodable_text_does_not_crash(self):
        replies = dict(REPLIES)
        replies[0x0382] = bytes([4, 3, 0x00, 0xD8])  # lone high surrogate
        code, out, _ = self.go(self.base("1121", "1-4", "--execute", "--out", self.out), replies)
        self.assertEqual(code, 0, out)
        self.assertEqual(self.reqs, WANT_REQS)
        self.assertIn("raw=0403" + "00d8", self.result()[1])

    def test_existing_out_dir_is_refused(self):
        os.makedirs(self.out)
        code, _, err = self.go(self.base("1121", "1-4", "--execute", "--out", self.out))
        self.assertEqual(code, 2)
        self.assertEqual(self.reqs, [])

    def test_execute_needs_out_and_timeout_range(self):
        self.assertEqual(self.go(self.base("1121", "1-4", "--execute"))[0], 2)
        self.assertEqual(self.go(self.base("1121", "1-4", "--timeout-ms", "50"))[0], 2)
        self.assertEqual(self.go(self.base("1121", "1-4", "--timeout-ms", "6000"))[0], 2)

    def test_unplanned_index_cannot_be_sent(self):
        self.go(self.base())  # configures the module
        with self.assertRaises(self.mod.Abort) as cm:
            self.mod.control_in(1, (0x80, 6, 0x0384, 0x0409, 64), self.mod.plan("token"), 1000)
        self.assertEqual(cm.exception.code, 5)
        with self.assertRaises(self.mod.Abort):
            self.mod.control_in(1, (0x40, 0x81, 0x0003, 0, 0), self.mod.plan("token"), 1000)

    def test_modified_frozen_tool_is_refused(self):
        with tempfile.TemporaryDirectory() as d:
            copy = os.path.join(d, "g2-1121-desc-read.py")
            shutil.copy(tok.FROZEN_TOOL, copy)
            with open(copy, "a") as f:
                f.write("\n# edited\n")
            with self.assertRaises(SystemExit) as cm:
                tok.load_frozen(copy)
            self.assertIn("REFUSED", str(cm.exception))

    def test_target_table_is_the_recorded_identity(self):
        self.assertEqual(tok.TARGETS["1121"],
                         {"idVendor": "17ef", "idProduct": "1121", "bcdDevice": "8624"})
        self.assertEqual(tok.TARGETS["1122"],
                         {"idVendor": "17ef", "idProduct": "1122", "bcdDevice": "8716"})
        self.assertEqual(tok.TOKEN_SET, (0x80, 0x82, 0x83))

    def test_real_cli_dry_run_on_bad_sysfs_name_aborts(self):
        r = subprocess.run([sys.executable, TOOL, "--target", "1121", "--sysfs-name", "zz"],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)


def run_mutants():
    src = open(TOOL).read()
    mutants = [
        ("0x81 added to the set", "TOKEN_SET = (0x80, 0x82, 0x83)", "TOKEN_SET = (0x80, 0x81, 0x82, 0x83)"),
        ("0x83 dropped", "TOKEN_SET = (0x80, 0x82, 0x83)", "TOKEN_SET = (0x80, 0x82)"),
        ("0x84 instead of 0x83", "TOKEN_SET = (0x80, 0x82, 0x83)", "TOKEN_SET = (0x80, 0x82, 0x84)"),
        ("1122 bcd wrong", '"idProduct": "1122", "bcdDevice": "8716"', '"idProduct": "1122", "bcdDevice": "8710"'),
        ("1121 bcd wrong", '"idProduct": "1121", "bcdDevice": "8624"', '"idProduct": "1121", "bcdDevice": "8617"'),
        ("frozen hash not checked", "if h.hexdigest() != FROZEN_TOOL_SHA256:", "if False:"),
        ("expected identity not applied", "mod.EXPECT = dict(TARGETS[target])", "pass"),
        ("strict decode kept", "mod.decode_string = tolerant", "pass"),
        ("execute forced off", "a.timeout_ms, a.execute, **roots", "a.timeout_ms, False, **roots"),
        ("execute forced on", "a.timeout_ms, a.execute, **roots", "a.timeout_ms, True, **roots"),
        ("timeout lower bound dropped", "if not 100 <= a.timeout_ms <= 5000", "if not a.timeout_ms <= 5000"),
        ("out not required", "(a.execute and not a.out)", "False"),
    ]
    survived = 0
    with tempfile.TemporaryDirectory() as d:
        shutil.copy(os.path.join(HERE, "g2-1121-desc-read.py"), d)
        for i, (name, old, new) in enumerate(mutants, 1):
            if src.count(old) != 1:
                print("M%02d %-34s NOT-APPLIED (pattern found %d times)" % (i, name, src.count(old)))
                survived += 1
                continue
            path = os.path.join(d, "m%d.py" % i)
            with open(path, "w") as f:
                f.write(src.replace(old, new))
            r = subprocess.run([sys.executable, os.path.abspath(__file__)],
                               env=dict(os.environ, TOOL=path), capture_output=True, text=True)
            first = [ln for ln in r.stderr.splitlines() if ln.startswith(("FAIL:", "ERROR:"))][:1]
            if r.returncode == 0:
                survived += 1
            print("M%02d %-34s %s %s" % (i, name, "KILLED" if r.returncode else "SURVIVED",
                                         first[0] if first else ""))
    print("%d of %d killed" % (len(mutants) - survived, len(mutants)))
    return 1 if survived else 0


if __name__ == "__main__":
    if "--mutants" in sys.argv:
        sys.exit(run_mutants())
    unittest.main(verbosity=1)
