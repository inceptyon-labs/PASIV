---
name: handoff
description: Write structured session handoff. Use when ending a session, before compaction, or when switching work types. Prompt mode - when Jason wants to continue the work in another repo or session ("give me a prompt", "a prompt to open in that project", "give me a prompt for the <x> change", "I'll do it in another session", "give me a prompt to do so in a session there"), write a paste-ready prompt instead of a file, and offer to start it as an Orca worker.
model: sonnet
allowed-tools:
  - Read
  - Write
  - Bash
  - Glob
user-invocable: true
---

# Write Session Handoff

Write a structured handoff file to preserve context for the next session.

**Input:** `$ARGUMENTS` — optional description of what the next session will focus on; tailor the handoff to it. `prompt [repo]` selects prompt mode (below), as does a request for a prompt to continue elsewhere.

**Capture only what the next session can't reconstruct from the repo.** Reference artifacts — plans, diffs, issues, designs — by **path or URL; don't duplicate** their content. **Redact** any secrets, tokens, or PII.

## Prompt mode

Use it when Jason asks for a prompt to pick the work up somewhere else: "give me a prompt to open in that project", "just give me a prompt and I'll fix it in another session", "give me a prompt for the <x> change", or `/handoff prompt [repo]`. Write no handoff file. The output is a prompt he pastes into a new session, usually in another repo.

1. **Name the target.** The repo path (`~/Development/<repo>`), the branch, and whether that checkout has uncommitted work the task depends on or must leave alone.
2. **Check the facts in the target repo.** Read its AGENTS.md and README, run `git status` and `git log --oneline -3` there, and open each file the prompt names. Use its real paths, scripts and versions. If something you told Jason earlier in this session turned out wrong, correct it in the prompt and say so above it.
3. **Fill in the template.** Leave out empty sections. Reference files by path instead of pasting them. Copy numbers exactly. Never include a secret value; name where it lives (the 1Password item, `env.op`).
4. **Reply** with one line saying where to paste it ("Paste this into a session in `~/Development/<repo>`."), the prompt in one fenced `text` block, then at most three lines: any choice Jason should make before pasting, and the dispatch offer.

### Prompt template

```text
<Goal: the outcome in one or two sentences, not the steps.>

Read first: AGENTS.md, README.md<, the newest file in docs/handoffs/, other paths>.

Current state
- <branch; uncommitted changes to keep or leave alone; the version live in production or the store>
- <what is done, with commit SHAs>

What we know
- <facts with path:line, command output, exact numbers, source links>
- <leads, marked "not confirmed">

Decisions already made (don't reopen)
- <decision>: <why>. Rejected: <alternative>, because <reason>.

Do this
1. <ordered steps; say where to stop and show me>

Rules
- Don't commit, push, deploy, release or submit until I say so.
- <If the work ends in a release: the repo's release script by name, and who runs it.>
- <How I expect this reviewed, carried over from this session, e.g. "Run pasiv:review with the codex profile on each change before showing me.">
- Ask me before: <irreversible or outside actions: store listings, DNS, payments, new bundle IDs>.

Done when
- <checks anyone can observe, and what to report back>
```

### Dispatch instead of paste

End the reply with: "Or say `dispatch` and I'll start it as an Orca worker in `<repo>`." When Jason says so, or asked for a worker or a handoff in the first place:

1. Load Orca's guide. Resolve `ORCA` as the `orca-cli` skill says, then run `ORCA skills get orca-cli`. Where its "Hand off work" section differs from the commands below, follow the guide.
2. Check the repo is in Orca (`ORCA repo list --json`). If it isn't, say so and leave the paste prompt as the answer; don't add the repo yourself.
3. Save the prompt to a file outside the repo, such as `<session scratch>/handoff-<slug>.md`.
4. Pick the workspace. If the task depends on uncommitted work in `~/Development/<repo>` (usual when Jason works on main), use that checkout. Otherwise use a new worktree; it starts from the default branch and doesn't see uncommitted or untracked files in the main checkout.
5. Pick the agent: the one Jason named, else the entry with `default: true` in `ORCA agent installed --json`. Add `--model` only if he named one.
6. Start it once, in one of two ways:
   - **Hand off** (Jason works in that chat; nothing comes back here):
     existing checkout: `ORCA agent launch --agent <agent> --worktree 'path:<repo path>' --prompt 'Read <brief path> and follow it.' --json`
     new worktree: `ORCA worktree create --name <slug> --repo 'path:<repo path>' --no-parent --agent <agent> --prompt 'Read <brief path> and follow it.' --json`
   - **Worker** (Jason wants the result reported back here):
     `ORCA orchestration worker-start --environment local --worktree new-top-level --repo 'path:<repo path>' --name <slug> --agent <agent> --spec-file <brief path> --json`
     For the existing checkout use `--worktree 'path:<repo path>'` and drop `--repo` and `--name` (Orca rejects creation flags for an existing workspace). Then end the turn; Orca wakes you when the worker reports.
7. Report the workspace and the agent handle from the receipt. After a hand off, don't wait for the agent.

## Steps

1. **Determine the topic**: Use the current issue title, feature name, or ask the user if unclear.

2. **Determine the target project**: The handoff file goes in the **target project** (the project being worked on), not in the PASIV plugin directory.

3. **Create directory if needed**:
```bash
mkdir -p docs/handoffs/archive
```

4. **Gather context** by reviewing:
   - Recent git log and diff
   - Open issue details (if working on one)
   - Files modified in this session
   - Decisions made during conversation

5. **Write the handoff file** to `docs/handoffs/handoff-YYYY-MM-DD-{topic-slug}.md` using the template below.

6. **Report**: Display the file path and a brief summary of what was captured.

## Template

```markdown
# Session Handoff: {topic}
Date: {YYYY-MM-DD HH:MM}
Issue: #{number} - {title} (if applicable)

## What Was Done
- {Bullet list of completed work}

## Exact Numbers & Metrics
- {Copy exactly as discovered — test counts, line counts, performance numbers}

## Decisions Made
| Decision | Why | Alternatives Considered |
|----------|-----|------------------------|
| {what}   | {rationale} | {what was rejected and why} |

## Conditional Logic Established
- IF {condition} THEN {behavior}
- IF {condition} BUT {exception} THEN {alternate}

## Files Changed
| File | Purpose |
|------|---------|
| {path} | {what and why} |

## Open Questions
- UNCLEAR: {thing that needs clarification}
- ASSUMED: {assumption made, needs validation}
- MISSING: {information not yet available}

## What NOT to Re-Read
- {Files already processed and summarized above}

## Next Steps (ordered)
1. {First thing to do next session}
2. {Second thing}

## Suggested Skills
- {Skills the next session should invoke — e.g. pasiv:kick, pasiv:plan, pasiv:review}

## Files to Load Next Session
- {Explicit list of files the next session should read}
```

## Notes

- Omit sections that have no content (e.g., skip "Conditional Logic Established" if none applies).
- Be specific with file paths — relative to project root.
- "Exact Numbers & Metrics" should be copy-pasted, not paraphrased.
- "What NOT to Re-Read" saves the next session from re-processing large files already summarized.
- Companion, not a substitute: handoff captures *this task's* state for resuming. If the session involved corrections, new preferences, or a reusable workflow, suggest `/reflect` to persist those *cross-session* learnings to memory — different target, deliberate trigger. Don't run it automatically.
