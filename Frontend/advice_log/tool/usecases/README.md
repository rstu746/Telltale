# Symptom use cases

About 10,000 labelled journal entries written from real symptom descriptions,
to measure (and possibly train) how the app files entries: the situation for
tips, each separate complaint, a long-term condition, a good thing and alarm
signs. The entries themselves are not in the repository.

Sources:

- NHS website symptom pages (nhs.uk, "Health A to Z"), Open Government Licence
  v3.0: the symptoms each entry is written from. Contains public sector
  information licensed under the Open Government Licence v3.0.
- `gretelai/symptom_to_diagnosis` (Hugging Face), Apache License 2.0: patient
  symptom descriptions, relabelled with the app's labels.

Scripts:

- `assemble.py <gen-dir> <out-dir>`: checks, dedupes and splits the generated
  entries into train/test (the test set holds one whole NHS slice plus 10% of
  every group, seed 42).
- `make_bank.py <bank> <train_situations> <out> --cap 900`: an example bank
  for the situation classifier with up to `cap` new entries per situation.
- `score_complaints.py <eval-out>`: scores `test/eval/complaints_eval_test.dart`
  output against the labels the app can log.

## December 2026 baseline (test split, 1,802 entries)

| | Exact | Right number | Recall | Precision | F1 |
|---|---|---|---|---|---|
| Complaints (finder) | 51% | 63% | 67% | 63% | 65% |

Situation classifier: 59% (keywords + model), with 643 wrong topics, most of
them from keywords (495 with keywords alone). Entries about things the app has
no situation for (skin, bladder, eyes) are the largest group of errors.
