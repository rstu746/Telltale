"""Scores multi-topic tagging (integration_test/topics_eval_test.dart output).

  python score_topics.py multitopic_set.json out.json
"""
import json, sys
ts, out = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
DOMAIN = {'sleep': 'sleep', 'fatigue': 'sleep', 'cold': 'respiratory',
          'headache': 'headache', 'dizziness': 'headache',
          'stomach': 'digestive', 'injury': 'injury', 'pain': 'pain',
          'stress': 'mental', 'exercise': 'fitness', 'skin': 'skin',
          'medication': 'medication', 'period': None}

def report(name, key):
    found = expected = correct = extra = main_ok = 0
    full = 0
    for t, o in zip(ts, out):
        want = {DOMAIN[x] for x in t['topics'] if DOMAIN.get(x)}
        got = set(o[key]) - {'general'}
        expected += len(want); correct += len(want & got); extra += len(got - want)
        found += len(got)
        full += want <= got
        main_ok += (o[key][0] if o[key] else None) == DOMAIN.get(t['main'])
    n = len(ts)
    print(f"{name:34} main right {main_ok}/{n} ({main_ok/n:.0%})  all topics found {full}/{n}  "
          f"recall {correct}/{expected} ({correct/expected:.0%})  precision {correct}/{found} ({correct/max(found,1):.0%})")

report('keywords only (guide)', 'keywords')
report('no chat model (keywords + understanding)', 'guided')
report('with Gemma 4 E2B', 'model')
ms = sorted(o['ms'] for o in out); print(f"classification time with Gemma: median {ms[len(ms)//2]} ms")
