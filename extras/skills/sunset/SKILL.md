---
name: sunset
description: Shut down or archive one of Jason's projects. Inventories everything still live, billing or holding money (Cloudflare Workers, Pages, D1, R2, DNS; Neon; Uranus containers; Vercel and Supabase; Orca automations and bots; Dependabot; wallets, broker and payment accounts; domains; App Store; TARS; memex; the inceptyon.io portfolio), stops what runs, confirms once with Jason, then backs up, moves funds, deletes what he approved, archives the repo and updates the records. Use for "shut this down", "the hackathon is over", "archive this", "sunset <project>", "decommission", "move the accounts and archive", "shutdown any db or worker", "kill this project".
user-invocable: true
allowed-tools: Bash Read Grep Glob Edit Write
---

# Sunset a project

Three words, used the way Jason uses them:

- **Stop**: nothing runs, calls a paid API or spends; data stays. Reversible: crons cleared, container
  stopped, Neon compute disabled, automation disabled.
- **Archive**: everything committed and pushed, the GitHub repo archived (read-only, which also ends
  Dependabot), the folder moved to `~/Development/_archive/<name>`, data saved on Uranus, TARS and memex updated.
- **Delete**: the resource and its data are gone. Only after a tested backup and Jason's yes.

## 1. Inventory (read-only)

Run the checks in parallel. For each thing found, note: where, running or not, data size, monthly cost,
and what depends on it.

| Place | Check |
|---|---|
| Repo | `git status -sb`, `git log --branches --not --remotes --oneline`, worktrees, stashes, `gh pr list` (Dependabot PRs included), `.github/dependabot.yml`, `gh repo view --json isArchived,visibility,homepageUrl` |
| Cloudflare | Workers and their cron schedules, secrets (names), D1, R2, KV, Pages projects, custom domains and DNS records. Use `npx wrangler deployments list` per config, or the Cloudflare MCP (`GET /accounts/{id}/workers/scripts`, `/workers/scripts/<name>/schedules`) |
| Neon | Neon MCP `list_projects` and consumption; which template's `DATABASE_URL` points at it |
| Uranus | `deploy --status <name>`, its `$URANUS_INVENTORY` entry, `/mnt/user/appdata/<name>-src/data`, sidecars, the bare repo in `/mnt/user/backups/git/` |
| Other hosts | Vercel, Supabase, Upstash, AWS, Firebase: grep the repo for their config. No CLI or login means "Jason checks" |
| Orca | `orca automations list`; `grep -l <name> ~/.orca/bots/*/SOUL.md ~/.orca/bots/*/MEMORY.md` |
| Money | Wallets (`op://Crypto/...` references, addresses in README or project memory), read-only balance calls; broker, exchange and payment accounts (Robinhood, Kalshi, PayBox, Stripe keys and payment links); paid API plans; compare real balances with the app's own ledger |
| Secrets | the repo's `*.op` templates; a 1Password item another repo also references stays |
| Public | domains and renewals, App Store or Play listing, social accounts and their tokens, the entry in `~/Development/inceptyon-website/src/lib/projects.js` |
| Records | `sqlite3 -readonly ~/.tars/tars.db "select name,path from projects where name='<name>'"`, `~/memex/wiki/projects/<name>.md`, the project's Claude memory |

Also find what depends on the project: another project sharing its key, database or Worker; onchain
metadata or links that point at its site; hackathon judging that still needs the demo (check the results date).

## 2. Stop what runs

"Shut this down" or "archive this" authorizes stopping. Do it now, unless a user or judging still needs it:

- Worker crons: set `"triggers": { "crons": [] }` with a comment holding the old schedule, then
  `npx wrangler triggers deploy -c <config>`; confirm the schedules are empty.
- Uranus: turn off the app's own scheduled jobs, check nothing is mid-run, then `docker compose stop` in
  `/mnt/user/appdata/<name>-src`. It stays down after a reboot; a new `deploy` starts it again.
- Neon: disable the compute endpoints (Neon MCP `update_postgres_endpoint` with `disabled: true`).
- Orca: `orca automations edit <id> --disabled`.

## 3. Confirm once

One message with: the inventory, what is already stopped, and the choices. Usually:

- **A: keep a read-only archive**: the site stays, its data stays, everything else is deleted.
- **B: take everything down**: export the data first, then delete it all.

List each irreversible action on its own line: every delete (with size), every fund transfer (with amount).
Ask Jason for the destination address for each chain; never take one from history or a file. He answers
with a letter or numbers. For many projects at once, write an md table with a "My reply" column.

## 4. Move funds (after yes)

- Read the destination back as first 4 and last 4 characters, and check it is valid and active on that chain.
- Signing keys: 1Password `Crypto` needs Touch ID for each read, so warn Jason. If a custodial signer is dead,
  Jason makes a new key and runs `! pbpaste | ssh <box> 'umask 077; cat > <key file>'` himself.
  He never pastes it in chat.
- Simulate if the chain allows it. Send one small test per chain, confirm it arrived, then the rest, with the
  native gas token last. Leave spam tokens.
- Only Jason can withdraw broker cash, log in to exchanges with dead API keys, revoke agent clients (PayBox),
  turn off Stripe keys and payment links, or cancel paid plans. Queue what the tools allow (a market sell),
  say when it will fill, and list the rest for him.
- Keep the wallet items in 1Password after the wallets are empty unless he says otherwise.

## 5. Back up, then delete

1. Save data to Uranus `/mnt/user/backups/archive/<name>/`: `npx wrangler d1 export <db> --remote --output <file>`,
   `opr -f <template> sh -c 'pg_dump "$DATABASE_URL"' | gzip`, `tar -czf` of the Uranus data directory, R2 objects.
2. Check each backup: restore it to a scratch database and compare row counts with production.
3. Delete only what Jason approved: `npx wrangler delete -c <config> --force`, `npx wrangler secret delete <KEY>`,
   custom domains and DNS records (Cloudflare MCP), Neon `delete_project`, `docker compose down` and the
   `<name>-src` folder, `orca automations remove <id>`. Local folders go to the Trash (`trash <path>`), never `rm -rf`.
4. Verify: URLs return 404 or no longer resolve, schedules are empty, `docker ps -a --filter name=<name>` is
   empty, no more paid API calls.
5. Rotate any key that was exposed along the way.

## 6. Archive the repo and the records

1. README (and AGENTS.md, SECURITY.md): say the project ended, what is kept and where; remove dead live links.
   Commit (plain Conventional Commit, no AI trailer). Check whether a push deploys anything, then push.
2. `gh repo edit <owner/repo> --homepage ""` if the site is gone, then `gh repo archive <owner/repo> --yes`.
   If Jason wants it private instead: `gh repo edit <owner/repo> --visibility private --accept-visibility-change-consequences`.
   A repo with no remote: ask before pushing a bare copy to `/mnt/user/backups/git/<name>.git` on Uranus.
3. `mv ~/Development/<name> ~/Development/_archive/<name>`.
4. TARS has no archive command. Quit the TARS app, copy `~/.tars/tars.db` to a dated backup, then set the
   project's `path` to the `_archive` path, clear `production_url` and set the custom field `Status` to
   `Archived <date>, offline`. Remove the row of a project that was deleted outright.
5. memex `~/memex/wiki/projects/<name>.md`: frontmatter `status: archived` (or `deleted`), `local:` the new
   path (or `none (deleted <date>)`), `updated: <date>`; a `## Status` paragraph saying what was deleted and
   where the data is saved. Commit in `~/memex`.
6. inceptyon.io: if `src/lib/projects.js` lists the project, remove its entry, icon and screens (as in
   "feat: remove Insomnia and Xenodex from the site"), build, and ask before pushing: a push deploys the site.
7. Remove the service from `$URANUS_INVENTORY`, and write a short shutdown note in the project's memory so a
   later session doesn't restart it.

## Report

Stopped, deleted, kept (and why), backups (paths and row counts), money moved (amounts and transaction
links), and a numbered list of what only Jason can do. Finish every step he approved; if one failed or was
blocked, say which.
