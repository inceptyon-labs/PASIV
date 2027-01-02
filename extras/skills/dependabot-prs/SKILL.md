---
name: dependabot-prs
description: Handle open Dependabot PRs in one of Jason's repos. Most repos run only secret scanning in CI, so each bump is built and tested locally unless the repo's own CI builds and tests the pull request. Squash-merge minor/patch bumps that pass; for majors, do the migration and leave the PR open. Use for "dependabot", "dependency PRs", "merge the dependabot prs", "handle the bumps", or a worker task that names Dependabot PR numbers.
argument-hint: "[owner/repo] [PR numbers]"
model: sonnet
user-invocable: true
---

# Dependabot PRs

Most of Jason's repos run only secret scanning in CI, so a green check there proves nothing. Some have a real CI workflow, so check `.github/workflows` before you pick the gate. Every bump is built and tested, by that CI or here, before it merges.

## Standing approval (Jason)

- **Minor and patch bumps.** If a bump passes the gate and GitHub shows `MERGEABLE`, squash-merge it:
  `gh pr merge <n> -R <owner/repo> --squash --delete-branch --match-head-commit <tested sha>`.
  Dependabot can rebase a PR while the gate runs. If the merge refuses, the branch moved: re-test the new head.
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
   A grouped PR ("bump the X group with N updates") has no versions in its title. Read its members from the body (`gh pr view <n> -R <owner/repo> --json body`) and classify each one. The PR is as big as its biggest member: one major or 0.x minor member makes the whole PR a major. Read the body again after a rebase. The body can be out of date. Where it differs from the lockfile or manifest diff (`gh pr diff <n> -R <owner/repo>`), the diff is right. A lockfile diff also lists packages the members pull in. Classify only the members the body names.
2. **Check disk and toolchain.**
   - Run `df -h ~`. Keep all build output (node_modules, target/, DerivedData) inside this workspace; Rust targets can reach tens of GB.
   - Use the Node/npm, Rust or Xcode versions the repo pins (`.nvmrc`, `engines`, `rust-toolchain.toml`).
3. **Find the real gate.**
   - Take the full build and test commands from README, AGENTS.md, package.json, Cargo.toml or Package.swift.
   - Include the native builds the repo has, such as `src-tauri`, the Rust workspace or the Xcode scheme.
   - A Swift package that declares no macOS platform does not build with `swift build` on the host. Build it with `xcodebuild -scheme <scheme>` and a destination it supports.
   - If a workflow builds and tests on pull requests and is green on this PR, that is the gate. Run locally only what it skips, such as native builds. If the repo has a Dependabot auto-merge workflow, leave the PRs it covers to it.
   - A CI job cancelled with no runner assigned (common for macOS runners) tested nothing. Rerun it with `gh run rerun <run id> -R <owner/repo> --failed` and wait. A job that ran and failed is a failure: read the log first. If you rerun it and it passes, name the test in the report as flaky.
   - A fresh worktree has no gitignored build inputs (vendored binaries, generated files). If the gate needs one, build it with the repo's script, or copy it from the main checkout at `~/Development/<repo>` when building it is slow.
   - Check whether a merge to main deploys (a Cloudflare Workers or Pages check on recent main commits, or a release workflow). If it does, say so in the report, and after the last merge confirm the deploy checks on main passed.
   - `gh pr merge` does not deploy a repo that has a `.deploy` file in its root. After the last merge, update this worktree to the merged main (`git fetch origin && git switch --detach origin/main`; never touch `~/Development/<repo>` if it is dirty), run `cat .deploy`, and deploy the way `acp` does. A path starting with `./` is a script: run it from the repo root, typed literally. Otherwise run `deploy <name>` with the name typed literally; if the file is empty, `<name>` is the repo name (plain `deploy` would take this worktree's directory name). Don't use `$(cat .deploy)`. Report the deploy result.
   - If the repo has an `env.op` (or `dev.vars.op`), run the gate commands that need secrets through `opr <cmd>` (`opr -f dev.vars.op <cmd>` for the latter; add `-c` for `wrangler dev`).
4. **Check main first.**
   - Pull main and run the gate.
   - If main is broken, find which merged bump caused it, fix it on a branch and open a PR. Own that PR; don't merge it yourself.
   - If a test fails on main, rerun that suite alone before you call main broken. Timing tests fail when other workers load the machine.
5. **Work through the PRs one at a time, oldest first:**
   1. Check out the branch.
   2. If a PR conflicts and later PRs are still `MERGEABLE`, handle those first. Then comment `gh pr comment <n> -R <owner/repo> --body "@dependabot rebase"` on the conflicted one, so it rebases once onto the final main. Rebase conflicted PRs one at a time: each merge can conflict the next. Then wait until `gh pr view <n> -R <owner/repo> --json headRefOid,mergeable` shows a new head and `MERGEABLE`. `mergeable` also reads `UNKNOWN` for a few seconds after each merge. Poll until it settles. A rebase can also raise the target version, and the title changes with it. After a rebase, re-read the title, classify the bump again and read the release notes for the new version.
   3. **Check for other pins of the same package.** Dependabot updates one directory. Search the other manifests (`Package.swift`, `package.json`, `Cargo.toml`, the Xcode project) for the package; if any pins the old exact version, make the same bump there on the Dependabot branch before you run the gate. Check committed lockfiles outside that directory too, such as an Xcode workspace's `Package.resolved`. If one still records the old version, update it with the repo's resolver (for Xcode, `xcodebuild -resolvePackageDependencies`) and commit it on the Dependabot branch.
   4. Run the full gate. Record the head sha (`headRefOid`) you ran it on; the merge command needs it.
   5. Merge, fix, or leave the PR open, following the standing approval above.
   6. After each merge, test the next PR against the updated main. Where CI is the gate, its green run predates the merge. Comment `@dependabot rebase` so CI runs on the updated main (it does not work once someone else has pushed to the branch; see below), or run the gate locally on the PR merged onto main. If Dependabot has not pushed a new head after 5 minutes, update the branch yourself with `gh pr update-branch <n> -R <owner/repo>`. That commit is yours, so Dependabot will not rebase this PR again.

   If Dependabot closes a PR itself because an earlier merge already brought in its version, there is nothing to merge. List it in the report as closed by Dependabot.

   Dependabot stops rebasing a PR once someone else has pushed to its branch. Push your own commits (a pin, a fix, a migration) only after any rebase, just before you run the gate. If an edited PR conflicts later, merge main into the branch yourself, or comment `@dependabot recreate` and redo your commit.

   If the gate is slow and there are several PRs, you may test them stacked in merge order in parallel temporary worktrees: main plus the first PR, main plus the first two, and so on. Merge in that order. After each merge, check that main's tree (`git rev-parse origin/main^{tree}`) equals the tree you tested; if it differs, stop and re-test. If one PR fails, re-test the ones stacked above it without it. Check disk first: every worktree gets its own build output.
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
