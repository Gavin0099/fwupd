#!/usr/bin/env python3
"""G2 1121/1122 descriptor-read usbmon verifier v2 (offline; no device access).

The frozen verifier (verify_usbmon() in g2-1121-desc-read.py) is NOT changed and its verdict on the
Run D capture (FAIL) stays the recorded result. This file adds one narrow background class on top of
it and replays the frozen verifier over what is left:

  Known background = kernel hub LED traffic, i.e. SetPortFeature(PORT_INDICATOR) sent to the target
  hub for ONE downstream port (--indicator-port), exactly
      Co:<bus>:<devnum>:0  s 23 03 0016 <SEL><PORT> 0000 0      with SEL in {02 green, 03 off}
  answered by a completion with status 0 and length 0 (same URB tag), where the requests of the whole
  capture alternate 02/03 and are 600..800 ms apart (--min-interval-ms/--max-interval-ms).

Everything else stays in the line stream and is judged by the frozen verifier, so any other hub class
request, any vendor request, any other port or selector, a failed or missing completion, a
repeated selector or a wrong cadence ends in FAIL.

Usage:
  g2-1121-usbmon-verify-v2.py --capture FILE --bus N --devnum N --set minimal|identity \
      --indicator-port P [--tool PATH] [--min-interval-ms 600] [--max-interval-ms 800]
Exit 0 = PASS, 1 = FAIL (problems listed), 2 = refused (bad arguments, tool hash mismatch).
"""
import argparse
import hashlib
import importlib.util
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
FROZEN_TOOL = os.path.join(HERE, "g2-1121-desc-read.py")
# sha256 of the frozen 1121 tool that carries the verifier being replayed
FROZEN_TOOL_SHA256 = "a200426f7b58525729c2ca09432ba5bfcaa4a7768cf2a800c404ba24a794e048"
SELECTORS = {"02": "green", "03": "off"}  # ch11.h: AUTO 0, AMBER 1, GREEN 2, OFF 3
SET_FEATURE_REQ = ["23", "03", "0016"]  # SetPortFeature(PORT_INDICATOR); wLength 0000 and length 0


class Refused(Exception):
    pass


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def load_frozen(path):
    got = sha256_file(path)
    if got != FROZEN_TOOL_SHA256:
        raise Refused("frozen tool hash mismatch: %s (want %s)" % (got, FROZEN_TOOL_SHA256))
    spec = importlib.util.spec_from_file_location("frozen_tool", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def split_background(lines, bus, devnum, port):
    """Return (kept_lines, indicator_events).

    A background pair is removed only when BOTH its submit and its completion match exactly.
    """
    tag = ":%d:%03d:0" % (bus, devnum)
    want_idx = {sel + "%02x" % port for sel in SELECTORS}
    pending = {}  # urb tag -> (line index, ts, selector)
    pair_of = {}  # submit line index -> completion line index
    events = []  # (ts_us, selector, completion ts)
    for i, ln in enumerate(lines):
        tok = ln.split()
        if len(tok) < 5 or tok[3] != "Co" + tag:
            continue
        urb, ts, ev = tok[0], tok[1], tok[2]
        if ev == "S" and tok[4] == "s" and len(tok) == 11 and tok[5:8] == SET_FEATURE_REQ \
                and tok[8] in want_idx and tok[9] == "0000" and tok[10] == "0" \
                and urb not in pending and ts.isdigit():
            pending[urb] = (i, int(ts), tok[8][:2])
        elif ev == "C" and urb in pending and len(tok) == 6 and tok[4] == "0" and tok[5] == "0" \
                and ts.isdigit():
            si, sts, sel = pending.pop(urb)
            pair_of[si] = i
            events.append((sts, sel, int(ts)))
    drop = set(pair_of) | set(pair_of.values())
    kept = [ln for i, ln in enumerate(lines) if i not in drop]
    return kept, events


def check_cadence(events, min_ms, max_ms):
    problems = []
    for n in range(1, len(events)):
        (t0, s0, _), (t1, s1, _) = events[n - 1], events[n]
        if t1 < t0:
            problems.append("indicator timestamps not monotonic at event %d" % (n + 1))
            continue
        if s1 == s0:
            problems.append("indicator selector repeated (%s,%s) at event %d" % (s0, s1, n + 1))
        gap = (t1 - t0) / 1000.0
        if not min_ms <= gap <= max_ms:
            problems.append("indicator interval %.1f ms outside %.0f..%.0f ms at event %d"
                            % (gap, min_ms, max_ms, n + 1))
    return problems


def summarize(events):
    if not events:
        return "background pairs removed: 0"
    gaps = sorted((events[n][0] - events[n - 1][0]) / 1000.0 for n in range(1, len(events)))
    sels = {}
    for _, s, _ in events:
        sels[s] = sels.get(s, 0) + 1
    lat = max(c - s for s, _, c in events)
    out = ["background pairs removed: %d (selectors %s)" % (
        len(events), ", ".join("%s=%s x%d" % (k, SELECTORS[k], sels[k]) for k in sorted(sels)))]
    if gaps:
        out.append("interval ms: min %.1f median %.1f max %.1f" % (
            gaps[0], gaps[len(gaps) // 2], gaps[-1]))
    out.append("max submit-to-completion %d us (reported only)" % lat)
    return "; ".join(out)


def verify(capture, bus, devnum, set_name, port, tool_path=FROZEN_TOOL,
           min_ms=600.0, max_ms=800.0):
    """Return (problems, info). problems == [] means PASS."""
    mod = load_frozen(tool_path)
    mod.SETS.setdefault("token", (0x80, 0x82, 0x83))  # g2-hub-token-read.py plan
    with open(capture) as f:
        lines = f.read().splitlines()
    kept, events = split_background(lines, bus, devnum, port)
    problems = check_cadence(events, min_ms, max_ms)
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as t:
        t.write("\n".join(kept) + ("\n" if kept else ""))
        tmp = t.name
    try:
        problems += mod.verify_usbmon(tmp, bus, devnum, set_name)
    finally:
        os.unlink(tmp)
    return problems, summarize(events)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--capture", required=True)
    ap.add_argument("--bus", type=int, required=True)
    ap.add_argument("--devnum", type=int, required=True)
    ap.add_argument("--set", choices=("minimal", "identity", "token"), required=True)
    ap.add_argument("--indicator-port", type=int, required=True)
    ap.add_argument("--tool", default=FROZEN_TOOL)
    ap.add_argument("--min-interval-ms", type=float, default=600.0)
    ap.add_argument("--max-interval-ms", type=float, default=800.0)
    a = ap.parse_args(argv)
    try:
        if not 1 <= a.indicator_port <= 255:
            raise Refused("--indicator-port must be 1..255")
        if not 0 < a.min_interval_ms < a.max_interval_ms:
            raise Refused("bad interval window")
        problems, info = verify(a.capture, a.bus, a.devnum, a.set, a.indicator_port, a.tool,
                                a.min_interval_ms, a.max_interval_ms)
    except Refused as e:
        print("REFUSED: %s" % e, file=sys.stderr)
        return 2
    print("verifier v2 (frozen tool sha256 %s)" % FROZEN_TOOL_SHA256)
    print("capture sha256 %s" % sha256_file(a.capture))
    print(info)
    if problems:
        print("\n".join(problems))
        print("usbmon check v2: FAIL (%d problems)" % len(problems))
        return 1
    print("usbmon check v2: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
