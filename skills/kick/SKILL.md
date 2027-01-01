---
name: kick
description: Full implementation flow - plan → TDD → review → merge a GitHub issue. Use for "kick 42", "kick next", "work on issue", "implement issue". Inception "kick".
model: opus
allowed-tools:
  - Bash
  - Read
  - Write
  - Skill
  - TaskCreate
  - TaskUpdate
  - TaskList
  - AskUserQuestion
---

# Kick — Orchestrator

Thin router. Set up context, then sequence the step-skills: **plan → execute → review → verify → finish**. The heavy work lives in those skills and in the subagents `execute` dispatches, so this context stays lean — the whole session runs in standard 200k.

> **Launch tip:** run the PASIV session with `CLAUDE_CODE_DISABLE_1M_CONTEXT=1` (alias or `.claude/settings.local.json`) so the Sonnet implementer subagents stay on your subscription instead of metered 1M. See `docs/reference/model-optimization.md`.

Each step-skill shares this session's context (`IDENTIFIER`, `WORKFLOW_*`, `REVIEW_PROFILE`, `PARENT_IDENTIFIER`, …) — set those here, then invoke the skills in order.

**The whole kick is ONE continuous turn.** A step's `>>> … COMPLETE <<<` marker is a mid-turn progress line, not a sign-off: the moment a marker prints, invoke the next step's skill in the same turn. The turn ends only after `finish`'s report — a Stop hook bounces anything earlier. Mid-kick questions to the user go through `AskUserQuestion`, never by ending the turn (a pending question doesn't end the turn, so the Stop hook never fights a gate). If the user cancels at any gate or the kick must halt, disarm the hook first, then stop and explain:

```bash
PR="${CLAUDE_PLUGIN_ROOT}"; [ -n "$PR" ] || PR=$(cd -P ~/.codex/skills/kick/../.. 2>/dev/null && pwd)
KS="$PR/scripts/kick-state.sh"
[ -f "$KS" ] && bash "$KS" abort
```

**Never perform a step's work inline instead of invoking its skill** — even when it looks faster. Hand-rolling a step is how its opt-ins (token report, auto-reflect, parent cascade, project-board moves) silently drop. If a step-skill fails to load, say so — don't improvise it.

---

## Step 0: Detect backend + workflow config + issue

Load config **deterministically** — never parse the YAML yourself:

```bash
PR="${CLAUDE_PLUGIN_ROOT}"; [ -n "$PR" ] || PR=$(cd -P ~/.codex/skills/kick/../.. 2>/dev/null && pwd)
CFG="$PR/scripts/read-config.sh"
[ -f "$CFG" ] && bash "$CFG" || echo "read-config.sh not found — using defaults (TASK_BACKEND=local, workflow all true, opt-ins off)"
```

Store every emitted `KEY=VALUE` as session context (defaults are baked into the script). `IDENTIFIER` is the issue number / bean ID / local ID. Semantics: `COORDINATOR_MODEL` (when set — any frontier model id the host exposes) is used for frontier implementer escalations and substituted for `opus` in built-in review profiles; `TOKEN_REPORT`/`AUTO_REFLECT` fire at finish; `DESIGN_SYSTEM` is the path Step 1.9 loads.

Get the issue. If the argument is `next` → **Skill:** `task-ops` `get-next` → `IDENTIFIER`. Then **Skill:** `task-ops` `get-context $IDENTIFIER` — one fork returns everything: `ISSUE_TITLE`, `ISSUE_BODY`, `ISSUE_LABELS` (github: also `ISSUE_URL`), `PARENT_IDENTIFIER` (or none), sub-issue list, and sibling context if a parent exists. Store it all — Steps 0.5/1.5/1.75 consume it without further task-ops calls.

## Step 0.1: Load handoff

`ls -1t docs/handoffs/handoff-*.md 2>/dev/null | head -1`. If one exists: read it, incorporate decisions/files/open-questions, follow its "Files to Load" manifest, skip its "What NOT to Re-Read", then archive it (`mv … docs/handoffs/archive/`) and state "Loaded handoff from {date}: {summary}". Else: "No active handoff found."

## Step 0.5: Sub-issues?

From the `get-context` result: sub-issues exist → jump to **Parent Issue Flow**. Otherwise continue.

## Step 0.75: Baseline test run (background)

Start the baseline **in the background** — planning is read-only, so don't block on it. Use the Bash tool with `run_in_background: true`:

```bash
{ npm test || pytest || go test ./... || cargo test || bun test; } > /tmp/pasiv-baseline.log 2>&1; echo "exit:$?" >> /tmp/pasiv-baseline.log
```

The **baseline join** happens inside `execute` Step 0 (single-task flow) or once after approval (parent flow): read the log tail, then `mv` the log to `/tmp/pasiv-baseline.joined.log` so it isn't re-joined. Pass → continue. Fail → AskUserQuestion (Fix tests first [Recommended] / Proceed anyway / Cancel); on fix, use `systematic-debugging`, re-run via `test-runner`, commit `fix: repair baseline test failures`. No tests found → note it, continue (TDD will create them).

## Step 1–1.9: Position the work

- **1** Display "Working on $IDENTIFIER: $ISSUE_TITLE".
- **1.5** github backend: **Skill:** `project-ops` `setup` → `PROJECT_NUM`/`PROJECT_ID`, then `move-to-in-progress …`; if `PARENT_IDENTIFIER` (from get-context), move the parent to In Progress too.
- **1.75** Sibling context came back with `get-context` — use its files/decisions/notes when planning.
- **1.9** If `ISSUE_LABELS` has `area:frontend`/`area:mobile`: resolve the design system — `.pasiv.yml` `design.system` path if set, else the first of `docs/design-system.md`, `design-system.md`, `DESIGN.md`, `.interface-design/system.md` that exists. Found → read it → `DESIGN_SYSTEM`; reference its tokens/patterns during plan + execute. None → note "No design system found — `/pasiv-init` can set one up" and continue.

---

## Single-Task Flow

**First, create the step checklist as native tasks** — one per step: `Step: plan`, `Step: execute`, `Step: review`, `Step: verify`, `Step: finish` (each blocked by the previous). Mark a step `in_progress` when invoking its skill and `completed` only after its `>>> … COMPLETE <<<` marker (or the gate result) returns. **Never mark a step completed without having invoked its skill.** Before declaring the kick done, run `TaskList` — any step task still pending means you skipped it; invoke its skill now. This checklist survives context growth; the prose above may not.

Invoke the step-skills in order. Each reads the session context above.

1. **Skill:** `plan` — produces the plan, **displays it in the terminal**, gates approval, sets `REVIEW_PROFILE`, creates native tasks. Its marker `>>> PLAN COMPLETE <<<` flows straight into the next skill, same turn.
2. **Skill:** `execute` — joins the baseline (Step 0.75) first, then you (Opus) write RED; a fresh Sonnet subagent does GREEN per task; format/lint; full suite. Marker: `>>> EXECUTE COMPLETE <<<`.
3. **Skill:** `review` — runs `REVIEW_PROFILE` (skips itself if `WORKFLOW_REVIEW` false or profile `none`). Marker: `>>> REVIEW COMPLETE <<<`.
4. **Verification gate:** if `WORKFLOW_VERIFICATION` true → mark the verification task `in_progress`; if `WORKFLOW_UI_VERIFY` true and `ISSUE_LABELS` has `area:frontend`/`area:mobile`, first drive the affected flow in the running app (launch, exercise the change, screenshot) and fix any regression you observe; then **Skill:** `verification` (Sonnet→Opus escalation), mark `completed`. Else skip.
5. **Skill:** `finish` — completion summary, handoff, merge, close, parent cascade, report. Marker: `>>> FINISH COMPLETE <<<`.
6. **Wrap-up audit:** if `TOKEN_REPORT` is true and the final report above does **not** contain a "Token usage" table, run it now and print the table verbatim:

   ```bash
   PR="${CLAUDE_PLUGIN_ROOT}"; [ -n "$PR" ] || PR=$(cd -P ~/.codex/skills/kick/../.. 2>/dev/null && pwd)
   TR_SCRIPT="$PR/scripts/token-report.sh"
   [ -f "$TR_SCRIPT" ] && bash "$TR_SCRIPT" "$IDENTIFIER"
   ```

Done.

---

## Parent Issue Flow (Autonomous)

"Approve once, walk away." Reviews happen at the **Task level only** — Epics/Features are containers.

### Flatten to tasks

Recursively collect every leaf Task under this issue (a sub-issue with no sub-issues of its own is a Task; otherwise recurse).

### Recommend a profile per task

Per task: XS/S → `quick` · M → `standard` · L/XL → `deep`. Security signal (`auth|crypto|password|payment|token|secret|credential|session|login|oauth|jwt|apikey|private|key`) bumps one level (`quick`→`standard`, `standard`→`deep`) and tags `[security]`.

### Present + baseline (once) + approve

Display the hierarchy with each Task's profile and the per-Task workflow. The baseline is already running in the background (Step 0.75) — **join it once** for the whole Epic/Feature after approval, before the first task (on failure, ask as in Step 0.75), then `mv /tmp/pasiv-baseline.log /tmp/pasiv-baseline.joined.log` so `execute` doesn't re-join it per task.

After flattening, register the run length so the Stop hook holds the turn through every task:

```bash
PR="${CLAUDE_PLUGIN_ROOT}"; [ -n "$PR" ] || PR=$(cd -P ~/.codex/skills/kick/../.. 2>/dev/null && pwd)
KS="$PR/scripts/kick-state.sh"
[ -f "$KS" ] && bash "$KS" set-tasks <leaf task count>
```

- **`WORKFLOW_PLAN_APPROVAL` true** → AskUserQuestion: "Approve with these profiles?" → Yes (autonomous) / Customize profiles / Cancel. Store `REVIEW_PROFILES` map.
- **false** → auto-approve with recommended profiles (all `none` if `WORKFLOW_REVIEW` also false). Store `REVIEW_PROFILES`.

Move the Epic/Feature to In Progress.

### Process each task (priority order)

Order: `area:db` → `area:infra` → `area:backend` → `area:frontend`; within an area `priority:high → medium → low`. Within an Epic, process Features by the area-priority of their first Task, all Tasks in a Feature before the next.

For each Task: set `IDENTIFIER`/`PARENT_IDENTIFIER` and `REVIEW_PROFILE = REVIEW_PROFILES[task]`, create the same five-step checklist as native tasks (see Single-Task Flow), then run the **same step-skills** — but **skip baseline** (already run) and **skip plan's approval gate** (pre-approved):

1. **Skill:** `task-ops` `get $IDENTIFIER`; github: `project-ops` `move-to-in-progress …`; `task-ops` `get-sibling-context $PARENT_IDENTIFIER`; load design system if UI.
2. **Skill:** `plan` — note `PLAN_PREAPPROVED=true` so it uses the given `REVIEW_PROFILE` and does **not** re-ask. Display the plan briefly.
3. **Skill:** `execute`.
4. **Skill:** `review` (uses `REVIEW_PROFILE`; skip if false/`none`).
5. **Verification gate** (as in single-task flow).
6. **Skill:** `finish` — writes the inter-task handoff and cascades parent closure; returns control here (no per-task "next up" report).

**On error in any step:** STOP and ask via `AskUserQuestion` (never by ending the turn): "Debug together / Skip this Task / Stop". On "Stop", run `bash "$KS" abort` before ending.

### After all tasks

Parents auto-close via `finish`'s cascade. Wrap-up opt-ins run **once here**, not per task: if `TOKEN_REPORT`, run the token report (finish Step 4.5's command) with the Epic/Feature identifier and paste its stdout table verbatim into the final report — the CLI display is the deliverable, not the history file; if `AUTO_REFLECT` and any reflection signal fired during any task, **Skill:** `reflect`. Then find the next issue (`gh issue list --label priority:high --state open --limit 1`, fallback any open) and report the Epic/Feature summary with each Task ✓ and its profile, then "Run `/kick next` to continue."
