# G2 Evidence Receipt: hub 17EF:1123 (P34WD-40), runs #1 and #2

Status: report-only evidence. Hardware: owner-run, read-only probe (`fwupdtool get-devices`, genesys plugin only).
Both runs ended with the same failure; neither run wrote firmware.

## Run record (append-only originals stay unchanged in `/home/gene/p34run/`, host only, not in git)

| Item | Run #1 | Run #2 |
| --- | --- | --- |
| Directory | `run1123-20261022-101239` | `run1123-20261022-101259` |
| Log time (host, +0800) | 2026-10-22 10:12:42 | 2026-10-22 10:13:03 |
| `fwupdtool.log` sha256 | `66519fc09eeba2587d72fb8ed1d977ac672b6c448b56cc955085013cef55bf35` | `98704d6da052c0450d462a2b41ea97d962bce4038fc52b62f34bb2f9fc227736` |
| `exit-code.txt` | `exit=2` | `exit=2` |
| Failure line (log line 3541) | `genesys ignoring: failed to setup: no CFI device found` | same |
| Tool string | `LNV_P34WD40_L30`, firmware 8817, running mode C, codesign unsupported, hid_isp supported | same |
| RDID reads (`cfi_setup` order) | `0x1d02 FFFF`, `0x4b01 FF34`, `0x9001 C811`, `0x9f02 C84012`, `0xab01 1111` | same |
| Hub topology before/after (`lsusb -t`) | unchanged | unchanged |
| Only before/after difference | `/dev/hidraw3` ctime | `/dev/hidraw3` ctime |
| Kernel journal 10:00-10:30 (`journalctl -k`) | one line: `hid-generic 0003:17EF:4C42.0118` bound | one line: `hid-generic 0003:17EF:4C42.0119` bound |

Manifest of every file in both run directories (30 files): `g2-runs-20261022.sha256`
(file sha256 `823cb51b2324084e7d11d90ad48fc4dbfa1964cc5a0c4eb6b6994219eb371d4c`).
Verification receipt: `../test-results/tpv03c/g2-runs-manifest-verify.json` (`exit_code=0`, 30/30 OK, report-only).

## Cause of "no CFI"

The hub returned `C84012` on the 3-byte `0x9f02` read. The isolation directory of both runs held only the minimal
1123 and HID-4C42 quirk file. It had no `cfi.quirk`, so no chip name matched. Offline, `data/cfi.quirk` maps
`C84012` to `GD25Q20C` (`FirmwareSizeMax=0x40000`), and the earlier reads `FFFF`, `FF34`, `C811` map to no name
(test `/fwupd/genesys/tpv/cfi-c84012`). Run #3 isolation: `/home/gene/p34run/bundle/quirks-g2run3/` (hashes in
`g2run3-quirks-SHA256SUMS.txt`).

## Corrections to earlier statements

- The memory record `vscode-20261022-g2-run1123` describes one run. There were two runs.
- The `dmesg-before/after.txt` files of both runs contain only `dmesg: read kernel buffer failed: Operation not
  permitted`. They are NOT evidence of a clean kernel log. The kernel statement above rests on `journalctl -k`
  (readable through the `adm` group), read after the runs.
- Invocation: the owner's script `artifacts/evidence/tpv05/g2-run-1123.sh` (main worktree, untracked, sha256
  `6c6a5f1170157ec9e3085ad792273b65cd04e09bb0d7c4655272dcc55d419bfc`, mtime 10:05, before both runs). It runs
  `fwupdtool -vv --plugins genesys get-devices` under `timeout 120` with the isolation env. The run directories do not
  record which script version ran, so "this exact file ran both times" remains NOT VERIFIED.

## Authorisation and provenance notes (added after re-verification)

- The PLAN entry of commit `7a739da8e` (10:01) authorised ONE G2 probe. Two probes ran (10:12:42 and 10:13:03). Whether
  the second was separately authorised is NOT VERIFIED; both stay recorded as two runs. Run #3 needs its own authorisation.
- Re-verified read-only: manifest 30/30 OK; both log hashes, mtimes, `exit=2` and log line 3541 match this table.
- Binary `bundle/fwupdtool` (`3cbaede6...9b07`) equals the container build output linked at 10:00:09 +0800. Container
  source of `plugins/genesys`, `libfwupdplugin`, `src`, `libfwupd` is byte-identical to the tpv03a worktree now; the last
  plugin-source commit is 09:54. The container plugin library was rebuilt later by mutation work (source restored), and no
  build-id exists, so "built from this source" is consistent, not proven.
- Self-test count: the TAP plan is `1..28`, 28 test lines, one of them `# SKIP` (`non-strict-gap`). That is 27 passes
  and 1 skip, not 28 passes plus a skip.

## Cannot claim

- That the hub is in a normal state beyond "enumerates with the same topology after two runs".
- Hub state after ISP_ENTER (see the ISP lifecycle analysis); the exact `fwupdtool` command line is not stored in the
  run directories (NOT VERIFIED).
- That G2 Run #3 succeeds. Real RDID responses, `setup_flash` timing and the product reads after CFI are only
  partly covered offline.
