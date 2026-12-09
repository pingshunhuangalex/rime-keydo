---
name: sync-dicts
description: Sync Keydo dictionaries in dicts/ from an upstream KeyTao (xkinput/KeyTao) commit. Inserts additions sorted by code and marks removals with "# DELETED" for manual review instead of deleting. Use when asked to sync, cherry-pick or port KeyTao dictionary changes into Keydo.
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

1. Work out which repository the commit comes from. A bare SHA means `xkinput/KeyTao`. A commit URL names its own `<owner>/<repo>`, which may be a fork or another repository that uses KeyTao's `rime/` dict files. The repository is from KeyTao only if `<owner>/<repo>` is exactly `xkinput/KeyTao`, ignoring case.
   Download the commit diff into the scratchpad. `gh` is not installed, so use curl:
   `curl -sL https://github.com/<owner>/<repo>/commit/<sha>.diff -o <scratchpad>/c.diff`
   Then list the files it touches with `grep '^diff --git' <scratchpad>/c.diff`.
2. Run the sync script for each mapped file:
   `python3 -I .claude/skills/sync-dicts/sync-dicts.py <scratchpad>/c.diff rime/keytao.phrase.dict.yaml dicts/keydo.phrases.dict.yaml`
   It does the following:
   - **Additions:** inserts the row as `text<TAB>code` (Keydo dicts have no weight column) after the last row whose code sorts at or before the new code. It skips rows that already exist with the same text and code.
   - **Removals:** never deletes a row. It appends `<TAB># DELETED` to the matching Keydo row so the user can review it manually. This covers rows upstream deleted and the old code of rows whose code changed upstream (the new code is added as usual).
   - **Duplicates:** a row added in this run may have the same text as another row whose code shares its first 3 characters (e.g. `连携 lmxdv` and `连携 lmxdvi`). If so, it appends `<TAB># DUPLICATE` to every row in that group, so the user can pick which to keep. Rows marked `# DELETED` don't count. Groups that no added row joins are left alone, because Keydo already has many deliberate ones (e.g. `雄壮 xyfmv / xyfx`).
   - **Stacked codes:** a row added in this run may have the same code as another row with a different word (e.g. `双氟 exfja` and `双辅 exfja`). If so, it appends `<TAB># STACKED` to every row with that code, so the user can decide their order or recode one. Rows marked `# DELETED` don't count. Codes that no added row joins are left alone, because Keydo already has many deliberate ones (e.g. `找不到 fbd / 抓不到 fbd`). A row can carry more than one marker (e.g. `双辅	exfja	# DUPLICATE	# STACKED`).
   - **Reruns:** it is idempotent, so a second run adds and marks nothing new.
3. Check the result:
   - `git diff --stat`
   - `grep -nE 'DELETED|DUPLICATE|STACKED' dicts/*.dict.yaml`
   - Check that the number of out-of-order rows hasn't gone up: `awk -F'\t' 'NF==2{if(p!="" && $2<p)c++;p=$2}END{print c+0}' <file>`
4. **Only if the commit is from `xkinput/KeyTao`** (see step 1): update the KeyTao badge near the top of `README.md`. For a commit from any other repository, skip this step: don't touch `README.md` and do only the dictionary sync. Tell the user the badge was left as it is, and why.
   Update the KeyTao badge (the `<img ... alt="星空键道 (KeyTao) - <short-sha>" src="https://img.shields.io/badge/星空键道%20(KeyTao)-<version>-c792ea?...">` line):
   - Find the release tag that points at the commit. Lightweight tags appear once and annotated tags appear as a `^{}` line, so match both:
     `git ls-remote --tags https://github.com/xkinput/KeyTao | grep <full-sha>`
     The tag is shown as `refs/tags/v1.4.3` or `refs/tags/v1.4.3^{}`. Drop the `refs/tags/v` prefix and any `^{}` suffix, which leaves `1.4.3`.
   - Set the `alt` text to the 7-character short SHA and the version in the badge URL to that number. Don't touch the rest of the line.
   - If no tag points at the commit (a commit between releases), update only the short SHA, keep the current version, and tell the user.
5. Report to the user, per file: how many rows were added, skipped (already present) and deleted (marked `# DELETED` for review, the script's `DELETED` lines), with each deleted row's line number as a clickable link. Also list each duplicate group (the script's `DUPLICATE` entries) and each stacked group (the script's `STACKED` entries), where each group's rows are on consecutive lines with the state shown on the first, with every row's line number as a clickable link. Also list the removed-upstream rows that Keydo didn't have, and the badge's old and new SHA and version (or that the badge was skipped because the commit isn't from `xkinput/KeyTao`).

## Rules

- **Never delete dictionary rows.** Always mark them with `# DELETED`, `# DUPLICATE` or `# STACKED` and leave the decision to the user.
- **Don't try to reproduce the user's review.** Keydo intentionally differs from upstream (it swaps or shortens codes and drops some rows), so treat the script output as a draft for the user to edit.
- The `# DELETED`, `# DUPLICATE` and `# STACKED` markers must be cleared before deploying, because Rime may read the extra column as a weight.
- Don't commit unless asked. The user reviews the changes and commits them, together with the `README.md` badge when step 4 updated it, as `Sync dictionaries from KeyTao @<short-sha>`.
