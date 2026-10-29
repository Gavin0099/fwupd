#!/bin/bash
# Mutation check for test-g2-1121-parse.c. Run test-g2-1121-parse.sh first (it prepares /tmp/g2parse
# in the container). Each mutant edits one line of a COPY of plugins/genesys/fu-genesys-usbhub-device.c
# inside the container; the worktree is never touched. The test includes that .c file, so a mutant
# changes the code under test. A mutant is KILLED when the test exits non-zero.
# Usage: test-g2-1121-parse-mutants.sh [container]
set -eu
C="${1:-fwupd-p40w-s5-ubuntu2404-20261005}"
docker exec -i "$C" python3 - <<'PY'
import os, re, shutil, subprocess, sys

SRC = "/tmp/g2parse/genesys/fu-genesys-usbhub-device.c"
BUILD = "/tmp/fwupd-s5-build"
orig = open(SRC).read()

MUTANTS = [
    ("M01 codesign threshold > to >=",
     "if (self->codesign_check > FU_GENESYS_VS_CODESIGN_CHECK_UNSUPPORTED) {",
     "if (self->codesign_check >= FU_GENESYS_VS_CODESIGN_CHECK_UNSUPPORTED) {"),
    ("M02 IC 3525 maps to GL3590",
     "self->spec.chip.model = ISP_MODEL_HUB_GL3525;",
     "self->spec.chip.model = ISP_MODEL_HUB_GL3590;"),
    ("M03 revision digit weight",
     "(10 * (project_ic_type[4] - '0'))",
     "(1 * (project_ic_type[4] - '0'))"),
    ("M04 PROJECT instance key renamed",
     'fu_device_add_instance_strup(FU_DEVICE(self), "PROJECT", guid);',
     'fu_device_add_instance_strup(FU_DEVICE(self), "PROJEKT", guid);'),
    ("M05 descriptor header skip 2 to 1",
     "buf += 2;\n\tbufsz -= 2;\n\tfor (gsize i = 0, j = 0;",
     "buf += 1;\n\tbufsz -= 1;\n\tfor (gsize i = 0, j = 0;"),
    ("M06 blank identity never detected",
     "if (g_ascii_isalnum(buf[i]))\n\t\t\treturn FALSE;",
     "if (TRUE)\n\t\t\treturn FALSE;"),
    ("M07 PROJECT equality ignored",
     "if (!g_bytes_equal(device_project, firmware_project)) {",
     "if (FALSE && !g_bytes_equal(device_project, firmware_project)) {"),
    ("M08 IC equality ignored",
     "if (g_strcmp0(device_mask_project_ic_type, firmware_mask_project_ic_type) != 0) {",
     "if (FALSE && g_strcmp0(device_mask_project_ic_type, firmware_mask_project_ic_type) != 0) {"),
    ("M09 device PROJECT length check ignored",
     "if (device_project_sz != GENESYS_USBHUB_PROJECT_TOOL_STRING_LENGTH) {",
     "if (FALSE && device_project_sz != GENESYS_USBHUB_PROJECT_TOOL_STRING_LENGTH) {"),
    ("M10 vendor parse offset 0 to 1",
     "fu_struct_genesys_ts_vendor_support_parse(buf, bufsz, 0, error);",
     "fu_struct_genesys_ts_vendor_support_parse(buf, bufsz, 1, error);"),
]

def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, cwd=BUILD)

# compile/link commands as in test-g2-1121-parse.sh
cc = sh("ninja -t commands plugins/genesys/libfu_plugin_genesys.a.p/fu-genesys-usbhub-device.c.o | tail -1").stdout.strip()
flags = re.sub(r" -MD -MQ \S+ -MF \S+", "", cc)
flags = re.sub(r" -o \S+ -c \S+", "", flags)
flags = re.sub(r"^cc ", "", flags)
link = sh("ninja -t commands plugins/genesys/genesys-self-test | tail -1").stdout.strip()
libs = re.sub(r"^.*genesys-self-test\.p/fu-self-test\.c\.o", "", link)
env = "LD_LIBRARY_PATH=%s/libfwupd:%s/libfwupdplugin:%s/subprojects/libxmlb/src" % (BUILD, BUILD, BUILD)

def build_and_run(tag):
    o = "/tmp/g2parse/mut-%s.o" % tag
    exe = "/tmp/g2parse/mut-%s" % tag
    r = sh("cc -I/tmp/g2parse/genesys %s -w -o %s -c /tmp/g2parse/test-g2-1121-parse.c" % (flags, o))
    if r.returncode:
        return "BUILD-FAIL", r.stderr[-300:]
    r = sh("cc -o %s %s %s" % (exe, o, libs))
    if r.returncode:
        return "LINK-FAIL", r.stderr[-300:]
    run = subprocess.run("ulimit -c 0; %s %s --tap >/tmp/g2parse/mut-out.txt 2>&1" % (env, exe),
                         shell=True, cwd=BUILD, executable="/bin/bash",
                         stderr=subprocess.DEVNULL)
    tap = [l.strip() for l in open("/tmp/g2parse/mut-out.txt") if l.startswith(("ok ", "not ok "))]
    return run.returncode, tap

try:
    base_rc, base_tap = build_and_run("base")
    print("BASELINE exit=%s" % base_rc)
    for t in base_tap:
        print("   ", t)
    if base_rc != 0:
        sys.exit("baseline must pass before mutants are meaningful")
    killed = 0
    for name, old, new in MUTANTS:
        n = orig.count(old)
        if n != 1:
            print("%-46s NOT-APPLIED (pattern found %d times)" % (name, n))
            continue
        open(SRC, "w").write(orig.replace(old, new))
        rc, tap = build_and_run("m")
        failed = [t for t in tap if t.startswith("not ok")] if isinstance(tap, list) else tap
        verdict = "KILLED" if rc not in (0,) else "SURVIVED"
        if verdict == "KILLED":
            killed += 1
        print("%-46s %s exit=%s first-failure: %s" % (name, verdict, rc, failed[0][:90] if failed else "-"))
finally:
    open(SRC, "w").write(orig)
print("restored container copy; mutants killed: %d of %d" % (killed, len(MUTANTS)))
PY
