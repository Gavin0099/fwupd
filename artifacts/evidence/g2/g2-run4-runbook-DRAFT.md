# G2 Run #4 Runbook (rev 3): 1122 Flash ID, one run. EXECUTED 2026-10-27, PASS

Status: EXECUTED. The Owner ran Run #4 once on 2026-10-27 (result in section 9); the one-run marker is consumed, so this file authorises nothing further: no second run, no `ISP_EXIT`, no hub reset, no firmware write. Sections 1 to 8 are the pre-run text, kept as written (section 3 and the decision 4 row are superseded by section 9). Run #3 (hub 1123) is consumed and unchanged; its STOP verdict stays, the v2.1 / v3 replays are post-hoc.

Rev 3 replaces rev 2: it covers 1122 only, drops the descriptor/test gates (the descriptor reads are done), and reduces the Go conditions to the risks the Owner must accept. The v2.1 and v3 checkers are frozen; no further tools or test work is part of Run #4.

## 1. Purpose and scope

- Purpose: show that `17EF:1122` (`1-4.1`, bcd 87.16, HID `4C41`, parent `0x1121`) names its flash chip through fwupd.
- Operation: ONE `fwupdtool --plugins genesys get-devices`, same shape as Run #3 (isolated state dirs, `timeout 120`, `-vv`, no retry).
- Not in scope: erase, write, `install-blob`, `ISP_EXIT`, hub reset, 1121, a second 1123 run, any other plugin, any firmware file.

Measured on 1122 on 2026-10-27 (read-only, receipts `g2-1122-desc-read-receipt-20261027.md`, `test-results/g2token/`): IC `352350` (GL3523 path), PROJECT `LNV_P34WD40_L20`, `codesign_check=0` so the plain profile applies, `0x80` token `GL 3.0 Hub` (accepted by the plugin), `0x82` 10 bytes and `0x83` read. `hid_isp=1` only says the hub declares HID ISP; the P34 quirk has no `hid-transport`, so the hub is talked to on its own control pipe. The `0x82` size fits the GL3523 dynamic struct by hand count; `setup()` was not replayed in code and the running bank is not known. The `0x83` update-time field is `----`; its meaning (never updated, or not maintained) is not established.

Not measured: any setup traffic of 1122, its flash chip, what `ISP_ENTER` does to a hub that has a downstream hub.

## 2. What the run can send (code reading; "known" = seen on 1123 in Run #3)

| Phase | Wire | Status |
| --- | --- | --- |
| Standard string reads `0x80`..`0x83`, `0x86`, `0x8A` | IN, standard | read-only; same reads as the 2026-10-27 runs |
| Parent check (parent PID `0x1121`) | unknown whether it sends anything to 1121 | unmeasured; the whole-bus capture shows it |
| ISP_ENTER | `40 81 0001 0000 0000`, once | known on leaf hub 1123; unknown on mid-chain 1122. Side effect: the hub is left in ISP mode (no `ISP_EXIT` in `get-devices`, the P34 quirks do not set `exit-isp-before-reset`) |
| Flash status | `c0 82 0502 0000 0001`, 1 to 5 times until reply `00` | known |
| Flash ID reads | `c0 82 1d02`, `4b01`, `9001`, `9f02` (wIndex 0), stop at the first read the CFI table names | known; on 1123 the replies were `ffff`, `ff34`, `c811`, `c84012` and the 4th named the chip |
| Fifth flash ID read | `c0 82 ab01 0000 0002` | sent ONLY if none of the first four names a chip; sent to 1123 in runs #1/#2 (no CFI table then), reply `1111`, no visible effect (Run #3 on the same hub then ran normally); never sent to 1122; see section 3 |
| HID | one validate_token `SET_REPORT` + `GET_REPORT` pair to `4C41` | known for `4C42`; this pair is what the v1 check flagged in Run #3 |

Never part of this flow: `40 81 0003` (reset), `40 81 0000` (`ISP_EXIT`), `40 83` (write), erase, `40 a1`, `c0 a2`, `c0 71` (codesign chain). Any of them in the capture is a STOP.

## 3. The `ab01` read: decided before the run, not after

`--allow-ab01` in the checker only changes the verdict; it cannot stop a command. The only controls that act before the command are:

1. Chip naming. The bundle keeps the full CFI table of Run #3, which names the 1123 chip (`c84012`, GD25Q20C) at the 4th read. If 1122 carries the same chip, `ab01` is never sent. That the two hubs share a chip is an assumption, not a measurement.
2. A code guard (Option B below).

`ab01` is SPI `0xAB` (Release from Deep Power-Down / read ID): no erase or write path. It was sent twice to 1123 (runs #1/#2, receipt `g2-evidence-receipt-20261022.md`, reply `1111`) with no visible effect; that is one hub and two sends, not proof for 1122. Owner relay of a Genesys engineer statement (not in writing, not verified by the agent): no flash power-state side effect.

- Option A (recommended): accept that `ab01` may be sent if the first four reads name no chip. No code change. The checker runs with `--allow-ab01` for the verdict only. If `ab01` also names nothing, `setup()` fails with "no CFI device found", the hub stays in ISP mode, and recovery (section 6) applies.
- Option B: make the fifth candidate opt-in in the plugin (flag off for this run), one regression test, rebuild `fwupdtool`, new bundle hash. Only if the Owner will not accept A.

## 4. Bundle and isolation (copy of Run #3 with 1122 constants; nothing else changes)

- `quirks-g2run4`: `genesys.quirk` holds ONLY `[USB\VID_17EF&PID_1122]` (flags `strict-project-check,require-hid-proxy,single-hid-proxy`, `GenesysHidProxyPid = 0x4C41`, `GenesysParentHubPid = 0x1121`) and `[USB\VID_17EF&PID_4C41]` (`FuGenesysHubhidDevice`). No 1121, 1123, `F00F` or `4C42` entry, so those devices are not claimed. `cfi.quirk` and `genesys-usbhub-fwbank.quirk` are copied unchanged from `quirks-g2run3`. A `SHA256SUMS` pins the directory; the script refuses extra files.
- Script `g2-run4-1122.sh` = `g2-run3-1123.sh` with the hub/HID paths, bcd `8716`, parent PID, marker `G2-RUN4.consumed`, lock and output names changed. Kept as is: daemon isolation (unit inactive and masked, no `fwupd` process, checked twice), marker created atomically right before `fwupdtool`, never removed by the script, pre-flight reads only, topology vs baseline, hub and HID devnum re-read before the marker, `POWERCYCLED` and `RUN-G2-4` confirmations, `timeout 120`, no retry. Its pre-flight is its own check; no new test framework.
- Built 2026-10-27 (not run on hardware; its pre-flight was exercised once with stdin closed and stopped at the daemon check, hub untouched, output dir `/home/gene/p34run/run1122-g2run4-20261027-153658`). Differences from Run #3: 1122/4C41 constants, v3 checker (hash pinned in the script) instead of the inline allow-list, whole-bus control-only capture, `known` devnums computed from sysfs, a check that `genesys.quirk` holds exactly two entries. `g2-run3-1123.sh` and the Run #3 evidence are unchanged.
- The Owner isolates the daemon first (inactive and masked, no process; today it is `active`/`static`, pid present) and restores it afterwards as in `g2-run3-runbook.md` sections 4A, 4B and 7C.

| File | sha256 |
| --- | --- |
| `g2-run4-1122.sh` | see the final report; a runbook cannot hold its own hash, compare with `sha256sum` |
| `g2-usbmon-check-v3.sh` | `0e6d0e148e0ed46e61e54d565928abf61ba17d7b1c0ea10eb83f6cc207bca93b` (pinned in the script) |
| `bundle/fwupdtool` | `3cbaede6c2b39e8625e63d7eefea71422a0cdb0ec636360f352c3cce9e0b9b07` (same binary as Run #3; checked by `../SHA256SUMS`) |
| `bundle/quirks-g2run4/genesys.quirk` | `3f9de5186951d9107cb684972d1963ca23ddaee083d3116169c2245530896f22` |
| `bundle/quirks-g2run4/cfi.quirk` | `b967c8a7e1418cda41b9f2f0dc369f6db41cc02954781369359198a069d80063` |
| `bundle/quirks-g2run4/genesys-usbhub-fwbank.quirk` | `cc96525a9097e0086e723883c565ea7a62e49b27a8aaa9815de0504de40da107` |

## 5. Capture and verdict

- Whole-bus usbmon, control URBs only (`Ci`/`Co` lines), so interrupt data of other devices (keystrokes) never reaches disk. Hub, HID, parent and other devnums are mapped from sysfs at run time and stored with the capture. The raw capture stays on the host outside git; only filtered evidence is copied.
- Checker, frozen: `g2-usbmon-check-v3.sh FILE HUB HID BUS --whole-bus --known <parent devnum,...> [--allow-ab01]`, plain profile. A vendor request to any other devnum is STOP; unmapped or enumeration traffic is INCONCLUSIVE. It runs after the fact, shows 32 of 64 HID bytes, and never blocks a command.
- PASS means: checker rc 0, topology diff 0, kernel usb/xhci error lines 0, and the log names a CFI device. A named chip is the result; it is not a statement about writing or updating.
- STOP or INCONCLUSIVE: no further hub step without the Owner.

## 6. Stop and recovery

- Before the marker: any pre-flight failure leaves the hub untouched and the authorisation unconsumed.
- During the run: no automatic retry; `timeout 120` is the only limit. Do not interrupt a vendor transfer by hand unless the host itself is affected.
- After the run: assume 1122 is in ISP mode (unmeasured). Record topology, `bcdDevice`, HID list and kernel log, then power-cycle the dock fully and re-read the baseline against `topo-before`. A matching topology shows enumeration is back; it does not prove the ISP state is back, and nothing here is accepted as proof for a later write.
- 1122 is a mid-chain hub: 1123 and the HIDs below it may drop during or after the run (unmeasured). Its USB 3 half (`2-4.1`, 17ef:1125, bus 2) is a separate device outside the capture; it is only seen through the topology diff. The host session must not depend on the dock. If a vendor request goes to a devnum that appears after a re-enumeration, the checker reports INCONCLUSIVE, not PASS.
- No `ISP_EXIT` and no hub reset in this run. The reset request (`40 81 0003 0000 0000`, sent by `attach()` only) would need a new tool and its own authorisation; the engineer statement that a reset restores the hub is not verified and is not needed for this run.

## 7. Owner decisions (the real risks; nothing else gates the run)

| # | Decision | Recommended |
| --- | --- | --- |
| 1 | Accept `ISP_ENTER` on mid-chain 1122 and the hub left in ISP mode until a power cycle (effect on 1123 and the HIDs below unmeasured) | DECIDED 2026-10-27: accept |
| 2 | `ab01`: Option A (accept) or Option B (guard first) | DECIDED 2026-10-27: A |
| 3 | Recovery: dock power cycle only, or also a hub-reset tool | DECIDED 2026-10-27: dock power cycle only |
| 4 | Written authorisation naming hub `17EF:1122` / HID `4C41`, the script hash, the bundle hashes and the `ab01` option, valid for one run | PENDING: the Owner agreed to give it once the hashes are fixed; not given yet |

## 8. Go / No-Go

No-Go until decision 4 is given. Then Go needs: the daemon isolated by the Owner; the script's own pre-flight passing (reads only); the run executed by the Owner in tmux `p34-g2` (the agent has no sudo); no push or merge implied.

Not claimed: that 1122 or 1121 supports the plugin flow, that the expected traffic is complete, that any run ends in PASS, that a firmware update works, or that any write path was exercised on any P34 hub.

## 9. Result (added after the run)

- Run: Owner, tmux `p34-g2`, script `g2-run4-1122.sh` (sha `a0856f2e`), the Owner ran the script himself (the wording of the written authorisation is in the session transcript, not in this file); run dir `run1122-g2run4-20261027-154413`, copy in `artifacts/evidence/test-results/g2run4/`.
- Verdict: exit 0, v3 checker rc 0 (`--whole-bus --allow-ab01`), topology diff 0, kernel usb/xhci error lines 0.
- Measured: RDID `1d02` `ffff`, `4b01` `ff33`, `9001` `c811`, `9f02` `c84012` (plugin: `Flash ID: c8 40 12`, `CFI: GD25Q20C`, same name as 1123). `ab01` was not sent (section 3 case 1 happened). One `ISP_ENTER` poll, one HID `validate_token` pair, no `ISP_EXIT`, reset, erase or write, no vendor request to another devnum.
- Also seen: HID proxy reported not bound (`HID proxy model is not configured for this hub`; `UpdateError` "The HID update interface is not bound to this hub yet"), same as Run #3, cause not investigated.
- Recovery: Dock power cycle by the Owner (off 15:47:51 to 15:51:10); topology equals the baseline. ISP state afterwards not measured.
- Unconfirmed: whole-dock disconnects at 15:44:48, 15:44:53, 15:46:31 and 15:46:34 (cause: Owner replug or hub self-reset); not proven to follow from `ISP_ENTER`.
- Not claimed: update, write or erase behaviour, 1121 Flash ID, other chips, a G2 pass.

## 10. Later runs (2026-10-27, all owner-run, evidence copied to `artifacts/evidence/test-results/`)

- Run #5 (`g2run5`, 1121, old bundle, direct USB): exit 2, hub `0x81` ISP_ENTER completion status -32 (STALL), no Flash read, topology diff 0, kernel errors 0.
- Diagnostic run (`g2diag1`, 1122, `bundle-diag-20261027`): exit 0, Flash `c8 40 12`, `hid_proxy_pid=0000`, zero `set_quirk_kv` calls for the PID-specific entry. Root cause: the hub probe never looked up its per-model quirk entry. Fix `a47fba2bb`, 1121 gets `hid-transport`.
- Run #6 (`g2run6`, 1122 regression, `bundle-fix-20261027`, `quirks-g2run6`): exit 0, Flash `c8 40 12` / `GD25Q20C`, v3 checker rc 0 warnings 0, topology diff 0, kernel errors 0. The earlier `HID proxy model is not configured for this hub` is gone: the HID `4c41` is bound to the hub and one `validate_token` transaction was seen. Version stays 87.16.
- Run #7 (`g2run7`, 1121 over HID f00f, `g2-run7-1121.sh`, `quirks-g2run7`): exit 0, `Flash ID: c8 40 12`, `CFI: GD25Q20C`, topology diff 0, kernel errors 0, version 86.24, hub now `updatable`. Seven HID SET_REPORTs: one `validate_token`, one ISP_ENTER, five RDID reads; no reset, ISP_EXIT, erase or write, no `ab01`. The v3 plain checker ended rc 1 (STOPs for hub-direct expectations, mapped to the HID traffic) and 7 WARN hub port-indicator pairs (kernel LED traffic, also in Run D). First GET_REPORT reply was 16 bytes (`GLI HID`), accepted by the plugin. The flash setup runs from the HID bind callback, which only logs a warning on failure, so a missing `Flash ID` line is the failure signal even when `exit=0`.
- Not claimed: update, write or erase behaviour on any hub, 1123 with the fix, P40 behaviour with the fix, that bcdDevice equals the flash version field on P34, a G2 pass.
- Dump #1 (`g2dump1123`, 1123, `g2-dump1-1123.sh`, `quirks-g2dump1123`, `fwupdtool firmware-dump`): exit 0, `Flash ID: c8 40 12`, 262144 B, topology diff 0, hub and HID re-enumerated after the one hub reset, version 88.17. 9 HID SET_REPORTs: `validate_token`, ISP_ENTER, one `c0 82 0205`, five flash reads, reset; no erase or write. bank1 `0x0` and bank2 `0x8000` (each `0x7c00`, valid sum16, version `0x8817` equal to bcdDevice); the plugin parser accepts the bank1 image. The v3 plain checker ended rc 1 (STOPs for the HID traffic, a profile artifact).
- Not claimed: write or erase behaviour, dumps of 1122 and 1121, that bcdDevice equals the flash version on 1121/1122, a G2 pass.

## 11. W1: 1123 same-version write test (dual-bank flow; run once by the owner on 2026-10-28, `exit=0`; see the Result paragraph at the end of this section)

Goal: one complete fwupd update of 1123 (erase, write, read-back, reset, boot) with the image the hub already runs, so the flash must end byte-identical to Dump #1.

**What fwupd does on 1123** (source reading). The 1123 quirk has no `dual-image` today, so the plugin would skip the dual-bank decision; per the owner (2026-10-28) W1 uses the dual-bank flow, so the W1 quirk bundle adds the generic flag `dual-image` for `PID_1123` (no source change; the IC quirk `GenesysSupportDualBank = true` already applies to IC 3523). `prepare()` then enters ISP mode and reads the version of both banks first: bank1 newer than bank2 on a GL3523 means bank1 is copied to bank2 and bank1 is then updated; bank2 newer or equal means bank1 is updated and bank2 is left alone. Dump #1 has `0x8817` in both banks, so the flow takes the second branch: bank1 only, no backup, bank2 stays the valid 88.17 copy. The branch with the backup is not exercised by W1. Erase 8 sectors `0x0000-0x7fff` (`0x83`, value `0x2001`, index `0x0100..0x0170`), blank check of the last 1 KB of `0x7c00` only, one write of `0x7c00` B at `0x0`, full read-back compare, `attach` = reset `40 81 0003` without ISP_EXIT (`exit-isp-before-reset` is not set for P34). Bank2 (`0x8000`), `0x10000+`, `0x30000` are not touched. Image: bank1 of Dump #1, `/home/gene/p34-payloads/dump1123/L3_dev1123_bank1_FW8817.bin`, sha256 `42ba39a96f7b1899f6b2f91b360fd3a34efd4dcfd1964f1a514c404c1e18c271`. Gate in the engine: the strict PROJECT/IC check (`LNV_P34WD40_L30`, `352350`, both equal by construction); `install-blob` has no GUID check.

**Prepared (2026-10-28, nothing sent to the hub):** `artifacts/evidence/g2/g2-w1-write-1123.sh` (sha256 `f6f09741…f75f81`) and the quirk bundle `/home/gene/p34run/bundle-fix-20261027/quirks-g2w1write1123/` (same files as `quirks-g2dump1123`; `genesys.quirk` differs only by the `dual-image` flag, `RemoveDelay = 40000` and the comment). The script is modelled on `g2-dump1-1123.sh`: one-run marker `G2-W1-1123.consumed`, lock, daemon-isolation check, bundle/quirk/image/backup sha256 checks, a file-only `firmware-parse` of the image, topology baseline check, three typed confirmations (`POWERCYCLED`, `BACKUPCOPIED`, `WRITE-1123-W1`), whole-bus control-URB usbmon capture, one `fwupdtool -vv --plugins genesys --allow-reinstall install-blob <image> <GUID>` with `timeout 900`, then a read-only wait (up to 90 s) for the hub and HID, topology/kernel/log summary and advisory HID payload counts. It does not use the v3 checker. Dry check done: `bash -n`, shellcheck (only the intended sudo-redirect note), and one start with stdin closed passed all pre-flight checks (topology equals the baseline, daemon isolated, image parse 88.17 / IC 352350 / project code 7466) and aborted at the first prompt without creating the marker or touching the hub. Not tested: the run section and the post-run summary (they only execute after the owner types the confirmations).

**Procedure** (each step needs the owner; the script above, started only after the owner's written authorisation):
1. Before: off-host copy of `flash-1123-full-262144.bin` (sha256 `e2e48fc7…127c`) and the image; full dock power cycle; baseline equals `topo-ref`, 1123 shows 88.17 and updatable; fwupd daemon masked.
2. Write: `fwupdtool --verbose --allow-reinstall install-blob <image> <1123 id>` from the container build, quirk bundle copied from `quirks-g2dump1123` with `Flags` extended by `dual-image` and `RemoveDelay = 40000` for `PID_1123` only (Dump #1 re-enumerated in 1-2 s, P40 after a write needed 25.6-36 s; `apply_p40_remove_delay` does not apply to P34, a quirk value is used as is). One attempt; no retry in the same boot. `exit-isp-before-reset` stays unset (the 1123 quirk comment marks P34 as unmeasured; Dump #1 measured a reset straight from ISP mode with a normal re-enumeration, and the P40 write path that used ISP_EXIT is not measured on P34); this is a design choice the owner may change before authorising.
3. Same-run capture: usbmon plus fwupdtool log as in Dump #1. Hand check of the vendor requests: `0x83` requests are exactly 8 erases (`0x2001`, index `0x0100`-`0x0170`) and 1 write (value 0, index 0, length `0x7c00`); no other `0x83`, in particular none at or above `0x8000` (no bank2 backup); reads of both banks before the erase, then the blank check and read-back below `0x8000`; ISP_ENTER (`0x81`, `0x0001`) may appear more than once (setup, prepare, detach, write_firmware, each followed by a register 5 read); exactly one reset `0x81`/`0x0003`; no ISP_EXIT. The v3 plain checker is not used as a verdict (rc 1 on any HID run).
4. Confirmation (owner: the firmware judges it itself): `rc=0` with the built-in verify passed, hub and HID back after the replug, version 88.17 and updatable in the next probe. No separate hash comparison is required.
5. Optional, stronger evidence if the owner wants it: read-only Dump #2 with the Dump #1 method (sha256 `e2e48fc7…127c` exactly) and a full dock power cycle plus a read-only probe (cold boot of the new bank1). Without them the claim stays at "fwupd's own verify passed and the hub re-enumerated with 88.17".

**Evidence strength:** the blank check reads `0x7800-0x7bff`, which holds 2 non-FF bytes in the original (`0x7bfe/0x7bff`), so a pass shows sector 7 was really erased; the full read-back plus the Dump #2 hash show the written content. fwupd cannot show which bank booted on 1123 (the running bank is derived from the bonding nibble), so a bank2 fallback boot would not be visible to it; the hash and the cold boot are the evidence.

**Recovery:** an interruption after the erase of sector 0 leaves bank1 invalid until the verify ends. The dual-bank design keeps bank2 as the valid copy (owner: following this flow the hub does not die); GL3523 is documented in the plugin to boot bank2 only when bank1 is broken and bank2 is valid. Bank2 has a valid header and sum16, but the fallback boot is not measured on P34 and the `0x1c0` field is unexplained, so this is the vendor design, not a measured result. If the hub then exposes no HID, fwupd cannot reflash it: full power cycle first, then an external route with the Dump #1 file.

**Dump #1 rc 1:** 4113 STOPs = 4097 GET_REPORTs not directly after a token SET_REPORT (the flash read replies) + 8 "SET_REPORT count above 1" + 8 "payload is not the token pattern" (ISP_ENTER, one register read, five flash reads, reset); 3 INCONCLUSIVE = re-enumeration after the reset (devnum 0, 19, 20). The profile allows one SET_REPORT and hub-direct traffic, so rc 1 stays; the traffic was classified by hand, not re-judged PASS.

**Go / No-Go.** No software blocker found. Owner answers 2026-10-28: dual-bank flow, bank chosen by the pre-read versions; compatibility and `rc 1` handling agreed; recovery relies on the dual-bank design; off-host copy of the Dump #1 file agreed. Still open before W1 can run: the W1 script and quirk bundle (not built), and a separate written authorisation with a run-specific confirmation for the one write attempt. Not claimed: any write, erase or reset-after-write on P34, bank2 fallback boot, the meaning of the `0x1c0` field, a G2 pass.

**Result (2026-10-28, owner-run once, evidence `artifacts/evidence/test-results/g2w1write1123/`).** `exit=0`; both banks `0x8817`, bank1 only, no backup. Capture counts: 8 erases (s = 0..7), 1 write command, 0 other `4083`, 3 ISP_ENTER, 1 reset, 0 ISP_EXIT, 28 flash reads. Hub disconnected at 09:54:19, back at 09:54:20 and its HID at 09:54:21 (about 1-2 s after the reset; `RemoveDelay = 40000` added no wait). Topology diff 0, bcdDevice 88.17 before and after. After a full dock power cycle the hub and HID came back with 88.17, topology equals the G2 #1 baseline, 0 kernel error-pattern lines for the chain in that boot. This answers the earlier open items "post-write replug time on P34" (about 1-2 s) and "reset without ISP_EXIT" (the hub re-enumerates normally). Dump #2 is prepared, not run: `artifacts/evidence/g2/g2-dump2-1123.sh` (sha256 `ed6e9561…c713d`), same method and quirk bundle as Dump #1, marker `G2-DUMP2-1123.consumed`, confirmations `POWERCYCLED` and `DUMP2-1123`, verdict compares the new dump byte for byte with the Dump #1 file and reports bank1/bank2/other differing bytes; it needs the owner's separate authorisation and is started only by the owner. Still not measured: the content of bank1 now (Dump #2), which bank booted, the bank2 fallback boot, the write chunk count beyond the one observed write command, the backup branch. The log and the usbmon capture hold firmware data and stay outside the repo.

**Dump #2 result (2026-10-28, owner-run once, evidence `artifacts/evidence/test-results/g2dump2-1123/`).** After a full dock power cycle and the W1 write: `exit=0`, 262144 B, sha256 `e2e48fc73791a41616e6f648ecdb843384319f3820e3b1f70773d69a0cfd127c`, byte-for-byte IDENTICAL to Dump #1 (all bytes, so bank1, bank2 and the rest). Capture: 0 `4083` payloads, 1 ISP_ENTER, 1 reset, 0 ISP_EXIT, 6 flash-read requests; topology diff 0; the 3 kernel error-pattern lines are the disconnects of the reset (1123, its HID, the USB3 partner 1126), all three came back with 88.17 within 1 s. The dump, the log and the usbmon capture stay outside the repo in `/home/gene/p34run/dump1123-g2dump2-20261028-101125/`. Not claimed: which bank booted, the bank2 fallback boot, the backup branch, 1122 and 1121 writes, a G2 pass.

**L3 closure (2026-10-28, scoped; owner decision, offline re-check of the W1 capture, no hardware step).** Erase and Program in W1 are shown by: 8 erase commands (`40 83 01 20 n0 01 00 00`, n = 0..7, about 36 ms apart); after the last erase a read of `0x7800`, `0x400` B (blank check; the visible halves are `FF`); then the write command `40830000 0000007c` and 496 data reports of 64 B = 31744 B = the image size (the visible first 32 B of all 496 equal the image); then a read of `0x0`, `0x7c00` B (read-back; visible halves of all 496 replies equal the image); fwupd's step timings `{ 0.284, 0.017, 0.930, 0.501 }` s; and the plugin returning an error for any failed erase, blank check, write or read-back compare, so `exit=0` means all four passed. Limits: usbmon text capture keeps 32 of every 64 data bytes; the image equals the content already in flash, so the read-back match alone cannot separate "written" from "unchanged", and the visible part of the blank-check window was already `FF` before the erase (only `0x7bfe` and `0x7bff`, in the hidden half, are not), so the erase proof rests on the plugin's blank check passing over the full 1 KB. Verdict: **L3 (1123) Same-Version Update = PASS**, scope: `install-blob` of the dump-based 88.17 bank1 image with `quirks-g2w1write1123` (dual-bank flow), cold power cycle, Dump #2 identical to Dump #1. L3 basic function is frozen (no repeat). Not claimed: cross-version update, interrupted-write recovery and Bank2 fallback boot, LVFS CAB matching and deployment, which bank booted, the backup branch, `dual-image` and `RemoveDelay` in the repo quirk (they exist only in the external bundle), 1122 and 1121 writes, a G2 pass.
