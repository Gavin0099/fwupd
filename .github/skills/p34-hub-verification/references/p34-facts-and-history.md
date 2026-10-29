# P34 facts and history

Recorded 2026-10-29. Re-verify anything marked "container" or "host path" before relying on it.

## Repository and branches

- Fork `origin` = Gavin0099/fwupd, `upstream` = fwupd/fwupd. `origin/main` is not an upstream mirror.
- Branch `up/p34wd40` = upstream/main + 7 commits. Last two: `8ba50d583` (P34 support), `82d1e2b1f` (`hid-transport` on 1122 and 1123).
- `82d1e2b1f` changes only `plugins/genesys/genesys.quirk` and `plugins/genesys/fu-self-test.c`. Binaries are the F04 binaries.
- Worktrees: `/home/gene/proj/fwupd-p40w` (main; pushes and remote deletions from here), `fwupd-up-p34` (`up/p34wd40`), `fwupd-p40w-tpv03a` (untracked G2 scripts and evidence in `artifacts/evidence/g2/`), `fwupd-p40w-mra`, `fwupd-up-p40`.
- Pre-push hook needs `governance/external-tree-inventory-guard.json` in the worktree root; "outside doc-only scope" warnings are non-blocking. gh is logged in as Gavin0099 (https).

## Hubs

| Level | Hub | Role | Versions | Project GUID | HID PID | Reset footprint |
|---|---|---|---|---|---|---|
| L1 | 1121 (GL3525) | first hub, dual-image with bank rule | 86.17 / 86.24 | `008d820f-ffc9-502d-8f25-f9313d04e8de` | f00f | 11 nodes |
| L2 | 1122 | second hub | 87.10 / 87.16 | `7ea0761a-9e0c-5879-b808-e8d9b8beafae` | 4C41 | 6 nodes |
| L3 | 1123 | third hub | 88.10 / 88.17 | `9a0bece0-69e7-5489-a218-6645fb94f72d` | 4C42 | 3 nodes |

- sysfs paths seen: 1123 hub `1-4.1.2`, HID `1-4.1.2.4`. Preflights read the rest.
- Instance GUID of 1123: `902a9f13-d633-5b5a-8b97-38f577769599`. The CAB carries the project GUID.
- CAB protocol `com.genesys.usbhub`. Metainfo ids `com.lenovo.P34WD40.L{1,2,3}.firmware`.
- Quirk flags (all three hubs after `82d1e2b1f`): `strict-project-check,hid-transport,require-hid-proxy,single-hid-proxy,dual-image`. 1121 also has its own GL3525 entries. `RemoveDelay = 40000`.

## Plugin behaviour facts

- `ensure_hid_proxy` gates all state-changing entries for `require-hid-proxy` hubs.
- `check_update_bank` and `check_bank_runs_target` apply only to GL3525 with a known running bank (1121).
- `hid-transport` defers setup via `flash_setup_pending` and `setup_flash_late`.
- `hub_bank_vers_known` is set in `prepare()`. With bank versions unknown, `write_firmware` refuses with `FWUPD_ERROR_NOT_SUPPORTED` ("were not read"). Test: `fu_genesys_usbhub_device_p34_update_bank_flags_func`, with helper `fu_genesys_usbhub_device_set_gl3525_bank_state(..., banks_known)`. UNCOMMITTED in `fwupd-up-p34` as of this note.
- Before `82d1e2b1f` only the setup probe used USB control on 1122/1123; ISP commands used the HID. The earlier assumption "ISP commands on USB control" was wrong.
- Dual-image flow with equal bank versions: write bank1 only (erase 8 sectors 0x0-0x7fff, blank check, write, read-back verify, one hub reset).
- Flash dump size 262144 bytes. Banks: bank1 at 0x0, bank2 at 0x8000 (1122/1123).

## Host and container paths (verify before use)

- Container `fwupd-p40w-cleanbuild-20261022` (Ubuntu 24.04, no USB).
  - `/tmp/up-p34d-source`, `/tmp/up-p34d-build`: F04 evidence build (`-Dbuild=dbus -Dtests=false -Dsystemd=disabled -Dpolkit=disabled -Dlibxmlb:gtkdoc=false`). Do not modify.
  - `/tmp/up-p34e-*`: scratch, standalone, tests=true. Self-test: `cd /tmp/up-p34e-build && ninja plugins/genesys/genesys-self-test && ./plugins/genesys/genesys-self-test --tap`.
  - `/tmp/up-p34f-*`: clean copy of `82d1e2b1f` (32 ok / 0 not ok). `/tmp/up-p34g-build` is unneeded.
- Host `/home/gene/p34run/`: bundles `bundle-f02-20261029`, `bundle-f04-20261029`, `bundle-fix2-20261028` (dump tool and dump quirks), `bundle-f10-20261029`; signing key dir `f04-signing`; run output dirs; markers `G2-*.consumed`; baseline `f04-baseline-20261029-152326.txt` (sha `869959e1327a56bf578c141d612d0e50c70bb27e81f2745c610a479b89ba05be`).
- Host `/home/gene/p34-payloads/`: `cab-c04` (original CABs), `dump1123/`, `dump1122-1121/` (flash dumps, read-only files).
- Scripts: `/home/gene/proj/fwupd-p40w-tpv03a/artifacts/evidence/g2/` (untracked).

## Script map (artifacts/evidence/g2)

| Script | Purpose |
|---|---|
| `g2-dump*.sh`, `g2-run*.sh` | early read-only dumps and diagnostic runs |
| `g2-w1/w2/w3-write*.sh` | first direct writes 1123 / 1122 / 1121 |
| `g2-c05/c06/c07-cab*.sh`, `-restore`, `-postdump` | cabinet installs via `fwupdtool`, restores, post-write dumps |
| `g2-usbmon-check-v2/v3.sh`, `test-g2-usbmon-check-*.sh` | offline usbmon call-chain checker and its tests |
| `g2-f02-daemon-identify.sh` | F02 daemon identify (read-only) |
| `g2-f04-prep-offline.sh` | F04 bundle: conf, test cert, signed CABs, container checks |
| `g2-f04/f05/f06-daemon-install-*.sh` | F04 1123, F05 1122, F06 1121 same-version install through the private daemon |
| `g2-f08a-offline.sh` | F08-A offline error-condition checks (final PASS 42/0) |
| `g2-f10-prep-offline.sh` | F10 bundle (82d1e2b1f quirks, per-hub quirk dirs) |
| `g2-f10-daemon-identify.sh` | F10 identify with `hid-transport` on all three hubs |
| `g2-f10-daemon-install-1123.sh`, `-1122.sh` | F10 same-version install with `hid-transport` |
| `verify-g2-runs.sh` | re-check recorded run dirs against the manifest |

## Results so far

- F01-F06: done. F08-A: done (PASS 42/0 at `f08a-20261029-163419`).
- F10 identify: PASS (6 devices, all checks, topology stable). Output `f10-get-devices-20261029-183541`.
- F10 install 1123 (88.17): PASS, 8 erase + 1 write, flash sha `8c44d6b1...` unchanged. Output `f10-install1123-20261029-183721`.
- F10 install 1122 (87.16): PASS, 8 erase + 1 write, flash sha `e85ff141...` unchanged. Output `f10-install1122-20261029-184518`.
- Open: F07 spec text in the final report (sequential L3, L2, L1), F09 offline remote/metadata test plus the real-GUID read-only mapping, final F01-F09 report, Phase 2 branch deletion (needs separate approval).
- Not verified: 1121 after `82d1e2b1f`, up/downgrade through the daemon, bank1-newer-than-bank2 branch, which bank boots, interrupted-write recovery, LVFS release signing, host ESRT isolation. A stale `[fwupd] <defunct>` zombie (PID 44686) exists in the container.

## Lessons

- Before resolving a stash conflict, list what the stash would drop: `git diff -U0 <HEAD> stash@{0} -- <file> | grep '^-'`.
- Cite line numbers from the committed blob: `git show <commit>:path | awk 'NR>=a && NR<=b {printf "%d|%s\n", NR, $0}'`.
- Remote-branch scope: before saying what deleting a branch removes, run `git log --oneline origin/A --not origin/B` for each other branch.
- Branches on different bases: use `git log --cherry-pick --right-only main...B`, not `git diff main...B`.
- Empty `github_text_search` results do not prove absence; run a positive control with the same `path:` qualifier first.
- A prep script that counts a string must not count its own comment (the hid-transport count once matched the header comment). Count only the Flags lines.
- Partial multi-edit replacements can leave helpers inconsistent (missing brace, wrong signature). Re-read after editing and compile.
- A one-run marker plus a lock plus a `POST` file that must not exist keeps an owner-run write script from being repeated.
