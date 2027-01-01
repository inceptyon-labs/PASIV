---
name: plan
description: Turn an issue into an approved, well-specified implementation plan and native tasks. Internal — called by /kick. Adopts writing-plans rigor, the ponytail ladder, and provenance-aware gap-checking.
model: opus
user-invocable: false
allowed-tools:
  - Bash
  - Read
  - Glob
  - Grep
  - Skill
  - Task
  - TaskCreate
  - TaskUpdate
  - TaskList
  - AskUserQuestion
---

# Plan

Produce a plan a fresh implementer can execute with zero prior context, then create native tasks that carry it. Inputs from `/kick`: `$IDENTIFIER`, issue details, the parsed `WORKFLOW_*` config, and any loaded handoff.

## Step 1: Understand before planning

Read the issue and the code the change actually touches. Trace the real flow end to end. Map which files get created/modified and the single responsibility of each — decomposition gets locked here.

**Scout fan-out (large surfaces only):** when the change spans 3+ subsystems or unfamiliar territory, dispatch parallel read-only Sonnet subagents (Task tool, one message) instead of reading serially — one per subsystem: "GOAL: map how <subsystem> handles <concern>. CONTRACT: ≤15 lines, file:line refs + one-sentence facts, no file contents." Then read yourself only the ranges a planning decision hinges on. Small diffs don't get scouts — the fan-out costs more than the reading.

Lazy about the solution, never about reading. Do not skip comprehension to ship a small diff — the smallest change in the wrong place is a second bug.

## Step 2: Provenance-aware gap check

Where did this issue come from?

- **Traces to brainstorm/backlog** — the issue body or loaded handoff records decisions (a "User decisions" section, a design-doc link, or backlog parentage). The WHAT is settled. **Do not re-ask.** Plan from the record.
- **Bare one-off** (`/issue` → `/kick`, no recorded decisions) — the only place ambiguity gets caught before code. Surface the real gaps, each with a recommended default:

  > "The issue doesn't specify X. I'll assume Y unless you say otherwise."

  Recommend an answer to every gap; the user confirms or redirects in one pass. If a gap is answerable by reading the code, read it — don't ask.

Respect `WORKFLOW_PLAN_APPROVAL`: when **off** (autonomous), resolve every gap with a noted default and proceed — never stall. When **on**, gaps surface at the approval gate (Step 5).

## Step 3: Climb the ladder (don't over-plan)

Before specifying any task, stop at the first rung that holds:

1. **Does this need to exist?** Speculative → cut it, say so. (YAGNI)
2. **Already in this codebase?** Reuse it — don't re-implement what's a few files over.
3. **Stdlib does it?** Use it.
4. **Native platform feature?** `<input type="date">` over a picker lib, CSS over JS, DB constraint over app code.
5. **Installed dependency?** Use it. Never add one for what a few lines do.
6. **One line?** One line.
7. **Only then:** the minimum that works.

Never simplify away: trust-boundary validation, data-loss handling, security, accessibility, or anything explicitly requested. Minimal ≠ unsafe.

## Step 4: Write the plan

Header:

```markdown
# [Issue title] — Implementation Plan

**Goal:** [one sentence]
**Approach:** [2-3 sentences]
**User decisions (already made):** [one line per decision, quotable; "none" if none]
```

Then one block per task:

````markdown
### Task N: [Component]

**Goal:** [one sentence — what this task produces]

**Files:**
- Create: `exact/path.ts`
- Modify: `exact/path.ts:120-145`
- Test: `tests/exact/path.test.ts`

**Acceptance Criteria:**
- [ ] [concrete, testable criterion]

**Verify:** `exact command` → expected output

**Steps:** [the real actions; show the code where a step writes code]
````

**Granularity** — each task is independently verifiable, touches one concern, earns its own commit. TDD cycles happen WITHIN a task (RED/GREEN/REFACTOR are execution detail), not as separate tasks.

**No placeholders** — these are *plan failures*, never write them: "TBD", "add error handling", "handle edge cases", "write tests for the above" (without the test code), "similar to Task N" (repeat it — tasks may be read out of order). Every code step shows the code.

Do **not** write the plan to disk. Its durable home is the native tasks (Step 6, full blocks embedded); its user-facing copy is the terminal display at the approval gate (Step 5). A `docs/plans/` file is a third copy nobody reads.

## Step 5: Approval + review profile

Recommend a review profile from size + security signal:

```bash
SECURITY_PATTERNS="auth|crypto|password|payment|token|secret|credential|session|login|oauth|jwt|apikey|private|key"
```

**Rule:** XS/S → `quick` · M → `standard` · L/XL → `deep`. If any planned file matches SECURITY_PATTERNS, bump one level (`quick`→`standard`, `standard`→`deep`) and tag `[security]`. (Any `.pasiv.yml` `review.profiles` name also works — see the `review` skill.)

**If `PLAN_PREAPPROVED` is set** (autonomous parent flow) — skip every question, use the `REVIEW_PROFILE` the router already set, display the plan briefly, go to Step 6.

**If `WORKFLOW_PLAN_APPROVAL` is true — display the plan before asking.** Paste the full plan into your response text, verbatim. **The terminal is the approval surface** and this is the only copy the user ever sees — nothing goes to disk, so there is no file to point at; firing the approval question over an unseen plan is a workflow failure. Then mark it displayed (a PreToolUse hook denies the approval question until this has run):

```bash
PR="${CLAUDE_PLUGIN_ROOT}"; [ -n "$PR" ] || PR=$(cd -P ~/.codex/skills/kick/../.. 2>/dev/null && pwd)
KS="$PR/scripts/kick-state.sh"
[ -f "$KS" ] && bash "$KS" plan-shown
```

Then AskUserQuestion, two questions:
1. "Approve this implementation plan?" → Approve / Revise / Cancel
2. "What review profile?" → the recommended one + alternatives (`quick`/`standard`/`deep`/`none` or a `.pasiv.yml` profile; mark the recommended "(Recommended)", flag "[security]" where applicable)

Store `REVIEW_PROFILE`. Approve → Step 6. Revise → ask, update plan, re-display, re-ask. Cancel → run `bash "$KS" abort`, then stop and explain.

**If `WORKFLOW_PLAN_APPROVAL` is false** — auto-approve, use the recommended profile, display it. If `WORKFLOW_REVIEW` is also false, set `REVIEW_PROFILE = "none"`. Continue.

## Step 6: Create native tasks

For each plan task, `TaskCreate` with the **full** Goal/Files/Acceptance Criteria/Verify block in the description — not a summary. The implementer subagent reads this via `TaskGet`; there is no plan file to fall back on. End each description with an embedded metadata fence so it survives `TaskGet`:

````
```json:metadata
{"files": ["src/x.ts","tests/x.test.ts"], "verifyCommand": "npm test x", "acceptanceCriteria": ["criterion 1"], "modelTier": "mechanical"}
```
````

**Set `modelTier` per task** — drives the implementer model when `.pasiv.yml` has a `model_routing` section, ignored otherwise:
- `mechanical` — 1–2 files, complete spec with the failing test, no design judgment (most well-specified tasks)
- `standard` — multi-file coordination, integration, pattern-matching, debugging
- `frontier` — design judgment, architecture, broad codebase understanding

Then create a **Review** task (`Review: [REVIEW_PROFILE]`) and a **Verification Gate** task. Set dependencies: each step blocks the next; review blockedBy all steps; verification blockedBy review. Run `TaskList` to show the structure.

## Step 7: Self-review (yourself, not a subagent)

1. **Coverage** — every issue requirement maps to a task? List gaps, add tasks.
2. **Placeholder scan** — hunt the red flags from Step 4; fix inline.
3. **Type consistency** — names/signatures used in later tasks match what earlier tasks define.

Fix and move on. No re-review.

## Return — continue, don't stop

Print the marker, then **invoke the next skill in this same turn**. The marker is a progress line for the transcript, not a sign-off — ending your turn here strands the kick, and the Stop hook will bounce it:

```
>>> PLAN COMPLETE — proceeding to execute <<<
```

Next action: **Skill:** `execute` (its Step 0 joins the background baseline). The only exit that ends the flow is Cancel at the approval gate — and that goes through `abort` above.
