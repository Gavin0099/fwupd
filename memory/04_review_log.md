# Review Log

## Entries

- Append review summaries and validation history here.
- 2026-09-22: Closed the read-only Lenovo CLI code review (`Source/Lenovo`, 22
  files + 9 tests) for the P40WD-40 Genesys USB Hub investigation. No CLI-level
  multi-Hub ordering and no CLI-level PUBKEY/RSA/ECDSA handling found. Findings
  and explicit non-claims archived at
  `memory/evidence/p40-s0-lenovo-cli-review-20260922.md`. No fwupd code changed.
- 2026-09-22: Scoped the pre-hardware S2a Genesys work to parser-only WIP on the
  P40 feature branch: retain embedded raw BrandProject bytes for later S1
  comparison. Removed the `check_firmware` exact-byte rejection gate because
  runtime and firmware length/padding/termination semantics are not proven.
  Direct P40 evidence covers GL3523 `0x281` and GL3525 v2 `0x331`; other
  format mappings are not claimed as P40 package proof. Focused build/test
  remains pending because the Windows host lacks Meson/C compiler and Docker
  daemon access.
- 2026-11-24: Completed 3-angle subagent read-only code review of
  `origin/s8/p34-upstream-clean` (`0769cbfc3..d902beb26`, 5 commits) in
  `/home/gene/proj/fwupd-p34-s8`. Verdict: CHANGES REQUESTED before opening
  upstream PR.
  - Blockers (3):
    1. `plugins/genesys/fu-genesys-plugin.c:129-162`: `fu_device_add_child()` /
       `fu_device_remove_child()` on already-added plugin devices triggers
       `FuPlugin`'s `child-added`/`child-removed` signal handlers, duplicating
       hubs in `priv->devices` or removing connected hubs mid-iteration; switch
       to `fu_device_set_parent()`.
    2. `src/fu-engine-requirements-test.c:1538` & `src/fu-engine-test.c:3990`:
       `g_test_build_filename()` return value assigned to `const gchar *path`
       without `g_autofree` (memory leak; fails ASan/LSan CI).
    3. `src/fu-engine-requirements-test.c:1538-1545` &
       `src/fu-engine-test.c:3990-3997` vs `plugins/genesys/meson.build:52-60`:
       installed-tests fixture path mismatch (and unused `install_data` for
       non-installed `src/` tests).
  - Majors (5):
    1. `plugins/genesys/fu-genesys-usbhub-device.c:1168,1269-1300`: `kbs == 0`
       gives `bufsz == 0`, hitting `fu_chunk_array_mutable_new()` precondition
       failure without setting `GError`.
    2. Commit `d902beb26` uses `trivial:` prefix for a 914-line test commit.
    3. `plugins/genesys/fu-genesys-usbhub-device.h:73`:
       `fu_genesys_usbhub_device_check_bank_runs_target()` has no external
       callers (make `static`); exported `gboolean`/transfer-full getters lack
       `G_GNUC_WARN_UNUSED_RESULT`; `ctrl_hook` in production struct.
    4. `src/fu-engine-requirements-test.c:1652`: missing `G_TEST_SRCDIR`
       fallback in `main()` for direct out-of-tree runs.
    5. `plugins/genesys/fu-self-test.c`: 64KB chunk test does not go through
       `FuGenesysUsbhubDevice`; missing assertions for `dual-image` quirk flag,
       `update_bank2 = FALSE`, `bank1 <= bank2`, equal-version boundary,
       `0xFF`/space blank PROJECT, blank IC, and `strict = FALSE`.
  - Minors (3): internal stage labels (`S3`, `S5-R1:`, `S5-R2:`) in comments;
    metainfo `<id compare="ge" version="2.0.0">org.freedesktop.fwupd</id>`
    should be `2.2.1`; L3 replug timeout test only checks
    `g_assert_nonnull(error)` instead of `FWUPD_ERROR_NOT_FOUND`.
  - Verified clean: `contrib/ci/check-source.py` PASS, no governance/P40
    leftovers or proprietary binaries, zero existing upstream tests weakened.
- 2026-11-24: Fixed-SHA independent code review of `origin/s8/p34-upstream-clean`
  (`e5cd3a0eb5b16386acc2006be4d907fde29d88f8`): PASS (both P1s closed — plugin
  parent lifecycle via `FuDevice` `parent` property + fixed-point `CompositeId`
  convergence, and bank code-size validation before buffer allocation; 4/4
  ASan/LSan tests, `check-source.py`, and metadata lint PASS). Opened upstream
  Draft PR `fwupd/fwupd#11477` (`Gavin0099:s8/p34-upstream-clean` ->
  `fwupd/fwupd:main`) and marked `fwupd/fwupd#11395` superseded via comment.
- 2026-11-24: Read-only independent 8-item code review of `fwupd/fwupd#11477`
  HEAD `ae787e4f7` (two subagents + live GitHub query; zero source edits).
  - P1 (1): Item 3/5b (`CONFIRMED`) — 2-hop emulation replay (`L3 -> L2 -> L1`)
    fails in `fu_genesys_usbhub_device_ensure_backend_root_hub()`
    (`plugins/genesys/fu-genesys-usbhub-device.c:296-305`) because
    `fu_device_get_backend_parent_with_subsystem()`
    (`libfwupdplugin/fu-device.c:4390-4416`) constructs the emulated `parent`
    with `priv->backend == NULL` (and `priv->fwupd_version == NULL`), so the
    second hop fails with `"no backend set for device"`.
  - P2 (4): Item 1 (`PARTIAL`) — `/fwupd/engine/p34-dynamic-parent-order` uses
    mock `FuTestP34OrderPlugin` and only 2/6 arrival permutations (real
    `FuGenesysPlugin` + `FuEngine` order logic is sound across all 6
    permutations and replugs); Item 2 (`PARTIAL`) — GL3525 Bank State Matrix
    fails closed safely on P34, but `select_update_bank2()` lacks bank-state
    awareness so `(VALID(0x0000), INVALID(0x0000))` selects bank1 and triggers
    an unnecessary refusal; Item 5a (`PARTIAL`) — normal order sets
    `parent`/`CompositeId` before `device-added`, but reverse-order hotplug
    (`L3 -> L2 -> L1`) does not emit `device-changed`; Item 6 (`PARTIAL`) —
    `ISP_EXIT` is unused on P34 and unverified on P34 hardware/downstream hubs,
    while aborted `prepare()` after `enter_isp_mode()` sends neither `ISP_EXIT`
    nor reset.
  - Clean / Confirmed boundaries: Item 4 (`NOT REPRODUCED` — `HAVE_GIO_UNIX`
    guard complete, no unused helpers); Item 5c (`NOT REPRODUCED` — installed
    `genesys-self-test` fixtures match upstream plugin pattern); Item 7
    (`CONFIRMED` — Case 7 accurately reproduces `FuEngine` deferred version
    check without claiming a fix); Item 8 — CodeRabbit re-review `IN_PROGRESS`,
    no Richard reply yet, GitHub Actions `CI` and `Dependency Review` both
    `action_required` awaiting maintainer approval.
- 2026-11-24: Completed Emulation Compatibility Gate (Task A + Task B):
  - Task A (independent upstream bugfix PR `fwupd/fwupd#11478`,
    `Gavin0099:fix/backend-parent-emulation @ 210c31483` from `upstream/main`
    `0769cbfc3`): reproduced failure on unmodified `main`, applied minimal fix
    in `libfwupdplugin/fu-device.c` (`priv->backend` + `priv->fwupd_version`
    parity with `fu_device_get_backend_child()` + flattened weak target
    redirection to root event owner) and added 3-hop regression test in
    `libfwupdplugin/fu-backend-test.c`; 4/4 ASan/LSan `libfwupdplugin` tests,
    `check-source.py`, and `clang-format --dry-run --Werror` PASS; independent
    review caught multi-hop weak-pointer chain break before commit, fixed and
    verified.
  - Task B (`fwupd/fwupd#11477`, `Gavin0099:s8/p34-upstream-clean @ 0d99a0b69`,
    Draft): replaced mock ordering plugin with real `FuGenesysPlugin` +
    `FuGenesysUsbhubDevice` + `FuEngine` testing all 6 arrival permutations,
    L3/L2/L1 individual replugs, hostile priorities with L1->L2->L3 input
    order, and tightened Case 7 assertion; independent review caught 1
    `clang-format` issue, fixed and verified (4/4 ASan/LSan PASS); updated
    `#11477` description referencing `#11478` and replied to fixed CodeRabbit
    threads without resolving unfixed items.
- 2026-11-24: Completed Phase 1-3 P34 upstream PR cleanup (local only on
  `s8/p34-upstream-clean @ 09f9788f3`; no push to `#11477`):
  - Phase 1: Replied on `fwupd/fwupd#11478` confirming authorship
    `GavinWu <Gavin.Wu@genesyslogic.com.tw>`, updated local git config in
    `/home/gene/proj/fwupd-p34-s8`, preserved full tests on
    `backup/s8-p34-full-tests-0d99a0b69`.
  - Phase 2: Removed `src/` P34 tests and `p34-hub-cab/*.metainfo.xml` from
    upstream diff (3843 -> 2516 insertions, -1327 lines), added
    `FuGenesysUsbhubFirmware` setters + writer support + `fu_firmware_write()`
    round-trip tests, exported `project` via `fu_byte_array_to_string()`,
    switched to `g_bytes_get_size()`, removed always-TRUE `strict` param.
    5/5 ASan/LSan suites, `check-source.py`, `clang-format --dry-run --Werror`
    PASS.
  - Phase 3 (`AUTO_PARENT_CHILDREN` isolated PoC): 6/6 arrival orders pass
    `parent` + `order=(0,-1,-2)` and dual-dock + missing-L2 isolation PASS,
    but `PERM 3 (L2->L3->L1)` and `PERM 5 (L3->L2->L1)` leave `L3`
    `CompositeId == id(L2)` instead of `id(L1)` because
    `fu_engine_set_device_parent()` only propagates `composite_id` through
    `device->children` (empty for `AUTO_PARENT_CHILDREN`). Kept
    `GenesysParentHubPid` / `GenesysRootHubPid` untouched pending owner decision.
- 2026-11-24: Completed Tasks 1-4 & final independent reviews (local only, zero
  pushes/PRs/HW writes):
  - Task 1 (`fix/composite-id-auto-parent @ 7323656c0` on `upstream/main`
    `76073666c`): implemented `fu_engine_propagate_composite_id()` via
    `fu_device_list_get_children()` with cycle/depth guard + generic
    `/fwupd/engine/device-auto-parent-multilevel` test (6 perms + Leaf/Mid/Root
    replugs + 4-level reverse arrival). `-Dwerror=true -Db_sanitize=address`
    3/3 suites PASS; independent code-review PASS (0 P0/P1/P2).
  - Task 2 (`s8/p34-upstream-clean @ 074ad5f33`, `09f9788f3` backed up at
    `backup/s8-p34-09f9788f3`): fixed F-01 `static`, F-06 `g_ascii_isdigit()` +
    GL3521 `0x5000` + `tool_string_version` init, F-08 legacy `05E3:0610`
    `check_firmware()` test. `-Dwerror=true -Db_sanitize=address` 5/5 suites
    PASS; independent code-review PASS (0 issues, V3 SPEC Defence 4 intact).
  - Pre-push minimalization & Core PR delivery: replaced arbitrary `depth < 8`
    with `GHashTable *visited` + `g_return_val_if_fail` / `G_GNUC_WARN_UNUSED_RESULT`
    (production +36/-2 lines, regression test +241 lines), re-verified
    `-Dwerror=true -Db_sanitize=address` 3/3 PASS (`3dab97005`), pushed
    `fix/composite-id-auto-parent` through governance `pre-push` hook, opened
    standalone Core Bugfix PR `fwupd/fwupd#11480`, and replied with `#11480`
    link on `#11477`'s `AUTO_PARENT_CHILDREN` review thread (`4678231131`).
    `#11477` code & `s6/p34-hubs-pr11439 @ fdd7c486e` untouched.
- 2026-11-25: Standalone Core Bugfix `fix/parent-adoption-priority` (base
  `fwupd/main @ 400226f56`) 3-round independent `code-review` completed and
  converged at Final HEAD `9776d7c041d316f09baeb9a762eba22991845b81` (Tree
  `01f238374ae6f872056de5b8b1b1e87f65fe5a23`):
  - Round 1 (`595ecb8f0`): found 2 P1s (`parent_old` removed/UNCONNECTED but
    unfinalized blocking replug re-adoption; raw `QUARK_ADOPTED_PARENT` pointer
    ABA risk + `fu_device_add_child()` promotion on auto-adopted parent), 2 P2s
    (late `HOST_FIRMWARE`/`HOST_CPU` symmetry; post-`PHASE_DONE`
    `ensure_device_supported` on reparented active descendants), and 2 P3s
    (`(tier << 32) | idx` `fu_engine_get_parent_match_rank()` unification +
    test style/coverage). All 6 fixed in `36646ee6d`.
  - Round 2 (`36646ee6d`): verified all 6 prior findings closed; found 1 P1
    (mutual `ParentGuid` e.g. `ccgx-dmc.quirk` or Loop-1 + Loop-2 provisional
    upgrade forming a `parent` cycle and hanging `fu_device_get_root()`). Fixed
    via `fu_engine_has_device_ancestor(self, parent, child)` in
    `fu_engine_get_parent_match_rank()` + cycle unit tests (`9776d7c04`).
  - Round 3 Final HEAD Gate (`9776d7c04` / Tree `01f238374ae6f872056de5b8b1b1e87f65fe5a23`):
    **PASS (0 P1 / 0 P2)**; `-Dwerror=true -Db_sanitize=address` 10/10 targeted
    suites (including 44/44 in `fu-engine-test`), `check-source.py`, and
    `clang-format --dry-run --Werror` PASS. Local only; not pushed.
- 2026-11-26: Isolated offline evaluation of `upstream/main` (`acee081772`) +
  `fwupd/fwupd#11493` (`3df1824f9d`) + `fwupd/fwupd#11494` (`4248375a16`) +
  `AUTO_PARENT_CHILDREN` (`p34-11493-11494-eval.txt`, zero sub-agents):
  - `AUTO_PARENT_CHILDREN` flag asymmetry audit (`9776d7c04` vs `400226f56`):
    confirmed 3 callers in repo (`FuUsbDevice`, `FuDrmDevice`, `FuRedfishNvidiaDevice`);
    all existing parent providers (`vli`, `amd-gpu`, `redfish`) already set
    `AUTO_PARENT_CHILDREN`, though custom out-of-tree plugins relying on the
    asymmetric late-arrival unguarded path in `fe7b0794b3` would see a behavior
    change.
  - Critical root-cause convergence on `AUTO_PARENT_CHILDREN` for P34 on Linux:
    since `3f997972d1`, Linux `FuUsbDevice` sets `PhysicalId = "1-4.1.2"` (sysfs
    basename, no `:`), while `fu_usb_device_probe()` still splits on `:` (`usb:01:04`).
    Result: `parent_physical_ids->len == 0` on Linux (`0/6` both with and without
    `9776d7c04`)! Conversely, adding 1-hop `parent_physical_id` (`1-4.1` -> `1-4`)
    achieves **6/6 PASS on unmodified `FuEngine`** (`#11486` merged), proving
    `9776d7c04` is NOT a blocking dependency for `#11477`!
  - `#11494` (`verify-project`): confirmed `g_strcmp0(NULL, NULL) == 0` bypasses
    `PROJECT` check when both device (`ts_version < 0x38`) and firmware lack
    `brand_project`, and `fu_genesys_usbhub_firmware_write()` hardcodes GL3523
    `0x6000` (failing round-trip on P34 `352350` and `352510`).
  - `#11493` (`build-parent-id`): locks `L2` to `PPID_1121` and `L3` to `PPID_1122`,
    eliminating `GenesysParentHubPid` and single-CAB cross-model mismatch, while
    leaving the 2-hop `L3 -> L2(1122) -> wrong L1(1151)` rogue-CAB case dependent
    on `<requires><firmware depth="2">` unless a minimal runtime/grandparent check
    remains. All protected branches (`9776d7c04`, `3c0295dec`, `fdd7c486e`) untouched.
- 2026-11-26: Slimmed P34 integration `s8/p34-slim-11493-11494 @ e3b50b5c5`
  (Tree `ee65532a6dd24e0e61aa3883dee2fe14f591cbba`, preserved at
  `/home/gene/proj/fwupd-wt/p34-slim` + `/home/gene/proj/fwupd-wt/p34-slim-build`)
  validated under `fwupd-upstream-pr-gate` v1.0 (`G0–G5`):
  - Production code `+449/-29` (net `+420`, -60.3% vs `3c0295dec` `+1,132/-24`),
    test code `+575/-0` in `fu-self-test.c`.
  - Real `FuGenesysPlugin` + `FuGenesysUsbhubDevice` integration matrix
    (`p34-slim-engine-matrix.txt`, `p34-slim-engine-matrix-test.patch`): 6/6
    coldplug permutations PASS, USB L3 & L2+L3 replug PASS (noting isolated L2
    replug without L3 re-enumeration leaves `l3_parent_is_new=0` when old L2 is
    unfinalized), CAB M1–M4 REJECTED, CAB M5/M6 (`<hardware>` CHID without
    `depth=1` under wrong `L1=1151`) ALLOWED at GUID/requirements layer ->
    recorded as explicit Owner/Customer Decision against V3 SPEC §6.3/§6.4.
  - Bounded Final HEAD Review (`e3b50b5c5` / `ee65532a6`): **PASS (0 P1 / 0 P2)**;
    7/7 `-Dwerror=true -Db_sanitize=address` suites + `check-source.py` +
    `clang-format --dry-run --Werror` PASS. Not pushed.
- 2026-11-26: S2 Rebase & Final Candidate SHA-Bound Independent Review over merged
  `upstream/main @ 925f91c45d5e113663b8f58179d0688744f77305` (`#11493` + `#11494`
  merged):
  - Targets verified:
    1) Route B standalone bugfix `fix/genesys-parent-id-emulation @ 097b9dba9c47cc5f50908092210a1ec82e208736`
       (Tree `fa519465ab0289195f72abb0bea3f7648663826a`, prod `+2/-6`, test `+231`):
       removes redundant `fu_device_probe(device_parent, error)` in
       `fu_genesys_usbhub_device_setup()`; red-to-green ASan `genesys-self-test`
       (`SIGTRAP` fatal critical on `925f91c45d` -> `5/5 PASS`).
    2) Route A standalone rebased P34 `s8/p34-s2-rebased-main @ ee5365da1ab84cfb23c9b965fbf152c41ef4f525`
       (Tree `70ebf4f16f9a5509f4f9bbe302e03245ae399f9a`, prod `+424/-24`, test `+570`):
       drops local `verify-project` duplicate hunks absorbed by `925f91c45d` (`0`
       diff lines in `check_firmware()`), retains HID proxy fail-closed gates,
       1-hop Linux sysfs `PhysicalId`, `50x100ms` retries, and dual-bank anti-brick
       checks (`6/6` ASan `genesys-self-test` PASS).
    3) Route C integrated candidate `s8/p34-s2-candidate @ 7a458333582d173540fdf97bb91a2f39b47d71fc`
       (Tree `0b333421bb0cd4116b260b8537a10e13b0ed37b8`, net prod `+424/-28`, test
       `+776`): `8/8` `-Dwerror=true -Db_sanitize=address` Meson suites PASS,
       `check-source.py` + `clang-format --dry-run --Werror` PASS, P34/P40 `8/8`
       anti-misflash CAB matrix PASS, overlaid `6/6` coldplug/replug/M1–M6 matrix
       PASS, and real-hardware Emulation ZIP replay `14/14` GUIDs + topology +
       `CompositeId` + `HID Proxy` + `Version` + `CFI` exact match (`Name` cosmetic
       child-HID string ordering recorded separately; M5/M6 malformed CAB gap
       mitigated by `lint-p34-slim-cab.py`).
  - Independent `code-review` verdict (`d8e6631d-f689-4cff-9adc-cc9708f4651a`):
    **`APPROVED` (0 P0 / 0 P1 / 0 P2; 1 informational P3 noting `s8/p34-s2-rebased-main`
    alone retains upstream's `fu_device_probe` until `097b9dba9c` merges, already
    integrated in `7a45833358`)**. Note: `memory/01_active_task.md` one-line
    projection intentionally skipped under `SYSTEM_PROMPT.md` §7.4 `CRITICAL` char
    pressure (`11,052` chars >= `10,000`). Frozen branches (`e3b50b5c5`, `9776d7c04`,
    `3c0295dec`, `fdd7c486e`) untouched; nothing pushed.
- 2026-11-26: S2-3A..S2-3E `FuUsbDevice` `fu_device_get_backend_parent_with_subsystem()`
  Core PoC & Regression Audit (`artifacts/s8-s2-3-usb-parent/`):
  - Empirically reproduced 3 concrete regressions when placing 1-hop
    `fu_device_get_backend_parent_with_subsystem()` in `FuUsbDevice->probe()`
    (`poc-fu-usb-device-1hop.patch`):
    1) **Fatal `fu_device_set_target` cycle & `coldplug_cache` donor event theft:**
       crashes upstream Meson test `/fwupd/engine/udev/usb-hub-filter` (`SIGTRAP`:
       `assertion 'target == NULL || self != fu_device_get_target(target)' failed`)
       and redirects parent hub events onto child HID donors during `!DONE_COLDPLUG`
       (`parent_event_stolen_by_child_hid=1`, `target_cycle_critical=1`).
    2) **Emulation `event_idx` jump:** consumes mid-`setup()` `GetBackendParent`
       during `fu_usb_device_probe()`, stranding `event_idx` past earlier
       `ControlTransfer` events (`early_ctrl_replay_ok=0`).
    3) **1-hop vs 2-hop topology conflict:** replacing `libusb` 2-level `':'`
       splitting with 1-hop breaks 2-hop docks with an unclaimed intermediate USB
       sub-hub, whereas 2-hop without `FuEngine` priority ordering (`9776d7c04`)
       links P34 `L3` directly to `L1` even in normal `[L1, L2, L3]` coldplug.
  - Independent `rubber-duck` review (`bf3dc48d-c0cc-4a94-8826-c0eb1d53fdda`):
    confirmed the Core PoC regressions, flagged unguarded `GetBackendParent` in
    `FuGenesysUsbhubDevice->probe()` for non-`auto-parent-children` Genesys hubs
    -> fixed by guarding with `FU_DEVICE_PRIVATE_FLAG_AUTO_PARENT_CHILDREN` +
    adding trailing-event replay regression test on `05E3:0610` (`s8/p34-s2-rebased-main @ 0c351933fcd2bb37f41514aaa94518b1b4628949`,
    Tree `35a7465bc6afc20a68f8ba8d9e3ae1906b27df0d`; `s8/p34-s2-candidate @ f5a6ab374e7f04e74480e3effac5fd8d61917f9e`,
    Tree `16f5d55059eb04d9780374e354693b62c90f15cf`; `fix/genesys-parent-id-emulation @ 097b9dba9c47cc5f50908092210a1ec82e208736`
    untouched). Delta verification confirmed exact SHA/Tree bindings with **0
    Blocking findings** (`187/189` full Meson suites OK including `50/50`
    `fu-engine-udev-test`, `14/14` real-hw replay GUIDs PASS).
- 2026-11-27: Independent hostile semantic-fidelity review (`rubber-duck`
  `cutover-fidelity-reviewer`) of `memory/01_active_task.md` cutover candidate
  `memory/archive/active_task_20261127_170500_replacement_candidate.md`
  (SHA-256 `9133773a34f9ceca70e55e40874a533deccdcf385510dddb1284257466ec206c`,
  29 lines / 7,436 chars `SAFE`) against frozen predecessor
  `memory/archive/active_task_20261127_170500.md`
  (SHA-256 `600d209724f4c64a6cb7d750c96306b869600eca6b84ea3c60efe1d6f209fd64`,
  37 lines / 11,052 chars `CRITICAL`):
  - Note: mechanical `active_task_cutover.py` projection-only removal removes
       only 2 lines (`888` chars -> `10,164` chars, still `CRITICAL >= 10,000`),
       requiring the manual reviewed path under
       `memory-replacement-semantic-fidelity-finding-20260830.md`.
  - Verdict: **`CHANGES_REQUESTED / HIGH`** (all 37 predecessor lines checked;
       4 blocking precision findings: (1) relative `artifacts/evidence/...` P40
       paths resolve under `/home/gene/proj/fwupd-p40w/artifacts/` rather than
       `/home/gene/proj/fwupd-mr-p34/artifacts/` across the symlinked `memory/`
       boundary; (2) `L37` summary omitted `fwupd < 2027.0` lint catch and
       `zero-traffic` passive check qualifier; (3) Stage 2 LVFS prerequisites
       omitted `Embargo access` and `vendor-signed` qualifier; (4)
       `build-p34-lvfs-cab.py` description omitted explicit offline/downgrade
       override flag qualifiers).
  - Disposition: **STOP BEFORE ACTIVE-STATE WRITE** per Owner-Adopted Stop Rule.
       `memory/01_active_task.md` untouched and verified byte-identical to archive
       (`600d2097...`); one-line `01_active_task.md` projection omitted to preserve
       frozen archive parity under `CRITICAL` pressure.
- 2026-11-27: Independent hostile semantic-fidelity review (`rubber-duck`
  `cutover-retry1-reviewer`) of Owner-authorized single-retry candidate
  `memory/archive/active_task_20261127_172500_replacement_candidate.md`
  (SHA-256 `6b960f9cc6984f4dae5d4c5ff1d69f79ee9d3123b5624d64392ed3fdbb23c0ab`,
  29 lines / 7,923 chars `SAFE`) against frozen predecessor
  `memory/archive/active_task_20261127_172500.md`
  (SHA-256 `600d209724f4c64a6cb7d750c96306b869600eca6b84ea3c60efe1d6f209fd64`):
  - Confirmed all 37 predecessor lines checked and all 4 retry-0 deficiencies +
       2 notes resolved.
  - Verdict: **`CHANGES_REQUESTED / HIGH`** (`1` blocking finding, `1`
       non-blocking note): candidate `C13` added `(not run)` onto `L37`'s morning
       `capture-p34-emulation-when-authorized.sh staged` note, contradicting later
       `2026-11-26 15:01:57` live capture artifacts in
       `/home/gene/proj/fwupd-mr-p34/artifacts/s8-s3-prep/live-capture-20261126-150157/`
       (3 raw hub captures + `live-get-devices.json`, where initial
       `offline-replay.exitcode` was `1` prior to `#11501`), which could mislead a
       later operator about prior ISP activity on the dock; non-blocking note that
       `p34-slim-test-composite.cab` is under `cabs/`.
  - Disposition: **HARD STOP — NO THIRD SAME-METHOD REVISION LOOP** per
       `memory-replacement-semantic-fidelity-finding-20260830.md` lines 154-159.
       `memory/01_active_task.md` untouched and verified byte-identical (`600d2097...`);
       escalated durable-state vs retrieval-index architecture decision to Owner.
- 2026-11-27: Independent hostile semantic-fidelity review (`rubber-duck` `s2-final-green-gate`) of Owner-authorized retrieval-index architecture candidate `memory/archive/active_task_20261127_185000_replacement_candidate.md` (SHA-256 `02ec55774c16a33a4e20180172aa90c6d598b71e4d11260d8e1d5719899fc2f0`, 21 lines / 7,907 chars `SAFE` including writer-rendered projection `64d5db5b...`) against frozen predecessor `memory/archive/active_task_20261127_185000.md` (`600d2097...`, 37 lines / 11,052 chars `CRITICAL`):
  - Verdict: **`APPROVED` (`0` blocking findings)**; all 37 predecessor lines and Class 1/2/3 invariants verified. Atomically cut over `/home/gene/proj/fwupd-p40w/memory/01_active_task.md` to `SAFE` (21 lines, 7,907 chars).
## Promotion: Verify full 4-layer valid closeout and canonical daily memory promotion in S3 runtime acceptance
- Approved by: governance-auto
- Candidate: /home/gene/proj/fwupd-p40w/memory/candidates/session_20261127T125504Z.json
- Risk: low
- Oversight: auto


<!-- memory_record_projection:review-log:fab2fd234f520a41eac30f4134bea63c10f9644aa91c07caba695e5af3eb8de0 -->
### Canonical memory checkpoint — 23d75711-df85-4097-b09c-5ccba8194f28

- Writer: `governance_tools.memory_record`
- Record identity: `fab2fd234f520a41eac30f4134bea63c10f9644aa91c07caba695e5af3eb8de0`
- Commit binding: `f51ea3ea3d0d100d1787a1711d6ad9714396dc61` (bound)
- Record: fwupd-upstream-pr-gate G0-G5 review of s8/p34-upstream-clean @ f51ea3ea3d0d100d1787a1711d6ad9714396dc61 (Tree 6f3fa19178f6c22d9c94c76efbe18480baa18b9d, over fwupd/main ec01e76a34 + #11501 f09afe631): independent code-review 690ae1a0 APPROVED (0 P0/P1/P2/P3, clang-tidy/check-source/clang-format clean).
- Validation boundary: PASS: artifacts/test-evidence/pr11477_f51ea3ea3_gate_20261130.txt (5/5 ASan suites, 7/7 genesys-self-test, 14/14 hw replay, 8/8 S3 CAB matrix, S4 3-hub real-hw upgrade PASS).
- Next action: Push s8/p34-upstream-clean @ f51ea3ea3 to fwupd/fwupd#11477, update PR body, and mark Ready for review.
- PLAN reconciliation: `deferred:dirty-workspace-prevents-safe-edit`

<!-- memory_record_projection:review-log:60625658f21673caf1b4125644f1d7c3b1d4260440b617db413307092cf679f2 -->
### Canonical memory checkpoint — 23d75711-df85-4097-b09c-5ccba8194f28

- Writer: `governance_tools.memory_record`
- Record identity: `60625658f21673caf1b4125644f1d7c3b1d4260440b617db413307092cf679f2`
- Commit binding: `6085f4ccf0e22d34114091c0614858152387d616` (bound)
- Record: Delta review APPROVED (0 P0-P3) on s8/p34-upstream-clean @ 6085f4ccf0e22d34114091c0614858152387d616 (Tree 7a8f09c654467be6820fa1a97f2a2d184403124b): fixed installed-tests quirk loading and all 4 CodeRabbit dual-bank/test findings.
- Validation boundary: PASS: artifacts/test-evidence/pr11477_6085f4cc_delta_gate_20261201.txt (7/7 simulated installed-tests, 5/5 ASan suites, 14/14 replay, 8/8 S3 matrix).
- Next action: Push 6085f4ccf0e22d34114091c0614858152387d616 to fwupd/fwupd#11477 upon Owner confirmation.
- PLAN reconciliation: `deferred:dirty-workspace-prevents-safe-edit`

<!-- memory_record_projection:review-log:091473e2d9b823a082e5d154772ef66fa3a6f5bdcc664d2c7214bc4c45d30918 -->
### Canonical memory checkpoint — 23d75711-df85-4097-b09c-5ccba8194f28

- Writer: `governance_tools.memory_record`
- Record identity: `091473e2d9b823a082e5d154772ef66fa3a6f5bdcc664d2c7214bc4c45d30918`
- Commit binding: `eccb35881` (bound)
- Record: Reviewed upstream PR fwupd/fwupd#11513 (MST9U scaler, HEAD da07794abc1eca74269d7e9c8adb9c0f65941c16): CHANGES_REQUESTED — (1) setup() checks self firmware_size_max instead of CFI flash size (>=4MiB) & cfi_flash_id!=0, allowing unquirked panels; (2) check_firmware/write_firmware ignore 3-char panel_type prefix in BankInfo.panel_rev; (3) write_firmware() only guards running_idx<0 when both banks equal running; (4) unscoped visible GUID GENESYS_SCALER\MSTAR_MST9U; (5) parse_mtk INTERNAL error code.
- Validation boundary: PASS: artifacts/test-evidence/pr11513_da07794a_review_20261202.txt (check-source.py, clang-format, ASan genesys-self-test 7/7).
- Next action: Await Owner decision on posting English review comments to fwupd/fwupd#11513.
- PLAN reconciliation: `not_applicable`

<!-- memory_record_projection:review-log:40f6c9132fd21341036ce3f32fb455024e4306109fae7125e5894db5b2b342ba -->
### Canonical memory checkpoint — 23d75711-df85-4097-b09c-5ccba8194f28

- Writer: `governance_tools.memory_record`
- Record identity: `40f6c9132fd21341036ce3f32fb455024e4306109fae7125e5894db5b2b342ba`
- Commit binding: `eccb35881` (bound)
- Record: Round 2 correction for fwupd/fwupd#11513 @ da07794abc1eca74269d7e9c8adb9c0f65941c16: retracted Round 1 non-clean ASan build PASS (now BLOCKED due to offline crates.io & docker.sock permission; only check-source.py & clang-format PASS on unmodified tree); corrected Finding 1 (inherited DUAL_IMAGE -> 0x3E0200, remaining dead check & unquirked cfi_flash_id==0 entering detach), Finding 2 (missing prefix check confirmed; shared-key risk marked unverified), Finding 3 (retained top priority: write_firmware misses neither-bank-matches running_idx<0), Finding 4 (HP M24fd/M27fd/U28 share 03F0:0610; VID/PID insufficient, suggest discussing Hub PUBKEY/model-scoped ID with @hughsie). Prepared concise COMMENT draft; not posted.
- Validation boundary: PASS (static only): check-source.py & clang-format; BLOCKED: clean ASan build (crates.io unreachable / no docker.sock); NOT RUN: clang-tidy, upstream CI, hardware. Receipt: artifacts/test-evidence/pr11513_da07794a_review_20261202.txt
- Next action: Await Owner approval before posting concise COMMENT review to fwupd/fwupd#11513.
- PLAN reconciliation: `not_applicable`

<!-- memory_record_projection:review-log:90573b157fbabf84151cd5abbad68a852a8c858b573bb3f55ee596a4f5a44339 -->
### Canonical memory checkpoint — cli-20261208-173913

- Writer: `governance_tools.memory_record`
- Record identity: `90573b157fbabf84151cd5abbad68a852a8c858b573bb3f55ee596a4f5a44339`
- Commit binding: `02b29757b` (bound)
- Record: Moved existing GL3525 unbootable downgrade check from fu_genesys_usbhub_device_write_firmware() to fu_genesys_usbhub_device_check_firmware() based on c035282b3 in /home/gene/proj/fwupd-wt/s15-f9cb488-fix (preserving GL3523 backup flag fix, bank selection, quirks, and core untouched); added unit test /genesys/usbhub-device/gl3525-downgrade-check covering downgrade rejection in check_firmware(), same-version, upgrade, one-bank-invalid, both-banks-invalid, Mask-ROM UNKNOWN recovery, and GL3523 pass-through. Also recorded governance observation for #363/#426: SYSTEM_PROMPT.md was not auto-loaded at session start and initial workspace /home/gene/proj/fwupd-mr-p34 was on stale e4f738814 vs remote PR #11477 HEAD c035282b3.
- Validation boundary: PASS: build-asan genesys-self-test 7/7 (0.04s, ASan/UBSan/LSan), build-hw genesys-self-test 7/7 (0.02s), build-asan & build-hw src/fwupdtool, check-source.py, clang-format --dry-run --Werror, git diff --check, independent L2 delta review (code-review subagent: No significant issues found). NOT RUN: real-hw 4x P0 safety gates & 3-hub flash (awaiting owner approval).
- Next action: Await Owner approval to commit/amend on s15/f9cb488-minimal-fix and run new-version hardware validation (4 P0 safety gates + 3-hub update) before any push or PR comment.
- PLAN reconciliation: `not_applicable`

<!-- memory_record_projection:review-log:c2528eb5c68410298bd81e5f7597100624feac4c65cc2b046f769b2189cff91f -->
### Canonical memory checkpoint — cli-20261208-181029

- Writer: `governance_tools.memory_record`
- Record identity: `c2528eb5c68410298bd81e5f7597100624feac4c65cc2b046f769b2189cff91f`
- Commit binding: `02b29757b` (bound)
- Record: Converged diff on /home/gene/proj/fwupd-wt/s15-f9cb488-fix to standalone commit 42b247c3971fec15eb80664eb3f7d3b284c4a969 (parent c035282b3, not amended): moved GL3525 downgrade check from write_firmware() to check_firmware() in plugins/genesys/fu-genesys-usbhub-device.c only (+40/-40), reverted the 3 test-only exported helpers (fu-genesys-usbhub-device.h and fu-self-test.c unchanged). Verified Rust/Cargo.lock provenance (last rust commit 5f045dc8c, clean git status, SHA256 Cargo.lock=ecdd83e7..., build-asan libfwupd_ffi.a=76e06b5d..., build-hw libfwupd_ffi.a=eb4992b9...). Updated run-s15-safety-gates.sh and SHA256SUMS.42b247c39 so Gate 4 asserts rejection in check_firmware() (! failed to write-firmware, zero flash erase/write, noting prepare() enters ISP). Logged #363/#426 governance observations: repeated SYSTEM_PROMPT missing at session start, stale worktree fwupd-mr-p34@e4f738814 confirmed, skill rule vs adoption gap (exporting test helpers), and Cargo.lock/stamp timestamp manipulation.
- Validation boundary: PASS (bound to 42b247c3971fec15eb80664eb3f7d3b284c4a969): git diff --check, clang-format --dry-run --Werror, contrib/ci/check-source.py, build-asan genesys-self-test 6/6 (0.04s, ASan/UBSan/LSan) + src/fwupdtool, build-hw genesys-self-test 6/6 (0.02s) + src/fwupdtool, bash -n run-s15-safety-gates.sh, independent L2 delta review (code-review subagent: Clean, bound to 42b247c3971fec15eb80664eb3f7d3b284c4a969). NOT RUN: real-hw 4 P0 safety gates & 3-hub flash (awaiting Owner run).
- Next action: Await Owner to run /home/gene/proj/fwupd-mr-p34/artifacts/s15-hw/run-s15-safety-gates.sh and 3-hub hardware regression on 42b247c39 before any push or PR #11477 reply.
- PLAN reconciliation: `not_applicable`
