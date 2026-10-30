# F07: per-hub sequential update strategy for the P34WD-40 dock (offline specification)

Status: specification only. Nothing in this file was run. No hardware was touched to write it.
It is not an update tool and it does not authorise any hardware run; each hub step needs the owner's explicit go.

Scope of the order: it is an OPERATING PROCEDURE for the owner, not a product feature. fwupd and the genesys plugin
have no dependency or ordering logic between the three hubs and do not enforce this order; the update of one hub is an
independent single-device update. Nothing here claims otherwise.

Hubs (sysfs path, topology position): 1123 = L3 (1-4.1.2, leaf), 1122 = L2 (1-4.1, middle), 1121 = L1 (1-4, root, GL3525 dual image).
Reset footprint of one write (nodes that disappear and return): 1123 = 3, 1122 = 6, 1121 = 11.

## 1. Order and why

1123, then 1122, then 1121.
- The smallest footprint goes first. A problem in the first step costs 3 nodes, not 11.
- A hub resets everything below it. 1123 is below 1122, which is below 1121. Updating the leaf first means no later
  step resets a hub that is already updated and still unconfirmed.
- 1121 goes last because it is the only dual-image part, the biggest footprint, and the least re-verified after the
  `hid-transport` change (commit 82d1e2b1f).

## 2. Rules that hold for every step

1. One hub per run. One daemon run, one device id, one CAB. No `fwupdmgr update` without a device id, no
   "update everything", no loop over hubs inside a script.
2. The daemon for a step is started on a private socket with the quirk set of that hub's run script
   (`quirks-f10-1123`, `quirks-f10-1122`, `quirks-f10` for 1121) and the host fwupd stays masked.
3. Owner authorisation per step, typed at the prompt of that step's script (token per the skill
   `.github/skills/p34-hub-verification/SKILL.md`). The agent never starts a hardware step.
4. Before a step: the whole-dock topology equals the expected topology; every hub's `bcdDevice` equals its expected
   version; bundle and CAB sha256 match; a start-state flash dump of the hub to be written exists and its sha256 is
   recorded (dump scripts `g2-dump*.sh`); the restore CAB for that hub is present and its sha256 matches.
5. Usbmon control capture runs during the step. Expected: HID erase/write heads only for the target hub.
6. After the write the script waits for the hub to come back. It does not retry, does not re-send, does not move on.

## 3. Gate after each step (all must hold, otherwise STOP)

| Gate | Check | If it fails |
| --- | --- | --- |
| R1 reconnect | all nodes of the footprint return (3 / 6 / 11), the topology equals the start topology in 3 consecutive reads, within the script's timeout | stop; do not power cycle by script; owner decides (whole-dock power cycle is the documented recovery) |
| R2 version | `bcdDevice` of the target hub equals the new version (1123 88.17, 1122 87.16, 1121 86.24 for the forward direction) | stop; hub is in an unknown state; restore only with owner go |
| R3 daemon view | a fresh daemon run reads the same version through `get-devices` and offers no further upgrade for that hub | stop |
| R4 neighbours | `bcdDevice` of every other hub is unchanged | stop; unexpected side effect |
| R5 post dump | post-write flash dump equals the CAB payload at the written region (the existing `c0Xpostdump` pattern) | stop |

Only after R1 to R5 pass and the owner says go does the next hub start. There is no automatic continuation.

### 3a. Stop conditions (a hub failure stops every later hub)

The sequence stops at the first of these. After a stop there is no retry, no re-send and no next hub; the owner decides.

1. Any gate R1 to R5 not met, or a gate that cannot be evaluated (missing output, unreadable sysfs).
2. The install command exits non-zero or times out, including the 40 s `RemoveDelay` plus the script's replug limit.
3. The usbmon check shows a HID erase/write head for any hub other than the target, a second write for the target,
   or an erase/write when the step was a refusal test.
4. The post-step version of the target is neither the expected new version nor the documented unchanged value for a
   refused write.
5. The topology differs from the start topology after the footprint returned (a node missing or an extra node).
6. A pre-step check fails: topology, `bcdDevice`, bundle or CAB sha256, start-state dump, restore CAB.
7. The owner answers anything other than the typed token at a prompt, or interrupts the script.

A stop on hub N leaves hubs already updated as they are (no automatic rollback to the old version).

## 4. Per-hub notes

- 1123 (88.10 to 88.17): through the daemon only a same-version test-signed install is verified on hardware (F04 and
  the `82d1e2b1f` re-run `f10-install1123-20261029-183721`). A real version change through the daemon is not run.
- 1122 (87.10 to 87.16): same (F05, `f10-install1122-20261029-184518`).
- 1121 (86.17 to 86.24): GL3525 dual image. Daemon install verified only as a same-version install (F06, before
  `82d1e2b1f`). The plugin refuses the write when the bank versions were not read
  (`hub_bank_vers_known` is FALSE; covered by the offline self-test in 15c5a0016) and when the target bank is the bank
  that runs. Not re-run on hardware after 82d1e2b1f. Which bank the hub boots from is NOT verified.

## 5. Direction

Forward (old to new) is the planned direction. Downgrade is a separate run with its own authorisation, using the
restore CABs; the order for a full downgrade is the reverse of the order here only if the owner chooses so; this
specification does not set it.

## 6. What this specification does not cover (unverified)

- A whole-dock sequential run on hardware (never done).
- Daemon upgrade and downgrade selection on hardware through a signed remote; only the offline engine path is tested (F09).
- Real LVFS release signing; only a throw-away test certificate was used.
- Interrupted-write recovery (power loss or cable pull during a write) for any hub.
- Which bank a 1121 boots from, and the branch where bank 1 is newer than bank 2.
- Host ESRT isolation (the host fwupd stays masked during every step; not tested what happens when it is not).
- Timing limits for R1 on a loaded host; the timeout values come from the existing scripts.
