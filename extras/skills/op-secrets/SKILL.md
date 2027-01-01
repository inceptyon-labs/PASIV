---
name: op-secrets
description: Save a secret (API key, token, client secret) in 1Password vault Dev, reference it from the project's env.op (dev.vars.op for Cloudflare Workers) and test it with opr, without ever printing the value. Also moves an existing .env into 1Password with tars env, sets Cloudflare Worker secrets from 1Password, and adds values to a Uranus service's .env. Use for "add it to 1P", "i have the key on my clipboard", "save this key in 1password", "what name do i save it in 1p", "create the 1p entry and i'll add it", "put these settings in 1p", "move the .env to 1password", "set the worker secret", "there should be a key in 1p".
user-invocable: true
allowed-tools: Bash Read Grep Glob Edit Write
---

# 1Password secrets

Every secret lives in 1Password. A repo commits templates of `op://` references (`env.op`, `dev.vars.op`);
`opr <cmd>` (`~/bin/opr`) runs a command with the values in that command's environment only. No file in the
repo holds a value.

## Rules

- Never print, log, paste or write a secret value, in chat, command output or a file, except the one
  gitignored file in step 2c. Check a value only by length, line count and a yes/no on its expected prefix.
- Never create `.env`, `.env.local` or `.dev.vars` with values. If hackathon rules or a framework need a
  `.env.example`, commit it with empty values; `env.op` stays the real source.
- Never put a value in a command argument (`credential=$(pbpaste)`): arguments show in `ps`. Pipe it on stdin.
- `op item create`, `op item edit`, `op item list` and anything in vault `Crypto` run the real `op` and ask
  Jason for Touch ID. Say so before running them, and batch writes so he approves once. `op read`, `op run`
  (so `opr`) and `op item get` on Dev use the read-only service account in `~/bin/op` and don't prompt.
- `op item create|get --format json` output contains the value. Pipe it to `jq` and keep only id and title.
- Wallet private keys go in vault `Crypto`, never `Dev`.

## Naming (what `tars env import` writes)

| Secret | Item in 1Password | Reference in the template |
|---|---|---|
| Provider API key (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `RESEND_API_KEY` and the others in tars' provider list) | API Credential `<Provider> · main`; a different value gets `<Provider> · <repo>` | `op://Dev/<item id>/credential` |
| Any other project secret | Secure Note titled `<repo>`, tag `repo:<repo>`, one section per source file (`env`, `env_local`, `dev_vars`, `env_x`), plus `common` for keys shared by several files | `op://Dev/<item id>/<section>/<KEY>` |
| Wallet private key | `Wallet key · <repo> <KEY>` in `Crypto` | `op://Crypto/<item id>/credential` |
| Uranus service `.env` | Document `uranus · <name> .env` | used by `deploy`, no template |

Templates use item IDs, so renaming an item doesn't break them. File names: `.env` → `env.op`,
`.env.local` → `env.local.op`, `.dev.vars` → `dev.vars.op`, `.env.x` → `env.x.op`.

If Jason asks "what name do i save it in 1p", give the row above (for example: API Credential
`Resend · main` in Dev, value in `credential`), or create the empty item for him (2b).

## 1. Look first

- Key names already in the repo: `for f in *.op; do echo "$f"; cut -d= -f1 "$f"; done`.
- Shared provider items tars knows (no prompt): `jq -r '.providers[].title' ~/.config/env2op/manifest.json`.
  Items made by hand aren't listed there; `op item list --vault Dev --format json | jq -r '.[].title'`
  finds them (Touch ID). If `<Provider> · main` exists, reference it instead of making a new item.
- `.gitignore` has `.env*` and `.dev.vars*`.

## 2a. One provider key from the clipboard

```bash
pbpaste | python3 -I -c 'import sys; v=sys.stdin.read().strip(); print(len(v), "chars,", len(v.splitlines()), "line(s), prefix ok:", v.startswith("<expected prefix>"))'
pbpaste | python3 -I -c '
import json, sys
v = sys.stdin.read().strip()
print(json.dumps({"title": "<Provider> · main", "category": "API_CREDENTIAL", "fields": [
  {"id": "credential", "type": "CONCEALED", "label": "credential", "value": v},
  {"id": "notesPlain", "type": "STRING", "purpose": "NOTES", "label": "notesPlain", "value": "<KEY> for <repo>"}]}))' \
| op item create --vault Dev --format json - | jq -r '"created \(.id) \(.title)"'
printf '<KEY>=op://Dev/<id>/credential\n' >> env.op
```

## 2b. Jason pastes the value himself

`op item create --vault Dev --category "API Credential" --title "<Provider> · <what>" --format json | jq -r '.id, .title'`,
then tell him the title and to paste the value into `credential` and save. Continue at step 4.

## 2c. Several values, or a project-only secret

Write them to one gitignored file inside the repo and let tars create, reference and verify them:

```bash
( umask 077; printf '<KEY>=%s\n' "$(pbpaste)" > .env.new )   # printf is a shell builtin: no argv
git check-ignore -q .env.new && tars env plan .env.new && tars env import .env.new --quarantine
```

tars merges the keys into the `<repo>` item, writes `env.new.op` and moves the file to
`~/.secrets-quarantine`. Move the lines into `env.op`, or keep the file and run `opr -f env.new.op`.
tars refuses files outside `~/Development` or outside a git repo. If Jason left values in a file elsewhere
(Downloads), read only its key names, write `.env.<name>` in the repo from it, import, then delete his file.

## 3. An existing .env

`tars env check .env` (key names only), `tars env plan .env`, then `tars env import .env --quarantine`
(`--wallet-vault Crypto` when it has `*PRIVATE_KEY` values). Commit the `.op` template. The TARS app's
Environment panel does the same.

## 4. Test

```bash
env -u <KEY> opr sh -c 'test -n "$<KEY>" && echo "<KEY> resolves"'
env -u <KEY> opr sh -c 'curl -s -o /dev/null -w "%{http_code}\n" -H "Authorization: Bearer $<KEY>" <cheap authenticated endpoint>'
opr sh -c 'git grep --cached -qF "$<KEY>" && echo LEAK || echo clean'     # before committing
```

`env -u` proves the value came from 1Password and not from a variable exported in this shell. If `opr`
sits 40+ seconds with no child process, 1Password is waiting for Jason: tell him.

## Cloudflare Workers

- Local dev: `dev.vars.op` holds the references plus `CLOUDFLARE_INCLUDE_PROCESS_ENV=true`. Run
  `opr -c -f dev.vars.op npm run dev` (`-c` starts from a clean environment, since wrangler binds every
  variable it can see).
- Production: one command per secret, value on stdin:
  `op read -n "op://Dev/<id>/credential" | npx wrangler secret put <KEY> [-c wrangler.<x>.jsonc]`.
  Don't loop over `"NAME REF"` strings with `set -- $pair`: zsh doesn't split them. Check names with
  `npx wrangler secret list`.
- Never build or deploy under `opr`. With a secret declared in the wrangler config, the Cloudflare Vite
  plugin copies it from the environment into `dist/<worker>/.dev.vars`. Deploys need no values.

## Uranus services

- A service in `~/.config/env2op/uranus.json` has its box `.env` stored as `uranus · <name> .env`. Edit the
  document (or the shared provider item) in 1Password, then `deploy --up <name>`. Never edit the box file.
- Not imported yet: append the value without printing it, then import (Touch ID once):
  ```bash
  op read "op://Dev/<item>/<field>" | ssh "$URANUS_SSH" 'read -r V; printf "<KEY>=%s\n" "$V" >> /mnt/user/appdata/<name>-src/.env'
  tars env uranus-import <name>
  ```
  (`$URANUS_SSH` is in the uranus-deploy skill's `host.env`.)

## Report

Item title and vault, the reference line added to which template, the test result (status code, never the
value), Worker or Uranus secrets set, and anything waiting on Jason's Touch ID.
