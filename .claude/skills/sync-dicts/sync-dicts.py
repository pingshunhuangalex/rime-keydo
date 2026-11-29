#!/usr/bin/env python3
"""Apply one KeyTao dictionary diff to one Keydo dictionary.

Usage: sync-dicts.py <commit.diff> <upstream-path> <keydo-dict>
  e.g. python3 -I .claude/skills/sync-dicts/sync-dicts.py c.diff rime/keytao.phrase.dict.yaml dicts/keydo.phrases.dict.yaml

- Added upstream rows are inserted as "text<TAB>code" (weight dropped), after the
  last row whose code sorts <= the new code. Rows already present are skipped.
- Removed upstream rows are never deleted: the matching Keydo row gets
  "<TAB># TO-DELETE" appended for manual review.
"""
import sys

MARK = '\t# TO-DELETE'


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


def row(line):
    parts = line.removesuffix(MARK).split('\t')
    return (parts[0], parts[1]) if len(parts) == 2 else None


def main(diff, upstream, target):
    adds, dels = parse_diff(diff, upstream)
    lines = open(target, encoding='utf-8').read().split('\n')
    start = lines.index('...') + 1
    existing = {row(l) for l in lines[start:]} - {None}

    marked = []
    to_mark = set(dels) - set(adds)
    for i in range(start, len(lines)):
        r = row(lines[i])
        if r in to_mark and not lines[i].endswith(MARK):
            lines[i] += MARK
            marked.append(lines[i])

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

    open(target, 'w', encoding='utf-8').write('\n'.join(lines))
    missing = sorted(to_mark - existing)
    print(f'{target}: added={len(added)} skipped={len(skipped)} '
          f'marked={len(marked)} removed-upstream-but-absent={len(missing)}')
    for l in marked:
        print('  MARKED ', l.removesuffix(MARK))
    for t, c in missing:
        print('  ABSENT ', f'{t}\t{c}')


if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
