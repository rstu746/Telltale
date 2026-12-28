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

8. Long-term conditions: an ache or pain from a chronic condition (POTS, EDS/hypermobility, fibromyalgia, ME/CFS, arthritis, lupus, MS, endometriosis, IBS, Crohn's, migraine, long COVID...) is "pain", NEVER "injury", however bad or often it comes back, unless the message describes an incident (a fall, a twist, a bump, a cut, lifting something and feeling it go). The condition's name on its own is not a complaint; its symptoms are.
9. Injury = an incident or damage: sprain, twist, rolled/went over on, fall, bump, cut, graze, burn (not sunburn), broken/fractured, pulled/strained muscle from a specific movement, sports overuse injury (shin splints, tennis elbow), a joint that dislocated or subluxed. Sunburn is skin.
10. Dizziness, light-headedness, nearly fainting = headache. Racing heart, palpitations, heart rate jumping when standing = heart. Fatigue, exhaustion, crashes, post-exertional malaise = sleep. Brain fog = sleep. Pelvic or period pain = pain with part null. Joint pain all over / widespread pain = pain with part null (one complaint). Nausea, bloating, diarrhoea = digestive.

Write 80 messages:
- about half Dutch (include some Flemish and texting style), half English (UK and US, slang, typos, long rambling)
- ~40 from people with a LONG-TERM CONDITION describing a flare or everyday symptoms, spread over at least 12 different conditions (POTS, EDS, fibromyalgia, ME/CFS, rheumatoid and osteo arthritis, lupus, MS, endometriosis, IBS, Crohn's, migraine, long COVID, asthma, diabetes...). Many mention back, neck, hip, knee or joint pain that is NOT an injury (the trap), often with "again", "flaring", "my usual", "as always".
- ~25 with a GENUINE INJURY from an incident (sprained ankle, fall on ice, cut finger, burned hand on the oven, pulled hamstring, rolled ankle at football, back strain lifting a box, wrist fracture, whiplash, a subluxed shoulder in EDS), some with a second complaint.
- ~15 MIXED: a person with a chronic condition who ALSO has a real injury in the same message (e.g. fibromyalgia flare plus a twisted ankle), or several injuries at once.
- 1 to 5 sentences each, realistic day-to-day journal writing.
Make every label correct by the rules above; the "why" note says briefly why (e.g. "EDS joint pain without incident = pain").

Write only valid JSON (UTF-8) to the file path given in your task. Then reply with one line: how many messages and how many complaints in total.
