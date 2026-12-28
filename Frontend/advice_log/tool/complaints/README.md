# One problem or several? Measuring complaint finding

The app splits each message into the separate complaints it describes
(`lib/services/complaint_finder.dart`): "rug en schouder allebei zeer" is two
complaints (back, shoulder), while "knee is sore, swollen and stiff, worse on
stairs" is one.

The sets here were written and labelled by different models from one brief
(`brief.md`): 60 messages each in English and Dutch (Flemish and texting style
included), with 0 to 4 complaints. A complaint is (category, body part).

| Set | Written by | Use |
| --- | --- | --- |
| `haiku_set.json`, `sonnet_set.json` | Haiku, Sonnet | tuning |
| `opus_set.json` | Opus | first held-out set, then tuning |
| `sonnet_long_set.json` | Sonnet (long messages) | held-out, then tuning |
| `fable_set.json` | Fable | held-out, then tuning |
| `blind_set.json` | Opus (blind) | final check only, never tuned on |

Measured before tuning on it (messages with exactly the right complaints):

| Set | Old tagging | Complaint finder |
| --- | --- | --- |
| Opus | 40% | 60% |
| Sonnet, long messages | 46% | 82% |
| Fable | 30% | 67% |
| Blind | 37% | 65% |

On the blind set, recall went from 59% to 86% and precision from 89% to 91%.
Telling pain from injury for the same body part is weaker (52% exact).

The understanding model only reads a message in which no keyword found a
complaint. Reading single clauses was measured and rejected: on 290 messages
it added 1 right complaint and 86 wrong ones ("had a salad for lunch" read as
a stomach complaint).

Run (keywords only, no models):

    SETS=tool/complaints/fable_set.json OUT=/tmp/out.json \
      flutter test test/eval/complaints_eval_test.dart
    python3 tool/complaints/score.py /tmp/out.json --show finder

With the on-device understanding model reading messages no keyword matched:

    xvfb-run flutter test integration_test/complaints_eval_test.dart -d linux \
      --dart-define=SETS=$PWD/tool/complaints/fable_set.json --dart-define=OUT=/tmp/out.json

`TEXT="..." flutter test test/eval/print_complaints_for_text_test.dart` prints the
clauses and complaints for one message.
