## KeyTao Dictionary Sync

New and removed phrases from [KeyTao](https://github.com/xkinput/KeyTao) applied to Keydo's dictionaries. Removals and duplicates are only flagged, so nothing is lost until reviewed.

### Sync Sources

| KeyTao Commit | Commit Message | Release |
| :------------ | :------------- | :------ |
${SYNC_COMMITS}

### Review Checklist

- [ ] Resolve every deleted row, marked `# TO-DELETE` (removed or recoded upstream)
- [ ] Resolve every row marked `# DUPLICATE` (same word with the same first 3 code letters, keep one)
- [ ] Adjust the new rows to Keydo's coding conventions
- [ ] Clear all `# TO-DELETE` and `# DUPLICATE` markers before merging, so Rime doesn't read them as weights

### Sync Report

| Dictionary | Added | Skipped | Deleted | Absent | Duplicate |
| :--------- | ----: | ------: | ------: | -----: | --------: |
${SYNC_SUMMARY}

<details>
    <summary>Sync Details</summary>

```text
${SYNC_REPORT}
```

</details>
