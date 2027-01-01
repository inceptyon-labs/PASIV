---
name: second-opinion
description: Get Codex and Fable to critique a plan, architecture, design or decision independently, have each rebut the other, then report a table of where they agreed or split and why, plus a recommendation. For work that is not a diff; code changes go to pasiv:review. Use for "debate with codex and fable", "review this plan with fable and codex", "run it by fable and codex", "what do codex and fable think", "get ideas from fable and codex", "second opinion on this", "compare and argue", "were they anchored?".
argument-hint: "[what to critique: a plan file, a decision, an open question]"
model: fable
user-invocable: true
allowed-tools:
  - Read
  - Write
  - Bash
  - Glob
  - Grep
  - Agent
  - SendMessage
  - mcp__my-codex-mcp__codex
---

# Second Opinion

Two reviewers from different model families critique the same plan or decision. Neither sees your view or the other's answer. Then each rebuts the other once. You report where they agreed, where they split and why, and Jason decides.

Agreement only counts if each reviewer reached it alone. The reviewers get the goal and the subject under review, never your conclusions.

## Not this skill

- A diff, a commit or uncommitted changes: use `pasiv:review` (the `codex` profile, or Fable plus Codex). That skill reviews code and fixes what it finds. This one reviews plans, architectures, product framing, research and decisions, and changes nothing.
- A single factual question for Codex: call `mcp__my-codex-mcp__codex` directly.

## 1. Pin down the subject

Keep `ledger.md` in the session scratch directory and write down:

- **Subject:** the plan file, the decision or the open question. If it exists only in the conversation, write it to `subject.md` first.
- **Goal:** what it has to achieve, and for whom, in Jason's words.
- **Constraints:** hard rules, deadlines, budget, stack, and what is already built and can't change. Include only what Jason stated or the repo fixes.
- **Your position:** your own answer or verdict, with reasons. Write it before either reviewer reports. It becomes the "Me" column in the report and is never sent in round 1.

For a choice between options, list the options neutrally. Your preference goes under your position, not into the list.

## 2. Write one brief for both reviewers

Write `brief.md` in the scratch directory. Both reviewers get the same file:

```
You are one of two independent reviewers. Be candid and specific. Read-only: edit nothing.

GOAL: <goal>
SUBJECT: <the plan, decision or question, or the absolute path to subject.md>
CONSTRAINTS: <hard rules only>
READ: <paths that give context: README, AGENTS.md, the code the plan touches>
DON'T READ: <files that already state an answer: a PRD section, the plan's own rationale, earlier reviews>

Form your own answer first: <the question, e.g. "what should the architecture be?" or "should we adopt this plan?">.
Then return, in at most 60 lines:
1. VERDICT: adopt | adopt with changes | reject. For an open question, your answer in one sentence.
2. The 3 to 6 points that matter most, each with its evidence (path:line, a source URL, a number you checked).
3. Risks and failure modes the subject misses.
4. What would change your mind.
5. Confidence (high, medium or low) and why.
Say what you couldn't check (no web access, a file you couldn't open).
```

Before sending, reread the brief and take out anything that anchors:

- Your recommendation or ranking: "I think", "my pick", "I recommend".
- Leading requests: "push back if X is better", "confirm that Y".
- Your own list of ideas for an open question. Ask for theirs; yours come in round 2.
- An answer hidden in the context, such as an assumed user, approach or library, when that is what the question is about.

## 3. Round 1: blind, in parallel

Send both in one message:

- **Fable:** `Agent` with `subagent_type: general-purpose`, `model` omitted so it inherits Fable, and `run_in_background: true`. Prompt: `Read <absolute path to brief.md> and follow it.` Never use `fork`: a fork carries this conversation, your conclusions included.
- **Codex:** `mcp__my-codex-mcp__codex` with `cwd` set to the repo, `prompt` set to `Read <absolute path to brief.md> and follow it.`, and `reasoning_effort: high` (`xhigh` for architecture, security, money or concurrency). Codex runs read-only and opens files itself, so paste no code.

Save each answer as it arrives (`r1-fable.md`, `r1-codex.md`).

### When Codex is slow or fails

- After 120 seconds Claude Code moves the call to the background and notifies you when it finishes. Wait for the notification. Don't call again; that starts a second Codex run.
- The server stops Codex after 20 minutes ("Codex timed out after 1200s"). Then run it once through the CLI, in the background, with a shorter READ list:
  `command codex exec -s read-only --ephemeral --skip-git-repo-check -C <repo> -o <scratch>/r1-codex.md "Read <brief.md> and follow it."`
  (`command` skips Jason's `codex` alias, which turns the sandbox off.)
- If that fails too, continue with Fable alone and write "not run" in the Codex column. Never fill in Codex's view yourself.

## 4. Round 2: rebuttal

Give each reviewer the other's round-1 answer word for word, not your summary of it:

- **Fable:** `SendMessage` to the same agent, so it keeps its round-1 context.
- **Codex:** a new `codex` call. Codex keeps nothing between calls, so include the brief path, its own round-1 answer and Fable's answer.

```
Round 2. This is the other reviewer's independent answer:
<verbatim>
Return, in at most 40 lines:
1. Where you agree with it.
2. Where it is wrong, with evidence.
3. What it changed your mind on, and what you think now.
4. Your final verdict.
```

Add your own position as a third labeled answer ("A third reviewer wrote:") in this round only, and only when Jason asked for a critique of your plan or the reviewers need to weigh it.

Run a second rebuttal round only if they still split on a point that changes the recommendation. Never more than two.

## 5. Check the claims the recommendation rests on

For each factual claim that decides a row (an API is being retired, a function has no other caller, a library lacks a feature), check it yourself: read the line, fetch the doc or run the query. Mark each one checked or not checked. A claim you proved wrong is noted in its row and doesn't count toward agreement.

## 6. Report

```
**Subject:** <one line>. **Reviewers saw:** the goal, the subject and the constraints, not my position. <Anything they did see that could anchor them, stated plainly.>

| # | Point | Codex | Fable | Me | Status | Why |
|---|---|---|---|---|---|---|
| 1 | <question or claim> | <short position> | <short position> | <short position> | Agreed blind | <the reason each gave, or what the split comes down to> |

**Changed in rebuttal:** <who changed their mind on what, and what convinced them>.
**Checked:** <claims verified, and any proved wrong>.
**Recommendation:** <what to do, and which rows it rests on>.
**Your call:** A) ... B) ...
```

Status is one of:

- **Agreed blind:** both said it in round 1. This is the strong signal.
- **Agreed after rebuttal:** one moved in round 2. Say who moved.
- **Split:** they still disagree. The Why column says what the disagreement comes down to.
- **One only:** one raised it and the other didn't address it.

Keep the table to the points that decide something, usually 4 to 10 rows. Give options Jason can answer with one letter.

Change nothing during this skill. If Jason's request also asked you to build, start after the report, using the agreed points, and hold split points for his decision.
