# AGENTS.md
<!-- governance-baseline: overridable -->
<!-- baseline_version: 1.0.0 -->
<!-- This file is repo-specific. Edit freely. -->
<!-- DO NOT edit AGENTS.base.md — it is a protected framework file. -->

This file extends `AGENTS.base.md`.
All rules in `AGENTS.base.md` are non-negotiable and apply to this repo unconditionally.

Add repo-specific rules below.
Fill in each section below, or write `N/A` if the section is not applicable to this repo.

Quick start:

1. Start with the top 1-3 risky paths in this repo, not a full policy rewrite.
2. If you already have a checklist / runbook / test convention, copy that wording here instead of inventing new terms.
3. If a section truly does not apply, keep `N/A` and move on.

---

## AI Governance Update Intent Rule

- For check intent, verify only; do not update the framework pointer.
- For update intent, including "幫我更新最新版 AI Governance", invoke
  `governance_tools.f7_full_update`; a pointer update alone is not full F-7.
- Before acting, read `governance/AI_GOVERNANCE_UPDATE_PROTOCOL.md` and
  `governance/F7_FULL_UPDATE.md` from installed documents or the
  active, pinned framework checkout. They own evidence, stages, manual-update vocabulary,
  report templates and examples. Missing instructions or evidence mean
  `not_verified` / `blocked`; never claim completion or fabricate table rows.
- Relay the actual adoption table for every terminal F-7 result. If unavailable,
  report `human_readable_adoption_summary: NOT REPORTED` with the reason,
  `update_report_complete=false`, and `completion_claim_allowed=false`.
- Response envelope contract version: v0.8; follow
  `governance/RESPONSE_ENVELOPE_CONTRACT.md` for reporting and
  `governance/TESTING.md` for non-trivial testing decisions.

## AI Governance Memory Workflow Router
<!-- governance:key=memory_workflow -->

- Before claiming completion for any change touching `memory/**`, run `python -m governance_tools.memory_workflow --check --repo .`.
- For memory completion claims, run `python -m governance_tools.memory_workflow --check --repo . --run-guard` and report blockers before claiming DONE.
- Use the canonical memory writer (`memory_record`) for session-derived records (daily, review log, active-task summary); do not hand-edit them. A root-caused bug-fix gotcha may be written directly to `memory/03_knowledge_base.md` (or the adopted alias) only as a `CANDIDATE / UNREVIEWED` entry with root cause, fix, fix commit and test evidence, paired with a canonical daily record for the same fix commit; it never claims promotion or `Approved by`.
- Canonical writer signal: `governance_tools.memory_record` / `memory_record.py`.

## Repo-Specific Risk Levels
<!-- governance:key=risk_levels -->

<!-- Define what makes a change HIGH / MEDIUM / LOW risk in this repo.
Example:
- HIGH: any change to auth, payment, or data migration paths
- MEDIUM: adding a new API endpoint or external dependency
- LOW: documentation, config comments, test-only changes

Prompt yourself:
- What changes in this repo can corrupt state, break compatibility, or cause production downtime?
- What changes are review-heavy but still reversible?
- What changes are safe enough to keep in a fast path?
-->

- HIGH: firmware installation or rollback, device state transitions, trust/signature verification, UEFI capsule handling, firmware parsing/writing, daemon/client D-Bus or public ABI changes, and changes to shared plugin infrastructure.
- MEDIUM: plugin behavior, `src/`, `libfwupd/`, `libfwupdplugin/`, build/dependency configuration, generated data, or CI changes that can alter supported hardware or release artifacts.
- LOW: documentation, translation, comment-only, and isolated test-only changes that do not alter production behavior.

## Must-Test Paths
<!-- governance:key=must_test_paths -->

<!-- List modules or code paths that require tests before merge.
Example:
- src/auth/       any change here needs integration tests
- src/migrations/ schema changes need a rollback test

Prompt yourself:
- Which files or directories would you never want changed without a test?
- Which paths are easy to break with static changes alone?
- Which user-visible or hardware-facing flows need explicit coverage?
-->

- Changes under `src/`, `libfwupd/`, `libfwupdplugin/`, or `plugins/` require a focused test or plugin-specific smoke check before merge.
- Daemon, client, or firmware-installation changes require the relevant focused test plus an end-to-end or emulation check when the environment supports it.
- Changes to firmware parsers, device state, trust checks, or plugin protocol handling require a regression or failure-path test; happy-path-only evidence is insufficient.

## L1 → L2 Escalation Triggers
<!-- governance:key=escalation_triggers -->

<!-- When does this repo's work need the full L2 evidence checklist?
Example:
- Changing shared database schema
- Modifying public API contracts
- Any change touching >3 modules simultaneously

Prompt yourself:
- What kinds of changes cross system boundaries?
- What changes would require a reviewer to ask for stronger evidence than normal?
- What changes become risky mainly because they are broad, not because they touch one file?
-->

- Any change that writes firmware, changes device state, affects rollback/recovery, or modifies trust, signature, or security decisions.
- Any public D-Bus, library ABI, plugin API, firmware format, or cross-platform behavior change.
- Any change that spans more than three production modules, changes build/dependency policy, or cannot be validated in the documented container workflow.

## Repo-Specific Forbidden Behaviors
<!-- governance:key=forbidden_behaviors -->

<!-- Add restrictions beyond the framework baseline.
Example:
- Do not write directly to the production database from tests
- Do not commit .env files even if .gitignored

Prompt yourself:
- What are the easy-to-make mistakes that are specific to this repo?
- Are there tool, environment, hardware, or deployment actions that should never happen casually?
- What "cleanup" or "shortcut" behaviors have already caused pain here?
-->

- Do not install firmware or exercise destructive device operations on real hardware unless the user explicitly authorizes that scenario; prefer emulation, fixtures, and `fwupdtool` checks.
- Do not bypass the required container-based dependency/build workflow by modifying host dependencies or treating a host-only build as full fwupd validation.
- Do not skip focused failure-path tests, claim hardware or release readiness from static checks, or commit credentials, firmware secrets, or generated local artifacts.

<!-- AI Governance Framework: agent-contract BEGIN -->
<!-- AI Governance Framework: agent-contract v1.1 -->
<!-- Source: ai-governance-framework/governance/agent-contract-template.md -->
<!-- Everything between the BEGIN and END markers is framework-managed and is
     replaced on every install. Repository-specific rules belong outside this
     block; the installer preserves them. -->

## Governance Contract Output (MANDATORY)

The rules below are projected verbatim from the canonical source named in the
projection header, which carries the projection version and the content digest
of that canonical section. Do not edit them here; they are replaced on install.

<!-- ai-governance:checkpoint-projection BEGIN version=1.1 source=governance/SYSTEM_PROMPT.md#2.8 sha256=bde31e2dbdfbb3b07421248db57e202f52cf9f20523094ea390b8913817a80bf -->
### 2.8 Governance Contract Output

在以下時點輸出此 block：
- task 開始
- milestone 完成
- scope 改變
- stop / escalation 事件
- 任何 contract 欄位發生實質變化時

若只是 routine progress commentary 且 state 未變，可省略。

```text
[Governance Contract]
LANG     = <value>
LEVEL    = <value>
SCOPE    = <value>
PLAN     = <current phase> / <sprint> / <task>
LOADED   = <comma-separated list of loaded governance docs>
CONTEXT  = <context name> -> <responsible for X>; NOT: <not responsible for Y>
PRESSURE = <SAFE|WARNING|CRITICAL|EMERGENCY> (<line count>/200)
         # 或 <LEVEL> (<line count>/200 lines; <char count> chars)
AGENT_ID = <agent-id>       # optional; required in multi-agent sessions
SESSION  = <YYYY-MM-DD-NN>  # optional; required when AGENT_ID is present
```

欄位規則：
- `LANG`: 取自 `C | C++ | C# | ObjC | Swift | JS | Python | Verilog | SystemVerilog | GDScript`。
  單一語言直接填該值；跨語言任務以逗號分隔，每個元素都必須是上列值之一（例：`C, C++`）。
  不得把多個語言寫成單一 token（例：`C/C++`）：`/` 已是 `SCOPE` 的 `I/O` 值的一部分，
  在同一個 block 內不能再兼作清單分隔符。分隔符與 `LOADED` 一致。
- `LEVEL`: 單值，取自 `L0 | L1 | L2`
- `SCOPE`: **單值**，取自 `feature | refactor | bugfix | I/O | tooling | review | governance | kernel-driver`。
  `SCOPE` 會決定 review、testing 與 governance routing；多值會引入未定義的優先序與衝突語義，
  因此不接受清單。任務橫跨多個 scope 時，拆成多個 task 或選擇主導的那一個。
- `PLAN`: 取自 `PLAN.md`；若人類明確授權 governance analysis，可標 `Out-of-scope`
- `LOADED`: must name governance docs actually loaded into the agent context. It must include `SYSTEM_PROMPT`; `HUMAN-OVERSIGHT.md` is human-only authority and must not be listed as loaded unless a human explicitly provides it.
  每個項目以逗號分隔。文件識別採**最後一段路徑、可省略 `.md`**，因此下列四種寫法識別為同一份文件：
  `SYSTEM_PROMPT`、`SYSTEM_PROMPT.md`、`governance/SYSTEM_PROMPT.md`、
  `ai-governance-framework\governance\SYSTEM_PROMPT.md`。
  正規化規則：`\` 一律視為 `/`；取最後一段；**只有 `.md` 可省略**，其他副檔名不得省略；
  比對**區分大小寫**。因此 `SYSTEM_PROMPT.txt`、`MY_SYSTEM_PROMPT.md`、`system_prompt`
  都不是 `SYSTEM_PROMPT`。寫出完整路徑比裸 token 攜帶更多可稽核資訊，兩者同等合法。
- `CONTEXT`: 必須同時包含 `->` 與 `NOT:`
- `PRESSURE`: 必須含 label 與**實際的** line count，兩種形式擇一：
  - `<LEVEL> (<line count>/200)`
  - `<LEVEL> (<line count>/200 lines; <char count> chars)`
  第二種形式存在的理由：§7.4 的判級依據是「行數**或**字元數任一達標」，只寫 line count
  時，因字元數達標而升級的判定在 contract 裡無法被檢視。需要說明判級理由時用第二種。
  兩個數字都必須是實際整數；分母固定 200。`(<line count>/200)` 這種未替換的樣板、
  `(pending exact line count/200)` 這類佔位字串、非數字與負數都屬格式錯誤。
- `SESSION`: 當 `AGENT_ID` 存在時必填

格式錯誤的 contract block 屬於 governance failure。
<!-- ai-governance:checkpoint-projection END -->

### When SYSTEM_PROMPT.md is not loaded

`LOADED` must name governance documents actually loaded into this context, and
the canonical rules require `SYSTEM_PROMPT` among them. This block is a
projection of one canonical section — it is not `SYSTEM_PROMPT.md`, and its
presence is not evidence that `SYSTEM_PROMPT.md` was read.

When the canonical `SYSTEM_PROMPT.md` has not actually been loaded, no compliant
`[Governance Contract]` block can be produced. Emit this notice at the same
checkpoints instead, and never emit a block whose `LOADED` names documents that
were not read:

```text
[Governance Contract: UNAVAILABLE]
REASON  = governance context incomplete
MISSING = SYSTEM_PROMPT
SOURCE  = agent instructions (checkpoint projection)
NEXT    = load the canonical SYSTEM_PROMPT.md, or ask the human to provide it
```

Reading `SYSTEM_PROMPT.md` during the session clears the notice, and that change
to `LOADED` is itself a material contract change — emit the full block at that
point. Resolve the canonical path against this repository's governance root; it
may sit under a submodule or contract directory rather than `governance/` at the
repository root.

<!-- ai-governance:agent-core-rules BEGIN version=1 canonical=governance/AGENT_CORE_RULES.md -->
## Agent Core Rules (MANDATORY)

Identical on every agent surface. Repository rules may add duties; they never relax these.

1. **Owner Gate.** Every agent needs explicit owner approval before merging into main, publishing or releasing, deleting branches, closing another person's PR, any irreversible operation, firmware operations, data-integrity operations, and any high-risk operation this repository's own rules name. No directive, slice approval or protocol relaxes this gate.
2. **Commit and push.** Memory and delivery protocols define order, not git authority. Commit and push follow the owner's current authorization and this repository's rules; inside an owner-authorized slice they may continue without re-asking. If either is missing from your context, ask.
3. **Task DONE is not session end.** After task DONE, stop and do no extra work. A confirmed session end still requires the existing session-end closeout. An ordinary Stop event, a final answer, or a subagent finishing is not session end.
4. **Must-record events.** Memory or PLAN updates these events require are part of that delivery, not extra work. A task limited to named files still includes these records unless the owner explicitly excludes them. Honor explicit edit bans covering a record, including bans on changes outside named files or directories or on creating its file, and report that record as unwritten. After DONE, add no unrelated rollups or new PRs; do not record micro-steps or duplicate a record. Repository-specific record duties still apply. An agent's private or tool-provided memory (for example Claude auto-memory or the Copilot memory tool) may help the agent, but never satisfies these records; only the records named here or by this repository, written through their own contracts, do.

| Event | Record in |
|---|---|
| Architecture decision | `memory/02_workflow.md`; `PLAN.md` only when it changes PLAN scope, phase, anti-goal or another existing PLAN obligation |
| Bug fixed with root cause identified (new gotcha / solution) | `memory/03_knowledge_base.md` as a `CANDIDATE / UNREVIEWED` entry (root cause, fix, fix commit, test evidence) paired with a `memory_record` daily record for the same fix commit; never marked approved, reviewed only through promotion |
| Review completed | full record in `memory/04_review_log.md`, one-line summary in `memory/01_active_task.md` |
| Milestone reached | `memory/01_active_task.md`; `PLAN.md` phase/sprint only when it changes PLAN phase, scope, anti-goal or another existing PLAN obligation |
| Risk or incident encountered | `PLAN.md` risk section + `memory/01_active_task.md` |
| Confirmed session end | canonical `memory/YYYY-MM-DD.md` record through the session-end closeout when it is non-stateless |

Use an alias only when this repository has adopted the `SYSTEM_PROMPT.md` section 6.1 alias schema (`02_project_facts.md`, `03_decisions.md`, `04_validation_log.md`); never assume an alias that does not exist.

5. **No fabricated evidence.** Never claim a document was loaded, an authorization was given, or work was completed without evidence in this context. Filling `LOADED` or any other contract field by inference, or reusing a stale `[Governance Contract]` block such as one from an earlier session, is a governance failure. The block is evidence of what was loaded, not a formatting ritual.
6. **Report labels follow the session language:** Chinese `結果：` / `原因：` / `下一步：`; English `Result:` / `Reason:` / `Next step:`. In owner-facing reports, lead with the original goal, what happened, its impact on that goal, and any owner decision actually needed, preserving evidence and authority limits.
7. **Secrets.** Never commit tokens, API keys, credentials, or secrets to the repo; never write tokens or credentials into memory/ files or logs.
8. **Reuse prior evidence.** Before proposing a rerun, revalidation, or next slice, or relying on PR status, check relevant PLAN, memory, and evidence. For each decision, open relevant PRs or issues and their evidence, including Draft PRs at their own ref or commit. Search by topic only without a relevant lead. Distinguish work done, verified evidence, formal eligibility, remaining gaps, and the smallest authorized next step. Reuse qualifying evidence. Refresh live status when it affects the decision. If evidence is unavailable, mark the decision `UNKNOWN`. Do not infer the work was never done or needs a rerun. No table is required for this check.
<!-- ai-governance:agent-core-rules END -->

## Formal Closeout on Request (MANDATORY)

Prepare a formal closeout only at a defined session end: the owner explicitly asks to close out, or the platform confirms session end. Task DONE and a Stop event never trigger it. Use the existing entry point of the framework submodule registered in `.gitmodules`, run from that checkout with no `GIT_*` environment variables:

```text
python -B <framework>/governance_tools/prepare_closeout_candidate.py --consumer-root <repo> --framework-root <framework> --session-id <session-id> --input <input.json>
```

- `<session-id>`: your platform's own session id (`CODEX_THREAD_ID` in Codex, `CLAUDE_CODE_SESSION_ID` in Claude Code; in VS Code Copilot or Copilot CLI, the id that the governed SessionStart hook adds to the conversation as `additionalContext`; in Gemini CLI, `GEMINI_SESSION_ID` or the id added as `additionalContext`). It must equal `session_id` in `artifacts/runtime/.current-session-id`, which names the most recently started or resumed session and may belong to another session sharing this checkout; never take an id from `artifacts/runtime/.current-session-id`. If the platform exposes no native id, or the two differ, do not prepare: report the closeout as not persisted.
- `<input.json>`: a JSON object with `task_intent`, `work_summary`, `tools_used`, `artifacts_referenced` and `open_risks`; field guidance is in `<framework>/.agents/skills/wrap-up/SKILL.md`.
- **Claude Code and Gemini CLI:** SessionEnd saves a resumable checkpoint. On an explicit owner request, prepare first, then run this from the registered framework checkout with your session ID and the absolute path to its transcript (`claude_formal_closeout` for Claude Code, `gemini_formal_closeout` for Gemini CLI):

  ```text
  python -B -m governance_tools.claude_formal_closeout --owner-request "<what the owner asked>" --project-root <repo> --session-id <session-id> --transcript-path <session.jsonl>
  python -B -m governance_tools.gemini_formal_closeout --owner-request "<what the owner asked>" --project-root <repo> --session-id <session-id> --transcript-path <session.jsonl>
  ```

  For a standing owner authorization, see `manage_agent_closeout print-manual --agent claude` (or `--agent gemini`). Confirm formal closeout from the resulting R2 evidence.
- **Codex and Copilot:** Leave prepared closeout to the harness. The manual fallback cannot release an R2-prepared candidate (it is refused with `RELEASE_PROOF_INVALID`), so do not attempt it after `PREPARED`. If `python -m governance_tools.manage_agent_closeout --project-root <repo> verify --agent <agent>`, run from the framework checkout, reports a closeout hook as installed and says the closeout is left to it (today the Codex Stop hook and the VS Code Copilot Stop hook, and the Copilot CLI sessionEnd hook; a hook that only writes a checkpoint does not count), the closeout is left to that hook at its execution point: after the turn for Codex and VS Code, or when the CLI session ends (not after the turn). Report `PREPARED` / `PENDING_HOOK` (closeout prepared, waiting for the session-end hook), not `NOT PERSISTED`. An installed hook is not proof that it will run or succeed, and you cannot observe it during your own turn; only the existing R2 evidence (a valid canonical closeout and released ownership) confirms `VALID` / `RELEASED` afterwards. Otherwise report the closeout as not persisted: the manual attempt cannot release a `PREPARED` candidate, so that report is its outcome.
- Report `REJECTED` verbatim and never substitute a hand-written `artifacts/session-closeout.txt`.
- Supported only in a registered-submodule consumer whose session has a qualified (schema 1.1) identity. The Copilot paths are separate: a VS Code Copilot session prepares with the id above and its Stop hook runs the closeout. A Copilot CLI session receives its id from the SessionStart hook only when the current start verifies its CLI identity and the governed sessionEnd hook is installed. It then prepares like VS Code; its sessionEnd hook closes out a prepared session when the session ends (not after the turn). Without that id, report the closeout as not persisted. A resumed CLI session loads repository hooks only with persistent folder trust; `--trust-folder` cannot be combined with `--resume`.

Details: `AGENTS.base.md`, Session Closeout Obligation.

## Delivery Convergence (MANDATORY)

1. **Product slice first.** Finish the approved, usable product slice before adding governance surface, unless an observed failure requires it (unsafe behavior, irreversible failure, false positive/negative, authority escalation, replay inconsistency, production ambiguity).
2. **Failure-driven only.** Future extensibility, completeness or "might be useful later" are not triggers. If a finding is confirmed unrelated to the approved slice and non-blocking to the current decision, note a one-line disposition under next options and continue the approved work; do not open a new task, PR or gate. If its current-decision impact remains unknown after a bounded check, or a credible safety, authority or data-integrity risk exists, escalate.
3. **Scope-matched checks.** Validate the changed scope first; no full regression or broad smoke unless DONE or the user requires it. Re-review checks prior blockers and the correction delta; a new HEAD does not reopen subsystem qualification.
4. **Stop at DONE.** Report extra work as next options only. An explicit bounded directive authorizes work inside its stated boundary without redundant confirmation; an ambiguous "continue" without an approved next slice is audit-first.

This never relaxes owner-gated actions or commit and push authority (Agent Core Rules above). It never cancels memory or PLAN updates that this repository's rules explicitly require, or session-end closeout; it does not license other status work after DONE.
<!-- AI Governance Framework: agent-contract END -->
