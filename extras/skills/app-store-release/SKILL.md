---
name: app-store-release
description: Install, update or fix the TestFlight and App Store release scripts (asc.mjs, deploy.sh, whats_new.sh) in one of Jason's iOS, tvOS or watchOS apps from one canonical copy, then run a release. Use for "set up the deploy script like ithaca", "make a release script like <app> has", "where is the prod release", "testflight build", "prod deploy", "deploy.sh failed", "409 from App Store Connect", "what's new notes", or an app that has TestFlight but no production lane.
user-invocable: true
allowed-tools: Bash Read Grep Glob Edit Write
---

# App Store release

The release scripts live once, in this skill's `scripts/`. Each app gets its own copy, because releases run from the
project and a public repo can't call a path on this Mac. Everything that differs between apps goes in the app's
`scripts/release.json` and `scripts/release-hooks/`, never into the script bodies. Each installed script's second line
names the canonical version (`app-store-release <date>`), so drift shows up in a `diff`.

> `deploy.sh`, `whats_new.sh` and `asc.mjs` are assembled from the Siren, Argo and Ithaca copies and haven't run a real
> release. On each app's first `--preflight` and `beta` run, compare the result with its old scripts.

## Pick the mode

| Jason says | Mode |
|---|---|
| "set up the deploy script like X", the app has no release scripts | Install |
| the app has scripts older than the canonical ones, or "bring X up to date" | Update |
| a release failed, or "why did it…" | Fix: read the log, match it against Failure modes, fix the canonical copy, then Update |
| "release", "prod deploy", "testflight build" | Run |

## Files

| Canonical (this skill) | Installed in the app | Notes |
|---|---|---|
| `scripts/asc.mjs` | `scripts/asc.mjs` | App Store Connect API: `check`, `testflight`, `release` |
| `scripts/deploy.sh` | `scripts/deploy.sh` | `[prod\|beta] [--tv] [-y] \| --preflight` |
| `scripts/whats_new.sh` | `scripts/whats_new.sh` | What to Test, What's New, CHANGELOG section |
| `templates/release.json` | `scripts/release.json` | Per-app values, committed |
| `templates/ExportOptions.plist` | `scripts/ExportOptions.plist` | Upload straight to App Store Connect (Siren's) |
| repo-tidy `assets/close-shipped-issues.sh` | `scripts/close-shipped-issues.sh` | One source, owned by repo-tidy; must resolve the repo from `origin` |

App-specific steps (Argo's relay deploy, Ithaca's VLCKit and IthacaDovi checks) go in `scripts/release-hooks/`, listed
in `release.json` under `hooks.preflight` or `hooks.preArchive` by file name.

## The App Store Connect key

The key lives in 1Password (vault `Dev`), not in `.asc.local` or `~/.appstoreconnect`. The app commits an `env.op`:

```
ASC_KEY_ID=op://Dev/<ASC API key item>/key id
ASC_ISSUER_ID=op://Dev/<ASC API key item>/issuer id
ASC_PRIVATE_KEY=op://Dev/<ASC API key item>/private key
```

Run everything through `opr` (`opr scripts/deploy.sh prod`). `asc.mjs` reads the three variables. `deploy.sh` writes
`ASC_PRIVATE_KEY` to a file in a `mktemp` directory (mode 600, removed on exit) for xcodebuild's `-authenticationKeyPath`. Never print
the variables, write them to the repo or paste them into chat.

## Install

1. Read the app: `project.yml` (XcodeGen) or only an `.xcodeproj`; schemes per platform (`xcodebuild -list`); bundle ID;
   whether it has a Watch app, a TV app, push (`aps-environment`), `scripts/test.sh`. Check `git log --oneline -30`:
   Conventional Commits mean `notes.source: "cliff"`, otherwise `"changelog"` (a hand-kept `[Unreleased]` section).
2. Confirm the App Store Connect record: `opr node scripts/asc.mjs check` after step 4. A missing record is Jason's to
   create on the web (Apps > + > New App).
3. Write `scripts/release.json` from the template. Ask Jason only for what the project doesn't show (marketing URL,
   external group, whether testers get emails).
4. Copy the canonical files, `chmod +x`, add `env.op`, put the team ID in `ExportOptions.plist` and gitignore `build/`. Copy `cliff.toml` from Argo when `notes.source` is `cliff`.
5. Tags: builds are tagged `build/<n>` (`build/tv/<n>`), releases `v<version>`. An app that has shipped without tags
   gets `v<current version>` once, on the commit that shipped.
6. `opr scripts/deploy.sh --preflight`. It checks tools, a clean tree, the key, the app record, the tests and the hooks.
7. Add to the app's AGENTS.md: the release commands, and that a fix commit for a GitHub issue says `Fixes #N`.
8. Commit only these files: `chore(release): release scripts from app-store-release`.

## Update

1. `diff -u <skill>/scripts/<file> scripts/<file>` for each script.
2. For each difference in the app's copy, decide what it is. If it belongs to the app, move it into `release.json` or a
   hook. If it's a fix, port it into the canonical copy first, note it in the commit message, then continue.
3. Copy the canonical files over, run `--preflight` and commit.
4. List the other apps: `grep -l 'app-store-release' ~/Development/*/scripts/asc.mjs`. Offer to update each one that
   has an older date. A fix reaches every app this way, not just the one that hit the bug.

## Run

- `opr scripts/deploy.sh beta` TestFlight only. `opr scripts/deploy.sh prod` also submits for review, released on
  approval, rolls the changelog, tags `v<version>` and runs `close-shipped-issues.sh`. `--tv` ships the Apple TV app.
- When Jason says to release ("just do a prod deploy"), run it without asking again: `-y`, in the background, output to
  a log. `-y` takes the default bump, which is a patch when `v<current>` already exists.
- Report from the log: version and build, each `asc:` line, each `issues:` line, and the tags pushed.
- `asc.mjs release` exit 3 (`deploy.sh` still finishes): the first version. Jason adds the in-app purchases on the version page and submits there. Exit 4: another
  version isn't out yet. Give him the rerun command the script printed.

## Failure modes

| Symptom | Cause | What the scripts do, or what to do |
|---|---|---|
| `POST v1/appStoreVersions: 409 You cannot create a new version…` | Another version for that platform is in review, waiting for release, or never submitted (Ithaca tvOS 1.0, 11-23) | `asc.mjs` stops that platform with exit 4 and prints the rerun command. For a never-submitted version: renumber it on its page and submit it there |
| Upload refused, "version number has been previously used" | The bump kept a version that already shipped (`-y` took option 1) | `v<version>` tag makes patch the default (Mise 67d0579, Siren 940df2b) |
| Xcode 401 registering IDs with the API key flags | The key can't register new identifiers (Siren, 11-24) | `signing: "account"`: archive signed through the Xcode account, key only for upload and `asc.mjs` |
| Script ends at a prompt with no message | `claude -p` in `whats_new.sh` drained stdin | Prompts read `/dev/tty`; agents pass `-y` |
| `build … still not processed after 30 minutes` | Apple's processing | Rerun the `asc.mjs` step it names |
| Push entitlement is `development` | Wrong profile in the archive | `pushEntitlement: true` makes deploy.sh refuse the archive (Argo) |
| `not sent to "External"` | Test Information or Beta App Review details missing | Only a warning. Jason fills Test Information once in TestFlight |
| Release comment lands on another repo's issue | `gh` picked the `upstream` remote (Siren, 12-19 and 12-30) | `close-shipped-issues.sh` must name the repo from `origin` (Siren 6697cc0); check with `DRY_RUN=1` |
| Shared schemes rewritten after `xcodegen generate` | XcodeGen rewrites them | `deploy.sh` restores `*.xcodeproj/xcshareddata` |

## Handoffs

- **app-store-ready** comes first. It checks assets, metadata, privacy, export compliance and rejection risk, and its
  `go` mode is the go/no-go list. It never uploads. When its verdict is go (or Jason skips it), this skill runs `prod`.
  Rejections after submission go back to its `reviewer` mode. This skill's preflight doesn't repeat its checks.
- **user-issue** writes the `Fixes #N` commits. This skill's `prod` run tells the reporter which version has the fix.
- **repo-tidy** owns `close-shipped-issues.sh` and wires it into release scripts. Fix it there, then copy it.
- Mac apps sold outside the App Store (Gargantua, Sator: Developer ID, notarization, Sparkle, GitHub Releases, the
  Homebrew tap) aren't covered yet. Until they are, Gargantua's `Scripts/release-interactive.sh` is the base to copy.

## Rules

- Fix bugs in the canonical copy, then update every app that has the scripts. Don't fix only one app's copy.
- Stage only the release files; other work in the tree stays out of release commits. No AI trailers.
- `prod` is public and can't be undone. Without a clear "release" or "deploy" from Jason, run `beta` or ask.
