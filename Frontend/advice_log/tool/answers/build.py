"""Builds assets/answers/answers.json from app_answers.json: answers about
the app itself ("where is my data stored?", "how do I make a report?"),
from its own facts.

Telltale is a journal: it never answers health or medicine questions.
Those are for the GP, physio or pharmacist, and the app offers to put them
on the list for the next appointment. Only answers of kind "app" are
allowed here.

  python3 tool/answers/build.py
"""
import json, os, re
here = os.path.dirname(os.path.abspath(__file__))

answers = json.load(open(os.path.join(here, 'app_answers.json')))
ids = [a['id'] for a in answers]
assert len(ids) == len(set(ids)), 'duplicate ids'
for a in answers:
    assert a.get('kind') == 'app', f"{a['id']}: only answers about the app"
    for g in a['match']:
        re.compile(r'\b(' + '|'.join(g) + r')\b')  # patterns must compile
    assert a['answer'].get('en') and a['answer'].get('nl'), a['id']
out = os.path.join(here, '..', '..', 'assets', 'answers', 'answers.json')
json.dump({'answers': answers},
          open(out, 'w'), ensure_ascii=False, indent=1)
print(f'{len(answers)} answers -> {os.path.normpath(out)}')
