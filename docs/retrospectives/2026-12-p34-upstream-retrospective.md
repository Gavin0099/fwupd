# fwupd P34WD-40 Upstream 開發完整復盤（2026-11-02 – 2026-12-08）

> **保存位置：** 個人管理倉庫 `Gavin0099/fwupd`（分支 `ws/p34wd40`，不提交至 `fwupd/fwupd` 上游）。
> **里程碑狀態（已驗證即時事實）：** `fwupd/fwupd#11477` 已於 **2026-12-08T12:14:33Z** 經 `@hughsie` 正式 **APPROVED & MERGED**（PR HEAD `dec534bc9ebea237f8a61174573345f2ddf6bd54`，merge commit `ecb604a296f79fee8a6b432a807d7514f7ecb825`）。本文件記錄上游開發與實機驗證復盤，不代表 LVFS 正式發佈或 P40 相容性已結案。

---

## 一、核心結論與關鍵指標（已驗證事實）

- **最大工程教訓：** 初期過度聚焦於快速完成產品功能，未先徹底盤點 `fwupd` 原生架構、生命週期與上游慣例，導致撰寫了過多客製化防護與合成測試，後續經 Richard Hughes（`@hughsie`）審查逐步收斂；但同時也發掘了 `fwupd` 共用架構缺口，並在維護者重構後及時補回兩個關鍵 IC 硬體安全行為。
- **開發週期：** 36 天（2026-11-02 最早相關 PR 至 2026-12-08 正式合併）；正式 P34 PR `#11477` 審查期 14 天（2026-11-24 – 2026-12-08）。
- **程式碼收斂：** 第一版 Draft `fwupd/fwupd#11395`（`+6,647 / -101`）收斂至最終 `fwupd/fwupd#11477`（`+300 / -46`；兩者範圍不同，部分共用能力已拆至獨立前導 PR 合併，並非單純刪除）。
- **P34WD-40 實機驗證（commit `42b247c39`）：** S15-A 4/4 P0 安全閘門 PASS + S15-B 三層 Hub 複合更新（L2/L3 降版 + L3→L2→L1 升級回歸 `86.24 / 87.16 / 88.17`）PASS。
- **外部整理等價比對：** `42b247c39` 與 Richard 整理後合併的 `dec534bc9` 在全部 7 個 Genesys 相關檔案（device C/H、Rust 定義、self-test、README、兩份 quirk）內容完全一致；惟上游 base 已推進，不能推論整庫環境完全等價。

---

## 二、完整開發歷程（8 階段）

| 階段 | 日期 | 事件與關鍵 Commit / PR | 教訓 |
|---|---|---|---|
| 1 | 2026-11-02 – 11-14 | Emulation 與原始 P34 實作（`#11314`, `#11315`, `#11395`，均未直接合併） | 遇測試框架問題先確認是否真需修改 Core，避免先擴大底層功能 |
| 2 | 2026-11-19 – 11-23 | Richard 重構 Genesys HID Proxy（`#11439`）與 64KB Page Boundary Chunk（`#11467`） | 優先使用上游既有或願提供的共用能力，再實作產品特殊行為 |
| 3 | 2026-11-24 – 11-30 | 建立正式 P34 PR `#11477`，並透過獨立前導 PR 解決 Composite ID、Parent VID/PID、Project 驗證、Backend Parent Emulation | 共用架構改善拆為獨立 PR，產品 PR 聚焦產品需求 |
| 4 | 2026-12-02 – 12-05 | 第一輪重大 Review；拆出 `#11533` 重構 Flash Bank 資料結構並 Rebase | 除功能正確外，須證明設計必要性、封裝合理性與維護成本 |
| 5 | 2026-12-07 | 精簡至 `e4f738814`；Richard 直接重構並推送 `f9cb488` 要求實機驗證 | 維護者直接重構後仍須做產品端硬體安全審查 |
| 6 | 2026-12-08 上午 | 找出 `f9cb488` 兩個硬體缺口（GL3523 Backup Flag 被後續 `fw_type` 覆蓋；GL3525 缺少無效降版拒絕），以 `c035282b3`（`+42/-1`）最小修正並通過實機驗證 | 真實 IC 安全不變量不能因精簡程式碼而消失 |
| 7 | 2026-12-08 下午 | Richard 要求將 GL3525 降版檢查自 `write_firmware()` 提前至 `check_firmware()` 或 `prepare()`；收斂為 `42b247c39`（純搬移 `+40/-40`，零新增 API）並重跑實機驗證 PASS | 除功能與安全外，須審查生命週期階段、函式責任與錯誤 UX |
| 8 | 2026-12-08 晚間 | Richard 整理為單一 commit `dec534bc9`、正式 Approve，並於 `2026-12-08T12:14:33Z` 合併（`ecb604a29`） | 進入主線僅完成 Upstream 階段，後續仍須完成 LVFS 與既有產品回歸 |

---

## 三、PR 關聯總表（共用能力與產品交付）

| PR | 改善項目 | 作者 | 狀態 |
|---|---|---|---|
| `fwupd/fwupd#11439` | Genesys HID Proxy 架構重構 | Richard | Merged |
| `fwupd/fwupd#11467` | Chunk 與 64KB Page Boundary 處理 | Richard | Merged |
| `fwupd/fwupd#11478` | 多層 Backend Parent Emulation 修正 | Gavin | Merged |
| `fwupd/fwupd#11486` | Composite ID 隨 Parent 關係更新（替代 `#11480` 方向） | Richard | Merged |
| `fwupd/fwupd#11493` | Parent VID/PID Instance ID | Richard | Merged |
| `fwupd/fwupd#11494` | Strict Project 與 IC 驗證 | Richard | Merged |
| `fwupd/fwupd#11501` | 避免 Parent 重複 Probe 導致 PID 錯誤 | Gavin | Merged |
| `fwupd/fwupd#11533` | Firmware Bank 資料結構重構 | Gavin | Merged |
| `fwupd/fwupd#11477` | P34WD-40 三層 Hub 完整更新支援（`dec534bc9` / merge `ecb604a29`） | Gavin / Richard | **Merged** |

---

## 四、硬體安全不變量與十二項工程教訓

### 硬體安全不變量（不可因重構消失）
- **GL3523（L2 `17EF:1122` / L3 `17EF:1123`）：** 優先從 Bank 1 開機，因此必要時必須先備份 Bank 1 至 Bank 2 再更新 Bank 1；`FU_GENESYS_USBHUB_FLAG_BACKUP_HUB_BANK1` 須於 `prepare()` 開頭清一次，避免多 `fw_type` 迴圈覆蓋或提早返回殘留。
- **GL3525（L1 `17EF:1121`）：** 開機固定選擇有效且版本較高的 Bank，因此在 `DUAL_IMAGE` 且另一有效 Bank 版本較新時，必須在進入 `write_firmware()` 前拒絕寫入無法成為執行版本的舊韌體（同時保留升版、同版重刷與 Mask-ROM Recovery）。

### 十二項工程教訓（已轉化至 Skill，見第六節追溯表）
1. **先研究框架，再設計實作：** 先盤點 `fwupd` Core／Plugin／API／Quirk，再決定最小必要補強。
2. **明確分層責任：** Core（拓樸／CompositeId／流程）、Plugin（IC 協定／Flash／Bank／硬體限制）、Quirk（VID/PID／Proxy／Flag／Delay）、CAB Metadata（GUID／版本／`<requires>`）、LVFS（簽章與配送）。
3. **共用功能與產品 PR 分開：** Core Bugfix、資料結構重構（如 `#11533`）先獨立合併。
4. **先驗證既有安全保障：** 新增防護前須證明存在可達的錯誤路徑，不重複實作 `PROXY_REQUIRED` / `REFCOUNTED_PROXY` 已提供的保障。
5. **不為精簡犧牲硬體安全：** 每個硬體保護須保留簡潔 1 行硬體後果註解。
6. **對齊完整生命週期與 Failure UX：** 依實際 Call Path、資料有效時機與函式責任放置檢查（本次 GL3525 降版檢查移至 `check_firmware()`；其他 Plugin 須查自身實際 Call Path，不可硬套單一函式）。
7. **測試價值優先於數量：** 不為單元測試將內部 helper 匯出到 `.h`；優先使用 focused unit test、captured emulation、硬體驗收。
8. **高風險功能必備負向驗收：** 保留四項 P0 安全閘門（`verify-project`、Parent GUID、Missing HID Proxy、GL3525 無效降版），並綜合執行階段、通訊／Log 與裝置狀態證據，誠實揭露限制（不可單靠缺少擦寫字串或 sysfs 不變宣稱零擦寫）。
9. **外部 Rebase / Squash / Force Push 必做等價比對：** 區分受影響檔案內容等價（7/7 相同）與整庫／上游 Base 等價。
10. **建置與測試 Provenance：** 核對 repo／worktree／HEAD 與原始 exit code；重用相依產物（如 Rust / `Cargo.lock`）須驗證來源、相依、建置設定與產物關聯，不得以 `touch` 時間戳作為建置有效證明。
11. **獨立 Reviewer 挑戰必要性：** 除找 Bug 外，須挑戰「是否必要存在」「既有框架是否已涵蓋」「階段與 UX 是否合理」。
12. **開源協作前置化：** 架構不確定時提早用小型 PoC 與維護者對齊方向，並參與同領域 PR Review（如 MST9U Scaler `#11513`）。

---

## 五、工程參考流程（建議，非新增強制 Governance Gate）

> 以下 `S0–S14` 與 21 項 Checklist 為**工程參考建議**，並非新增的強制 Governance Gate；已知相容 IC 的 Quirk-only 新機種可採輕量路徑。

- **參考流程（S0–S14）：** S0 原始 SPEC 與硬體不變量 → S1 同步 Upstream 與 Worktree → S2 盤點 Core/Plugin/Quirk/CAB → S3 最小 PoC → S4 獨立設計審查 → S5 拆分共用 Bugfix/Refactor → S6 產品實作 → S7 本機 Build 與正負向測試 → S8 實機與 Emulation → S9 SHA-bound Independent Review → S10 提交 PR → S11 最小 Delta 處理 Review → S12 Approved/Merge → S13 LVFS E2E → S14 Closeout。
- **新機種導入參考檢核（21 項）：**
  - *需求與架構（5）：* 原始 SPEC 與硬體不變量；IC/VID/PID/Proxy/拓樸；是否可 Quirk-only；既有 API 與相似 Plugin；實際 Call Path 與函式責任。
  - *開發與治理（5）：* Governance 與 Domain Skill 載入；Repo/Worktree/Base SHA；共用重構與產品分離；新增 API/防護必要性；獨立 Reviewer 挑戰假設。
  - *測試與證據（5）：* Build/Style/Unit Test；負向安全閘門與正向案例；Bank/Composite/Replug 實機；Binary/Quirk/CAB/依賴與 SHA Provenance；既有 Genesys 相容性或明確列待測。
  - *上游交付（4）：* PR Description 與 Diff 一致；外部 HEAD 變更 Delta Review；Upstream CI 與 Review 通過；確認 Merged 至 `main`。
  - *正式交付（2）：* LVFS Composite CAB E2E；適用 Closeout 與 Memory 記錄。

---

## 六、證據狀態、剩餘待測項與知識追溯

### 狀態分類（區分已驗證事實／待測項／架構限制）

| 項目 | 狀態 | 說明與限制 |
|---|---|---|
| `fwupd/fwupd#11477` 上游合併 | **VERIFIED (MERGED)** | `2026-12-08T12:14:33Z`，`dec534bc9` / merge `ecb604a29` |
| P34WD-40 4 項 P0 安全閘門 + 三層 Hub 更新 | **VERIFIED (`42b247c39`)** | `run-s15-safety-gates.sh` 4/4 PASS + `run-s15-regression.sh` Phases A–D PASS；`42b247c39` 與 `dec534bc9` 7 個 Genesys 檔案逐檔一致 |
| P40 / 既有 Genesys Hub 實機相容性 | **PENDING** | 尚未接上 P40 實機回歸，不得宣稱完成 |
| L1 跨版本升級實機驗證 | **PENDING** | 僅驗證 L1 同版重刷（`86.24 -> 86.24`）與降版拒絕（`86.24 -> 86.17`） |
| 雙台相同 P34 同時連接 | **PENDING** | 目前僅有單台實機 |
| 3-Hub 完整 Emulation Replay / Upstream `device_tests` | **PENDING** | 3-hub 同時 `emulation-tag` 仍有 `setup.json` 覆蓋問題；且實機 capture 含未授權公開之客戶韌體 payload |
| LVFS Composite CAB 正式 E2E | **PENDING** | 尚未進行正式 LVFS 簽章與配送驗收 |
| 正式 Governance R2 Closeout | **UNSUPPORTED / NOT APPLICABLE** | 外部無註冊 submodule 之 worktree（如 `fwupd-mr-p34`、`s15-f9cb488-fix`）依 `Gavin0099/ai-governance-framework#355` 既有裁決屬 **UNSUPPORTED**，不重開 `#355`；管理倉庫主線 session end 適用情境另依現有契約處理，不追認 PASS |

### 追溯關係（Retrospective ↔ Skill ↔ Governance Issue）
- **通用 Skill（Canonical runtime）：** `~/.copilot/skills/fwupd-upstream-pr-gate/SKILL.md`（**v1.3**；`artifacts/preserved-skills/fwupd-upstream-pr-gate/SKILL.md` 保留為 2026-12-02 **v1.1** 歷史快照，不覆蓋）。
- **產品領域 Skill：** `.github/skills/p34-hub-verification/SKILL.md`（同步 S15 四項 P0 安全閘門、Gate 4 證據界線與 `fwupd/fwupd#11477` 合併基準）。
- **Governance Issue（已由 Owner 於 2026-12-09 完成補充，不重複留言）：**
  - `Gavin0099/ai-governance-framework#363#issuecomment-7537360916`
  - `Gavin0099/ai-governance-framework#426#issuecomment-7537373977`
  - 相關追蹤：`#301`（規則交付）、`#329`（Reviewer 判斷）、`#355`（CLOSED，外部 worktree R2 邊界）、`#376`（Runtime Hooks）。
- **重要界線：** 完成 Skill 文件更新 ≠ 未來 Agent 已自動採用；實際成效須在下一個真實 Consumer / LVFS 專案中以錯誤復發率、Owner 介入次數、上游 Review 往返次數與總成本進行驗證。
