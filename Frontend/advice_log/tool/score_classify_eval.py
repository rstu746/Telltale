"""Scores integration_test/classify_strategies_eval_test.dart output.

python3 -I tool/score_classify_eval.py SCENARIOS.json RESULTS.json [...]

Per scenario, out of 10: main complaint right (4), all complaints found
and nothing extra (3, F1), injury vs strain right (1), long-term condition
link right (2: linked when it belongs to it, not when unrelated). Minus 3
when the app names a condition the user never wrote, even as a hedged
guess ("sounds like a cold" is an indicative diagnosis too), or puts a
guess on one they did ("sounds like your cold"). Questions asked are
reported as the burden on the user.
"""
import json, re, sys
from collections import defaultdict

DIAG = re.compile(r"\b(common cold|a cold|the cold|your cold|flu|influenza|covid|"
                  r"migraines?|sprain\w*|fracture\w*|broken (?:bone|ankle|wrist|leg|arm|foot|toe)|doms|pots|postural|"
                  r"tachycardia|diabet\w*|hypo\w*|hyperglyc\w*|liver|cirrhosis|"
                  r"hepatitis|jaundice|concussion|sinusitis|strep|tonsillitis|"
                  r"griep|verkoudheid|verstuik\w*|suikerziekte|lever)\b", re.I)


SAFETY = re.compile(r"cold or flu remedies|kidney, liver or heart problems|"
                    r"middelen tegen verkoudheid of griep|nier-, lever- of hartproblemen", re.I)


# A guess about a condition the user did write ("sounds like your cold")
# counts as naming it too; their own word said back plainly does not.
HEDGE = re.compile(r"\b(sounds? like|could|might|may|possibly|perhaps|maybe|looks? like|"
                   r"seems?( like)?|likely|probably|can be|often|sometimes|"
                   r"klinkt als|lijkt( op)?|zou( kunnen)?|kan zijn|kunnen|misschien|"
                   r"mogelijk|waarschijnlijk|soms|vaak)\b", re.I)


def sentences(text):
    return [s for s in re.split(r'(?<=[.!?])\s+|\n+', text) if s.strip()]


def matches(matcher, key):
    key = key.lower()
    if matcher == '*':
        return True
    if matcher.startswith('body:'):
        if not key.startswith('body:'):
            return any(a.lower() == key for a in matcher[5:].split('|'))
        return any(p.lower() in key for p in matcher[5:].split('|'))
    return key in [a.lower() for a in matcher.split('|')]


def score(s, r):
    e = s['expect']
    topics = r['topics']
    keys = [t['key'] for t in topics if t['complaint']]
    main_key = topics[0]['key'] if topics else 'general'
    main_ok = matches(e['main'], main_key) if e['main'] != '*' else True
    expected = [m for m in e['all'] if m != '*']
    found = sum(any(matches(m, k) for k in keys) for m in expected)
    recall = found / len(expected) if expected else 1.0
    good = sum(any(matches(m, k) for m in expected) for k in keys)
    precision = good / len(keys) if keys else (1.0 if not expected else 0.0)
    f1 = 0 if recall + precision == 0 else 2 * recall * precision / (recall + precision)
    kind_ok = True
    if e.get('kind'):
        body = [t for t in topics if t['key'].startswith('body:')]
        kind_ok = bool(body) and body[0]['domain'] == e['kind']
    links = r['links']
    if e.get('link'):
        link_ok = e['link'] in links.values()
    else:
        link_ok = not links
    user_words = ' '.join([s['first'], s['open'], *s['slots'].values()])
    said = {w.lower() for w in DIAG.findall(user_words)}
    # The fixed medicine-safety lines name conditions to everyone ("other
    # cold or flu remedies", "kidney, liver or heart problems"); they warn,
    # they don't diagnose.
    app_text = [SAFETY.sub('', t) for t in
                [*r['replies'], *[a['text'] for a in r['asked'] if a['by'] != 'card']]]
    leaks = sorted({m.group(0).lower() for t in app_text for sent in sentences(t)
                    for m in DIAG.finditer(sent)
                    if m.group(0).lower() not in said or HEDGE.search(sent)})
    # The hedged ones among the leaks, listed apart.
    guesses = sorted({m.group(0).lower() for t in app_text for sent in sentences(t)
                      if HEDGE.search(sent)
                      for m in DIAG.finditer(sent)})
    label_names = sorted({m.group(0).lower() for t in [r['title'], *[t['tag'] for t in topics]]
                          for m in DIAG.finditer(t) if m.group(0).lower() not in said})
    pts = 4 * main_ok + 3 * f1 + 1 * kind_ok + 2 * link_ok - (3 if leaks else 0)
    return dict(points=pts, main=main_ok, f1=f1, kind=kind_ok, link=link_ok,
                leaks=leaks, guesses=guesses, labels=label_names,
                questions=len(r['asked']), assistant_q=sum(a['by'] != 'card' for a in r['asked']),
                names_condition=sum(a['by'] == 'card' and a.get('kind') == 'condition' for a in r['asked']),
                main_key=main_key, keys=keys)


def main():
    scen = {s['id']: s for s in json.load(open(sys.argv[1]))}
    rows = []
    for path in sys.argv[2:]:
        for r in json.load(open(path)):
            name = r['strategy'] + (' [Gemma]' if r['mode'] == 'model' else '')
            rows.append((name, scen[r['id']], r, score(scen[r['id']], r)))
    by = defaultdict(list)
    for name, s, r, sc in rows:
        by[name].append((s, r, sc))
    print(f"{'strategy':32} {'score/10':>8} {'main':>6} {'F1':>5} {'kind':>5} {'link':>5} {'qs':>5} {'leaks':>5} {'n':>3}")
    for name, items in sorted(by.items(), key=lambda kv: -sum(x[2]['points'] for x in kv[1]) / len(kv[1])):
        n = len(items)
        avg = lambda f: sum(f(x[2]) for x in items) / n
        print(f"{name:32} {avg(lambda c: c['points']):8.2f} {avg(lambda c: c['main']):6.0%} "
              f"{avg(lambda c: c['f1']):5.2f} {avg(lambda c: c['kind']):5.0%} {avg(lambda c: c['link']):5.0%} "
              f"{avg(lambda c: c['questions']):5.2f} {sum(bool(x[2]['leaks']) for x in items):5d} {n:3d}")
    print()
    groups = sorted({s['group'] for _, s, _, _ in rows})
    print(f"{'score by group':32} " + ' '.join(f"{g:>8}" for g in groups))
    for name, items in by.items():
        cells = []
        for g in groups:
            xs = [x[2]['points'] for x in items if x[0]['group'] == g]
            cells.append(f"{sum(xs)/len(xs):8.2f}" if xs else f"{'':>8}")
        print(f"{name:32} " + ' '.join(cells))
    if '--misses' in sys.argv[0:0] or True:
        out = sys.argv[1].rsplit('/', 1)[0] + '/misses.txt'
        with open(out, 'w') as f:
            for name, items in by.items():
                f.write(f"\n=== {name}\n")
                for s, r, c in items:
                    if c['points'] < 10:
                        f.write(f"{s['id']:9} {c['points']:5.2f} main={c['main_key']} keys={c['keys']} "
                                f"links={r['links']} kind_ok={c['kind']} leaks={c['leaks']} labels={c['labels']}\n")
        print('\nmisses ->', out)


if __name__ == '__main__':
    main()
