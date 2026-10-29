#!/usr/bin/env python3
"""G2 hub token probe for 1121/1122 (DRAFT, not authorised to run on hardware).

Reads string descriptors 0x80, 0x82 and 0x83 with the frozen 1121 tool's own transfer, identity
and snapshot code (sha256 pinned). Only standard GET_DESCRIPTOR(STRING) control reads, no claim,
no reset, no class or vendor request. Without --execute nothing is opened (dry run).
"""
import argparse
import hashlib
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
FROZEN_TOOL = os.path.join(HERE, "g2-1121-desc-read.py")
FROZEN_TOOL_SHA256 = "a200426f7b58525729c2ca09432ba5bfcaa4a7768cf2a800c404ba24a794e048"
TARGETS = {
    "1121": {"idVendor": "17ef", "idProduct": "1121", "bcdDevice": "8624"},
    "1122": {"idVendor": "17ef", "idProduct": "1122", "bcdDevice": "8716"},
}
TOKEN_SET = (0x80, 0x82, 0x83)  # plugin: validate_token, USB2 dynamic tool string, fw info string


def load_frozen(path=FROZEN_TOOL):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        h.update(f.read())
    if h.hexdigest() != FROZEN_TOOL_SHA256:
        raise SystemExit("REFUSED: frozen tool hash mismatch %s" % h.hexdigest())
    spec = importlib.util.spec_from_file_location("frozen_tool", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def configure(mod, target):
    mod.EXPECT = dict(TARGETS[target])
    mod.SETS = {"token": TOKEN_SET}
    strict = mod.decode_string

    def tolerant(raw):
        try:
            return strict(raw)
        except UnicodeDecodeError:
            return raw[2:raw[0]].decode("utf-16-le", errors="backslashreplace")

    mod.decode_string = tolerant  # a non-text 0x82/0x83 payload must not crash the run


def main(argv=None, mod=None, **roots):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--target", choices=sorted(TARGETS), required=True)
    ap.add_argument("--sysfs-name", required=True, help="e.g. 1-4 for 1121, 1-4.1 for 1122")
    ap.add_argument("--out", help="new result directory (required with --execute)")
    ap.add_argument("--timeout-ms", type=int, default=1000)
    ap.add_argument("--execute", action="store_true", help="really open the node and read")
    a = ap.parse_args(argv)
    if not 100 <= a.timeout_ms <= 5000 or (a.execute and not a.out):
        print("ABORT 2: timeout 100..5000, and --out with --execute", file=sys.stderr)
        return 2
    mod = mod or load_frozen()
    configure(mod, a.target)
    try:
        return mod.run(a.sysfs_name, "token", a.out, a.timeout_ms, a.execute, **roots)
    except mod.Abort as e:
        print("ABORT %d: %s" % (e.code, e), file=sys.stderr)
        return e.code


if __name__ == "__main__":
    sys.exit(main())
