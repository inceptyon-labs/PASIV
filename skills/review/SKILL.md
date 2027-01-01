---
name: review
description: Review the branch diff at a configurable depth. Use for "review", "code review", "codex review", "review with codex", "review this with codex", "run it through codex review", "review with fable and codex", "did you review with codex?", or a named profile (quick/standard/fast/deep/codex/fable). Not for plans or decisions with no diff. Reads review profiles from .pasiv.yml with built-in fallbacks. Also called by /kick.
model: opus
user-invocable: true
allowed-tools:
  - Bash
  - Read
  - Edit
  - Write
  - Skill
  - Task
  - mcp__my-codex-mcp__codex
  - TaskUpdate
---

# Review

Run a review profile over the branch diff. Each pass is dispatched with **crafted context + a SHA range**, never your session history — this keeps your coordinator context lean and makes the model boundary real (a "sonnet pass" actually runs on Sonnet).

**Invocation:**
- **Standalone** `/review [profile]` — reviews `git diff main` at the named profile (default: `.pasiv.yml` `review.default`, else `standard`).
- **From `/kick`** — the router sets `REVIEW_PROFILE`, `WORKFLOW_REVIEW`, `$IDENTIFIER`, and the review task id.

## Resolve the profile → a pass chain

A profile is an ordered list of passes; each pass is an `engine` plus (for claude) a `model`. Resolve in order:

1. **`.pasiv.yml` `review.profiles.<name>`** if defined.
2. **Built-ins:**

   | Profile | Passes | Rationale |
   |---------|--------|-----------|
   | `none` | — (skip) | |
   | `quick` | claude:sonnet | trivial diffs — one cheap pass |
   | `standard` | claude:opus → codex | cross-family diversity |
   | `fast` | claude:opus ∥ codex (concurrent) | same diversity, one round of wall-clock — trades the cascade (pass 2 seeing pass 1's fixes) for speed |
   | `fable` | claude:fable ∥ codex (concurrent) | Fable's judgment plus cross-family diversity, one round of wall-clock |
   | `deep` | claude:opus → codex → claude:opus | final pass re-checks the cumulative fixes from both prior rounds |
   | `codex` | codex | codex-only |

   Sonnet is never paired with another pass — its findings are a subset of opus in the same family; pair-diversity comes from crossing engines.

   If `COORDINATOR_MODEL` is set (from kick Step 0; standalone, read `.pasiv.yml` `models.coordinator`), substitute it for `opus` in the built-in profiles. Explicit `review.profiles` entries run as written.

`.pasiv.yml` schema (optional — built-ins cover the common cases):

```yaml
review:
  default: standard
  profiles:
    none:     []
    quick:    [{ engine: claude, model: sonnet }]
    standard: [{ engine: claude, model: opus }, { engine: codex }]
    deep:     [{ engine: claude, model: opus }, { engine: codex }, { engine: claude, model: opus }]
```

## Engines — host-aware dispatch

A pass names an `engine`; how that engine is invoked depends on the **host** PASIV is running under. Detect the host once: `$CLAUDECODE` set → **Claude Code**; `$CODEX_*` (e.g. `$CODEX_SANDBOX`) set → **Codex**; else fall back to whichever CLI is on `PATH`.

| `engine` | under Claude Code | under Codex |
|----------|-------------------|-------------|
| `claude` | **Task subagent** at `model` — in-process, native | shell **`claude -p`** with brief+diff — external reviewer |
| `codex` | **`mcp__my-codex-mcp__codex_review`** / **`__codex`** MCP (CLI fallback: `codex exec`) | **native** — Codex reviews directly (it is the running agent) |

The brief and the severity rules are identical across transports — only delivery changes (the codex transport gets paths instead of the diff). So **one profile runs both directions**: under Codex, `engine: claude` makes Claude the reviewer; under Claude Code, `engine: codex` makes Codex the reviewer.

## Skip path

If the resolved profile is `none`/empty, or `WORKFLOW_REVIEW` is false → display "Code review skipped", mark the review task completed (if from /kick), return.

## Run (per pass, in order)

If from /kick, mark the review task `in_progress`. Reviews are **cascading** — fresh diff before each pass so it sees prior fixes:

```bash
BASE_SHA=$(git rev-parse main); HEAD_SHA=$(git rev-parse HEAD); git diff main
```

Build the review **brief** once, then deliver it via the pass's engine adapter (Engines table):

```
Independent code review of the diff below (BASE <BASE_SHA> → HEAD <HEAD_SHA>).
What it should do: <issue title / acceptance criteria>.
Look for: correctness bugs, security (injection/auth/XSS/secrets), missing error handling,
test gaps, and over-engineering (code that stdlib/native/an existing helper already covers).
Check each acceptance criterion has a covering test — list any uncovered criterion as a finding.
Classify each finding: blocker | important | nit. Return findings only — no preamble.
```

- **claude transport** — subagent (Claude Code) or `claude -p "<brief>\n\n<diff>"` (Codex): pass the brief + diff.
- **codex transport** — under Claude Code, Codex opens files itself, so pass paths, never pasted code or diffs. Prefer MCP `codex_review` with `target`="base", `base`="main", `cwd`=repo root. It takes no `instructions`; when the pass needs the brief (e.g. checking acceptance criteria that no other pass checks), use MCP `codex` with `prompt`=brief plus BASE/HEAD and the changed file paths / `context`="pass N of <profile>". Under Codex, review natively. Codex calls time out after 20 minutes by default.

**Concurrent group (`fast`, `fable`, or a `parallel:` list in a custom profile):** both reviewers get the **same** BASE/HEAD and diff. Under Claude Code, dispatch the claude subagent with `run_in_background: true`, run the codex MCP call while it works, then join. Merge the findings, dedupe (same file:line + same defect = one finding, keep the higher severity), then do **one** fix round for the group.

`.pasiv.yml` syntax for a custom concurrent group:

```yaml
profiles:
  fast: [{ parallel: [{ engine: claude, model: opus }, { engine: codex }] }]
```

**After each pass (or group):** fix every **blocker** and **important** finding (TDD — failing test first if missing), then:

**Use Skill tool:** `git-ops` with args: `commit "fix: address <engine> review findings"`

Note nits, don't block on them. Push back (with evidence) if a finding is wrong. Proceed to the next pass.

## Return

**From `/kick`:** mark the review task `completed`, check off the issue's acceptance criteria (**Skill:** `task-ops` `check-off-criteria $IDENTIFIER`), print the marker, and continue **in this same turn** — do not end the turn; the Stop hook bounces an early stop:

```
>>> REVIEW COMPLETE — proceeding to the verification gate <<<
```

Next action: kick's verification gate (UI verify if configured, then **Skill:** `verification`), then **Skill:** `finish`.

**Standalone:** print a findings summary grouped by severity (blocker / important / nit) with `file:line`, and what was fixed vs noted.
