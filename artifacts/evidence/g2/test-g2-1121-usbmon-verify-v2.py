#!/usr/bin/env python3
"""Offline tests for g2-1121-usbmon-verify-v2.py. No device, no usbfs, no sudo.

Run:       python3 test-g2-1121-usbmon-verify-v2.py
Mutation:  python3 test-g2-1121-usbmon-verify-v2.py --mutants
TOOL=<path> selects the verifier v2 under test (used by the mutation run).

Expected results come from the recorded evidence, not from the tool: the Run D capture must replay
to PASS in v2 and stay FAIL (170 problems, the saved list) in the frozen verifier; Run C must stay
PASS; every deviation class listed by the Owner must still FAIL.
"""
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, "..", "test-results")
TOOL = os.environ.get("TOOL", os.path.join(HERE, "g2-1121-usbmon-verify-v2.py"))
FROZEN = os.path.join(HERE, "g2-1121-desc-read.py")
RUN_D = os.path.join(RES, "g2desc1121d", "runD-usbmon.txt")
RUN_D_FAIL = os.path.join(RES, "g2desc1121d", "runD-verify-usbmon-FAIL.txt")
RUN_C = os.path.join(RES, "g2desc1122c", "runC-usbmon.txt")

spec = importlib.util.spec_from_file_location("v2", TOOL)
v2 = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v2)
fspec = importlib.util.spec_from_file_location("frozen", FROZEN)
frozen = importlib.util.module_from_spec(fspec)
fspec.loader.exec_module(frozen)

BUS, DEV = 1, 53
STEP = 704000  # us, the measured cadence


def with_reads():
    """The three planned identity reads, copied from the real Run D capture."""
    with open(RUN_D) as f:
        reads = [ln.rstrip("\n") for ln in f if " Ci:1:053:0 " in ln]
    assert len(reads) == 6, len(reads)
    return reads


def co(urb, ts, setup="23 03 0016 0204 0000 0", dev=DEV):
    return "%s %d S Co:%d:%03d:0 s %s" % (urb, ts, BUS, dev, setup)


def cc(urb, ts, status="0", length="0", dev=DEV):
    return "%s %d C Co:%d:%03d:0 %s %s" % (urb, ts, BUS, dev, status, length)


def led_pairs(n, sels=("02", "03"), port=4, start=1000000, step=STEP, dev=DEV):
    out, ts = [], start
    for i in range(n):
        urb = "ffff89b64779da%02x" % (i + 1)
        sel = sels[i % len(sels)]
        out.append(co(urb, ts, "23 03 0016 %s%02x 0000 0" % (sel, port), dev))
        out.append(cc(urb, ts + 150, dev=dev))
        ts += step
    return out


class Base(unittest.TestCase):
    def check(self, lines, set_name="identity", port=4, **kw):
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as t:
            t.write("\n".join(lines) + "\n")
        try:
            return v2.verify(t.name, BUS, DEV, set_name, port, FROZEN, **kw)[0]
        finally:
            os.unlink(t.name)

    def assertFail(self, lines, text, **kw):
        problems = self.check(lines, **kw)
        self.assertTrue(problems, "expected FAIL, got PASS")
        self.assertTrue(any(text in p for p in problems), "no %r in %r" % (text, problems[:3]))


class RealCaptures(Base):
    def test_run_d_replays_pass(self):
        problems, info = v2.verify(RUN_D, BUS, DEV, "identity", 4, FROZEN)
        self.assertEqual(problems, [])
        self.assertIn("background pairs removed: 85", info)
        self.assertIn("02=green x43", info)
        self.assertIn("03=off x42", info)

    def test_run_d_frozen_verifier_still_fails(self):
        problems = frozen.verify_usbmon(RUN_D, BUS, DEV, "identity")
        with open(RUN_D_FAIL) as f:
            saved = f.read().splitlines()
        self.assertEqual(len(problems), 170)
        self.assertEqual(problems, saved)

    def test_run_c_still_passes(self):
        problems, info = v2.verify(RUN_C, 1, 54, "identity", 4, FROZEN)
        self.assertEqual(problems, [])
        self.assertIn("background pairs removed: 0", info)

    def test_run_d_wrong_port_argument_fails(self):
        problems, _ = v2.verify(RUN_D, BUS, DEV, "identity", 5, FROZEN)
        self.assertTrue(problems)
        self.assertTrue(any("unexpected transfer Co" in p for p in problems))

    def test_run_d_other_set_fails(self):
        # only 0x86 is planned for "minimal": the 0x81 and 0x8A reads are unexpected
        problems, _ = v2.verify(RUN_D, BUS, DEV, "minimal", 4, FROZEN)
        self.assertTrue(any("unexpected request" in p for p in problems))


class Synthetic(Base):
    def test_reads_only_pass(self):
        self.assertEqual(self.check(with_reads()), [])

    def test_background_around_reads_pass(self):
        lines = led_pairs(4, start=1000000) + with_reads() + led_pairs(4, start=1000000 + 4 * STEP)
        self.assertEqual(self.check(lines), [])

    def test_alternation_may_start_with_off(self):
        self.assertEqual(self.check(with_reads() + led_pairs(4, sels=("03", "02"))), [])

    def test_other_device_traffic_ignored_like_frozen(self):
        other = led_pairs(2, port=5, dev=54)
        self.assertEqual(self.check(with_reads() + other), [])

    def test_missing_planned_read_fails(self):
        lines = [l for l in with_reads() if "038a" not in l]
        self.assertFail(lines + led_pairs(2), "planned reads not completed")

    def test_repeated_planned_read_fails(self):
        r = with_reads()
        self.assertFail(r + r[:2], "unexpected request")

    def test_other_port_fails(self):
        self.assertFail(with_reads() + led_pairs(2, port=5), "unexpected transfer Co")

    def test_port_zero_and_high_fail(self):
        self.assertFail(with_reads() + led_pairs(2, port=0), "unexpected transfer Co")
        self.assertFail(with_reads() + led_pairs(2, port=14), "unexpected transfer Co")

    def test_amber_selector_fails(self):
        self.assertFail(with_reads() + led_pairs(2, sels=("01", "03")), "unexpected transfer Co")

    def test_auto_selector_fails(self):
        self.assertFail(with_reads() + led_pairs(2, sels=("00", "03")), "unexpected transfer Co")

    def test_other_feature_value_fails(self):
        lines = with_reads() + [co("ffff89b64779dafa", 9000000, "23 03 0015 0204 0000 0"),
                                cc("ffff89b64779dafa", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_clear_feature_fails(self):
        lines = with_reads() + [co("ffff89b64779dafb", 9000000, "23 01 0016 0204 0000 0"),
                                cc("ffff89b64779dafb", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_vendor_reset_request_fails(self):
        lines = with_reads() + [co("ffff89b64779dafc", 9000000, "40 81 0003 0000 0000 0"),
                                cc("ffff89b64779dafc", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_vendor_isp_request_fails(self):
        lines = with_reads() + [co("ffff89b64779dafd", 9000000, "40 81 0001 0000 0000 0"),
                                cc("ffff89b64779dafd", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_hub_class_get_port_status_fails(self):
        lines = with_reads() + ["ffff89b64779dafe 9000000 S Ci:1:053:0 s a3 00 0000 0004 0004 4 <",
                                "ffff89b64779dafe 9000100 C Ci:1:053:0 0 4 = 01010000"]
        self.assertFail(lines, "unexpected request")

    def test_hub_class_get_hub_descriptor_fails(self):
        lines = with_reads() + ["ffff89b64779daff 9000000 S Ci:1:053:0 s a0 06 2900 0000 0009 9 <",
                                "ffff89b64779daff 9000100 C Ci:1:053:0 0 9 = 09290400"]
        self.assertFail(lines, "unexpected request")

    def test_hub_class_other_set_feature_fails(self):
        lines = with_reads() + [co("ffff89b64779dab0", 9000000, "23 03 0008 0004 0000 0"),
                                cc("ffff89b64779dab0", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_wlength_field_nonzero_with_zero_length_fails(self):
        lines = with_reads() + [co("ffff89b64779dab2", 9000000, "23 03 0016 0204 0001 0"),
                                cc("ffff89b64779dab2", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_nonzero_wlength_fails(self):
        lines = with_reads() + [co("ffff89b64779dab1", 9000000, "23 03 0016 0204 0001 1"),
                                cc("ffff89b64779dab1", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_failed_completion_fails(self):
        lines = with_reads() + led_pairs(2)
        lines[-1] = cc("ffff89b64779da02", 1704150, status="-71")
        self.assertFail(lines, "unexpected transfer Co")

    def test_completion_with_data_length_fails(self):
        lines = with_reads() + led_pairs(2)
        lines[-1] = cc("ffff89b64779da02", 1704150, length="4")
        self.assertFail(lines, "unexpected transfer Co")

    def test_missing_completion_fails(self):
        lines = with_reads() + led_pairs(2)[:-1]
        self.assertFail(lines, "unexpected transfer Co")

    def test_completion_with_foreign_urb_tag_fails(self):
        lines = with_reads() + led_pairs(2)
        lines[-1] = cc("ffff89b64779dabb", 1704150)
        self.assertFail(lines, "unexpected transfer Co")

    def test_orphan_completion_fails(self):
        lines = with_reads() + [cc("ffff89b64779dabc", 9000100)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_duplicate_submit_same_tag_fails(self):
        lines = with_reads() + [co("ffff89b64779dac0", 1000000), co("ffff89b64779dac0", 1704000),
                                cc("ffff89b64779dac0", 1704150)]
        self.assertFail(lines, "unexpected transfer Co")

    def test_repeated_selector_fails(self):
        self.assertFail(with_reads() + led_pairs(4, sels=("02", "02", "03", "02")),
                        "selector repeated")

    def test_too_fast_interval_fails(self):
        self.assertFail(with_reads() + led_pairs(4, step=100000), "interval")

    def test_too_slow_interval_fails(self):
        self.assertFail(with_reads() + led_pairs(4, step=900000), "interval")

    def test_interval_edges(self):
        self.assertEqual(self.check(with_reads() + led_pairs(4, step=600000)), [])
        self.assertEqual(self.check(with_reads() + led_pairs(4, step=800000)), [])
        self.assertFail(with_reads() + led_pairs(4, step=599000), "interval")
        self.assertFail(with_reads() + led_pairs(4, step=801000), "interval")

    def test_timestamps_going_backwards_fail(self):
        lines = with_reads() + led_pairs(2, start=5000000) + led_pairs(2, start=1000000)
        self.assertFail(lines, "not monotonic")

    def test_single_background_pair_has_no_cadence_to_check(self):
        self.assertEqual(self.check(with_reads() + led_pairs(1)), [])

    def token_reads(self, idxs=(0x80, 0x82, 0x83)):
        out, ts = [], 2000000
        for n, idx in enumerate(idxs):
            urb = "ffff89b64779e0%02x" % n
            out.append("%s %d S Ci:1:053:0 s 80 06 03%02x 0409 0040 64 <" % (urb, ts, idx))
            out.append("%s %d C Ci:1:053:0 0 22 = 16034700" % (urb, ts + 400))
            ts += 500
        return out

    def test_token_set_accepts_the_three_token_reads(self):
        self.assertEqual(self.check(self.token_reads() + led_pairs(4), set_name="token"), [])

    def test_token_set_missing_read_fails(self):
        self.assertFail(self.token_reads((0x80, 0x82)), "planned reads not completed",
                        set_name="token")

    def test_token_set_extra_index_fails(self):
        self.assertFail(self.token_reads((0x80, 0x82, 0x83, 0x84)), "unexpected request",
                        set_name="token")

    def test_token_set_rejects_identity_reads(self):
        self.assertFail(self.token_reads((0x81, 0x86, 0x8A)), "unexpected request",
                        set_name="token")

    def test_no_lines_for_target_fails(self):
        self.assertFail(led_pairs(2, dev=54), "no lines for bus")


class Cli(Base):
    def run_cli(self, *args, tool=None):
        cmd = [sys.executable, TOOL, "--capture", RUN_D, "--bus", "1", "--devnum", "53",
               "--set", "identity", "--indicator-port", "4", "--tool", tool or FROZEN] + list(args)
        return subprocess.run(cmd, capture_output=True, text=True)

    def test_exit_codes(self):
        r = self.run_cli()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("usbmon check v2: PASS", r.stdout)
        self.assertIn("a200426f7b58525729c2ca09432ba5bfcaa4a7768cf2a800c404ba24a794e048", r.stdout)
        r = subprocess.run([sys.executable, TOOL, "--capture", RUN_D, "--bus", "1", "--devnum",
                            "53", "--set", "identity", "--indicator-port", "5", "--tool", FROZEN],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 1)
        self.assertIn("usbmon check v2: FAIL", r.stdout)

    def test_modified_frozen_tool_is_refused(self):
        with tempfile.TemporaryDirectory() as d:
            copy = os.path.join(d, "g2-1121-desc-read.py")
            shutil.copy(FROZEN, copy)
            with open(copy, "a") as f:
                f.write("\n# edited\n")
            r = self.run_cli(tool=copy)
            self.assertEqual(r.returncode, 2)
            self.assertIn("hash mismatch", r.stderr)

    def test_bad_arguments_are_refused(self):
        r = self.run_cli("--min-interval-ms", "900")
        self.assertEqual(r.returncode, 2)


def run_mutants():
    src = open(TOOL).read()
    mutants = [
        ("selector set widened to amber", '{"02": "green", "03": "off"}',
         '{"01": "amber", "02": "green", "03": "off"}'),
        ("port not compared", 'want_idx = {sel + "%02x" % port for sel in SELECTORS}',
         'want_idx = {sel + tok_port for sel in SELECTORS for tok_port in ("04", "05")}'),
        ("completion status ignored", 'tok[4] == "0" and tok[5] == "0"', 'tok[5] == "0"'),
        ("completion length ignored", 'tok[4] == "0" and tok[5] == "0"', 'tok[4] == "0"'),
        ("wLength ignored", 'tok[9] == "0000" and tok[10] == "0"', 'tok[10] == "0"'),
        ("feature value ignored", "tok[5:8] == SET_FEATURE_REQ", "tok[5:7] == SET_FEATURE_REQ[:2]"),
        ("matched lines not removed", "drop = set(pair_of) | set(pair_of.values())", "drop = set()"),
        ("cadence result discarded", "problems = check_cadence(events, min_ms, max_ms)", "problems = []"),
        ("alternation not checked", "if s1 == s0:", "if False:"),
        ("lower interval bound dropped", "if not min_ms <= gap <= max_ms:", "if not gap <= max_ms:"),
        ("upper interval bound dropped", "if not min_ms <= gap <= max_ms:", "if not min_ms <= gap:"),
        ("monotonic check dropped", "if t1 < t0:", "if False:"),
        ("frozen hash not checked", "if got != FROZEN_TOOL_SHA256:", "if False:"),
        ("completion matched without submit", "elif ev == \"C\" and urb in pending",
         "elif ev == \"C\""),
    ]
    survived = 0
    with tempfile.TemporaryDirectory() as d:
        for i, (name, old, new) in enumerate(mutants, 1):
            if src.count(old) != 1:
                print("M%02d %-38s NOT-APPLIED (pattern found %d times)" % (i, name, src.count(old)))
                survived += 1
                continue
            path = os.path.join(d, "m%d.py" % i)
            with open(path, "w") as f:
                f.write(src.replace(old, new))
            r = subprocess.run([sys.executable, os.path.abspath(__file__)],
                               env=dict(os.environ, TOOL=path), capture_output=True, text=True)
            first = [l for l in r.stderr.splitlines() if l.startswith(("FAIL:", "ERROR:"))][:1]
            verdict = "KILLED" if r.returncode != 0 else "SURVIVED"
            if r.returncode == 0:
                survived += 1
            print("M%02d %-38s %s %s" % (i, name, verdict, first[0] if first else ""))
    print("%d of %d killed" % (len(mutants) - survived, len(mutants)))
    return 1 if survived else 0


if __name__ == "__main__":
    if "--mutants" in sys.argv:
        sys.exit(run_mutants())
    unittest.main(verbosity=1)
