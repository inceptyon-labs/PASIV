---
name: user-issue
description: Handle a report from a user of one of Jason's apps, from a GitHub issue, an App Store review or an email. Check it's real, reproduce it, fix it, draft a reply in Jason's voice, post it only after Jason OKs it, and say which build has the fix. Use for "check this issue", "is this issue valid", "can we fix this" with a pasted user email, "did you comment on the issue", "draft a reply", "should we address the 1 star review", "reply to the review", or a github.com/<owner>/<repo>/issues/<n> link.
user-invocable: true
allowed-tools: Bash Read Grep Glob Edit Write Skill Agent
---

# User issue

A user took the time to report something. Work out whether it's real, fix it if it is, and reply as Jason, in
public, only with his OK. Every reply and comment goes out under his name, so the target has to be right.

## 0. Pin the repository first

Before any `gh` call, in the app's repo:

```bash
REPO=$(gh repo view "$(git remote get-url origin)" --json nameWithOwner -q .nameWithOwner)
git remote    # anything besides origin?
```

- Pass `-R "$REPO"` to every `gh` command in this skill, reads included. Without it, `gh` in a fork picks the
  `upstream` remote: in Siren, `gh issue view 3` and `gh issue view 4` returned AudioBooth's issues (12-12, 12-19).
- If there's a remote besides `origin`, tell Jason. It catches every unscoped `gh` call in the folder, release scripts
  included. Offer to remove it (Siren's fix on 12-30) or to run `gh repo set-default "$REPO"`.

## 1. Read the report

- **GitHub:** `gh issue view <n> -R "$REPO" --json number,title,author,body,comments,state,createdAt,url`. Check the
  title and author match the link or email Jason gave you.
- **App Store review:** list recent reviews through the App Store Connect API (`GET v1/apps/<id>/customerReviews`,
  sorted newest first) with rating, territory, date and whether it has a response. Use the app's `opr` key (see
  app-store-release).
- **Email:** Jason pastes it. Keep the sender's name and address out of commits, issues and anything public.
- Read the whole thread, including earlier issues from the same person and any follow-up Jason pastes.

## 2. Say what it is, in plain language

Start your answer with:
- **Who and what:** who the user is, what they were doing, what they expected and what happened. One line each.
- **Verdict:** valid, works as designed (say why the design is that way), or can't tell yet (say what's missing).
- **Evidence:** the code location and the measurement or test behind the verdict. Say what's proven and what's a
  guess ("streaming is my best guess, not proven").

Jason on 12-30: "i still dont even understand in real language what the issue is or what the usecase of this person or
what is really even expected". Lead with the plain version; the analysis follows.

## 3. Reproduce

Pick the cheapest test that's faithful to the report, and use the reporter's own data (recordings, steps, version,
device) when they gave it:
- a unit test or a scratch harness that runs the real code on the Mac;
- the simulator, under the simulator rules in AGENTS.md;
- a build on Jason's paired iPhone when timing or hardware matters. Ask first, and tell him what a development build
  changes (Siren Pro shows as locked, and deleting the app would remove his downloads).

If it doesn't reproduce, say so, list what you tried, and draft a reply that asks for the one missing detail.

## 4. Fix

- Fix it in the app, add the test that would have caught it, and run the suite.
- For a non-trivial fix, get a Codex or Fable review before pushing. Jason asked for one in three of the four Siren
  sessions.
- Commit with `Fixes #<n>` in the message when there's a GitHub issue. The production release then comments the
  version on it and closes it. For a review or an email, add a user-facing line to CHANGELOG.md `[Unreleased]` so the
  fix reaches What's New.
- Push when Jason says to. Pushing `Fixes #<n>` to main closes the issue at once with no comment, so the reply (step 5)
  should follow the push.
- More than a session's work: file it with `pasiv:issue`, tell Jason, and stop there.

## 5. Draft the reply

What goes in it:
- thanks for the specific thing in the report that helped (the recording, the timestamps, the measurements);
- the cause in plain words, and what changed;
- where the fix is. Until a release exists, say "the next update", never a version number. If Jason has added the
  reporter to TestFlight, say a build is coming there;
- what still won't work (limits, settings that change the result), and the one question to answer if anything is
  unproven.

Then:
1. Write it to a scratch file and run the `humanizer` skill on it. Jason's steer on 12-12: "being nicer, thanking for
   the analysis and issue".
2. Show it in the chat with its exact destination: `owner/repo#<n>: <title>` and the issue URL, or "App Store review,
   <stars>, <territory>, <date>", or "email to the reporter".

Channel rules:
- **GitHub:** public, under Jason's account.
- **App Store review:** public, under the review, and the reviewer is notified and can change the rating. Keep it a
  few sentences, under 5,970 characters. Post only once the version with the fix is Ready for Sale (FoodieMerge 12-03).
- **Email:** draft only. Jason sends it himself.

## 6. Post after Jason OKs it

"post it", "post the reply" and "yes, post" are the OK. Post the approved text unchanged.
- **GitHub:** `gh issue comment <n> -R "$REPO" --body-file <file>`. It prints the comment's URL. Check that the URL
  starts with `https://github.com/$REPO/issues/<n>` and give it to Jason. Don't confirm by reading the issue again
  without `-R`: on 12-19 that read showed the misplaced comment on AudioBooth's #4 and looked like success.
- **App Store review:** `POST v1/customerReviewResponses` with the review in `relationships.review`. The response
  starts as Pending Publish and usually shows within a day.
- Don't close an issue that a `Fixes #<n>` commit or the release will close. Close one by hand only when Jason says so.

## 7. Say which build has the fix

- Before a release: "fixed in `<sha>`, in the next update".
- TestFlight: after `deploy.sh beta`, the version and build number.
- Production: `deploy.sh prod` runs `close-shipped-issues.sh`, which comments "Fixed in **<version>** (build <n>)" on
  each `Fixes #<n>` issue. Read its `issues:` lines and check each names `$REPO`.
- App Store reviews and emails: when the version is Ready for Sale, tell Jason; post the review reply then.

## Guard: release comments on the wrong issue

On 12-19 and 12-30, Siren's `close-shipped-issues.sh` posted "Fixed in 1.0.2" and "Fixed in 1.0.5" on AudioBooth's
#4 and #8, under Jason's name. It took the repo from `gh repo view` with no argument, and `gh` picked the `upstream`
remote. Siren's copy was fixed on 12-30 (6697cc0). Sator's copy still has the bug.

Before a production release in any repo this skill touched:
1. `grep -q 'remote get-url origin' scripts/close-shipped-issues.sh` (or `Scripts/`). If it fails, the copy predates
   the fix: tell Jason and offer to port Siren's two lines.
2. `DRY_RUN=1 scripts/close-shipped-issues.sh <version> "x"`. Every line must name `$REPO`, and every issue must be one
   a commit since the last release actually fixes.
3. After the release, open each comment URL it reports. If one landed elsewhere, tell Jason right away, with the URL.
   Delete it only when he says so.

## Where this sits

- `pasiv:issue` files planned work as a Task, labelled `pasiv` to set it apart from user-opened issues, and stops
  before implementing. `pasiv:kick` implements a planned issue through plan, TDD, review and merge, and closes it at
  merge. Neither checks a report, replies outside GitHub or waits for a release to close.
- `app-store-release` runs the release that tells the reporter the version. `repo-tidy` owns `close-shipped-issues.sh`
  and makes sure Jason watches each repo, so new issues notify him.
