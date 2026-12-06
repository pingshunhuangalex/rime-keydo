## Keydo - KeyTao Dictionary Sync

### Sync Sources

| KeyTao Commit | Commit Message | Release |
| :------------ | :------------- | :------ |
${SYNC_COMMITS}

### Review Checklist

- [ ] Resolve every row marked `# TO-DELETE` (removed or recoded upstream)
- [ ] Resolve every row marked `# DUPLICATE` (same word with the same first 3 code letters, keep one)
- [ ] Adjust the new rows to Keydo's coding conventions
- [ ] Clear all `# TO-DELETE` and `# DUPLICATE` markers before merging, so Rime doesn't read them as weights

### Sync Report

<details>
    <summary><code>sync-dicts.py</code> output</summary>

```text
${SYNC_REPORT}
```

</details>
