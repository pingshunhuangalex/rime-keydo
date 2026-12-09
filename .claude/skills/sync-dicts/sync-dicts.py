#!/usr/bin/env python3
"""Apply one KeyTao dictionary diff to one Keydo dictionary.

Usage: sync-dicts.py <commit.diff> <upstream-path> <keydo-dict>
  e.g. python3 -I .claude/skills/sync-dicts/sync-dicts.py c.diff rime/keytao.phrase.dict.yaml dicts/keydo.phrases.dict.yaml

- Added upstream rows are inserted as "text<TAB>code" (weight dropped), after the
  last row whose code sorts <= the new code. Rows already present are skipped.
- Removed upstream rows are never deleted: the matching Keydo row gets
  "<TAB># DELETED" appended for manual review.
- When a row added in this run has the same text as
  another row whose code shares its first 3 characters, every row in that group
  gets "<TAB># DUPLICATE" appended for manual review. Rows marked DELETED are
  left out, and groups that no added row joins are left alone.
- When a row added in this run has the same code as another row (a different
  word), every row with that code gets "<TAB># STACKED" appended for manual
  review. Rows marked DELETED are left out, and codes that no added row joins
  are left alone.
"""
import sys

DEL = '\t# DELETED'
DUP = '\t# DUPLICATE'
STACK = '\t# STACKED'
MARKERS = (DEL, DUP, STACK)
PREFIX = 3


def parse_diff(path, upstream):
    adds, dels, active = [], [], False
    for line in open(path, encoding='utf-8'):
        line = line.rstrip('\n')
        if line.startswith('diff --git'):
            active = line.endswith('b/' + upstream)
            continue
        if not active or line.startswith(('+++', '---')):
            continue
        if line[:1] in '+-' and '\t' in line:
            text, code = line[1:].split('\t')[:2]
            (adds if line[0] == '+' else dels).append((text, code))
    return adds, dels


def strip(line):
    """The row without its trailing markers, which may be stacked in any order."""
    while line.endswith(MARKERS):
        line = next(line.removesuffix(m) for m in MARKERS if line.endswith(m))
    return line


def has(line, marker):
    return marker in line[len(strip(line)):]


def row(line):
    parts = strip(line).split('\t')
    return (parts[0], parts[1]) if len(parts) == 2 else None


def main(diff, upstream, target):
    adds, dels = parse_diff(diff, upstream)
    lines = open(target, encoding='utf-8').read().split('\n')
    start = lines.index('...') + 1
    existing = {row(l) for l in lines[start:]} - {None}

    deleted = []
    to_delete = set(dels) - set(adds)
    for i in range(start, len(lines)):
        r = row(lines[i])
        if r in to_delete and not has(lines[i], DEL):
            lines[i] += DEL
            deleted.append(lines[i])

    added, skipped = [], []
    for text, code in adds:
        if (text, code) in existing:
            skipped.append(f'{text}\t{code}')
            continue
        pos = start
        for i in range(len(lines) - 1, start - 1, -1):
            r = row(lines[i])
            if r and r[1] <= code:
                pos = i + 1
                break
        lines.insert(pos, f'{text}\t{code}')
        existing.add((text, code))
        added.append(f'{text}\t{code}')

    dup_groups = []
    if added:
        keys = {(t, c[:PREFIX]) for t, c in (a.split('\t') for a in added)}
        groups = {}
        for i in range(start, len(lines)):
            r = row(lines[i])
            if r and not has(lines[i], DEL) and (r[0], r[1][:PREFIX]) in keys:
                groups.setdefault((r[0], r[1][:PREFIX]), []).append(i)
        for idx in groups.values():
            if len(idx) > 1:
                for i in idx:
                    if not has(lines[i], DUP):
                        lines[i] += DUP
                dup_groups.append([strip(lines[i]) for i in idx])

    stack_groups = []
    if added:
        codes = {a.split('\t')[1] for a in added}
        groups = {}
        for i in range(start, len(lines)):
            r = row(lines[i])
            if r and not has(lines[i], DEL) and r[1] in codes:
                groups.setdefault(r[1], []).append(i)
        for idx in groups.values():
            if len({row(lines[i])[0] for i in idx}) > 1:
                for i in idx:
                    if not has(lines[i], STACK):
                        lines[i] += STACK
                stack_groups.append([strip(lines[i]) for i in idx])

    open(target, 'w', encoding='utf-8').write('\n'.join(lines))
    missing = sorted(to_delete - existing)
    print(f'{target}: added={len(added)} skipped={len(skipped)} '
          f'deleted={len(deleted)} removed-upstream-but-absent={len(missing)}'
          f' duplicate-groups={len(dup_groups)} stacked-groups={len(stack_groups)}')
    # Each listed row is named after its marker (ABSENT rows get none). Every row of a group gets its own line,
    # with the state shown on the first one only. Codes come before phrases, so everything that needs to line up
    # is ASCII and stays aligned whatever width a font gives to full-width (e.g. CJK) characters
    listed = [('DELETED', [row(l)]) for l in deleted] + [('ABSENT', [r]) for r in missing]
    listed += [('DUPLICATE', [row(l) for l in g]) for g in dup_groups]
    listed += [('STACKED', [row(l) for l in g]) for g in stack_groups]
    code_width = max((len(c) for _, group in listed for _, c in group), default=0)
    for state, group in listed:
        for n, (t, c) in enumerate(group):
            print(f'  {state if n == 0 else "":<9}', c.ljust(code_width), '', t)


if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
