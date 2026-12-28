"""Scores complaint finding (test/eval/complaints_eval_test.dart output).

  python score.py out.json [--show finder|classify]

A complaint is (category, body part). "merged" treats pain and injury as
one category, since both are logged per body part; "strict" does not.
Medicines taken, food and exercise are context, not complaints, and are
left out (a side effect counts).
"""
import json, sys
from collections import defaultdict

out = json.load(open(sys.argv[1]))
show = sys.argv[sys.argv.index('--show') + 1] if '--show' in sys.argv else None
CONTEXT = {'general', 'nutrition', 'fitness'}

def key(domain, part, merged):
    if domain in ('pain', 'injury'):
        return ('body' if merged else domain, part)
    return (domain, None)

def got_set(items, merged):
    s = set()
    for t in items:
        d = t['domain']
        if d in CONTEXT: continue
        if d == 'medication' and t['tag'] not in ('Side effects', 'Bijwerkingen'): continue
        parts = t['parts'] or [None]
        for p in parts[:1]:
            s.add(key(d, p, merged))
    return s

def want_set(items, merged):
    return {key(c['domain'], c.get('part'), merged) for c in items}

def score(name, src, merged, rows):
    exact = count = tp = fp = fn = 0
    for r in rows:
        w, g = want_set(r['want'], merged), got_set(r[src], merged)
        exact += w == g; count += len(w) == len(g)
        tp += len(w & g); fp += len(g - w); fn += len(w - g)
    n = len(rows)
    p = tp / max(tp + fp, 1); rc = tp / max(tp + fn, 1)
    print(f"  {name:22} exact {exact}/{n} ({exact/n:.0%})  right number {count/n:.0%}  "
          f"recall {rc:.0%}  precision {p:.0%}  F1 {2*p*rc/max(p+rc,1e-9):.0%}")

by_set = defaultdict(list)
for r in out: by_set[r['set']].append(r)
for s, rows in list(by_set.items()) + [('ALL', out)]:
    print(f"{s} ({len(rows)} messages)")
    for merged in (True, False):
        for src in ('classify', 'finder'):
            if src in rows[0]:
                score(f"{src} {'merged' if merged else 'strict'}", src, merged, rows)
if show:
    for r in out:
        w, g = want_set(r['want'], True), got_set(r[show], True)
        if w != g:
            print('\n-', r['text'])
            print('   missing', sorted(w - g, key=str), ' extra', sorted(g - w, key=str))
