---
name: p34-hub-verification
description: 'Test and hardware-verification workflow for the fwupd Genesys USB hub plugin (P34WD-40 dock, hubs 1121/1122/1123, plugins/genesys, quirk flags like hid-transport, GL3525 dual-image banks). Use when changing plugins/genesys or genesys.quirk, adding another Genesys hub or project, preparing an owner-run hardware test (get-devices, same-version install, post-write flash dump), building a signed test CAB or test remote/metadata, writing a F0x/G2 evidence script, or reporting what a hardware run does and does not prove.'
---

# P34 Genesys hub verification

Reusable procedure distilled from the P34 F01-F10 work. Facts about the dock, hubs, GUIDs, paths and history are in [p34-facts-and-history.md](./references/p34-facts-and-history.md). Read it before planning a run.

## Hard rules

- The agent never runs a real write, erase, install, activate or reset against hardware. The owner runs those in tmux and types the confirmation tokens. A write needs a written one-run authorisation from the owner in the session.
- The agent may run: self-tests and builds in the container (it has no USB), offline checks, and script `--preflight-only` modes that only read sysfs, files and checksums. Scripts whose preflight starts a fwupd binary are left for the owner.
- Never rerun a consumed write script. A one-run marker (`G2-<RUN>.consumed`) blocks it. On anything other than PASS: stop, power-cycle the dock, report the output dir.
- The host fwupd stays masked/isolated. Tests use a private daemon on a private socket with the genesys plugin only and a quirk dir that holds only the hub under test.
- Do not claim more than the evidence shows. Each report states "Not claimed" explicitly (see Reporting).

## Verification layers

Go in order. Do not start a layer before the previous one passes.

| Layer | What | Where | Hardware |
|---|---|---|---|
| L0 | plugin self-test (quirk flags, bank rules, refusal paths) | build container | none |
| L1 | offline engine checks: trust, signed/unsigned/tampered CABs, GUID isolation, older-version refusal | container, private daemon + fwupd test-plugin fake device | none |
| L2 | host read-only preflight: checksums, sysfs topology and bcdDevice, host fwupd masked | host | reads sysfs only |
| L3 | daemon identify: setup/enumeration, get-devices, get-details on the CABs | host, owner, tmux, sudo | reads (ISP_ENTER, flash-ID); no erase/write/reset |
| L4 | same-version install per hub + cold power cycle + post-write flash dump | host, owner, tmux, sudo | writes one bank |
| L5 | LVFS-type remote and metadata (test remote, jcat signed with the test key) | container, then a read-only host mapping with real GUIDs | none |

Update order for several hubs is sequential, lowest in the chain first: L3 (1123), then L2 (1122), then L1 (1121). Wait for replug and a topology re-read after each hub. No one-click update. A reset of an upstream hub drops the hubs below it (reset footprint per write: 1123 = 3 nodes, 1122 = 6, 1121 = 11).

## L0: plugin self-test

1. Pick the change type. A quirk-only change (`git diff --name-only <old> <new>`) needs no new binaries, because quirks load at runtime from `FWUPD_DATADIR_QUIRKS`. Reuse the existing bundle binaries and only rebuild the quirk dir.
2. In the container, copy the worktree source to a scratch dir and build with the tests enabled (standalone build, `-Dtests=true`). Keep the evidence build dirs untouched. Never build over them.
3. Run `ninja plugins/genesys/genesys-self-test && ./plugins/genesys/genesys-self-test --tap`. Expect 0 "not ok". Last known baseline: 32 ok / 0 not ok at `82d1e2b1f` plus the bank-unknown test.
4. New refusal or branch test: prove it is sensitive. Mutate the production condition in the scratch copy only (for example `if (!banks_known)` to `if (0)`), confirm the test fails at the expected assertion, then restore and confirm all ok. Record the failing assertion line from the committed blob, not from the log.
5. Do not run `clang-format -i` on `fu-genesys-usbhub-device.c`; it rewrites unrelated lines. Edit by hand, then `git diff --check`.

## L1: offline engine checks

Template: `artifacts/evidence/g2/g2-f08a-offline.sh` (no hardware, no sudo, no host fwupd process).

- A: plugin self-tests. B: private daemon with the fwupd test plugin fake device and `OnlyTrusted=true`. Refuse unsigned, payload-tampered, metadata-tampered and wrong-key CABs, also with all install flags. The six real P34 CABs are never offered to a device with another GUID. Positive control: a signed CAB installs; an older version is refused without ALLOW_OLDER and allowed with it.
- C: classify kernel journal xHCI lines against topology and reset time. D: code order, refusal comes before ISP_ENTER and before any install phase.
- Test signing: a throw-away certificate, private key kept outside the bundle. Template `g2-f04-prep-offline.sh`. It signs copies of the CABs with `fwupdtool firmware-sign`, checks payload and metainfo are byte-identical to the originals, and checks trusted-payload and trusted-metadata flags. A test certificate does not prove LVFS release signing.

## L2/L3: bundle and read-only identify

A bundle is a read-only directory under `/home/gene/p34run/bundle-<run>-<date>/` holding `fwupd`, `fwupdmgr`, `fwupdtool`, `lib`, `fwupd.conf`, `pki/fwupd/<test cert>`, signed `cabs/`, quirk dirs and `SHA256SUMS.<run>`.

- Template for building one: `g2-f10-prep-offline.sh`. It verifies which files changed between commits, copies binaries from the previous bundle, builds the quirk dirs, checks each quirk entry equals the commit's entry, writes the sums and makes the bundle read-only.
- Per-hub write quirk dirs hold only that hub and its HID entry (plus `cfi.quirk`, `genesys-usbhub-fwbank.quirk`, `SHA256SUMS`), so no other hub is touched during a write.
- Identify script: `g2-f10-daemon-identify.sh` (sed-derived from `g2-f02-daemon-identify.sh`). Only `--version`, `get-plugins`, `get-devices`, `get-details` are whitelisted.
- Verdict checks: Version equals sysfs bcdDevice, `updatable`, no Problems, each CAB GUID matches only its own hub, no erase/write (HID 4083xxxx) and no reset (40810300), topology unchanged over 3 reads. ISP_ENTER during enumeration is expected.
- Always run `--preflight-only` first (agent may run it when it only reads). The real run needs tmux (`echo "$TMUX"` non-empty) and sudo (the owner types the password).

## L4: same-version install per hub

Templates: `g2-f10-daemon-install-1123.sh`, `g2-f10-daemon-install-1122.sh`, `g2-f06-daemon-install-1121.sh`.

Anatomy of an owner-run script:
1. Variables: bundle, dump tool bundle (`bundle-fix2-20261028`), write quirks, dump quirks, baseline topology file and its sha, hub sysfs path, HID path, bcdDevice, CAB and its sha, image and sha, start-state flash dump `BACKUP` and its sha, `ORIG`, `POST` (must not exist), marker, lock.
2. Preflight (reads only): checksums, exact quirk dir contents and Flags lines, write entries equal to the committed ones, `OnlyTrusted` plus test cert in the conf, `uefi_capsule`/`uefi_recovery` disabled, CAB content and GUID, start-state dump holds the expected image in both banks, no leftover marker.
3. Prompts: BACKUPCOPIED (off-host copy of the start-state dump), POWERCYCLED, `WRITE-<hub>-<run>`.
4. Write phase: usbmon capture, private daemon, ONE `fwupdmgr local-install --allow-reinstall`, then the health gate (exit 0, topology = baseline) and write evidence (8 erase + 1 write HID commands, no other 4083, at least one reset, no ISP_EXIT).
5. COLDCYCLED prompt, baseline re-check, ONE read-only firmware dump, then the written-range criterion (bank1 head equals the image, bank2 equals the start-state dump) and the verdict with its claim boundary.

Deriving a new run from an existing script (verified recipe, F05/F04 to F10): `sed` the bundle path and sums name, `WQUIRKS`, the quirk dir variable, the Flags `grep` line (when flags change), marker, lock, output dir, POST name and confirmation token. Then:
- `bash -n` the result and `diff` old vs new, reading every changed line;
- grep for leftover old tokens (`F04`, `F05`, `quirks-f02`, old bundle name). Legit leftovers are the baseline file, the test cert filename and tmp-dir names;
- check whether the start state really changed: compare the sha of the post-run dump with the previous start-state dump. A same-version rewrite leaves the flash identical, so `BACKUP` and `BACKUP_SHA` stay.
- Do not start the new script's non-readonly modes. Hand the commands to the owner.

For a different version (upgrade or downgrade), the same-version script is not enough: the expected post-write flash, dual-bank safety invariants, and `--allow-older` handling differ. Verify by **observable behavior** rather than hardcoded C function names (which may change during upstream refactors):
- GL3525 higher-version downgrade refusal (when both banks hold a valid newer version, refuse before erase/write rather than writing an unbootable older image).
- GL3523 Bank 1→Bank 2 backup preservation (ensure `BACKUP_HUB_BANK1` is preserved across multi-`fw_type` loops in `prepare()` and actually backed up before Bank 1 erase).
- Sole checksum-valid bank protection and fail-closed behavior on `UNKNOWN`/invalid running bank.
Use `g2-c06-cab-1122.sh` (downgrade) as the model.

## L5: LVFS-type remote and metadata

1. Metainfo ids `com.lenovo.P34WD40.L{1,2,3}.firmware`, protocol `com.genesys.usbhub`, versions per hub in the facts file.
2. Build `metadata.xml.gz` (and a jcat signed with the test key) in a local remote; verify with `xb-tool` from the d-build (`/tmp/up-p34d-build/subprojects/libxmlb/src/xb-tool`, container path, may be gone).
3. First test with the fwupd test-plugin fake GUID (`b585990a-003e-5270-89d5-3705a17f9a43`) in the container.
4. Then a read-only host check that maps the real P34 GUIDs to the right releases and offers nothing to the wrong hub. No write.
5. Not covered by a test remote: real LVFS release signing.

## S15 P0 safety gates and upstream baseline

Upstream P34WD-40 support merged in `fwupd/fwupd#11477` (`dec534bc9` / merge `ecb604a29`, 2026-12-08); full history, PR lineage, and lessons live in [2026-12-p34-upstream-retrospective.md](../../../docs/retrospectives/2026-12-p34-upstream-retrospective.md).

Before any upstream push or release claim on a P34 code change, run the four P0 safety gates (`artifacts/s15-hw/run-s15-safety-gates.sh`, bound to `SHA256SUMS.<sha>`) plus the 3-hub composite update (`L3 -> L2 -> L1` with shared `CompositeId`, `artifacts/s15-hw/run-s15-regression.sh`):
1. **Gate 1 (`verify-project`):** Mismatched `PROJECT` payload (`L30` on `L20`) rejected before write.
2. **Gate 2 (Parent GUID `<requires depth="1">`):** Mismatched parent GUID rejected before `prepare`.
3. **Gate 3 (Missing HID proxy):** Overridden proxy PID fails closed (`no suitable HID proxy`) without exposing the hub as updatable.
4. **Gate 4 (GL3525 unbootable downgrade):** `86.24 -> 86.17 --allow-older` rejected in `check_firmware()` before `write_firmware()`. Note: `prepare()` still enters ISP to read bank versions, so never claim "zero ISP"; do not rely solely on log-string absence (`! failed to write-firmware`, `! erase_flash|write_flash`) or unchanged sysfs `bcdDevice` as standalone proof of zero flash modification — combine execution-phase trace, communication/capture evidence when available, and post-check device state, and disclose remaining evidence limits.

Known pending items (never claim as verified until executed): P40 physical hardware compatibility, L1 cross-version upgrade, dual-identical-P34 simultaneous attachment, full 3-hub emulation replay, and LVFS release E2E.

## Reporting

- Compact result: result, reason (the evidence), next step. Then "Not claimed". Typical not-claimed list for a same-version daemon install: upgrade/downgrade through the daemon, LVFS or release signing, bank-newer-than-bank2 branch, which bank the hub boots, interrupted-write recovery, host ESRT isolation, hubs not exercised.
- A same-version write is shown by the HID counts, not by the flash content (same data).
- A claim of "verified on hardware" names the hub and the commit. Hardware verification of one hub does not extend to another unless that hub ran too.
- If the plan conflicts with a pushed commit (for example the owner's model says a hub stays on USB control but the commit sets `hid-transport`), flag it and let the owner decide. Owner hardware verification settles it.

## Pitfalls

See [p34-facts-and-history.md](./references/p34-facts-and-history.md#lessons) for the full list. Most common:
- Container-only paths (`/tmp/up-p34*`) are not on the host. Say "NOT VERIFIED" rather than assuming.
- `g_bytes_new` copies. Fill the buffer before creating the GBytes.
- A mutation log that aborts at the first failing assertion shows only that assertion, not per-test sensitivity.
- Before checking out another branch, run `git ls-tree --name-only <B> -- <path>` for each untracked local file at a path B tracks.
- Pushes and remote deletions only from the main worktree, with the owner's authorisation.
