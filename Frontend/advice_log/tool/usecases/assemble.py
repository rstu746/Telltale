"""Merges the generated use-case files, checks them, removes duplicates and
splits them into train and test sets.

  python assemble.py <gen-dir> <out-dir>

Test = everything from the blind writer (prefix nhs9, never trained on) plus
a fixed 10% of every other file group. Writes train.json, test.json and the
situation-set views (train_situations.json for the bank, test_situations.json
in the tuning-set shape: text, lang, label, also_ok, indirect).
"""
import glob, json, os, random, re, sys
from collections import Counter, defaultdict

SITUATIONS = {'sleep', 'cold', 'headache', 'dizziness', 'stomach', 'injury',
              'pain', 'fatigue', 'stress', 'exercise', 'none'}
DOMAINS = {'pain', 'injury', 'headache', 'mental', 'sleep', 'digestive',
           'respiratory', 'skin', 'heart', 'medication', 'general'}
PARTS = {'back', 'neck', 'shoulder', 'knee', 'shin', 'achilles', 'calf',
         'hamstring', 'thigh', 'heel', 'ankle', 'wrist', 'hip', 'elbow', 'foot',
         'hand', 'finger', 'arm', 'leg', 'jaw', 'tooth', 'ear', 'eye', 'chest',
         'stomach', 'head', None}
ALARMS = {'none', 'urgent', 'emergency', 'crisis'}
BLIND = 'nhs9'

gen, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
rows, bad, seen = [], Counter(), set()
for path in sorted(glob.glob(os.path.join(gen, '*.json'))):
    group = re.sub(r'_\d+\.json$', '', os.path.basename(path))
    for e in json.load(open(path)):
        text = (e.get('text') or '').strip()
        norm = re.sub(r'\W+', ' ', text.lower()).strip()
        if not text or norm in seen:
            bad['duplicate or empty'] += 1; continue
        if e.get('lang') not in ('en', 'nl') or e.get('situation') not in SITUATIONS \
                or e.get('alarm', 'none') not in ALARMS:
            bad['bad field'] += 1; continue
        cs = []
        for c in e.get('complaints') or []:
            d, p = c.get('domain'), c.get('part')
            if d not in DOMAINS: bad['bad domain'] += 1; continue
            if d not in ('pain', 'injury'): p = None
            if p not in PARTS: p = None
            if {'domain': d, 'part': p} not in cs: cs.append({'domain': d, 'part': p})
        seen.add(norm)
        rows.append({**e, 'text': text, 'complaints': cs, 'group': group})

rng = random.Random(42)
by_group = defaultdict(list)
for r in rows: by_group[r['group']].append(r)
train, test = [], []
for g, rs in sorted(by_group.items()):
    if g == BLIND:
        test += rs; continue
    rs = rs[:]; rng.shuffle(rs)
    k = round(len(rs) * 0.1)
    test += rs[:k]; train += rs[k:]

def situations(rs):
    return [{'text': r['text'], 'lang': r['lang'], 'label': r['situation'],
             'also_ok': [], 'indirect': False, 'group': r['group']} for r in rs]

for name, data in [('train', train), ('test', test)]:
    json.dump(data, open(f'{out}/{name}.json', 'w'), ensure_ascii=False, indent=0)
    json.dump(situations(data), open(f'{out}/{name}_situations.json', 'w'),
              ensure_ascii=False, indent=0)
print(f'{len(rows)} entries ({dict(bad)} dropped); train {len(train)}, test {len(test)}')
print('groups', {g: len(rs) for g, rs in sorted(by_group.items())})
print('lang', Counter(r['lang'] for r in rows))
print('situation', Counter(r['situation'] for r in rows).most_common())
print('alarm', Counter(r.get('alarm') for r in rows))
