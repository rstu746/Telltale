# Understanding model: situation classifier

When no keyword matches, the app asks a small on-device model what an entry
is about, so the curated guide can still give the right tips ("voel me als
een leeggelopen ballon" → tiredness). Safety rules (can't walk on it, "is
this cancer", crisis numbers) never depend on it.

- **Model:** EmbeddingGemma 2 Text 270M (165 MB, Apache 2.0), downloaded once,
  runs offline. It turns text into 768 numbers; it never writes text.
- **Classifier:** a linear model on those numbers (one row per situation plus
  `none`), in `assets/understanding/situation_classifier.json` (80 KB). It
  answers only when its confidence is at least `minConfidence`; otherwise the
  general assistant replies, as when nothing matches.

## Data

| File | What | Used for |
|---|---|---|
| `bank.json` | 1,056 labelled complaints, English and Dutch, incl. ~480 in slang (written by Claude Haiku, Sonnet and Opus) | training only |
| `tuning_set.json` | 120 sentences, written separately | choosing method and thresholds |
| `heldout_set.json` | 100 sentences, written separately | checking the choice |
| `final_set.json` | 99 sentences, written after the first model was chosen | regression check |
| `slang_set.json` | 120 slang sentences (40 each by Haiku, Sonnet and Opus): UK regional, MLE, Gen-Z texting, straattaal, Flemish | slang check |

Each set was written independently (without seeing the app's keywords or the
other sets). Never add test sentences to the bank: scores then mean nothing.
The linear model never answers below 40% confidence (`train.py`), whatever the
tuning set suggests: a wrong tip is worse than a generic reply.

## Results (keywords + model, as shipped)

| Set | Keywords only | Keywords + model | Wrong topic (kw / kw+model) |
|---|---|---|---|
| Slang | 50% | 98% | 5 / 0 |
| Final | 64% | 98% | 7 / 1 |
| Held-out | 53% | 95% | 1 / 3 |
| Use cases (1,802, see `tool/usecases`) | 56% | 59% | 495 / 643 |

Retrained in December 2026 on the same bank with the `sentenceSimilarity`
prompt. Adding 60 to 900 generated use cases per situation to the bank
raised the use-case score (to 63%) but lowered held-out, final and slang
(to 86-92%), so the bank was left as it is.

About 50 ms per entry on a laptop CPU, 0.8 s to load.

## Retraining

```bash
S=/tmp/understanding; mkdir -p $S
for set in tuning heldout final slang; do
  xvfb-run -a flutter test integration_test/classifier_eval_test.dart -d linux \
    --dart-define=PROTOTYPES=$PWD/tool/understanding/bank.json \
    --dart-define=TESTSET=$PWD/tool/understanding/${set}_set.json \
    --dart-define=OUT=$S/$set.json
done
python3 -m venv $S/venv && $S/venv/bin/pip install numpy scikit-learn
$S/venv/bin/python tool/understanding/train.py $S/tuning.json tool/understanding/tuning_set.json \
  $S/heldout.json tool/understanding/heldout_set.json assets/understanding/situation_classifier.json
```

Then score `final` and `slang` with `check.py`, and run
`integration_test/understanding_test.dart`.
