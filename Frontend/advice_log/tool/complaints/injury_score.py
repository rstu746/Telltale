"""Pain or injury, per body complaint (test/eval/complaints_eval_test.dart
output). For every pain or injury the set expects, did the app find that
body part, and did it call it pain or injury as the label says?

  python injury_score.py out.json [--show]
"""
import json, sys
from collections import Counter

out = json.load(open(sys.argv[1]))
show = '--show' in sys.argv
BODY = ('pain', 'injury')

def body(items, key):
    res = {}
    for t in items:
        d = t['domain']
        if d not in BODY:
            continue
        parts = t.get('parts') if key == 'got' else [t.get('part')]
        p = (parts or [None])[0]
        res.setdefault(p, d)
    return res

for mode in ('classify', 'finder'):
    c = Counter()
    wrong = []
    for r in out:
        want = body(r['want'], 'want')
        got = body(r[mode], 'got')
        for part, kind in want.items():
            c[f'want_{kind}'] += 1
            g = got.get(part)
            if g is None and part is None and got:
                g = next(iter(got.values()))
            if g is None:
                c[f'missed_{kind}'] += 1
                wrong.append(('missed', kind, part, r['text']))
            elif g == kind:
                c[f'right_{kind}'] += 1
            else:
                c[f'{kind}_as_{g}'] += 1
                wrong.append((f'{kind} -> {g}', kind, part, r['text']))
        for part, kind in got.items():
            if part not in want and not (part is None and want):
                c[f'extra_{kind}'] += 1
    for kind in BODY:
        n = c[f'want_{kind}']
        if n:
            print(f"{mode:8} {kind:6}: right {c[f'right_{kind}']}/{n} "
                  f"({100 * c[f'right_{kind}'] // n}%)  called "
                  f"{'injury' if kind == 'pain' else 'pain'} "
                  f"{c[f'{kind}_as_' + ('injury' if kind == 'pain' else 'pain')]}  "
                  f"missed {c[f'missed_{kind}']}  (extra {c[f'extra_{kind}']})")
    if show and mode == 'finder':
        for w in wrong:
            print('  ', w[0], w[2], '|', w[3][:140])
