"""Trains the situation classifier on EmbeddingGemma vectors.

Inputs are written by integration_test/classifier_eval_test.dart:
  bank vectors ("prototypes_<task>": label -> vectors) and test vectors.
Settings (method, prompt style, thresholds) are chosen on the tuning set
(testset.json) and then measured once, unchanged, on the held-out set.

  python train.py <tuning-out.json> <tuning-set.json> <heldout-out.json> \
      <heldout-set.json> <export.json>
"""
import json, sys
import numpy as np
from sklearn.linear_model import LogisticRegression

tune_out, tune_set, held_out, held_set, export = sys.argv[1:6]
TA, TB = json.load(open(tune_set)), json.load(open(held_set))
OA, OB = json.load(open(tune_out)), json.load(open(held_out))
BROAD = {'pain', 'exercise'}  # keywords too broad to trust over the model


def unit(m):
    m = np.asarray(m, dtype=np.float64)
    return m / np.linalg.norm(m, axis=-1, keepdims=True)


def bank(out, task):
    labels = sorted(out[f'prototypes_{task}'])
    X, y = [], []
    for i, lab in enumerate(labels):
        for v in out[f'prototypes_{task}'][lab]:
            X.append(v); y.append(i)
    return labels, unit(X), np.array(y)


def ok(t, p):
    return p == t['label'] or p in t.get('also_ok', [])


def decide(kw, label, conf, margin, min_conf, min_margin):
    """Keywords first (except broad ones), then the model when sure."""
    if kw != 'none' and kw not in BROAD:
        return kw
    if label != 'none' and conf >= min_conf and margin >= min_margin:
        return label
    return kw if kw != 'none' else 'none'


def score(ts, preds):
    n = len(ts)
    acc = sum(ok(t, p) for t, p in zip(ts, preds))
    wrong = sum(p != 'none' and not ok(t, p) for t, p in zip(ts, preds))
    left = sum(p == 'none' and t['label'] != 'none' for t, p in zip(ts, preds))
    def sub(f):
        idx = [i for i, t in enumerate(ts) if f(t)]
        return f"{sum(ok(ts[i], preds[i]) for i in idx)}/{len(idx)}"
    return (acc, wrong, left,
            f"{acc}/{n} ({acc/n:.0%})  en {sub(lambda t: t['lang']=='en')}  "
            f"nl {sub(lambda t: t['lang']=='nl')}  indirect {sub(lambda t: t['indirect'])}  "
            f"wrong-topic {wrong}  to-assistant {left}")


def knn_scores(labels, X, y, Q, k=3):
    sims = Q @ X.T
    out = np.zeros((len(Q), len(labels)))
    for j in range(len(labels)):
        s = np.sort(sims[:, y == j], axis=1)[:, ::-1][:, :k]
        out[:, j] = s.mean(axis=1)
    return out


def top2(P):
    order = np.argsort(-P, axis=1)
    best = order[:, 0]
    margin = P[np.arange(len(P)), best] - P[np.arange(len(P)), order[:, 1]]
    return best, P[np.arange(len(P)), best], margin


# Tuning sentences nearly identical to a bank sentence would flatter the
# nearest-example method, so they are left out of the choice.
_, _Xs, _ = None, None, None
results = {}
leaked = set()
for task in ['sentenceSimilarity', 'classification']:
    labels, X, y = bank(OA, task)
    QA, QB = unit(OA[f'test_{task}']), unit(OB[f'test_{task}'])
    # Leakage check: a test sentence nearly identical to a bank sentence.
    for name, Q, ts in [('tuning', QA, TA), ('held-out', QB, TB)]:
        near = (Q @ X.T).max(axis=1)
        idx = np.where(near > 0.95)[0]
        dup = [ts[i]['text'] for i in idx]
        if name == 'tuning':
            leaked.update(int(i) for i in idx)
        if dup:
            print(f'  {task}: {len(dup)} {name} sentences nearly in the bank: {dup[:5]}')
    for method in ['knn', 'linear']:
        if method == 'linear':
            for C in [1, 4, 16, 64]:
                clf = LogisticRegression(C=C, max_iter=5000).fit(X, y)
                PA = clf.predict_proba(QA); PB = clf.predict_proba(QB)
                results[(task, method, C)] = (labels, PA, PB, clf)
        else:
            results[(task, method, 0)] = (labels, knn_scores(labels, X, y, QA),
                                          knn_scores(labels, X, y, QB), None)

keep = [i for i in range(len(TA)) if i not in leaked]
print(f'\n{len(leaked)} leaked tuning sentences left out of the choice')
TA = [TA[i] for i in keep]
OA = {**OA, 'keyword': [OA['keyword'][i] for i in keep]}
results = {k: (l, PA[keep], PB, c) for k, (l, PA, PB, c) in results.items()}
print('\nTuning set: plain argmax (no keywords, no thresholds)')
for key, (labels, PA, PB, _) in results.items():
    best = PA.argmax(1)
    print(f'  {key!s:42} {score(TA, [labels[b] for b in best])[3]}')

# Choose method and thresholds on the tuning set only: most correct with at
# most as many wrong-topic picks as the keywords make plus 3.
kw_wrong = score(TA, OA['keyword'])[1]
best_choice = None
per_method = {}
for key, (labels, PA, PB, _) in results.items():
    b, conf, mg = top2(PA)
    # A wrong tip is worse than a generic reply, so the linear model never
    # answers below 40% confidence, however easy the tuning set looks.
    confs = [0.0] if key[1] == 'knn' else [0.4, 0.5, 0.6, 0.7]
    margins = [0, 0.005, 0.01, 0.02] if key[1] == 'knn' else [0, 0.1, 0.2, 0.3]
    for mc in confs:
        for mm in margins:
            preds = [decide(k, labels[bi], c, m, mc, mm)
                     for k, bi, c, m in zip(OA['keyword'], b, conf, mg)]
            acc, wrong, _, _ = score(TA, preds)
            if wrong <= kw_wrong + 1 and (best_choice is None or acc > best_choice[0]):
                best_choice = (acc, key, mc, mm)
            if wrong <= kw_wrong + 1 and acc > per_method.get(key[1], (0,))[0]:
                per_method[key[1]] = (acc, key, mc, mm)
print('\nBest of each method (chosen on tuning), for comparison:')
for m, (a, k, c1, m1) in per_method.items():
    labels_, PA_, PB_, _ = results[k]
    for name, ts, out, P in [('tuning', TA, OA, PA_), ('held-out', TB, OB, PB_)]:
        b, conf, mg = top2(P)
        preds = [decide(kk, labels_[bi], c, mm_, c1, m1)
                 for kk, bi, c, mm_ in zip(out['keyword'], b, conf, mg)]
        print(f'  {m:6} {k!s:38} conf>={c1} margin>={m1} {name:8} {score(ts, preds)[3]}')
acc, key, mc, mm = best_choice
# The app ships the linear model: 35 KB instead of every example's vector,
# with a usable confidence cut-off. Pass "knn" to export nothing.
if len(sys.argv) < 7 or sys.argv[6] != 'knn':
    acc, key, mc, mm = per_method['linear']
print(f'\nChosen on tuning set: {key} minConfidence={mc} minMargin={mm}')
labels, PA, PB, clf = results[key]
for name, ts, out, P in [('tuning', TA, OA, PA), ('HELD-OUT', TB, OB, PB)]:
    b, conf, mg = top2(P)
    preds = [decide(k, labels[bi], c, m, mc, mm)
             for k, bi, c, m in zip(out['keyword'], b, conf, mg)]
    print(f'  keywords only   {name:8} {score(ts, out["keyword"])[3]}')
    print(f'  keywords+model  {name:8} {score(ts, preds)[3]}')
    if name == 'HELD-OUT':
        for t, p, k in zip(ts, preds, out['keyword']):
            if not ok(t, p):
                print(f'      [{t["label"]:9}] got {p:9} kw={k:9} | {t["text"]}')

if key[1] == 'linear':
    json.dump({
        'model': 'embeddinggemma-2-text-270m',
        'taskType': key[0],
        'labels': labels,
        'weights': [[round(float(w), 5) for w in row] for row in clf.coef_],
        'bias': [round(float(b), 5) for b in clf.intercept_],
        'minConfidence': mc,
        'minMargin': mm,
    }, open(export, 'w'))
    print(f'\nExported {export}')
else:
    print('\nNearest-example chosen; nothing exported.')
