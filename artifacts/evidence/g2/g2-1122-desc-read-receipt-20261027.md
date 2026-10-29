# G2 Evidence Receipt: hub 17EF:1122 (P34WD-40), descriptor 0x86 reads A and B

Status: report-only evidence. Hardware: Owner-run, standard `GET_DESCRIPTOR` string reads only, tool `g2-1122-desc-read.py`
(sha256 `962ad9bafd871ddbc7c4a5bc6946d55bb1d10f9f98a0bdbe3230c2e033f0f999`), set `minimal`, timeout 1000 ms.
No firmware was written and no vendor, class, HID or ISP command was sent by the tool.
Originals stay in `/home/gene/p34run/` (host only, root-owned `out/`); copies and hashes are in `../test-results/g2desc1122/`.

## Run record

| Item | Run A | Run B |
| --- | --- | --- |
| Directory | `desc1122-20261027-134809` | `desc1122-b-20261027-134943` |
| Target | sysfs `1-4.1`, bus 1, devnum 54, `17ef:1122`, bcdDevice 87.16 | same |
| Request | `80 06 0386 0409 0040` (one) | same |
| usbmon capture | EMPTY: `usbmon` module not loaded, debugfs file missing | 2 lines for devnum 54: one `S Ci:1:054:0 s 80 06 0386 0409 0040 64`, one `C ... 0 64 = 4003...` |
| `--verify-usbmon` | not meaningful (no lines) | `usbmon check: PASS` |
| Tool exit | 0 | 0 |
| sysfs snapshot before/after | identical | identical |
| `result.txt` sha256 | `51c684ce8a20299b...` | `51c684ce8a20299b...` (byte-identical to A) |

## Measured

Descriptor 0x86 on 1122 running 87.16, 64 bytes, text `0300100000000001000<NUL>00000000000`:

- `version=03`, `codesign_check=0` (0x30, unsupported), `hid_isp=1` (0x31, support).
- Identical to the 87.10 payload string at offset 0x261 (L2 image) and to what Run #3 read live from 1123 (88.17). For Codesign and HID ISP the 87.10 vs 87.16 question is closed on 1122.

## Not measured / limits

- Flash ID of 1122, and everything about 1121, remain unknown. Descriptors 0x81 and 0x8A of 1122 were not read.
- usbmon text shows at most 32 data bytes per reply; the two decisive bytes (chars 10 and 15) lie inside that range. Run B capture was filtered to devnum 54.
- Run A has no capture, so only run B supports "exactly one request"; the tool code and its offline tests (19 tests, mutation 11 of 11 killed) support it for run A.
- The capture filter (`mawk`) writes its output only after `cat` ends, so an immediate line count read 0 in run B; the file held 2 lines afterwards.
- The reads say nothing about update safety or ISP behaviour. Run #4 stays No-Go.

## Files (`../test-results/g2desc1122/`, manifest `SHA256SUMS`)

`runA-*` and `runB-*` (results, snapshots, usbmon; `runA-usbmon-EMPTY.txt` is the empty capture), `runB-verify-usbmon.txt`,
`desc-read-test.log`, `desc-read-mutation.log`.

## Run C: identity set (2026-10-27, 14:29, Owner-run)

Same tool (sha256 `962ad9ba...f0f999`), target sysfs `1-4.1`, bus 1, devnum 54, `17ef:1122`, bcdDevice 87.16; set `identity` (`0x81`, `0x86`, `0x8A`); `--execute`; usbmon filtered to devnum 54; tool exit 0. Host directory `/home/gene/p34run/desc1122-c-20261027-142950` (outside git); copy in `../test-results/g2desc1122c/` with `SHA256SUMS`. usbmon: 6 lines, one S and one C per read, status 0 (reads 64, 64 and 32 bytes), `--verify-usbmon` `usbmon check: PASS`. sysfs snapshots before and after are byte-identical. No vendor request, `ISP_ENTER`, write or reset. Post-hoc receipts (created after the run, not at run time): `../test-results/receipts-20261027/receipt-g2desc1122c-*.json`.

Measured (full 64-byte values from the tool's `result.txt`; usbmon shows only 32 bytes of each reply):

| Index | Text | Reading |
| --- | --- | --- |
| `0x81` static | `8746610335235074661033523508716` | tool string version `8`; mask project code `7466`, hardware `1` (= b), firmware `03`, IC type `352350`; running project the same; firmware version `8716` (87.16, equal to bcdDevice) |
| `0x86` vendor support | `0300100000000001000<NUL>0000000000` | `version=03`, `codesign_check=0`, `hid_isp=1`; identical to run B |
| `0x8A` brand project | `LNV_P34WD40_L20` | 15 characters, equal to the PROJECT string of the L2 payload (offline parse of 2026-10-14: `7466`, B, `03`, `352350`, `LNV_P34WD40_L20`) |

Reading: the 1122 mask identity and PROJECT equal the L2 payload's identity, so the strict PROJECT/IC check would compare equal for the L2 payload (offline expectation from the code, not run). 1123 live (Run #3) carries the same IC `352350` with PROJECT `LNV_P34WD40_L30`, so IC alone does not separate L2 and L3; the PROJECT string does. Not measured: Flash ID, `0x82`, `0x83`, anything about 1121, ISP behaviour, any write. Run #4 stays No-Go.

## Run D: hub 1121 identity set (2026-10-27, 14:39, Owner-run)

Tool `g2-1121-desc-read.py` (sha256 `a200426f...a794e048`), sysfs `1-4`, bus 1, devnum 53, `17ef:1121`, bcdDevice 86.24; set `identity`; `--execute`; tool exit 0. Host directory `/home/gene/p34run/desc1121-20261027-143912` (outside git); copy in `../test-results/g2desc1121d/` with `SHA256SUMS`. The three standard string reads completed with status 0 (64, 64 and 32 bytes in usbmon). sysfs snapshots before and after are byte-identical. No vendor request, `ISP_ENTER`, write or reset.

Measured (from `runD-result.txt`):

| Index | Text | Reading |
| --- | --- | --- |
| `0x81` static | `8745510335251074551033525108624` | tool string version `8`; mask `7455`, hardware `1` (b), firmware `03`, IC `352510`; running project the same; firmware_version `8624` (86.24, equal to bcdDevice) |
| `0x86` vendor support | `010010000000000100` followed by NULs | `version=01`, `codesign_check=0`, `hid_isp=1`; the string is shorter than on 1122/1123 (18 characters, then NULs) |
| `0x8A` brand project | `LNV_P34WD40_L10` | the L1 hub |

Verifier result: `--verify-usbmon` FAILS with 170 messages (`runD-verify-usbmon-FAIL.txt`, receipt `receipt-g2desc1121d-verify-usbmon-FAIL.json`, exit_code 1). Cause, from `runD-request-classes.txt`: besides the three planned reads, the capture holds 85 hub-class requests to endpoint 0 of devnum 53 (`23 03 0016 0204` x43, `23 03 0016 0304` x42; SET_FEATURE `PORT_INDICATOR` for port 4, alternating selectors, about every 0.7 s, from the first capture line at +0.0 s to the last at +59 s, before and after the reads). They are not in the tool's plan; the tool has no class-request path (offline test: one `fcntl.ioctl` call, plan check) and the pattern continues across the whole window, so they are consistent with the kernel hub driver's port LED handling for port 4 (`1-4.4`, `0bda:1299` HID, configured). That attribution is an inference from the capture and the tool code; it is not proven. The verifier is not changed and its FAIL is not re-labelled; a PASS would need a new verifier version and a new decision. 1122 run C had no such traffic.

Comparison: the 1121 payload parsed offline on 2026-10-14 (L1 GL3525 v86.17) has mask 7455 / IC 352510 and PROJECT `LNV_P34WD40_L10`; the live `0x81` (mask 7455, IC 352510) and `0x8A` (L10) equal that identity. The live firmware 86.24 is newer than the payload's 86.17; on 1122 (87.16 vs 87.10) and 1123 (88.17 vs 88.10) the live firmware is newer too. Not measured: Flash ID, `0x82`, `0x83`, ISP behaviour, any write. Run #4 stays No-Go.
