---
name: dependabot-prs
description: Handle open Dependabot PRs in one of Jason's repos. Build and test each one locally, because repo CI is secret scanning only. Squash-merge minor/patch bumps that pass; for majors, do the migration and leave the PR open. Use for "dependabot", "dependency PRs", "merge the dependabot prs", "handle the bumps", or a worker task that names Dependabot PR numbers.
argument-hint: "[owner/repo] [PR numbers]"
model: sonnet
user-invocable: true
---

# Dependabot PRs

Jason's repos run only secret scanning in CI, so a green check proves nothing. Every bump gets built and tested here before it merges.

## Standing approval (Jason)

- **Minor and patch bumps.** If a bump passes the local gate and GitHub shows `MERGEABLE`, squash-merge it:
  `gh pr merge <n> -R <owner/repo> --squash --delete-branch`.
- **Major or breaking bumps**, including a 0.x minor bump such as 0.37 to 0.44:
  - Read the release or migration notes.
  - Make the code changes, then build and test.
  - Push the changes to the Dependabot branch.
  - **Do not merge.** Jason decides.
- **Held PRs.** Leave alone any PR the task or Jason says to hold, and any PR that belongs to another worker.
- **Bumps that fail.** If the fix is small, make it on the Dependabot branch, re-test, then merge (minor/patch only). Otherwise leave the PR open and report why.

## Steps

1. **List the PRs.** If the task names numbers, use those. Otherwise run:
   `gh pr list -R <owner/repo> --app dependabot --json number,title,headRefName,mergeable,labels`.
   Classify each one from its title ("bump X from A to B").
2. **Check disk and toolchain.**
   - Run `df -h ~`. Keep all build output (node_modules, target/, DerivedData) inside this workspace; Rust targets can reach tens of GB.
   - Use the Node/npm, Rust or Xcode versions the repo pins (`.nvmrc`, `engines`, `rust-toolchain.toml`).
3. **Find the real gate.**
   - Take the full build and test commands from README, AGENTS.md, package.json, Cargo.toml or Package.swift.
   - Include the native builds the repo has, such as `src-tauri`, the Rust workspace or the Xcode scheme.
   - A Swift package that declares no macOS platform does not build with `swift build` on the host. Build it with `xcodebuild -scheme <scheme>` and a destination it supports.
4. **Check main first.**
   - Pull main and run the gate.
   - If main is broken, find which merged bump caused it, fix it on a branch and open a PR. Own that PR; don't merge it yourself.
5. **Work through the PRs one at a time, oldest first:**
   1. Check out the branch.
   2. If it conflicts, comment `gh pr comment <n> -R <owner/repo> --body "@dependabot rebase"`. Then wait until `gh pr view <n> -R <owner/repo> --json headRefOid,mergeable` shows a new head and `MERGEABLE`.
   3. **Check for other pins of the same package.** Dependabot updates one directory. Search the other manifests (`Package.swift`, `package.json`, `Cargo.toml`, the Xcode project) for the package; if any pins the old exact version, make the same bump there on the Dependabot branch before you run the gate.
   4. Run the full gate.
   5. Merge, fix, or leave the PR open, following the standing approval above.
   6. After each merge, test the next PR against the updated main.
6. **Own every PR you leave open** until it is ready to merge: watch its checks and reviews, and fix what fails.

## Never

- Change CI.
- Merge a major bump.
- Force-push someone else's branch.
- Add AI trailers (`Co-Authored-By`, "Generated with") to commits, PR text or comments.

## Report

- The commands you ran and their results.
- What merged, with versions.
- What you fixed.
- What is left open, and why.
- If a step in this skill was wrong, out of date, missing or had to be worked around (a command that failed as written, a rule that didn't fit the repo, a case it doesn't cover), add a line starting `Skill feedback:` that names the step and what happened instead. Leave it out if nothing was wrong. Don't edit the skill yourself.
