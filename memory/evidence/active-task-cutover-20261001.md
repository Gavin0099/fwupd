# Active-task cutover preservation matrix - 2026-10-01

Status: BLOCKED BEFORE CUTOVER; independent review returned CHANGES_REQUESTED / HIGH.
Operation: manual verified-archive replacement-state cutover.
Authority scope: operational memory only. No P40 firmware write, source edit, PLAN edit, push, or obligation-ledger mutation is authorized by this matrix.

## Frozen identities

| Item | Identity |
| --- | --- |
| Predecessor path | `memory/01_active_task.md` |
| Predecessor SHA-256 | `7db715bc1c53f3ab6fdb324e7598961c81d4ee249abd64cf5eeac3886645ff82` |
| Predecessor Git blob | `d3bd82fb98d25ac7e5bc0daf33f722345af18acc` |
| Predecessor metrics | 95 lines; 14499 characters/bytes |
| Exact rollback archive | `memory/archive/active_task_20261001_pre_cutover.md` |
| Archive SHA-256 / Git blob | `7db715bc1c53f3ab6fdb324e7598961c81d4ee249abd64cf5eeac3886645ff82` / `d3bd82fb98d25ac7e5bc0daf33f722345af18acc` |
| Archive equality | `cmp` passed; byte-identical to predecessor |
| Sole replacement candidate | `memory/archive/active_task_20261001_replacement_candidate.md` |
| Candidate SHA-256 | `84b3245098820fda3b6302f843a60cb0781a459727375e4ead683fe8799e259a` |

## Preservation matrix

The replacement is a retrieval index, not a new authority source. Existing daily records remain the event-history source; earlier `next_step` values do not grant current authorization. The candidate preserves the current P40 write boundary and F-7 partial-adoption status separately from historical state.

| Predecessor anchor | Class | Existing durable pointer / state | Preservation mode / replacement location / authority effect |
| --- | --- | --- | --- |
| L5 `MEM-OBL-00CB5E8FBB19229D`, Docker prerequisite check | authority reference / unresolved obligation | `memory/.pending_memory_obligations/01a0f1d3-a92b-74b3-a2a6-60882a33078b/MEM-OBL-00CB5E8FBB19229D.json` remains `pending`; observation records the original blocked result | Exact event text retained; pending state is not cleared by a later successful container build |
| L6 governance baseline and local hooks | recorded adoption state | F-7 receipt and current governance commit | Superseded current state points to the committed F-7 result; no full-adoption or enforcement claim |
| L7 prior framework pin `24ba84cb0dd374f241b6ba080015aef1d106a022` | version/authority reference | `governance/.update-receipt.json` records before/after and fresh upstream target | Prior pin retained as the receipt's `framework_before`; current pin remains `b1342c3abc5d1c7b1bbf52dca27721c6e492a190` |
| L8-L10 S0 / Lenovo CLI review | review disposition / evidence pointer | `memory/evidence/p40-s0-lenovo-cli-review-20260922.md` | Exact existing pointer retained; S0 remains closed, with no new CLI capability claim |
| L11-L14 S1-C raw descriptor / embedded PROJECT comparison | evidence status / claim ceiling | `memory/2026-09-23.md`; `memory/evidence/p40-s1-runtime-project-comparison-20260923.md` | Existing descriptor comparison remains historical evidence; later identity observations do not promote S3 to full PASS |
| L15-L16 parser-only S2a / gate pending | historical implementation status | `memory/2026-09-24.md`, projection `d439a678609e2fffa7dd86e28ff24395d37f876847d14ab4d2bf5fa75a2450cc` | Retained as dated history; later strict S2b implementation/test is separately recorded, not backdated |
| L17-L18 `--uss=d`, suspend disabled / pre-run unknown | unresolved environment state | `memory/2026-09-23.md` session-derived record `1a6956742bb96f915c27bfc9a457e3fa9c343ef296b2eab64167b1777f32b4fb` | Candidate preserves disabled state and unknown pre-run value; no restoration claim |
| L22-L23 readiness / broad build and hardware non-claims | validation status / claim ceiling | Dated event records and current F-7 dry-run | Replaced only by newer directly observed build/F-7 results; runtime and adoption non-claims remain explicit |
| L24-L28 live identity unobserved / coldplug warning | historical observation / safety boundary | `memory/2026-09-29.md` and `memory/2026-09-30.md` | Earlier blanket unobserved status is marked superseded by partial later Hub/HID observations; current live `RemoveDelay` remains unverified and setup/ISP safety is retained |
| L29-L31 parser test next step / S3-S7 write blocked | historical continuation / firmware authorization boundary | `memory/2026-09-24.md` through `memory/2026-09-30.md` | Historical steps remain event history; candidate records the later authorized L2 attempt as failed/partial and requires renewed explicit authorization for any later write |
| L33 / `1a6956742bb96f915c27bfc9a457e3fa9c343ef296b2eab64167b1777f32b4fb` | S1 partial result / claim ceiling | `memory/2026-09-23.md` | Exact identity-to-daily pointer retained; historical only |
| L35 / `1eb69a4b9215aca059eb719494c0f18996019b298c0199c65d8f8e6b9fe85bf4` | S1-C descriptor result | `memory/2026-09-23.md` | Exact identity-to-daily pointer retained; historical only |
| L37 / `d439a678609e2fffa7dd86e28ff24395d37f876847d14ab4d2bf5fa75a2450cc` | S2a test / status | `memory/2026-09-24.md` | Exact identity-to-daily pointer retained; later S2b state is separately stated |
| L39 / `b7750adbb4b6105910d20b57aaa664811d532137f9ca587849e58e823d267561` | strict PROJECT/IC gate / test status | `memory/2026-09-24.md` | Exact identity-to-daily pointer retained; no generic Genesys behavior claim |
| L41 / `9e467d8817858e06341dc08e39f55e6e01e2bea284ec590594f4bbd30273bda4` | environment blocker / no-bind boundary | `memory/2026-09-24.md` | Exact identity-to-daily pointer retained; historical only |
| L43 / `385130f293a540dc160905b9ee955964232c9991532878fbb12a2f0db186455c` | USB mapping / no-force boundary | `memory/2026-09-24.md` | Exact identity-to-daily pointer retained; historical only |
| L45 / `b843e5ecf8f6a89740559809945412920adfd0897c7d0f4244c542ae0efecc2d` | USB mapping / no-force boundary | `memory/2026-09-24.md` | Exact identity-to-daily pointer retained; historical only |
| L47 / `45b90457545da35d0bcf00a0fdbee65c2b0f7d32a476f2dc58e502d1eab7a7cc` | S3 acceptance / no-write boundary | `memory/2026-09-24.md` | Exact identity-to-daily pointer retained; no S3 PASS promotion |
| L49 / `cdb35f05e86d4d6af478bf777a97e187638ea7aa5e2b182e90ed1b42b82e21a6` | setup/ISP side effect / no-write scope | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; current coldplug safety is stated separately |
| L51 / `888b99928a246e344bbd59a042d536d080ea88166254ac4ff6abb13667e64159` | owner-approved S3 acceptance / no-write scope | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; historical acceptance only |
| L53 / `2b3e37dc66bfc8231a07036e79ec4f0891840d4394848caf6397842dbd7126ba` | owner-approved S3 acceptance / no-write scope | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; historical acceptance only |
| L55 / `dcce247158fe3c57a15ef99df5335d9c4f9492d034dfbc727cec4973b4e4d099` | S3 pre/post mode capture / no-write boundary | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; no new probe authorized |
| L57 / `23e0dbd08c6bf69b35b2ce6f8064520afa84609eb298a770bf76ca2c30402f13` | partial live S3 observations / claim ceiling | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; full S3 remains unclaimed |
| L59 / `2b5f9b0a583250eacea91ec608b3bf928df2f5ada8b47d035ac178140244f8d5` | HID association / claim ceiling | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; no proxy inference promoted |
| L61 / `84d1940b15dcd4f4e846b7c7202cd2f0cdb992e3f1fafbabc58ece385a00d4dd` | inconclusive ISP observation / recovery | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; inconclusive stays inconclusive |
| L63 / `dac347d1e1413c73b9a6e898f1fe8371c869d944a700f5a5b5bc065d5e313537` | positive control / scope limit | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; control does not prove 1151 behavior |
| L65 / `1eae2856ae7bd1577e7c219f12f165e010038dfcd207df058c2eeee7002ea06a` | corrected read bug / voided observations | `memory/2026-09-29.md` | Exact identity-to-daily pointer retained; voided evidence remains voided |
| L67 / `60ed2cb7573bdcdcfe00f3b8dd8ae79471d6073d3ca48ba8a995176ced04f1eb` | lifecycle decision / no-write boundary | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; no authorization inferred |
| L69 / `8dace222bf6456964e2e3be9c5f9117aa67de264f98c74f1612846e7db44e59b` | HID transport implementation / unvalidated hardware status | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; test and hardware boundaries remain separate |
| L71 / `05645eefb94f7af072995095cbf48164e711a569defc6493f1536b526fbd34bd` | one-shot coldplug result / recovery condition | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; does not prove the later delay value |
| L73 / `3022b0f03ce932c77e2f93ad41e6379c9882e7a403babcdfcbc0cae9f7d75556` | offline S4 status / owner decisions | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; prior next step is historical |
| L75 / `9d29193c8824366af5239e3d007f8c0c4eedcc343b29a24ec97240a393c259e0` | payload/order design status | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; no update order inferred for current work |
| L77 / `dfdb2463350053d84b8912287cd7e9dcd85ff8cf601e37b0c5eba81b1d9ecf91` | erase-first/no-rollback risk / owner choice | `memory/2026-09-30.md` | Exact identity-to-daily pointer plus explicit current no-retry boundary; risk not removed |
| L79 / `0532e7349377c2fc3a6ae0a586aa02f3c89a989ab0a6082785c1620deceaa2ab` | incompatible P34 payload / no-write status | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; no product compatibility claim |
| L81 / `4171e52f9ac181a4cdbf81e8bcdcf1746df0361b6b6855c44be651df9bfef9e2` | L3 backup/dump and image preparation | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; bank2 bootability remains unclaimed |
| L83 / `1b874ea07bf7847f803c067a2bf6f1186395cf06fb748c1383bda685e411f048` | non-codesign result / open teardown difference | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; no codesign claim broadened |
| L85 / `3b72e9ceaf81b705e99ea0ac0fa6441e1d9f9fca820afb006c353163059b091e` | Lenovo flow / reset design history | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; not a current write authorization |
| L87 / `a69cba6ace0f7d469b31b5f42ef4d698c45b307ad3d614e36bf4f3d4c27b2067` | exit-ISP implementation / no-write state | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; previous no-write status is historical |
| L89 / `4562ee22ae04182f6e1e7abcbce288a9042be56a83e9a2c7c91016d89584f4d4` | dual-image same-version decision | `memory/2026-09-30.md` | Exact identity-to-daily pointer plus explicit historical bank-policy note; no universal policy claim |
| L91 / `a4cc9be58ed796a5981fbe8aa269a8a8c152377338984bae8c7807545bcf2174` | ISP-flow applicability / no-write scope | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; historical only |
| L93 / `f99ca463b302c264562790d96e2f54f7810e4c3e1df9dae2e4fdc291ed40e64b` | L3 dump / exit-reset evidence and limits | `memory/2026-09-30.md` | Exact identity-to-daily pointer retained; L1/L2 and write behavior not inferred |
| L95 / `864ab9b2724e7660a950660757f4047a56364822367f5b47916bb89b148a7334` | Docker blocker projection / no daily match | No existing daily canonical record; obligation JSON `MEM-OBL-5E77875AE8C1ADE1.json` is marked resolved; the observation preserves the original blocked event | Full text retained verbatim in candidate, explicitly historical; no ledger state rewritten |
| New 2026-10-01 L2 attempt | irreversible device/update state and claim ceiling | Session tool result; prior/pre/post dump hashes and descriptor baseline as reported in the session | Candidate states `rc=3`, identical dump, baseline pass, update success NOT CLAIMED, and no retry without renewed owner authorization |
| New F-7 update | framework status / adoption claim ceiling | Committed `governance/.update-receipt.json`, `governance/framework.lock.json`, and post-commit F-7 output | Candidate states local update commit/HEAD, no push, F-7 stages complete, maturity partial due missing validator |

## Independent review result

Reviewer: Explore read-only independent review. Candidate SHA-256: `84b3245098820fda3b6302f843a60cb0781a459727375e4ead683fe8799e259a`.

Verdict: CHANGES_REQUESTED / HIGH. The new 2026-10-01 L2 attempt and dump comparison cite only a session tool result; this candidate and matrix provide no durable evidence path or daily record. The earlier S3 record does not establish this later L2 event.

Coverage: the reviewer checked every preservation row, including all 31 matched daily-record identities and the unmatched Docker projection. Other requested claim ceilings and status distinctions were reported as preserved.

Disposition: STOP before active-state write. Do not revise this candidate or start another candidate with the same manual compression/cutover method. The exact predecessor remains active and byte-identical to the rollback archive.

For rows L33-L93, the preservation mode is an exact pointer to the existing daily event record named in the third column; replacement location is the candidate's Historical Event Records section; authority effect remains historical event evidence only, not current authorization. Row L95 is verbatim preservation of the unmatched active-only projection. The base rows specify their own exact pointer or verbatim mode and current-state replacement location.

Review was completed for the exact candidate SHA-256 above against this matrix and frozen predecessor. The candidate was not applied; active-task cutover stopped with CHANGES_REQUESTED / HIGH. Do not revise this candidate or start another attempt with the same manual compression/cutover method. Any alternative durable-state versus retrieval-index design requires a separate owner decision.
