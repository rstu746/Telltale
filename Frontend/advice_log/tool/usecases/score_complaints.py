"""Scores complaint finding on the use-case sets, by the same measure as
tool/complaints/score.py, after mapping the use-case labels onto what the app
can log: "general" complaints (bladder, ear, weakness...) are not a complaint
category in the app and are left out, and body parts the app has no name for
(chest, head, jaw...) count as "no part".

  python score_complaints.py <eval-out.json> [--by group|situation|lang] [--show N]
"""
import json, sys, subprocess, os, tempfile
from collections import defaultdict

APP_PARTS = {'back', 'neck', 'shoulder', 'knee', 'shin', 'achilles', 'calf',
             'hamstring', 'thigh', 'heel', 'ankle', 'wrist', 'hip', 'elbow',
             'foot', 'hand', 'arm'}
rows = json.load(open(sys.argv[1]))
by = sys.argv[sys.argv.index('--by') + 1] if '--by' in sys.argv else None
meta = {}
src = sys.argv[sys.argv.index('--meta') + 1] if '--meta' in sys.argv else None
if src:
    meta = {r['text']: r for r in json.load(open(src))}

def part(p):
    p = (p or '').lower().replace('lower ', '').replace('upper ', '') or None
    return p if p in APP_PARTS else None

for r in rows:
    r['want'] = [{'domain': c['domain'], 'part': part(c.get('part'))}
                 for c in r['want'] if c['domain'] != 'general']
    for k in ('finder', 'classify'):
        for t in r.get(k, []):
            t['parts'] = [p for p in (part(x) for x in t['parts']) if p][:1]
    if by and meta:
        r['set'] = str(meta.get(r['text'], {}).get(by, '?'))
fd, tmp = tempfile.mkstemp(suffix='.json')
json.dump(rows, os.fdopen(fd, 'w'))
here = os.path.dirname(os.path.abspath(__file__))
args = [sys.executable, os.path.join(here, '..', 'complaints', 'score.py'), tmp]
if '--show' in sys.argv: args += ['--show', 'finder']
subprocess.run(args)
