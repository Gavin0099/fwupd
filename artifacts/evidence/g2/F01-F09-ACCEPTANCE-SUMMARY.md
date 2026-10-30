# P34WD-40 F01-F09 acceptance summary (2026-10-30)

Offline write-up from the recorded evidence. No hardware was touched for it. Product code: `up/p34wd40` `15c5a0016`
(local, not pushed). Evidence: `artifacts/evidence/g2/` and `PLAN.md`.

## 1. Status per item

| Item | Status | Evidence | Not covered |
| --- | --- | --- | --- |
| F01 evidence and state freeze | DONE | W1-W3, C05-C07b, dumps, PLAN | backups are on the same NUC |
| F02 daemon identify, CAB matching | PASS (hardware, read-only) | `f02-20261029-142732`, `f10-get-devices-20261029-183541` | - |
| F03 1121 bank selection, wrong-firmware refusal | DONE offline | self-test 32 ok / 0 not ok at `82d1e2b1f` plus the bank-unknown test in `15c5a0016`, mutation-checked | bank1-newer-than-bank2 branch, which bank 1121 boots |
| F04 / F05 daemon install 1123 / 1122 | PASS (hardware) | `f04-install1123-20261029-154101`, `f05-install1122-20261029-154838`, re-run with `hid-transport`: `f10-install1123-20261029-183721`, `f10-install1122-20261029-184518` | same-version only through the daemon |
| F06 daemon install 1121 | PASS (hardware) | `f06-install1121-20261029-161036` | same-version only through the daemon |
| F07 sequential dock update | SPEC only | `F07-SEQUENTIAL-UPDATE-SPEC.md` | never run on hardware; an operating order, fwupd does not enforce it |
| F08-A error handling | PASS offline | `f08a-20261029-163419`, 42 ok / 0 fail | interrupted-write recovery |
| F09 remote and metadata | PASS offline (134) and host read-only mapping (36) | `f09-20261030-093432`, `f09-host-mapping-20261030-100829` | real LVFS release signing; a download and install of a P34 CAB from the remote on a real hub |

## 2. Cross-version evidence that already exists (not through the daemon)

The daemon runs F04-F06 and F10 were same-version. Earlier engine-level runs (`fwupdtool local-install`, standalone,
bundle quirks equal to the committed ones, no daemon, no remote) did change versions on all three hubs:

| Hub | Downgrade | Upgrade back | Notes (verdict files in `runs/`) |
| --- | --- | --- | --- |
| 1123 | `c05write1123-c05-20261028-171034` 88.17 to 88.10, install exit 0 | `c05b-restore1123-20261028-173922` 88.10 to 88.17, PASS (written range) | the C05 whole-flash post-dump comparison is FAIL (upper pages differ, cause not explained); the written-range criterion held in C05b |
| 1122 | `c06write1122-c06-20261028-180642` 87.16 to 87.10, PASS | `c06b-restore1122-20261028-181248` 87.10 to 87.16, PASS | - |
| 1121 | `c07write1121-c07-20261029-094744`: install exit 1, hub kept reporting 86.24 (it runs bank 2) | `c07b-restore1121-20261029-100535` reinstall of 86.24 into bank 1, PASS (whole flash) | the version did not change on 1121 in this run; which bank boots is not verified |

So "a real version change on a hub" is hardware-proven for 1123 and 1122 at the engine level. What is NOT proven is the
same change through the daemon (client, polkit, download from the remote, `fwupdmgr downgrade`/`update`).

## 3. 1121: does it need another hardware write?

Decision: no. Evidence (all offline):

- The F06 daemon, `fwupdtool` and `fwupdmgr` binaries are byte-identical in `bundle-f02`, `bundle-f04` and
  `bundle-f10` (sha256 `43c17546...`, `31a97260...`, `e13db820...`). F06 ran on them (built from `8ba50d583`).
- The 1121 entry in the quirk set (`quirks-f02` for F06, `quirks-f10`) is identical (checked sha `e537a1d4bdf8`);
  the 1121 `[USB\VID_17EF&PID_1121]` block is identical in `8ba50d583`, `82d1e2b1f` and `15c5a0016`.
- `8ba50d583..82d1e2b1f` changes `genesys.quirk` (`hid-transport` added to 1122 and 1123 only, plus comments) and
  `fu-self-test.c`. `82d1e2b1f..15c5a0016` changes the signature of `fu_genesys_usbhub_device_set_gl3525_bank_state()`
  and the self-test. That function is called only from `fu-self-test.c`. No write, ISP, bank-selection or HID path
  changed.
- Therefore a same-version rewrite of 1121 would repeat F06 and add no information. A rewrite is needed only if
  the production C path, the 1121 quirk entry or the bundle binaries change.

Limit: the build directory of the F06 binaries is a container path and was not re-checked here; the identity above rests
on the host bundle hashes and on git.

The working copy of `fu-genesys-usbhub-device.c` in `fwupd-up-p34` has uncommitted whitespace/comment-alignment edits
(no code change). They are not part of `15c5a0016`; do not commit them with it.

## 4. Unverified items (named, not claimed)

1. Daemon version change (downgrade then upgrade) on any hub, and download plus install from the remote on hardware
   (plan: `F11-1123-DAEMON-VERSION-CHANGE-PLAN.md`, not run).
2. Real LVFS release signing (only a throw-away test certificate).
3. 1121: which bank it boots, bank1-newer-than-bank2 branch, and a version change on 1121 at all.
4. Interrupted-write recovery (power loss, cable pull) on any hub; no verified recovery from a hub that does not
   enumerate.
5. Whole-dock sequential update on hardware (F07).
6. Host ESRT isolation (the host fwupd stays masked during every run).
7. fwupd crash on `refresh` of a `kind=local` remote (noted, not fixed, not P34-specific).
8. Push, MR and merge of `up/p34wd40`: not done; local commits only.
