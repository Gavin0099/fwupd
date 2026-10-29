# G2 Run #3: offline replay of the usbmon check, v2 (hub 17EF:1123, P34WD-40)

Status: report-only, offline. Written 2026-10-27 after the single hardware run of 2026-10-22. No hardware was touched for this report, `G2-RUN3.consumed` was not changed, no firmware write, no push.

Revision note (2026-10-27, later the same day): the checker is now v2.1. The only rule change against v2.0 (commit `6e6f9e660`) is that the HID validate_token transaction is required by default; `--hid-optional` restores the v2.0 behaviour for hub-only synthetic tests. Sections 3 and 4 below describe v2.1; the v2.0 logs (`usbmon-v2-test.log`, `usbmon-v2-mutation.log`) stay in git as history.

## 1. Original Run #3 result (kept as it was)

Run directory (host only, not in git): `/home/gene/p34run/run1123-g2run3-20261022-181304/`, `sha256sum -c SHA256SUMS` OK for all 18 files on 2026-10-27. Marker: `consumed 2026-10-22T18:13:33+08:00`, `script_sha256=7ae3fa1c...d73e`, `tool-exited exit=0`, `verdict-written`.

`verdict.txt` (sha256 `ba950d914faf2408d21bdf0ec6fa7cbbdf24a52f7204768144fa2b09b60169ba`), verbatim:

```text
exit: exit=0
topology diff lines: 0
kernel usb/xhci error lines: 0
log: 10:13:34.441 FuPluginGenesys      CFI: GD25Q20C|
STOP hid vendor request or SET_REPORT: 21_09_0300
INFO hub vendor c0_82_9001 x1
INFO hub vendor c0_82_0502 x1
INFO hub vendor c0_82_4b01 x1
INFO hub vendor 40_81_0001 x1
INFO hub vendor c0_82_1d02 x1
INFO hub vendor c0_82_9f02 x1
INFO hub setup URBs 18, hid setup URBs 10, warnings 0
usbmon-check rc=1
```

This verdict stays STOP. It is the result of the checker that was in the script at run time (v1).

## 2. What the STOP was

The single finding is one HID control transaction on devnum 45, bus 1. Capture file `usbmon-ctl.txt` (sha256 `f31b2554b4308e25cd620a6249d056dd48bdea0b53a5276b6baaf98dac10ab13`), lines 39 to 42:

| Line | Event | Fields | Reading |
| --- | --- | --- | --- |
| 39 | `S Co:1:045:0` | `21 09 0300 0000 0040 64 = 80068003 00004000` + 6 zero words | SET_REPORT, Feature report, ID 0, interface 0, 64 bytes. Data: `80 06 80 03 00 00 40 00` = a GET_DESCRIPTOR(string 0x80, length 0x40) setup, then zeros |
| 40 | `C Co:1:045:0` | `0 64 >` | accepted, status 0, 64 bytes |
| 41 | `S Ci:1:045:0` | `a1 01 0300 0000 0040 64 <` | GET_REPORT, Feature, ID 0, interface 0, 64 bytes |
| 42 | `C Ci:1:045:0` | `0 64 = 10034700 4c004900 20004800 49004400 ...` | status 0, 64 bytes; bytes 2 to 15 = UTF-16 `GLI HID` |

Source: `validate_token()` and `command_read()` in `plugins/genesys/fu-genesys-hubhid-device.c` (report ID 0, flags `IS_FEATURE`, timeout 100 ms; the request struct is copied to offset 0 of a zero-filled report and compared with `GLI HID` at offset 2). The code was added upstream by commit `ce755267b` (AdamChen, 2023-08-28, `genesys: usbhub: add hubhid_device`), is in `origin/main`, and the file has no diff against the merge base with `origin/main` (so the P34 branch did not change it). The Run #3 Runbook (section 2, HID row) said "no vendor SetReport"; that was wrong, the HID device is set up during `get-devices` and the token read is a SET_REPORT/GET_REPORT pair.

Device mapping: `run-info.txt` has `hub_devnum=42 hid_devnum=45 bus=1`, which the script took from sysfs before the run (and re-read before the marker). The capture carries no VID/PID (usbmon text lines have none), so "devnum 45 is the Dock's HID interface device" rests on that recorded mapping, not on the capture itself. The v2 checker takes bus and devnums as arguments and cannot verify them.

## 3. What changed in the checker

| Item | v1 (inside `g2-run3-1123.sh`, unchanged) | v2.1 (`g2-usbmon-check-v2.sh`) |
| --- | --- | --- |
| Scope of lines | hub and HID devnum, any bus, any endpoint string match | bus, devnum and EP0 compared exactly |
| HID `21 09` | always STOP | one exact transaction allowed (below), every other SET_REPORT stops |
| HID `a1 01` | ignored | must be the GET_REPORT directly after the SET_REPORT; otherwise STOP |
| Other HID requests | ignored | only `80 08`, `80 06`, `81 06`, `21 0a`; others STOP |
| Hub `21 09` | WARN | STOP |
| Vendor test | first hex digit 4 or c | bmRequestType type bits (same result for valid values) |
| HID transaction absent | not checked | INCONCLUSIVE (rc 2), unless `--hid-optional` is given (new in v2.1; v2.0 gave rc 0) |
| Hub rules, ISP_ENTER count, empty capture | as is | as is |

The allowed HID transaction, all conditions required: SET_REPORT `21 09 0300 0000 0040`, length 64, data begins `80 06 80 03 00 00 40 00`, captured bytes after it are zero; completion status 0 with 64 bytes; the next HID setup is GET_REPORT `a1 01 0300 0000 0040`, length 64, completion status 0 with 64 bytes whose bytes 2 to 15 are `47 00 4c 00 49 00 20 00 48 00 49 00 44 00`; each completion matches its submission by URB tag; exactly one such transaction.

Owner decision, confirmed 2026-10-27 (answer to the agent's scope question): usbmon text prints at most 32 data bytes per URB, so only 32 of the 64 SET_REPORT bytes are in the capture. The request that matters is the first 8 bytes, which are fully captured; bytes 8 to 31 are zero; bytes 32 to 63 cannot be observed. The accepted rule: first 8 payload bytes equal `80 06 80 03 00 00 40 00` and the captured rest is zero, then PASS with a `NOTE` line stating the 32-of-64 limit. Making any truncated payload INCONCLUSIVE would mean no real capture could ever pass. Data shorter than 8 bytes, or no data, gives INCONCLUSIVE (rc 2). The confirmation covers this rule only; it does not make Run #3 a PASS.

## 4. Offline results

| Evidence | Result |
| --- | --- |
| `test-results/g2run3/usbmon-v2.1-test.log` | 74 PASS / 0 FAIL / 0 SKIP. Includes the v1 regression cases, the real capture, and counter-examples (v2.0 log: 71 PASS) |
| v2 on the real capture | rc 0: `INFO hid validate_token transaction x1`, the `NOTE` line, hub 18 setup URBs, HID 10, warnings 0 |
| v1 on the same capture (script unchanged) | rc 1 and the output equals the original `verdict.txt` finding lines, so the original STOP is reproduced |
| Counter-examples (all STOP unless noted) | wrong payload byte, wrong `wLength` in the payload, non-zero padding, wrong wValue, wIndex, wLength, wrong length field, SET completion error, GET completion error, wrong token reply, missing GET_REPORT (two forms), request between SET and GET, request between SET completion and GET, duplicate transaction, extra SET_REPORT `0200`, extra GET_REPORT, HID vendor write / read / interface-recipient read, unlisted HID class request, hub write `0x83`, hub `ISP_EXIT`, second `ISP_ENTER`, hub `ab01` read, SET_REPORT sent to the hub, devnums swapped, token sent to the hub. INCONCLUSIVE (rc 2): data truncated below 8 bytes, data not captured, reply truncated below 16 bytes, capture ending before either completion, wrong bus argument (no hub traffic found), wrong HID devnum argument (46) or a hub-only capture with the HID transaction absent (new in v2.1; v2.0 gave rc 0), unknown fifth argument. Ignored on purpose: the same traffic on another bus (rc 0), hub port-feature request (WARN only, rc 0). Remaining limit: the devnums are arguments, so the checker cannot tell whether devnum 45 really is the Dock's HID device; the script must pass devnums from sysfs |
| `test-results/g2run3/usbmon-v2.1-mutation.log` | 27 of 28 single-rule mutants of the checker are detected (v2.0: 25 of 26). m22 survives and is equivalent (differs only for reserved bmRequestType values); m26 and m27 target the HID-required rule |
| `test-results/g2run3/usbmon-test-after-run3-20261027.log` (v1 test, unchanged file) | 18 PASS / 2 FAIL. The 2 FAIL are the old checks `real marker absent` and `real lock absent`, true before Run #3 and false afterwards because Run #3 created them; the 18 checker cases pass. Expected, not a regression; the file is not edited |

Files and hashes:

| File | sha256 |
| --- | --- |
| `g2-usbmon-check-v2.sh` (v2.1; v2.0 was `771990e3...9a79`) | `0a924e22d81099a87238055766ccef66385bac72fffa0a3610d840c19dfbb4e6` |
| `test-g2-usbmon-check-v2.sh` (v2.0 was `0903c25f...a9a`) | `1a15771698b648e542b4286e806dc1b1f89d9a1982502e6da745326a563fd378` |
| `g2-run3-1123.sh` (unchanged, historical) | `7ae3fa1cc44791e8f9a93451caf48cb3af7f377898f251593a3937502d20d73e` |
| `test-g2-run3-usbmon.sh` (v1 tests, unchanged) | `eb80496239bd0233288b66f891d61c422c8bf4b897a784bafad57753d7de6d49` |
| `test-results/g2run3/usbmon-v2.1-test.log` | `07e9d7520d7bb08746469f9f7bbd3f7e9d5004c9f22b56cfdd5fda0ff00ff5bf` |
| `test-results/g2run3/usbmon-v2.1-mutation.log` | `b16b1b560edc40a24393dba77accef887e7a16046eb59bba8123f61190626bd9` |
| real capture `usbmon-ctl.txt` (host only) | `f31b2554b4308e25cd620a6249d056dd48bdea0b53a5276b6baaf98dac10ab13` |

The test needs the real capture on this host (`/home/gene/p34run/...`); without it the real-capture cases are SKIP and the test fails unless `G2_ALLOW_SKIP=1`. The capture is not in git because it holds the Dock's string descriptors.

## 5. What this does and does not show

Shown: the recorded Run #3 USB traffic of hub 42 and HID 45 conforms to the v2 rules: one `ISP_ENTER`, five allow-listed reads, no hub write, no `ISP_EXIT`, and one HID token transaction that matches the upstream `validate_token()` pattern.

Not shown, not claimed:

- That the ISP mode was exited: there was no `ISP_EXIT`; the state after the run was never measured (the Dock was then power-cycled).
- That a firmware update works, or that any write or erase path was exercised: none was.
- Bytes 32 to 63 of the SET_REPORT, and anything the checker does not look at: other devices, interrupt and bulk transfers, anything before the capture started.
- VID/PID of devnum 45 from the capture itself (section 2).
- That v2 is complete: it was tested on one real capture, synthetic text in the kernel-doc format, and 28 mutants of its own rules; the author of the checker also wrote the tests.
- That the Run #3 verdict is now PASS: the original verdict is STOP; v2 is a replay under a corrected rule, chosen after seeing the result.

## 6. Conditions for the next hardware step

- A new authorisation and a new runbook revision; Run #3 is consumed and is not repeated.
- The run script for 1122 or 1121 must use the v2.1 rules (a script of its own that either embeds v2.1 or calls `g2-usbmon-check-v2.sh` with the bus), with its allow-list derived from the code for that hub (offline analysis: `g2-hub1122-1121-offline-analysis-20261027.md`), and with the HID pair listed in the expected-traffic table.
- Decide beforehand whether the unmeasured ISP state is acceptable, and whether `ISP_EXIT` should be part of the run.
