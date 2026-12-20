## KeyTao Dictionary Sync

New and removed phrases from [KeyTao](https://github.com/xkinput/KeyTao) applied to Keydo's dictionaries. Removals, duplicates and stacked codes are only flagged, so nothing is lost until reviewed.

### Sync Sources

| KeyTao Commit | Commit Message | Release |
| :------------ | :------------- | :------ |
${SYNC_COMMITS}

### Review Checklist

- [ ] Resolve every row marked `# DELETED` (removed or recoded upstream)
- [ ] Resolve every row marked `# DUPLICATE` (same word with the same first 3 code letters, keep one)
- [ ] Resolve every row marked `# STACKED` (different words sharing the same code, decide their order or recode)
- [ ] Clear all the markers before merging, so Rime can compile the schema properly
${SYNC_UNMAPPED}

### Sync Report

| Dictionary | Added | Skipped | Deleted | Absent | Duplicate | Stacked |
| :--------- | ----: | ------: | ------: | -----: | --------: | ------: |
${SYNC_SUMMARY}

<details>
    <summary>Sync Details</summary>

```bash
${SYNC_REPORT}
```

</details>
