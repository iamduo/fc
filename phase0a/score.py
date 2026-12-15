"""Offline Phase 0A scoring. Supply only final JSON files from independent reviewers."""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
import sys

PRIVATE = Path(__file__).resolve().parent / 'private'


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def permutation(v, expected):
    return isinstance(v, list) and sorted(v) == sorted(expected)


def verdict(record, allowed):
    chosen = record.get('chosen')
    v = record['verdict']
    require(v in ('pick','tie','reject'), 'invalid verdict')
    require(chosen in allowed if v == 'pick' else chosen is None, 'invalid selection')
    return v


def validate(s, edition, photos):
    require(s['edition'] == edition, 'wrong edition')
    require(s['phase'] == 'done' and s['trial'] is None, 'incomplete review')
    require(re.fullmatch(r'[0-9a-f]{12}', s['id']), 'invalid session code')
    require(s.get('synthetic') is not True, 'synthetic trial')
    mode = s['mode']
    require(mode in ('negative','slide'), 'unknown study')
    require(permutation(s['order'], photos), 'invalid photo order')
    require([a['frame'] for a in s['answers']] == s['order'], 'incomplete or disordered responses')
    results = {}
    pending = {}
    for a in s['answers']:
        fid = a['frame']
        p = photos[fid]
        cells = p[mode]
        initial = {g[0]['id']:g for g in cells}
        require(permutation(a['strip'], initial), 'exposure cards do not match')
        require(isinstance(a['intent'], str) and 0 < len(a['intent'].strip()) <= 300, 'missing or invalid intent')
        data = {'scene':p['scene'], 'title':p['subject'], 'kind':'no pick'}
        results[fid] = data
        if a['verdict'] == 'pick' and mode == 'negative':
            g = initial[a['initial']]
            require(permutation(a['trims'], [c['id'] for c in g]), 'incorrect brightness set')
            allowed = a['trims']
        else:
            require('trims' not in a and 'initial' not in a, 'unexpected brightness set')
            allowed = a['strip']
        v = verdict(a, allowed)
        if v != 'pick':
            data['outcome'] = 'first '+v
            continue
        pick, base = a['chosen'], cells[2][0]['id']
        c = next(c for g in cells for c in g if c['id']==pick)
        data['filmEV'] = c['ev']
        data['trim'] = c.get('trim')
        if base == pick:
            data['kind'] = 'unchanged'
        elif mode == 'slide':
            data['kind'] = 'slide EV'
        elif c['ev']==0:
            data['kind'] = 'trim only'
        elif c['trim']==0:
            data['kind'] = 'film EV with matched gray'
        else:
            data['kind'] = 'film EV plus trim'
        pending[fid] = (pick,base)
    require(permutation(s['queue'], pending), 'incorrect recheck set')
    require([r['frame'] for r in s['checks']] == s['queue'], 'incorrect recheck order')
    require(s.get('pairs',[]) == [r['pair'] for r in s['checks']], 'pair log mismatch')
    for r in s['checks']:
        fid = r['frame']
        pick, base = pending[fid]
        require(permutation(r['pair'], [pick,base]), 'incorrect recheck control')
        v = verdict(r, r['pair'])
        if pick == base:
            outcome = 'identical '+v
        elif v == 'pick':
            outcome = 'candidate' if r['chosen']==pick else 'default'
        else:
            outcome = 'pair '+v
        results[fid]['outcome'] = outcome
    return list(results.values())


def totals(records):
    c = Counter(r['outcome'] for r in records)
    n = len(records)
    changed = sum(c[k] for k in ('candidate','default','pair tie','pair reject'))
    equal = sum(c[k] for k in ('identical pick','identical tie','identical reject'))
    return [
        f"Changed choice confirmed against default    {c['candidate']} / {n}  ({100*c['candidate']/n:.1f}% of all decisions)",
        f"First pass without a pick                  {c['first tie']} ties, {c['first reject']} rejected sets",
        f"Changed choices rechecked                  {changed} pairs · {c['candidate']} candidate, {c['default']} default, {c['pair tie']} tie, {c['pair reject']} reject",
        f"Identical pairs                            {equal} pairs · {c['identical pick']} picks, {c['identical tie']} ties, {c['identical reject']} rejects",
    ]


def report(files):
    edition = (PRIVATE/'study-id.txt').read_text().strip()
    photos = {p['reviewID']:p for p in json.loads((PRIVATE/'key.json').read_text())['photos']}
    sessions = defaultdict(dict)
    seen = set()
    for file in files:
        try:
            s = json.loads(file.read_text(encoding='utf-8'))
            rows = validate(s,edition,photos)
            require(s['id'] not in seen, 'duplicate session')
            seen.add(s['id'])
            sessions[s['mode']][s['id']] = rows
        except (OSError,ValueError,TypeError,IndexError,KeyError,AttributeError,StopIteration) as ex:
            raise ValueError(f'{file.name} — {ex or "invalid file"}') from ex
    lines = [f"Phase 0A · {edition} · descriptive results only"]
    for mode, readers in sessions.items():
        records = [r for rows in readers.values() for r in rows]
        name = 'Print' if mode=='negative' else 'Slide'
        lines.extend(['',f'{name} study   ·   {len(readers)} sessions   ·   {len(photos)} photos',*totals(records)])
        lines.append('\nFirst choice after any trim                    Confirmed / picked')
        for kind in sorted(set(r['kind'] for r in records)-{'no pick','unchanged'}):
            subset = [r for r in records if r['kind']==kind]
            lines.append(f"  {kind:<44} {sum(r['outcome']=='candidate' for r in subset)} / {len(subset)}")
        lines.append('\nSession · confirmed / all  ·  first ties / rejected sets')
        for sid,rows in readers.items():
            c = Counter(r['outcome'] for r in rows)
            lines.append(f"  {sid}    {c['candidate']:2d} / {len(rows)}   ·   {c['first tie']} / {c['first reject']}")
        lines.append('\nScene · confirmed / all  ·  recheck outcomes (one per session)')
        for p in photos.values():
            matches = [r for r in records if r['scene']==p['scene']]
            detail = ', '.join(r['outcome'] for r in matches)
            lines.append(f"  {p['subject']:<22} {sum(r['outcome']=='candidate' for r in matches)} / {len(matches)}   ·   {detail}")
    lines.extend(['','A confirmed change requires a distinct pick that won its later comparison.',
                  'Repeated judgments on the same photographs are correlated. Sessions need not be unique people.'])
    return '\n'.join(lines)


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('files',nargs='+',type=Path,metavar='response.json')
    try:
        print(report(parser.parse_args().files))
    except ValueError as e:
        sys.exit(f'Cannot score {e}')
