# Writing a labelled test set: one problem or several?

A health journal app saves each message a user writes as an entry with one or more complaints (topics).
We need realistic messages labelled with exactly which separate complaints they contain, to test whether
the app splits a message into the right complaints.

Write a JSON array of objects:
{"text": "...", "lang": "en" | "nl", "complaints": [{"domain": "...", "part": "..." | null}, ...], "why": "short note"}

domain is one of:
- pain: aches/soreness/stiffness in a body part, not from a specific incident (back pain, sore shoulder, stiff knees)
- injury: from an incident: sprain, twist, fall, pulled/strained muscle, bump, shin splints, overuse injury from sport
- headache: headache, migraine, dizziness, light-headed
- mental: stress, anxiety, worry, panic, low mood, burnout, feeling down
- sleep: poor sleep, insomnia, waking up, fatigue, exhaustion, tiredness
- digestive: stomach ache, nausea, diarrhoea, constipation, bloating, heartburn, vomiting
- respiratory: cold, cough, sore throat, flu, fever, blocked nose, hay fever, asthma
- skin: rash, itch, eczema, hives, acne, sunburn
- heart: chest discomfort, palpitations, racing heart, high blood pressure reading
- medication: a side effect of a medicine (NOT simply taking or asking about a medicine)

part (only for pain and injury, else null) is one of:
back, neck, shoulder, knee, shin, achilles, calf, hamstring, thigh, heel, ankle, wrist, hip, elbow, foot, hand, finger, arm, leg, jaw, tooth, ear, eye
(lower/upper back = back). Use null if no body part is named.

Labelling rules (follow exactly):
1. One problem described with several symptoms or sentences is ONE complaint ("knee is sore, swollen and stiff, worse on stairs" -> one pain/injury knee).
2. Pain that spreads or radiates from one place to another is ONE complaint at its source ("back pain shooting down my leg" -> pain back).
3. Pain in different body parts that are reported as separate aches is one complaint PER part ("back and shoulder both hurt" -> pain back + pain shoulder; "shin sore and my achilles is tight" -> two).
4. Different categories are separate complaints ("headache and I feel sick" -> headache + digestive).
5. Not a complaint: something negated or gone ("no headache today", "knee is fine now", "slept well"), food/drink/exercise on their own ("had two coffees", "ran 5k"), taking a medicine, questions about the app, a reading that is normal. Do not list these.
6. A complaint in the past that the user says is still there counts; one that is over does not.
7. Do not list duplicates: a complaint mentioned twice is one.

Write 60 messages:
- about half Dutch (include some Flemish and texting style: "k", "mn", "ff", "zo moe", "echt kapot"), half English (UK and US, slang, typos, no punctuation, long rambling)
- ~15 with exactly ONE complaint described in several clauses (the trap: they must not be split)
- ~25 with TWO complaints, ~12 with THREE, ~3 with FOUR
- ~10 of them with SEVERAL BODY PARTS in pain/injury (some same-problem by rule 2, most separate by rule 3)
- ~10 that also contain non-complaints (negations, food, coffee, a run, a medicine taken, a question)
- ~5 with zero complaints (good day, a question about the app, all fine)
- realistic day-to-day journal writing, 1 to 5 sentences each; vary people (student, parent, older person, shift worker, runner)
Make every label correct by the rules above; the "why" note says briefly why (e.g. "radiating = one").

Write only valid JSON (UTF-8) to the file path given in your task. Then reply with one line: how many messages and how many complaints in total.
