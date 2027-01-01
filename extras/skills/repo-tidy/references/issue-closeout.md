# Issue close-out on release

A reporter should hear where their fix shipped without anyone remembering to tell them. Every
project with a release script and a GitHub remote ends its production release by commenting on
the issues the release fixes, naming the version, and closing the ones still open.

## What does it

`assets/close-shipped-issues.sh`, copied into the project as `scripts/close-shipped-issues.sh`
(`Scripts/` if that's the project's folder), `chmod +x`. The project gets its own copy because
releases run from the project, and a public repo's release script shouldn't call into a path on
one Mac. Its header documents the usage; in short:

```bash
BUILD="$BUILD" scripts/close-shipped-issues.sh "$VERSION" "<where it is now, as a sentence>"
```

It reads the commit messages since the previous `v*` tag for `Fixes #N`, `Closes #N`,
`Resolves #N` or `Refs #N`, comments "Fixed in **<version>** (build <n>). <where>" on each issue,
and closes the open ones. An issue a `Fixes #N` push already closed still gets the comment. Pull
requests are skipped, a re-run doesn't comment twice (a hidden `<!-- shipped:v<version> -->`
marker), and it never fails the release that calls it.

## Where the call goes

After the step that makes the release real for users, in the production path only, and after
the release is tagged `v<version>` (the script starts from the `v*` tag before it):

| Release shape | Call it after | "where" sentence |
|---|---|---|
| App Store (`deploy.sh prod`, `asc.mjs release`) | the review submission succeeds | "It's on TestFlight now and reaches the App Store once Apple approves it." |
| macOS app with Sparkle / Homebrew cask (`release.sh`, `publish.sh`) | `gh release create` and the appcast or cask update | "Update from the app, or `brew upgrade --cask <name>`." |
| npm / crates / PyPI package | the publish | "Install it with `<command>`." |
| Play Store | the upload to the production track | "It reaches Google Play once review finishes." |

A TestFlight-only or beta lane doesn't call it: closing an issue for a build most reporters can't
install tells them it's fixed when it isn't for them.

Services deployed with `deploy` (Uranus) or `wrangler deploy` have no version tag, so there is no
range to read. Wire it in only when the project tags its releases; otherwise list it as a
follow-up and move on.

## The commit convention it relies on

The fix commit names the issue: `Fixes #12` in the message body (or `Refs #12` to leave the issue
open until the release). Say this once in the project's AGENTS.md workflows section when wiring
the script in, so agents writing fix commits include it.

## Checking a project

- Release script found and GitHub remote: does it call `close-shipped-issues.sh` (or something
  equivalent) in the production path? If not, copy the asset and add the call per the table.
  Safe to apply: it only posts to the project's own issues after a release has already shipped.
- The project has no `v*` tags but releases versions: the script has no range. Add the tag to the
  release script's production path (`git tag -a "v$VERSION" -m "Release $VERSION"` before the push)
  and tag the current release once, at the commit that shipped it.
- Test with `DRY_RUN=1 scripts/close-shipped-issues.sh <current-version> "x" <older-tag>` from
  the project root: it lists what it would post and posts nothing. Every line must name the
  `owner/repo` of `origin`. A copy without `git remote get-url origin` predates that fix (in a fork,
  `gh` picks `upstream`): copy the asset over it.
- After a release, check that each comment URL the script prints starts with
  `https://github.com/<owner>/<repo>/issues/<n>` for `origin`'s repo. Don't confirm with
  `gh issue view` without `-R`: in a fork it reads the upstream repo.
