---
name: sync-dicts
description: Sync Keydo dictionaries in dicts/ from an upstream KeyTao (xkinput/KeyTao) commit. Inserts additions sorted by code and marks removals with "# TO-DELETE" for manual review instead of deleting. Use when asked to sync, cherry-pick or port KeyTao dictionary changes into Keydo.
argument-hint: <KeyTao commit URL or SHA>
---

# Sync dictionaries from KeyTao

Sync the Keydo dictionaries in `dicts/` from KeyTao commit: $ARGUMENTS

## File mapping

| KeyTao (`rime/`)          | Keydo (`dicts/`)          |
|---------------------------|---------------------------|
| `keytao.phrase.dict.yaml` | `keydo.phrases.dict.yaml` |
| `keytao.single.dict.yaml` | `keydo.chars.dict.yaml`   |

If the commit changes any other upstream dict (e.g. `keytao.english.dict.yaml`), don't guess where it goes. Ask the user.

## Steps

1. Download the commit diff into the scratchpad. `gh` is not installed, so use curl:
   `curl -sL https://github.com/xkinput/KeyTao/commit/<sha>.diff -o <scratchpad>/c.diff`
   Then list the files it touches with `grep '^diff --git' <scratchpad>/c.diff`.
2. Run the sync script for each mapped file:
   `python3 -I .claude/skills/sync-dicts/sync-dicts.py <scratchpad>/c.diff rime/keytao.phrase.dict.yaml dicts/keydo.phrases.dict.yaml`
   It does the following:
   - **Additions:** inserts the row as `text<TAB>code` (Keydo dicts have no weight column) after the last row whose code sorts at or before the new code. It skips rows that already exist with the same text and code.
   - **Removals:** never deletes a row. It appends `<TAB># TO-DELETE` to the matching Keydo row so the user can review it manually. This covers rows upstream deleted and the old code of rows whose code changed upstream (the new code is added as usual).
   - **Reruns:** it is idempotent, so a second run adds and marks nothing new.
3. Check the result:
   - `git diff --stat`
   - `grep -n 'TO-DELETE' dicts/*.dict.yaml`
   - Check that the number of out-of-order rows hasn't gone up: `awk -F'\t' 'NF==2{if(p!="" && $2<p)c++;p=$2}END{print c+0}' <file>`
4. Report to the user, per file: how many rows were added, skipped (already present) and marked, with each marked row's line number as a clickable link. Also list the removed-upstream rows that Keydo didn't have.

## Rules

- **Never delete dictionary rows.** Always mark them with `# TO-DELETE` and leave the decision to the user.
- **Don't try to reproduce the user's review.** Keydo intentionally differs from upstream (it swaps or shortens codes and drops some rows), so treat the script output as a draft for the user to edit.
- The `# TO-DELETE` markers must be cleared before deploying, because Rime may read the extra column as a weight.
- Don't commit unless asked. The user reviews the changes and commits them as `Sync dictionaries from Keytao @<short-sha>`, sometimes alongside the KeyTao badge in `README.md`.
