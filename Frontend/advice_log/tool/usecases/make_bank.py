"""Builds the classifier's training bank: the hand-written bank plus the
use-case training entries, by situation.

  python make_bank.py <bank.json> <train_situations.json> <out.json> [--cap N]

--cap limits each situation's use-case entries (balanced classes; default
900). The use-case test entries are never added.
"""
import json, random, sys
bank = json.load(open(sys.argv[1]))
train = json.load(open(sys.argv[2]))
cap = int(sys.argv[sys.argv.index('--cap') + 1]) if '--cap' in sys.argv else 900
rng = random.Random(7)
by = {}
for t in train:
    by.setdefault(t['label'], []).append(t['text'])
out = {k: list(v) for k, v in bank.items()}
for label, texts in by.items():
    rng.shuffle(texts)
    out.setdefault(label, []).extend(texts[:cap])
json.dump(out, open(sys.argv[3], 'w'), ensure_ascii=False, indent=0)
print({k: len(v) for k, v in out.items()}, sum(len(v) for v in out.values()))
