"""Scores the exported classifier, unchanged, on a labelled set.

  python check.py <classifier.json> <set.json> <vectors.json> [bank-vectors.json]
"""
import json, sys
import numpy as np
clf = json.load(open(sys.argv[1])); ts = json.load(open(sys.argv[2])); out = json.load(open(sys.argv[3]))
W, b, labels = np.array(clf['weights']), np.array(clf['bias']), clf['labels']
Q = np.array(out[f"test_{clf['taskType']}"]); Q /= np.linalg.norm(Q, axis=1, keepdims=True)
if len(sys.argv) > 4:
    B = json.load(open(sys.argv[4]))[f"prototypes_{clf['taskType']}"]
    X = np.array([v for vs in B.values() for v in vs]); X /= np.linalg.norm(X, axis=1, keepdims=True)
    near = (Q @ X.T).max(1)
    print(f"near-copies of bank sentences (cos>0.95): {int((near > 0.95).sum())}")
L = Q @ W.T + b; P = np.exp(L - L.max(1, keepdims=True)); P /= P.sum(1, keepdims=True)
ok = lambda t, p: p == t['label'] or p in t.get('also_ok', [])
def run(model):
    preds = []
    for t, kw, p in zip(ts, out['keyword'], P):
        o = np.argsort(-p); lab, conf, mg = labels[o[0]], p[o[0]], p[o[0]] - p[o[1]]
        sure = model and lab != 'none' and conf >= clf['minConfidence'] and mg >= clf['minMargin']
        preds.append(kw if kw != 'none' and kw not in ('pain', 'exercise') else lab if sure else kw)
    n = len(ts); acc = sum(ok(t, p) for t, p in zip(ts, preds))
    wrong = sum(p != 'none' and not ok(t, p) for t, p in zip(ts, preds))
    left = sum(p == 'none' and t['label'] != 'none' for t, p in zip(ts, preds))
    sub = lambda f: (lambda i: f"{sum(ok(ts[j], preds[j]) for j in i)}/{len(i)}")([j for j, t in enumerate(ts) if f(t)])
    print(f"{'keywords+model' if model else 'keywords only':15} {acc}/{n} ({acc/n:.0%})  en {sub(lambda t: t['lang']=='en')}  nl {sub(lambda t: t['lang']=='nl')}  indirect {sub(lambda t: t.get('indirect'))}  wrong-topic {wrong}  to-assistant {left}")
    return preds
run(False); preds = run(True)
for t, p, kw in zip(ts, preds, out['keyword']):
    if not ok(t, p): print(f"   [{t['label']:9}] got {p:9} kw={kw:9} | {t['text']}")
