# GitHub About panel

The description, website and topics in a repo's About panel are how people find it on GitHub:
topic pages (`github.com/topics/macos`) list repos by topic, and search ranks on all three. Only
for GitHub remotes. `R=<owner>/<name>`.

```bash
gh repo view $R --json description,homepageUrl,repositoryTopics,visibility,isFork,isArchived \
  --jq '{visibility, isFork, isArchived, description, homepage: .homepageUrl, topics: [.repositoryTopics[]?.name]}'
```

Skip forks and archived repos. Check a public repo against section 3 before changing anything.

## 1. The standard

- **Description:** one sentence that says what the project is and who it's for, in plain words
  (no tagline, no codename-only line), at most 350 characters. It should agree with the README's
  opening line. Missing, empty, or describing something the repo no longer does → rewrite it.
- **Website:** the production URL, landing page or store page, if one exists. Look in the
  README, the TARS `production_url`, `package.json` `homepage`, `wrangler.toml` routes and the
  manifest from the scan. Never invent one; none found → leave it blank.
- **Topics:** 6 to 12. GitHub allows 20, each lowercase letters, digits and hyphens, at most 50
  characters. Build them from four groups, in this order of value:
  1. **What it is**, in the words someone browsing would search: `mac-cleaner`,
     `issue-tracker`, `audiobook-player`, `screenshot-generator`. Two to four.
  2. **Platform or audience:** `macos`, `ios`, `tvos`, `raspberry-pi`, `self-hosted`,
     `claude-code`. One to three.
  3. **Stack:** the main language and framework only (`swift`, `swiftui`, `sveltekit`,
     `tauri`, `rust`). One to three. Not every dependency.
  4. **Ecosystem** it works with or extends: `plex`, `unraid`, `mcp`, `homebrew`, `jira`.

  Leave out words that help no search: `app`, `tool`, `project`, `awesome`, a license name, and
  codenames other than the product's own name. Add the org or product-family name (e.g.
  `gargantua` on the rules repo) only when it groups sibling repos.

  Where two spellings compete (`mac-cleaner` / `macos-cleaner`), keep the one more repos use:
  `gh api "search/repositories?q=topic:<t>&per_page=1" --jq .total_count`. The search API allows
  about 30 calls a minute, so check only the competing spellings, not every topic.

## 2. Applying

Topics are additive: `gh repo edit $R --add-topic t1,t2,...`. Remove an existing topic only when
it's wrong (it names a feature or stack the repo no longer has) with `--remove-topic`, and list
each removal in the summary. Set the description and website in the same call:
`--description "..." --homepage <url>`. Read the result back with the `gh repo view` above and
report the final state, not the intended one.

Under `--report`, print the current values and the proposed ones, and change nothing.

## 3. Public exposure check (public repos)

Topics make a repo easier to find, so first confirm it's meant to be public. Flag the repo, and
add nothing to its About panel, when any of these hold:

- most tracked files are office documents or exports (`.docx`, `.pptx`, `.xlsx`, `.pdf`,
  `.key`, `.pages`, `.numbers`) rather than code or project docs
- there is no README and nothing that builds or runs
- file names point to work or personal material: plan, playbook, executive summary, strategy,
  roadmap, team, review, resume, invoice, tax, contract, statement, salary, an employer's name
- an encrypted archive or a backup is tracked

```bash
gh api "repos/$R/git/trees/HEAD?recursive=1" --jq '.tree[] | select(.type=="blob") | .path' | head -200
```

Report what was found and recommend making it private:
`gh repo edit $R --visibility private --accept-visibility-change-consequences`. That is the
user's call: never change visibility unasked. Say that making it private doesn't recall copies
already cloned, forked or scraped, and give the fork count (`gh api repos/$R --jq .forks_count`).

## 4. Every public repo (account sweep)

When the user asks for this across their repos rather than for one, list every public, non-fork,
non-archived repo of the personal account and each org they belong to:

```bash
for o in $(gh api user --jq .login) $(gh api user/orgs --jq '.[].login'); do
  gh repo list "$o" --visibility public --source --no-archived --limit 300 \
    --json nameWithOwner,description,homepageUrl,repositoryTopics,primaryLanguage \
    --jq '.[] | [.nameWithOwner, .primaryLanguage.name // "-", ([.repositoryTopics[]?.name] | join(",")), .homepageUrl // "", .description // ""] | @tsv'
done
```

For each repo with fewer than 6 topics, no description or no website, read its README
(`gh api repos/$R/readme --jq .content | base64 -d`), and its file list when there is no README,
then apply sections 1 to 3. Don't guess a stack from the repo name: confirm it from the tree
(e.g. a `tauri.conf.json` before tagging `tauri`). End with one line per repo changed and every
repo flagged by section 3.
