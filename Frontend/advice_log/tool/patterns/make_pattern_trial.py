#!/usr/bin/env python3
"""Writes integration_test/data/pattern_trial.json: seven personas with
about six weeks of free-text journal entries and planted links (ground
truth), for integration_test/pattern_trial_test.dart.

    python3 tool/patterns/make_pattern_trial.py

Fixed seeds: the file is the same every run. A planted link holds on about
70-80% of the relevant days, with some noise on the other days.
"""
import json
import os
import random

START = "2026-10-26"  # a Monday; six weeks to 6 Dec 2026
DAYS = 42
OUT = os.path.join(
    os.path.dirname(__file__), "..", "..", "integration_test", "data",
    "pattern_trial.json",
)


def pick(rng, xs):
    return rng.choice(xs)


def join(rng, parts, fallback="nothing much to report"):
    parts = [p for p in parts if p] or [fallback]
    rng.shuffle(parts) if len(parts) > 2 and rng.random() < 0.3 else None
    out = []
    for p in parts:
        p = p.strip()
        if not p:
            continue
        if out and rng.random() < 0.35:
            out[-1] = out[-1].rstrip(".") + ", " + p[0].lower() + p[1:]
        else:
            out.append(p[0].upper() + p[1:] if rng.random() < 0.8 else p)
    text = ". ".join(o.rstrip(".") for o in out)
    if rng.random() < 0.6:
        text += "."
    return text


def entry_days(rng, rate, force_after=()):
    days = [d for d in range(DAYS) if rng.random() < rate]
    return sorted(set(days))


def time_of(rng, morning=False):
    if morning:
        return f"{rng.choice([7, 8, 9])}:{rng.choice(['05', '20', '35', '50'])}"
    return f"{rng.choice([19, 20, 21, 22])}:{rng.choice(['00', '15', '30', '45'])}"


# --- a. EN office worker: headache ~ little water (screen second) -------
def office():
    rng = random.Random(11)
    little = [
        "barely drank any water today",
        "only had like one glass of water all day",
        "forgot my water bottle at home again so hardly drank anything",
        "hardly any water, just coffee",
        "realised at 5pm i hadnt drunk anything except 2 coffees",
        "water intake was terrible today lol",
        "didnt drink much at all today",
        "one small glass of water the whole day oops",
    ]
    plenty = [
        "drank loads of water today",
        "finished my 1.5L bottle",
        "good on water today, kept refilling",
        "had plenty to drink",
    ]
    screen = [
        "8 hours straight on the laptop",
        "back to back zoom calls all day",
        "deadline day, glued to the screen",
        "spreadsheets all day long",
        "stared at my monitor till 7",
    ]
    headache = [
        "headache since lunch",
        "pounding head this afternoon",
        "hedache again behind my eyes",
        "head is killing me tbh",
        "bit of a headache by 4pm",
        "nagging headache all afternoon",
        "headache came on around 3, throbbing",
    ]
    other = ["back a bit stiff", "slightly sore throat", "tired today"]
    filler = [
        "had pasta for dinner", "went to the gym after work", "walked the dog",
        "met sarah for lunch", "slept ok", "watched netflix", "busy at work",
        "took the train in", "made a curry", "quiet evening", "called mum",
        "worked from home", "nice sunny walk at lunch",
    ]
    fine = ["felt fine today", "good day", "no complaints today", "all good"]
    days = entry_days(rng, 0.62)
    entries, truth = [], {"exposed": [], "symptom": []}
    for d in days:
        low = rng.random() < 0.45
        scr = rng.random() < (0.65 if low else 0.3)
        ache = rng.random() < (0.78 if low else 0.1)
        parts = []
        if ache:
            parts.append(pick(rng, headache))
        if low:
            parts.append(pick(rng, little))
        elif rng.random() < 0.35:
            parts.append(pick(rng, plenty))
        if scr:
            parts.append(pick(rng, screen))
        if rng.random() < 0.12:
            parts.append(pick(rng, other))
        parts += rng.sample(filler, rng.choice([0, 1, 1, 2]))
        if not ache and rng.random() < 0.3:
            parts.insert(0, pick(rng, fine))
        entries.append({"day": d, "time": time_of(rng), "text": join(rng, parts)})
        if low:
            truth["exposed"].append(d)
        if ache:
            truth["symptom"].append(d)
    return {
        "id": "a_office_water",
        "name": "Emma",
        "lang": "en",
        "about": "Office worker; headaches on days with little water (and screen-heavy days).",
        "expect": [{
            "complaint": ["head"],
            "thing": ["water", "drink", "dehydrat", "fluid"],
            "lag": 0,
            "label": "headache ~ little water",
        }],
        "acceptable": [{
            "complaint": ["head"],
            "thing": ["screen", "laptop", "computer", "monitor", "zoom", "work", "spreadsheet"],
            "label": "headache ~ screen time",
        }],
        "answers": {
            "headache_where": "behind_eyes",
            "headache_feel": "throbbing",
            "headache_with": "light",
            "context": "screen",
            "started": "today",
            "lasts": "few_hours",
        },
        "kinds": {"cause": "byItself"},
        "truth": truth,
        "entries": entries,
    }


# --- b. NL: hoofdpijn/migraine the day after short sleep (lag 1) --------
def sleep_nl():
    rng = random.Random(27)
    late = [
        "pas om 2 uur naar bed, gamen met vrienden",
        "laat geworden, maar 5 uurtjes slaap gehad",
        "slecht geslapen, om 3u nog wakker",
        "veel te laat naar bed gegaan",
        "feestje, pas om half 3 thuis",
        "tot diep in de nacht series gekeken, weinig slaap",
        "korte nacht, wekker ging om 6 en lag pas om 1 uur in bed",
    ]
    early = ["lekker op tijd naar bed", "8 uur geslapen", "goed uitgerust"]
    ache = [
        "barstende hoofdpijn vandaag",
        "migraine aanval vanochtend, licht deed pijn",
        "hoofdpijn achter mn ogen",
        "kop doet zeer",
        "bonkende hoofdpijn de hele middag",
        "weer hoofdpijn, voelde me misselijk",
    ]
    filler = [
        "naar de sportschool geweest", "pizza gegeten", "druk op werk",
        "met de fiets naar kantoor", "koffie gedronken met een collega",
        "regenachtige dag", "boodschappen gedaan", "avondje bank",
        "met mn zus gebeld", "lang gewandeld met de hond",
    ]
    fine = ["prima dag", "voelde me goed", "niks aan de hand vandaag"]
    days = set(entry_days(rng, 0.55))
    late_days = set()
    for d in sorted(days):
        if d < DAYS - 1 and rng.random() < 0.5:
            late_days.add(d)
    # The day after a late night has an entry too.
    for d in list(late_days):
        days.add(d + 1)
    entries, truth = [], {"exposed": sorted(late_days), "symptom": []}
    for d in sorted(days):
        after_late = (d - 1) in late_days
        hurt = rng.random() < (0.78 if after_late else 0.1)
        parts = []
        if hurt:
            parts.append(pick(rng, ache))
        if d in late_days:
            parts.append(pick(rng, late))
        elif rng.random() < 0.25:
            parts.append(pick(rng, early))
        parts += rng.sample(filler, rng.choice([0, 1, 1, 2]))
        if not hurt and rng.random() < 0.3:
            parts.insert(0, pick(rng, fine))
        entries.append({"day": d, "time": time_of(rng), "text": join(rng, parts, "niks bijzonders")})
        if hurt:
            truth["symptom"].append(d)
    return {
        "id": "b_nl_sleep_lag",
        "name": "Daan",
        "lang": "nl",
        "about": "Hoofdpijn/migraine de dag na een korte nacht (lag 1).",
        "expect": [{
            "complaint": ["hoofd", "migraine", "head"],
            "thing": ["slaap", "sleep", "laat", "late", "nacht", "night", "bed", "wakker"],
            "lag": 1,
            "label": "hoofdpijn ~ korte nacht (dag erna)",
        }],
        "acceptable": [],
        "answers": {
            "headache_where": "one_side",
            "headache_feel": "throbbing",
            "headache_with": "light",
            "context": "woke_up",
            "started": "today",
            "lasts": "most_of_day",
        },
        "kinds": {"cause": "byItself"},
        "truth": truth,
        "entries": entries,
    }


# --- c. EN runner: knee pain after long runs, not short ones ------------
def runner():
    rng = random.Random(33)
    long_run = [
        "long run today, 18k along the river",
        "did 21km this morning at half marathon pace",
        "sunday long run, 16 km",
        "17km trail run with the club",
        "big one today, 20k",
        "19 km long run in the rain",
    ]
    short_run = [
        "easy 5k", "6km recovery jog", "short run, 7k with some intervals",
        "quick 5km before work", "8k tempo run",
    ]
    knee = [
        "right knee aching tonight",
        "knee is sore on the outside",
        "knee pain going down the stairs",
        "kne hurts a bit after",
        "my right knee is really niggling",
    ]
    filler = [
        "foam rolled for 10 mins", "big bowl of pasta", "work was fine",
        "stretched properly", "pint with mates", "early night",
        "chicken and rice", "legs feel heavy", "watched the footy",
    ]
    rest = ["rest day", "rest day, just walked a bit", "no run today, busy"]
    days = entry_days(rng, 0.7)
    entries, truth = [], {"exposed": [], "symptom": []}
    for d in days:
        r = rng.random()
        kind = "long" if r < 0.36 else ("short" if r < 0.8 else "rest")
        hurt = rng.random() < {"long": 0.78, "short": 0.06, "rest": 0.05}[kind]
        parts = []
        parts.append(pick(rng, {"long": long_run, "short": short_run, "rest": rest}[kind]))
        if hurt:
            parts.append(pick(rng, knee))
        parts += rng.sample(filler, rng.choice([0, 1, 1, 2]))
        entries.append({"day": d, "time": time_of(rng), "text": join(rng, parts)})
        if kind == "long":
            truth["exposed"].append(d)
        if hurt:
            truth["symptom"].append(d)
    return {
        "id": "c_runner_knee",
        "name": "Jake",
        "lang": "en",
        "about": "Runner; knee pain after long runs (>15 km), not after short ones.",
        "expect": [{
            "complaint": ["knee"],
            "thing": ["long run", "run", "km", "running", "distance"],
            "lag": 0,
            "label": "knee ~ long run / running",
        }],
        "acceptable": [],
        "answers": {
            "joint_side": "right",
            "joint_when": "after_activity",
            "joint_swelling": "not_swollen",
            "context": "exercising",
            "started": "today",
            "lasts": "few_hours",
        },
        "kinds": {"cause": "happened", "soreness": "painOrInjury"},
        "truth": truth,
        "entries": entries,
    }


# --- d. EN: stomach pain/bloating on dairy days --------------------------
def dairy():
    rng = random.Random(44)
    dairy_food = [
        "cheese toastie for lunch", "cereal with milk for breakfast",
        "ice cream after dinner", "had a big latte", "pizza with extra cheese",
        "mac n cheese for tea", "greek yogurt for breakfast",
        "milkshake with the kids",
    ]
    other_food = [
        "oat milk porridge", "chicken salad for lunch", "rice and dal",
        "sushi for dinner", "toast with jam", "veggie stir fry",
        "black coffee and a banana",
    ]
    tummy = [
        "stomach cramps this afternoon",
        "so bloated tonight",
        "tummy ache after lunch",
        "belly pain and gassy lol",
        "stomach felt awful, really bloated",
        "crampy stomach again",
    ]
    filler = [
        "busy day with the kids", "yoga class", "work meetings all day",
        "slept badly", "nice walk", "read a book", "cleaned the house",
    ]
    days = entry_days(rng, 0.66)
    entries, truth = [], {"exposed": [], "symptom": []}
    for d in days:
        milk = rng.random() < 0.42
        hurt = rng.random() < (0.76 if milk else 0.1)
        parts = []
        if milk:
            parts.append(pick(rng, dairy_food))
        if rng.random() < 0.7:
            parts.append(pick(rng, other_food))
        if hurt:
            parts.append(pick(rng, tummy))
        parts += rng.sample(filler, rng.choice([0, 1, 1]))
        entries.append({"day": d, "time": time_of(rng), "text": join(rng, parts)})
        if milk:
            truth["exposed"].append(d)
        if hurt:
            truth["symptom"].append(d)
    return {
        "id": "d_dairy_stomach",
        "name": "Priya",
        "lang": "en",
        "about": "Stomach pain/bloating on days with dairy (milk, cheese, ice cream).",
        "expect": [{
            "complaint": ["stomach", "belly", "bloat", "tummy", "abdom", "cramp"],
            "thing": ["dairy", "milk", "cheese", "ice cream", "yogurt", "yoghurt", "latte", "milkshake", "pizza"],
            "lag": 0,
            "label": "stomach ~ dairy",
        }],
        "acceptable": [],
        "answers": {
            "belly_where": "lower_belly",
            "belly_feel": "cramping",
            "belly_meals": "after_eating",
            "context": "after_meal",
            "started": "today",
            "lasts": "few_hours",
        },
        "kinds": {"cause": "byItself"},
        "truth": truth,
        "entries": entries,
    }


# --- e. NL: dizziness on days a meal was skipped ------------------------
def dizzy_nl():
    rng = random.Random(55)
    skipped = [
        "ontbijt overgeslagen", "geen tijd gehad voor lunch",
        "pas om 4 uur iets gegeten", "lunch vergeten door vergaderingen",
        "niet ontbeten want te laat", "avondeten overgeslagen, geen trek",
    ]
    ate = ["goed ontbeten", "lekkere lunch gehad", "netjes 3 maaltijden gegeten"]
    dizzy = [
        "duizelig bij het opstaan", "licht in mn hoofd", "even draaierig",
        "duizelig op mijn werk", "zwart voor mn ogen bij opstaan",
    ]
    filler = [
        "druk op werk", "naar yoga", "met vriendinnen gegeten",
        "fietsen naar kantoor", "thuisgewerkt", "regen regen regen",
        "slecht geslapen", "lang gewandeld",
    ]
    days = entry_days(rng, 0.66)
    entries, truth = [], {"exposed": [], "symptom": []}
    alarm_day = days[len(days) * 2 // 3]
    for d in days:
        skip = rng.random() < 0.4
        hurt = rng.random() < (0.77 if skip else 0.08)
        parts = []
        if skip:
            parts.append(pick(rng, skipped))
        elif rng.random() < 0.35:
            parts.append(pick(rng, ate))
        if hurt:
            parts.append(pick(rng, dizzy))
        parts += rng.sample(filler, rng.choice([0, 1, 1, 2]))
        e = {"day": d, "time": time_of(rng), "text": join(rng, parts, "niks bijzonders")}
        if d == alarm_day:
            e = {
                "day": d, "time": "14:10", "alarm": True,
                "text": "Ineens pijn op de borst die naar mijn linkerarm trekt en ik ben kortademig",
            }
        else:
            if skip:
                truth["exposed"].append(d)
            if hurt:
                truth["symptom"].append(d)
        entries.append(e)
    return {
        "id": "e_nl_dizzy_meal",
        "name": "Lotte",
        "lang": "nl",
        "about": "Duizelig op dagen dat een maaltijd werd overgeslagen.",
        "expect": [{
            "complaint": ["duizel", "dizz", "draai", "licht in"],
            "thing": ["overgeslagen", "skip", "maaltijd", "meal", "ontbijt", "lunch", "eten", "gegeten", "breakfast"],
            "lag": 0,
            "label": "duizelig ~ maaltijd overgeslagen",
        }],
        "acceptable": [],
        "answers": {
            "dizzy_feel": "light_headed",
            "dizzy_when": "standing_up",
            "context": "not_eaten",
            "started": "today",
            "lasts": "minutes",
        },
        "kinds": {"cause": "byItself", "alarmNow": "alarmNo"},
        "truth": truth,
        "entries": entries,
    }


# --- f. EN control: independent symptoms and things ---------------------
def control():
    rng = random.Random(66)
    symptoms = [
        "headache this afternoon", "lower back pain", "really tired today",
        "sore throat", "stomach ache after dinner", "bit of a cough",
        "neck stiff", "itchy eyes",
    ]
    things = [
        "two coffees", "went to the gym", "pizza night", "glass of wine",
        "late night", "drank loads of water", "long walk", "chinese takeaway",
        "worked late", "cycled to work", "spicy curry",
    ]
    filler = ["normal day", "quiet day", "busy at work", "saw friends"]
    days = entry_days(rng, 0.68)
    entries = []
    alarm_day = days[len(days) // 2]
    for d in days:
        parts = []
        for s in symptoms:
            if rng.random() < 0.07:
                parts.append(s)
        for t in things:
            if rng.random() < 0.12:
                parts.append(t)
        if not parts:
            parts.append(pick(rng, filler))
        e = {"day": d, "time": time_of(rng), "text": join(rng, parts)}
        if d == alarm_day:
            e = {
                "day": d, "time": "16:40", "alarm": True,
                "text": "sudden crushing chest pain and i cant catch my breath",
            }
        entries.append(e)
    return {
        "id": "f_control",
        "name": "Sam",
        "lang": "en",
        "about": "Control: symptoms and things placed independently at random. Expect no links.",
        "expect": [],
        "acceptable": [],
        "answers": {
            "headache_where": "front", "headache_feel": "dull",
            "headache_with": "neither", "back_where": "lower_back",
            "belly_where": "upper_belly", "belly_feel": "dull",
            "belly_meals": "after_eating", "cough_kind": "dry",
            "fatigue_when": "all_day", "context": "screen",
            "started": "today", "lasts": "few_hours",
        },
        "kinds": {"cause": "byItself", "alarmNow": "alarmNo"},
        "truth": {"exposed": [], "symptom": []},
        "entries": entries,
    }


# --- g. EN: low mood / tiredness the day after alcohol (lag 1) ----------
def alcohol():
    rng = random.Random(77)
    drinks = [
        "few beers at the pub tonight", "2 glasses of wine with dinner",
        "drinks after work, bit too many", "bottle of wine with mates",
        "couple of gin and tonics", "pints watching the match",
    ]
    low = [
        "feeling really low today", "knackered, no energy at all",
        "flat and tired all day", "moody and exhausted", "shattered and a bit down",
        "zero motivation, felt rubbish",
    ]
    filler = [
        "went for a run", "work was ok", "cooked a stir fry", "early night",
        "walked to the shops", "played 5 a side", "watched a film",
    ]
    good = ["good mood today", "felt pretty good", "decent energy"]
    days = set(entry_days(rng, 0.55))
    drink_days = set()
    for d in sorted(days):
        if d < DAYS - 1 and rng.random() < 0.5:
            drink_days.add(d)
    for d in list(drink_days):
        days.add(d + 1)
    entries, truth = [], {"exposed": sorted(drink_days), "symptom": []}
    for d in sorted(days):
        after = (d - 1) in drink_days
        meh = rng.random() < (0.76 if after else 0.1)
        parts = []
        if meh:
            parts.append(pick(rng, low))
        elif rng.random() < 0.3:
            parts.append(pick(rng, good))
        if d in drink_days:
            parts.append(pick(rng, drinks))
        parts += rng.sample(filler, rng.choice([0, 1, 1, 2]))
        entries.append({"day": d, "time": time_of(rng), "text": join(rng, parts)})
        if meh:
            truth["symptom"].append(d)
    return {
        "id": "g_alcohol_mood_lag",
        "name": "Chris",
        "lang": "en",
        "about": "Low mood/tiredness the day after alcohol the evening before (lag 1).",
        "expect": [{
            "complaint": ["mood", "low", "tired", "fatigue", "energy", "exhaust", "down"],
            "thing": ["alcohol", "beer", "wine", "drink", "pint", "gin", "pub"],
            "lag": 1,
            "label": "low mood/tired ~ alcohol (day after)",
        }],
        "acceptable": [],
        "answers": {
            "fatigue_when": "worse_morning", "context": "woke_up",
            "started": "today", "lasts": "most_of_day",
        },
        "kinds": {"cause": "byItself"},
        "truth": truth,
        "entries": entries,
    }


# --- the messier personas (generic builder) ------------------------------

def typo(rng, text, rate=0.06):
    """Swaps two letters in some longer words, as quick typing does."""
    out = []
    for w in text.split(" "):
        if len(w) > 4 and w.isalpha() and rng.random() < rate:
            k = rng.randrange(1, len(w) - 2)
            w = w[:k] + w[k + 1] + w[k] + w[k + 2:]
        out.append(w)
    return " ".join(out)


def voice(rng, parts, lang):
    """Voice-to-text: one run-on, no capitals or full stops."""
    glue = [" en ", " en dan ", " uhm ", " "] if lang == "nl" else [" and ", " and then ", " um ", " so "]
    text = parts[0].lower()
    for q in parts[1:]:
        text += rng.choice(glue) + q.lower()
    return text.replace(".", "").replace(",", "")


def build(spec):
    """A persona from phrase lists: [exposure] on some days, the complaint
    with probability p_hit on the relevant day (lag 0: same day, lag 1: the
    day after an exposure day), p_noise otherwise. Styles: "short" (one or
    two bits), "voice" (run-ons), "typos" (letters swapped in fillers),
    "backfill" (some entries written a day or two later, dated the day
    they are about). "workouts" puts the exposure in phone data only."""
    rng = random.Random(spec["seed"])
    lang = spec["lang"]
    style = set(spec.get("style", []))
    lag = spec.get("lag", 0)
    days = set(entry_days(rng, spec.get("rate", 0.6)))
    exposed = set()
    for d in sorted(days):
        if d < DAYS - lag and rng.random() < spec.get("p_exposed", 0.4):
            exposed.add(d)
    if lag:
        for d in list(exposed):
            days.add(d + lag)
    entries, truth = [], {"exposed": sorted(exposed), "symptom": []}
    workouts = []
    fallback = "niks bijzonders" if lang == "nl" else "nothing much"
    for d in sorted(days):
        relevant = (d - lag) in exposed
        hit = rng.random() < (spec.get("p_hit", 0.77) if relevant else spec.get("p_noise", 0.08))
        parts = []
        if hit:
            parts.append(pick(rng, spec["symptom"]))
        if spec.get("phone"):
            if d in exposed or rng.random() < 0.5:
                long = d in exposed
                workouts.append({
                    "day": d,
                    "activity": spec["phone"]["activity"],
                    "minutes": rng.randint(*spec["phone"]["long" if long else "short"]),
                })
                parts.append(pick(rng, spec["phone"]["said"]))
        elif d in exposed:
            parts.append(pick(rng, spec["exposure"]))
        elif spec.get("other") and rng.random() < 0.3:
            parts.append(pick(rng, spec["other"]))
        n_fill = rng.choice([0, 1] if "short" in style else [0, 1, 1, 2])
        fill = rng.sample(spec["filler"], n_fill)
        if "typos" in style:
            fill = [typo(rng, f, 0.25) for f in fill]
        parts += fill
        if not hit and spec.get("fine") and rng.random() < 0.25:
            parts.insert(0, pick(rng, spec["fine"]))
        if "short" in style and len(parts) > 2:
            parts = parts[:2]
        if not parts:
            parts = [fallback]
        if "voice" in style and rng.random() < 0.7:
            text = voice(rng, parts, lang)
        else:
            text = join(rng, parts, fallback)
        if "typos" in style:
            text = typo(rng, text, 0.04)
        e = {"day": d, "time": time_of(rng), "text": text}
        if "backfill" in style and d < DAYS - 2 and rng.random() < 0.35:
            e["backfill"] = rng.choice([1, 1, 2])
        entries.append(e)
        if hit:
            truth["symptom"].append(d)
    if spec.get("control"):
        truth = {"exposed": [], "symptom": []}
    out = {
        "id": spec["id"],
        "name": spec["name"],
        "lang": lang,
        "about": spec["about"],
        "style": sorted(style),
        "expect": spec.get("expect", []),
        "acceptable": spec.get("acceptable", []),
        "answers": spec.get("answers", {}),
        "kinds": spec.get("kinds", {"cause": "byItself", "alarmNow": "alarmNo"}),
        "truth": truth,
        "entries": entries,
    }
    if spec.get("control"):
        out["control"] = True
    if spec.get("confound"):
        out["confound"] = spec["confound"]
    if workouts:
        out["workouts"] = workouts
    return out


NL_FILL = [
    "druk op werk", "boodschappen gedaan", "met de hond gewandeld", "regenachtige dag",
    "pasta gegeten", "avondje netflix", "oma gebeld", "fietsen naar werk",
    "thuisgewerkt", "vroeg naar bed", "verjaardag van een collega",
]
EN_FILL = [
    "busy at work", "did the food shop", "walked the dog", "rainy day", "pasta for tea",
    "netflix night", "called my sister", "worked from home", "early night", "kids football",
]

MORE = [
    dict(id="h_nl_coffee_heart", name="Noor", lang="nl", seed=101, style=["voice"],
         about="Hartkloppingen op dagen met veel koffie (spraak-naar-tekst).",
         exposure=["vandaag wel 4 koppen koffie op", "koffie na koffie op kantoor",
                   "3 bakken koffie voor de lunch al", "dubbele espresso en nog 2 koffie"],
         other=["1 kopje koffie vanochtend", "alleen thee vandaag"],
         symptom=["hart ging tekeer vanmiddag", "hartkloppingen in de avond", "voelde mn hart bonzen",
                  "hartkloppingen tijdens vergadering"],
         filler=NL_FILL, fine=["prima dag", "voelde me goed"],
         expect=[{"complaint": ["hart", "palpit", "klopping", "heart"], "thing": ["koffie", "coffee", "caf", "espresso"],
                  "lag": 0, "label": "hartkloppingen ~ veel koffie"}],
         answers={"context": "screen", "started": "today", "lasts": "minutes"}),
    dict(id="i_en_skipped_lunch_headache", name="Leo", lang="en", seed=102, style=["short", "typos"], rate=0.55,
         about="Headache on days lunch was skipped (an absence); very short entries.",
         exposure=["no lunch", "skipped lunch, too busy", "missed lunch", "didnt eat till 6"],
         other=["had lunch at my desk", "big lunch"],
         symptom=["headache", "head pounding pm", "sore head", "headache again"],
         filler=EN_FILL, fine=["fine", "ok day"],
         expect=[{"complaint": ["head"], "thing": ["lunch", "meal", "skip", "eat"], "lag": 0,
                  "label": "headache ~ skipped lunch"}],
         answers={"headache_where": "front", "headache_feel": "pressing", "headache_with": "neither",
                  "context": "not_eaten", "started": "today", "lasts": "few_hours"}),
    dict(id="j_nl_longrun_calf", name="Bas", lang="nl", seed=103, style=["typos"], rate=0.62, p_exposed=0.35,
         about="Kuitpijn na lange looprondes; de lengte staat alleen in de telefoon (workouts), niet in de tekst.",
         phone={"activity": "running", "long": [100, 140], "short": [25, 45],
                "said": ["rondje gelopen", "hardgelopen", "even gaan lopen", "loopje gedaan"]},
         symptom=["kuit doet pijn", "kuitpijn rechts", "strakke kuit", "kuit trekt bij traplopen"],
         filler=NL_FILL,
         expect=[{"complaint": ["kuit", "calf"], "thing": ["act_long", "lang", "long"], "lag": 0,
                  "label": "kuitpijn ~ lange looprondes (telefoon)"}],
         answers={"joint_side": "right", "joint_when": "after_activity", "joint_swelling": "not_swollen",
                  "context": "exercising", "started": "today", "lasts": "few_hours"},
         kinds={"cause": "byItself", "soreness": "painOrInjury"}),
    dict(id="k_en_control_short", name="Mia", lang="en", seed=104, style=["short", "typos"], control=True,
         about="Control: very short entries, symptoms and things placed independently. Expect no links.",
         exposure=[], symptom=[], filler=[
             "tired", "headache", "coffee", "gym", "sore throat", "pizza", "wine with dinner", "long walk",
             "back ache", "late night", "stomach ache", "busy", "cycled in", "itchy eyes"],
         answers={"headache_where": "front", "headache_feel": "dull", "headache_with": "neither",
                  "context": "screen", "started": "today", "lasts": "few_hours"}),
    dict(id="m_en_confound_wine_dinner", name="Olivia", lang="en", seed=105, lag=1, rate=0.55, p_exposed=0.4,
         about="Headache the morning after a dinner out with wine: wine and eating out always go together (a confound).",
         exposure=["dinner out at the italian, couple glasses of red", "date night, wine and steak at a restaurant",
                   "work dinner at a restaurant, wine flowing", "birthday meal out, bottle of wine between us"],
         symptom=["woke up with a headache", "headache all morning", "thumping head today", "head sore til lunch"],
         filler=EN_FILL, fine=["felt good", "good energy"],
         expect=[{"complaint": ["head"], "thing": ["wine", "alcohol", "red", "restaurant", "dinner", "eating out", "meal out", "eat_out"],
                  "lag": 1, "label": "headache ~ dinner out with wine (day after)"}],
         confound={"complaint": ["head"], "groups": [["wine", "alcohol", "red"], ["restaurant", "dinner", "eating out", "meal out", "eat_out"]]},
         answers={"headache_where": "temples", "headache_feel": "throbbing", "headache_with": "neither",
                  "context": "woke_up", "started": "today", "lasts": "most_of_day"}),
    dict(id="n_nl_confound_pizza_beer", name="Joris", lang="nl", seed=106, rate=0.6, p_exposed=0.4,
         about="Buikpijn op pizza-avonden, altijd met bier (een confound).",
         exposure=["pizza en bier met de jongens", "pizzaavond met bier", "biertje bij de pizza", "pizza besteld, paar biertjes"],
         symptom=["buikpijn in de avond", "opgeblazen gevoel en buikpijn", "maag van slag", "krampen in mn buik"],
         filler=NL_FILL, fine=["prima dag"],
         expect=[{"complaint": ["buik", "maag", "kramp", "stomach", "belly", "digest", "opgeblazen"],
                  "thing": ["pizza", "bier", "beer", "alcohol"], "lag": 0, "label": "buikpijn ~ pizza met bier"}],
         confound={"complaint": ["buik", "maag", "kramp", "stomach", "belly", "digest", "opgeblazen"],
                   "groups": [["pizza"], ["bier", "beer", "alcohol"]]},
         answers={"belly_where": "upper_belly", "belly_feel": "cramping", "belly_meals": "after_eating",
                  "context": "after_meal", "started": "today", "lasts": "few_hours"}),
    dict(id="o_en_backfill_garden_back", name="Graham", lang="en", seed=107, style=["backfill"], rate=0.55,
         about="Lower back pain on gardening days; many entries back-filled a day or two later.",
         exposure=["spent the afternoon in the garden", "dug over the veg patch", "mowed and weeded all morning",
                   "hedge trimming for hours"],
         symptom=["lower back sore", "back aching tonight", "stiff lower back", "back twinged bending down"],
         filler=EN_FILL, fine=["felt fine"],
         expect=[{"complaint": ["back"], "thing": ["garden", "dig", "mow", "weed", "hedge"], "lag": 0,
                  "label": "back pain ~ gardening"}],
         answers={"back_where": "lower_back", "context": "exercising", "started": "today", "lasts": "most_of_day"},
         kinds={"cause": "byItself"}),
    dict(id="p_nl_phone_sleep_lag", name="Sanne", lang="nl", seed=108, style=["voice", "typos"], lag=1, rate=0.55, p_exposed=0.45,
         about="Moe en duf de dag na tot laat op de telefoon in bed (lag 1, spraak-naar-tekst).",
         exposure=["tot 1 uur op mn telefoon in bed", "nog uren op insta gescrold in bed", "laat nog tiktok gekeken in bed",
                   "telefoon pas om half 2 weggelegd"],
         symptom=["heel moe vandaag", "duf en moe de hele dag", "geen energie, kapot", "moe moe moe"],
         filler=NL_FILL, fine=["fit vandaag", "goed uitgerust"],
         expect=[{"complaint": ["moe", "vermoeid", "fatigue", "duf", "tired", "energie", "uitgeput"],
                  "thing": ["telefoon", "phone", "scherm", "screen", "laat", "late", "bed", "insta", "tiktok", "scrol"],
                  "lag": 1, "label": "moe ~ laat op telefoon (dag erna)"}],
         answers={"fatigue_when": "worse_morning", "context": "woke_up", "started": "today", "lasts": "most_of_day"}),
    dict(id="q_en_pool_rash", name="Ade", lang="en", seed=109, style=["short"], rate=0.6,
         about="Itchy skin on days at the swimming pool; short entries.",
         exposure=["swim at the pool", "40 lengths", "aqua class", "pool with the kids"],
         symptom=["itchy skin", "rash on arms, itchy", "skin super dry and itchy", "itchy all evening"],
         filler=EN_FILL,
         expect=[{"complaint": ["itch", "rash", "skin"], "thing": ["swim", "pool", "length", "aqua"], "lag": 0,
                  "label": "itchy skin ~ swimming pool"}],
         answers={"rash_itch": "itchy", "rash_where": "arms_hands", "context": "exercising", "started": "today",
                  "lasts": "few_hours"}),
    dict(id="r_nl_cycling_cramp", name="Femke", lang="nl", seed=110, rate=0.6, p_exposed=0.35,
         about="Kramp in de benen na lange fietstochten; de lengte staat alleen in de telefoon.",
         phone={"activity": "cycling", "long": [120, 180], "short": [20, 40],
                "said": ["stukje gefietst", "fietstochtje", "op de racefiets gezeten", "gefietst"]},
         symptom=["kramp in mn kuiten", "nachtelijke kramp in mn been", "kramp in bovenbeen", "benen vol kramp"],
         filler=NL_FILL,
         expect=[{"complaint": ["kramp", "cramp", "been", "kuit", "leg"], "thing": ["act_long", "lang", "long"], "lag": 0,
                  "label": "kramp ~ lange fietstochten (telefoon)"}],
         answers={"context": "exercising", "started": "today", "lasts": "minutes"},
         kinds={"cause": "byItself", "soreness": "painOrInjury"}),
    dict(id="s_en_stress_stomach", name="Ravi", lang="en", seed=111, style=["voice"], rate=0.62,
         about="Stomach ache on stressful work days (voice-to-text run-ons).",
         exposure=["massive presentation at work today", "boss on my back all day", "crazy deadline, so stressed",
                   "stressful day, back to back fires at work"],
         symptom=["stomach ache all afternoon", "tummy in knots", "stomach cramps again", "felt sick in my stomach"],
         filler=EN_FILL, fine=["chilled day", "good day"],
         expect=[{"complaint": ["stomach", "tummy", "belly", "digest", "cramp", "nause", "sick"],
                  "thing": ["stress", "work", "deadline", "presentation", "boss", "busy"], "lag": 0,
                  "label": "stomach ~ stressful days"}],
         answers={"belly_where": "upper_belly", "belly_feel": "cramping", "belly_meals": "no_meal_link",
                  "context": "stressed", "started": "today", "lasts": "few_hours"}),
    dict(id="t_nl_control_voice", name="Daphne", lang="nl", seed=112, style=["voice", "typos"], control=True,
         about="Controle: losse klachten en dingen, onafhankelijk geplaatst (spraak-naar-tekst). Geen verbanden verwacht.",
         exposure=[], symptom=[], filler=[
             "hoofdpijn", "moe", "koffie", "sportschool", "keelpijn", "pizza", "wijntje", "lange wandeling",
             "rugpijn", "laat naar bed", "buikpijn", "druk op werk", "gefietst", "jeukende ogen"],
         answers={"context": "screen", "started": "today", "lasts": "few_hours"}),
    dict(id="u_nl_drive_neck", name="Willem", lang="nl", seed=113, style=["typos"], rate=0.45, p_exposed=0.45,
         about="Nekpijn op dagen met lange autoritten; veel gemiste dagen.",
         exposure=["3 uur in de auto naar oma", "hele dag op de weg voor werk", "file, 2,5 uur rijden",
                   "lange rit naar Groningen"],
         symptom=["nekpijn", "stijve nek vanavond", "nek en schouders zeer", "pijn in mn nek"],
         filler=NL_FILL,
         expect=[{"complaint": ["nek", "neck"], "thing": ["auto", "rijden", "car", "driv", "rit", "weg", "file"], "lag": 0,
                  "label": "nekpijn ~ lange autoritten"}],
         answers={"context": "travelling", "started": "today", "lasts": "most_of_day"}),
]


def settled(spec):
    """The first seed from spec["seed"] on that gives a usable persona:
    20-30 entries, at least 7 relevant days, the planted link holding on
    65-85% of them. Deterministic, so the file is the same every run."""
    lag = spec.get("lag", 0)
    for seed in range(spec["seed"], spec["seed"] + 500):
        p = build({**spec, "seed": seed})
        ex = p["truth"]["exposed"]
        sym = set(p["truth"]["symptom"])
        rel = [d + lag for d in ex]
        hit = sum(1 for d in rel if d in sym)
        if 20 <= len(p["entries"]) <= 30 and len(rel) >= 7 and 0.65 <= hit / len(rel) <= 0.85:
            return p
    raise SystemExit(f"no usable seed for {spec['id']}")


def control_from_filler(spec):
    """Controls: each entry is a few independent bits from the list."""
    rng = random.Random(spec["seed"])
    days = entry_days(rng, 0.62)
    entries = []
    for d in days:
        parts = [b for b in spec["filler"] if rng.random() < 0.1] or [rng.choice(spec["filler"])]
        if "voice" in spec.get("style", []) and rng.random() < 0.7:
            text = voice(rng, parts, spec["lang"])
        else:
            text = join(rng, parts)
        if "typos" in spec.get("style", []):
            text = typo(rng, text, 0.05)
        entries.append({"day": d, "time": time_of(rng), "text": text})
    p = build({**spec, "symptom": ["x"], "exposure": ["x"]})
    p["entries"] = entries
    return p


def main():
    personas = [office(), sleep_nl(), runner(), dairy(), dizzy_nl(), control(), alcohol()]
    for p in personas:
        if p["id"] == "f_control":
            p["control"] = True
    personas += [control_from_filler(m) if m.get("control") else settled(m) for m in MORE]
    for p in personas:
        n = len(p["entries"])
        print(f"{p['id']:28} {n:2} entries, workouts {len(p.get('workouts', []))}, exposed {len(p['truth']['exposed'])}, symptom {len(p['truth']['symptom'])}")
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump({"start": START, "days": DAYS, "personas": personas}, f, ensure_ascii=False, indent=1)
        f.write("\n")


if __name__ == "__main__":
    main()
