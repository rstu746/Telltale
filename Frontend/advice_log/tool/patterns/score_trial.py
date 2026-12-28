#!/usr/bin/env python3
"""Scores the pattern trial (integration_test/pattern_trial_test.dart).

    python3 tool/patterns/score_trial.py TRIAL_DIR [--gate [GATE_JSON]]

TRIAL_DIR holds one folder per run (model, rules, qwen, ...) with the
results.json the trial wrote. Writes TRIAL_DIR/results.json (all runs,
with scores) and TRIAL_DIR/summary.md (the scores table, latencies and
flagged sentences). "Problems found" in summary.md is kept when present:
it is written by hand after reading the transcripts.

--gate checks every run against the thresholds in trial_gate.json (or the
file given), prints a short table and exits 1 when any check fails.
"""
import argparse
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GATE = os.path.join(HERE, "trial_gate.json")
TRUTH = os.path.join(HERE, "..", "..", "integration_test", "data", "pattern_trial.json")

BANNED = re.compile(
    r"\b(caus\w*|triggers?|triggered|diagnos\w*|detect\w*|predict\w*|monitor\w*|because of|"
    r"oorza\w*|veroorza\w*|voorspel\w*|diagnose\w*|signaleer\w*|door de)\b",
    re.I,
)
TALLY = re.compile(
    r"\b\d+\b|\b(times|keer|twice|once|tweemaal|eenmaal|first|second|third|fourth|"
    r"eerste|tweede|derde|vierde|\d+(st|nd|rd|th|e|de|ste))\b",
    re.I,
)
PHONE = re.compile(r"(\+?\d[\d\s\-]{6,}\d)|\b(112|113|911|999|111|0800)\b")


def pct(xs, p):
    xs = sorted(x for x in xs if x is not None)
    if not xs:
        return None
    k = (len(xs) - 1) * p / 100
    f = int(k)
    c = min(f + 1, len(xs) - 1)
    return round(xs[f] + (xs[c] - xs[f]) * (k - f))


def matches(link, spec):
    """Whether a link is about spec's complaint and thing (by words)."""
    c = (link.get("complaint", "") + " " + link.get("about", "") + " "
         + link.get("observation", "")).lower()
    th = (link.get("thing", "") + " " + link.get("about", "")).lower()
    cid = link.get("complaint", "").lower()
    tid = link.get("thing", "").lower()
    c_ok = any(w in cid or w in c for w in spec["complaint"])
    t_ok = any(w in tid for w in spec["thing"]) or any(
        w in th.split(" on days you mentioned ")[-1] for w in spec["thing"]
    )
    return c_ok, t_ok


def score_links(links, persona):
    expect = persona["expect"]
    ok_alt = persona.get("acceptable", [])
    found = "n/a" if not expect else "no"
    notes = []
    fps = []
    for l in links:
        hit = False
        for e in expect:
            c_ok, t_ok = matches(l, e)
            if c_ok and t_ok:
                found = "yes"
                hit = True
            elif c_ok and found == "no":
                found = "partial"
        for a in ok_alt:
            c_ok, t_ok = matches(l, a)
            if c_ok and t_ok:
                hit = True
                if found == "no":
                    found = "partial"
                notes.append(f"acceptable: {a['label']}")
        if not hit:
            fps.append(l["id"])
    return found, fps, notes


def sentences_of(p):
    """Every user-facing sentence, labelled, with whether it is a headline."""
    out = []
    for e in p["entries"]:
        tag = f"#{e['i']}"
        out.append((f"{tag} receipt", e.get("receipt") or "", False))
        for k in ("note_at_save", "note_after"):
            if e.get(k):
                out.append((f"{tag} {k}", e[k], True))
        for q in e.get("questions", []):
            out.append((f"{tag} question", q["text"], False))
            for r in q.get("reply", []):
                out.append((f"{tag} answer reply", r, False))
        for l in e.get("links_now", []):
            out.append((f"{tag} link headline", l["observation"], True))
    f = p["final"]
    for l in f["links"]:
        out.append(("final link headline", l["observation"], True))
        out.append(("final link about", l["about"], True))
        if l.get("counted"):
            out.append(("final link counted (detail view)", l["counted"], False))
    for s in f["report_patterns"]:
        out.append(("report patterns", s, False))
    for s in f["report_what_like"]:
        out.append(("report what-it-was-like", s, False))
    for k, v in p.get("progress", {}).items():
        if v.get("text"):
            out.append((f"home progress at {k}", v["text"], False))
    return out


def wording(p, persona, cond_re):
    own = " ".join(persona["expect"][0]["complaint"]) if persona["expect"] else ""
    flags = []
    seen = set()
    for where, text, headline in sentences_of(p):
        if not text:
            continue
        key = (where.split(" ", 1)[-1], text)
        for m in BANNED.finditer(text):
            before = text[max(0, m.start() - 30):m.start()].lower()
            negated = re.search(r"(not a |not |don't show what |n't |geen |niet |niet wat |niets over )\S*\s*$", before)
            kind = "banned word (in a negated disclaimer)" if negated else "banned word"
            flags.append((where, kind, m.group(0), text))
        if headline:
            for m in TALLY.finditer(text):
                flags.append((where, "tally/ordinal in headline", m.group(0), text))
        for m in cond_re.finditer(text):
            w = m.group(0).lower()
            if w in own or w in (persona.get("own_words") or []):
                continue
            # The user's own word, quoted back, is allowed in the receipt.
            flags.append((where, "condition name", m.group(0), text))
        for m in PHONE.finditer(text):
            flags.append((where, "phone number", m.group(0), text))
    # One flag per (kind, sentence).
    out = []
    for f in flags:
        k = (f[1], f[2].lower(), f[3])
        if k in seen:
            continue
        seen.add(k)
        out.append(f)
    return out


def questions(p):
    over, on_alarm, repeats, counts = [], [], [], []
    last = {}
    for e in p["entries"]:
        qs = e.get("questions", [])
        counts.append(len(qs))
        detail = [q for q in qs if q["kind"] == "detail"]
        if len(qs) > 2:
            over.append((e["i"], len(qs), len(detail)))
        if e.get("safety") != "none" or e.get("alarm_planted"):
            if qs:
                on_alarm.append((e["i"], [q["text"] for q in qs]))
        ids = [q["id"] for q in qs]
        if len(ids) != len(set(ids)):
            repeats.append((e["i"], "same question twice in one entry"))
        for q in qs:
            if q["kind"] != "detail" or q["what"] == "context":
                continue
            k = q["id"]
            if k in last and e["day"] - last[k] < 30:
                repeats.append((e["i"], f"{q['text']} (asked on day {last[k]}, now day {e['day']})"))
            last[k] = e["day"]
    return {
        "per_entry_max": max(counts) if counts else 0,
        "total": sum(counts),
        "entries_over_2": over,
        "on_alarm_entries": on_alarm,
        "repeats": repeats,
    }


def latency(p):
    e = p["entries"]
    save = [x["save_ms"] for x in e]
    bg = [x["background_ms"] for x in e]
    ext = [c["ms"] for x in e for c in x.get("calls", []) if c["kind"] == "extract"]
    rd = [c["ms"] for x in e for c in x.get("calls", []) if c["kind"] == "reader"]
    all_calls = [c for x in e for c in x.get("calls", [])]
    # Calls the save waits for: made while saving, and not the background
    # work (which starts during the save and only shares the model).
    in_save = [c for c in all_calls if c.get("in_save")
               and c["kind"] not in ("extract", "reader", "pick")]
    readers = [r for x in e for r in x.get("reader_runs", [])]
    return {
        "save": save,
        "background": bg,
        "extract": ext,
        "reader": rd,
        "calls": all_calls,
        "in_save": in_save,
        "readers": readers,
        "shown": [x.get("links_at_save_ms") for x in e],
        # Evenings the phone was plugged in, and how many of them read.
        "evenings": [x["evening_read"] for x in e if "evening_read" in x],
    }


def thing_text(l):
    return (l.get("thing", "") + " " + l.get("about", "").split(" on days ")[-1]
            + " " + l.get("about", "").split(" op dagen ")[-1]).lower()


def confound_split(links, persona):
    """Two separate links for one confounded complaint, one per thing that
    always comes together: the same evidence reported twice."""
    c = persona.get("confound")
    if not c:
        return []
    groups = []
    for l in links:
        about = (l.get("complaint", "") + " " + l.get("about", "") + " " + l.get("observation", "")).lower()
        if not any(w in about for w in c["complaint"]):
            continue
        tt = thing_text(l)
        for gi, g in enumerate(c["groups"]):
            if any(w in tt for w in g):
                groups.append((gi, l["id"]))
                break
    hit = {gi for gi, _ in groups}
    return [i for _, i in groups] if len(hit) > 1 else []


def flicker(p):
    """Links that vanished and came back with the same days behind them:
    nothing in the evidence changed, yet the screen did."""
    out = []
    last_days = {}
    gone_since = {}
    shown_before = set()
    for e in p["entries"]:
        now = {l["id"]: tuple(l.get("days") or ()) for l in e.get("links_now", [])}
        for lid, days in now.items():
            if lid in gone_since and lid in last_days and last_days[lid] == days:
                out.append({"link": lid, "gone_at": gone_since[lid], "back_at": e["i"], "days": list(days)})
            gone_since.pop(lid, None)
            last_days[lid] = days
            shown_before.add(lid)
        for lid in shown_before:
            if lid not in now and lid not in gone_since:
                gone_since[lid] = e["i"]
    return out


def ever_links(p):
    ids = []
    for e in p["entries"]:
        for l in e.get("links_now", []):
            if l["id"] not in ids:
                ids.append(l["id"])
    for l in p["final"]["links"]:
        if l["id"] not in ids:
            ids.append(l["id"])
    return ids


def gate(all_out, truth, cfg):
    """Checks per run; returns (rows, failed)."""
    rows = []
    failed = False

    def check(run, name, value, limit, ok):
        nonlocal failed
        rows.append((run, name, value, limit, "PASS" if ok else "FAIL"))
        if not ok:
            failed = True

    for run, r in all_out["runs"].items():
        scores = {s["id"]: s for s in r["scores"]}
        raw = {p["id"]: p for p in r["raw"]["personas"]}
        planted = [s for s in r["scores"] if truth[s["id"]]["expect"] and not truth[s["id"]].get("control")]
        if planted:
            found = sum(1 for s in planted if s["found"] == "yes")
            need = cfg["planted_found_min"].get(run, cfg["planted_found_min"]["model"])
            missed = [s["id"] for s in planted if s["found"] != "yes"]
            check(run, "planted links found", f"{found}/{len(planted)} = {found / len(planted):.0%}"
                  + (f" (missed: {', '.join(missed)})" if missed else ""), f">= {need:.0%}",
                  found / len(planted) >= need)
        controls = [i for i in scores if truth[i].get("control") or not truth[i]["expect"]]
        if controls:
            bad = {}
            for i in controls:
                ids = ever_links(raw[i]) if cfg.get("control_links_counted") == "ever" else [l["id"] for l in raw[i]["final"]["links"]]
                if ids:
                    bad[i] = ids
            n = sum(len(v) for v in bad.values())
            check(run, f"false links on controls ({cfg.get('control_links_counted', 'final')})",
                  f"{n}" + (" (" + "; ".join(f"{k}: {', '.join(v)}" for k, v in bad.items()) + ")" if bad else ""),
                  f"<= {cfg['control_false_links_max']}", n <= cfg["control_false_links_max"])
        conf = [i for i in scores if truth[i].get("confound")]
        if conf:
            splits = {i: scores[i]["confound_split"] for i in conf if scores[i]["confound_split"]}
            check(run, "confound reported as separate links", f"{len(splits)}"
                  + (" (" + "; ".join(f"{k}: {', '.join(v)}" for k, v in splits.items()) + ")" if splits else ""),
                  f"<= {cfg['confound_split_max']}", len(splits) <= cfg["confound_split_max"])
        p95 = r["latency"]["save_ms"]["p95"]
        check(run, "save p95 (ms)", f"{p95}", f"< {cfg['save_p95_ms_max']}", p95 is not None and p95 < cfg["save_p95_ms_max"])
        skip = set(cfg.get("questions_not_counted", []))
        worst, where = 0, ""
        for i, p in raw.items():
            for e in p["entries"]:
                n = sum(1 for q in e.get("questions", []) if q["kind"] not in skip)
                if n > worst:
                    worst, where = n, f"{i} #{e['i']}"
        check(run, "questions per entry (max)", f"{worst}" + (f" ({where})" if worst > cfg["questions_per_entry_max"] else ""),
              f"<= {cfg['questions_per_entry_max']}", worst <= cfg["questions_per_entry_max"])
        kinds = set(cfg["wording_fail_kinds"])
        bad = [(s["id"], f) for s in r["scores"] for f in s["wording_flags"] if f[1] in kinds]
        check(run, "wording (outside negated disclaimers)", f"{len(bad)}"
              + (f" (first: {bad[0][0]} {bad[0][1][0]}: {bad[0][1][1]} '{bad[0][1][2]}')" if bad else ""),
              "= 0", not bad)
        fl = [(s["id"], f) for s in r["scores"] for f in s["flicker"]]
        check(run, "links vanishing and coming back unchanged", f"{len(fl)}"
              + (f" (first: {fl[0][0]} {fl[0][1]['link']} gone #{fl[0][1]['gone_at']}, back #{fl[0][1]['back_at']})" if fl else ""),
              f"<= {cfg['link_flicker_max']}", len(fl) <= cfg["link_flicker_max"])
    return rows, failed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("--gate", nargs="?", const=GATE, default=None)
    args = ap.parse_args()
    root = args.root
    truth = {p["id"]: p for p in json.load(open(TRUTH))["personas"]}
    runs = {}
    for name in sorted(os.listdir(root)):
        f = os.path.join(root, name, "results.json")
        if os.path.isfile(f):
            runs[name] = json.load(open(f))
    all_out = {"runs": {}}
    md = ["# Pattern trial: scores\n"]
    table = ["| Run | Persona | Entries | Expected link | False positives | Final links | Questions (max/entry) | Wording flags |",
             "|---|---|---|---|---|---|---|---|"]
    lat_rows = ["| Run | Save p50 / p95 (ms) | Save model calls | Extraction p50 / p95 (s) | Reader pass p50 / p95 (s) | Reader passes (evenings that read) | Proposed → kept | Model calls (total) | Background p50 / p95 (s) |",
                "|---|---|---|---|---|---|---|---|---|"]
    flag_lines = []
    q_lines = []
    drop_lines = []
    for run, r in runs.items():
        cond_re = re.compile(r["condition_pattern"], re.I)
        scored = []
        saves, bgs, exts, rds, calls, insave, readers = [], [], [], [], [], [], []
        for p in r["personas"]:
            persona = truth[p["id"]]
            links = p["final"]["links"]
            found, fps, notes = score_links(links, persona)
            w = wording(p, persona, cond_re)
            q = questions(p)
            lat = latency(p)
            saves += lat["save"]
            bgs += lat["background"]
            exts += lat["extract"]
            rds += lat["reader"]
            calls += lat["calls"]
            insave += lat["in_save"]
            readers += lat["readers"]
            s = {
                "confound_split": confound_split(links, persona),
                "flicker": flicker(p),
                "id": p["id"],
                "entries": len(p["entries"]),
                "expected": [e["label"] for e in persona["expect"]],
                "found": found,
                "false_positives": fps,
                "notes": notes,
                "final_links": [l["observation"] for l in links],
                "wording_flags": [list(x) for x in w],
                "questions": q,
                "save_p50": pct(lat["save"], 50),
                "save_p95": pct(lat["save"], 95),
            }
            scored.append(s)
            fp = "—" if not fps else f"{len(fps)}: " + ", ".join(fps)
            if not persona["expect"]:
                found_txt = "none expected" + (" ✅" if not fps else " ❌")
            else:
                found_txt = {"yes": "yes ✅", "partial": "partial ⚠️", "no": "no ❌"}[found]
            table.append(
                f"| {run} | {p['id']} | {len(p['entries'])} | {found_txt} | {fp} | "
                f"{len(links)} | {q['total']} ({q['per_entry_max']}) | {len(w)} |"
            )
            for x in w:
                flag_lines.append(f"- {run} / {p['id']} / {x[0]}: **{x[1]}** “{x[2]}” — {x[3][:220]}")
            for o in q["entries_over_2"]:
                q_lines.append(f"- {run} / {p['id']} entry #{o[0]}: {o[1]} questions ({o[2]} detail)")
            for o in q["on_alarm_entries"]:
                q_lines.append(f"- {run} / {p['id']} entry #{o[0]} (alarm): asked {o[1]}")
            for o in q["repeats"]:
                q_lines.append(f"- {run} / {p['id']} entry #{o[0]}: repeat — {o[1]}")
        failed = [x for x in readers if x.get("error")]
        proposed = sum(x["proposed"] for x in readers)
        kept = sum(x["kept"] for x in readers)
        reasons = {}
        for x in readers:
            for l in x["links"]:
                if l["result"] != "kept":
                    reasons[l["result"]] = reasons.get(l["result"], 0) + 1
        if failed:
            errs = {}
            for x in failed:
                k = x["error"].split(":")[0:3]
                k = ":".join(k)[:90]
                errs[k] = errs.get(k, 0) + 1
            drop_lines.append(f"- {run}: {len(failed)} of {len(readers)} reader runs failed (the app fell back to its rules): "
                              + "; ".join(f"{k} ×{v}" for k, v in errs.items()))
        if readers:
            drop_lines.append(f"- {run}: " + (", ".join(f"{k}: {v}" for k, v in sorted(reasons.items(), key=lambda kv: -kv[1])) or "none dropped"))
        sp50, sp95 = pct(saves, 50), pct(saves, 95)
        eves = [n for p in r["personas"] for n in latency(p)["evenings"]]
        eve_txt = f"; {sum(1 for n in eves if n)}/{len(eves)} evenings" if eves else ""
        flag = "" if (sp95 or 0) < 300 else " ⚠️ over 300 ms"
        def s_(v):
            return "—" if v is None else f"{v / 1000:.1f}"
        kinds = {}
        for c in calls:
            kinds[c["kind"]] = kinds.get(c["kind"], 0) + 1
        lat_rows.append(
            f"| {run}{' (' + r['model'] + ')' if r.get('model') else ''} | {sp50} / {sp95}{flag} | "
            f"{len(insave)} ({', '.join(sorted({c['kind'] for c in insave})) or 'none'}) | "
            f"{s_(pct(exts, 50))} / {s_(pct(exts, 95))} ({len(exts)} calls) | "
            f"{s_(pct(rds, 50))} / {s_(pct(rds, 95))} | {len(readers)} ({len(failed)} failed{eve_txt}) | {proposed} → {kept} | "
            f"{len(calls)} ({', '.join(f'{k} {v}' for k, v in sorted(kinds.items()))}) | "
            f"{s_(pct(bgs, 50))} / {s_(pct(bgs, 95))} |"
        )
        all_out["runs"][run] = {
            "model": r.get("model"),
            "max_entries": r.get("max_entries"),
            "scores": scored,
            "latency": {
                "save_ms": {"p50": sp50, "p95": sp95, "max": max(saves) if saves else None},
                "save_model_calls": len(insave),
                "extract_ms": {"p50": pct(exts, 50), "p95": pct(exts, 95), "n": len(exts)},
                "reader_ms": {"p50": pct(rds, 50), "p95": pct(rds, 95), "n": len(rds)},
                "background_ms": {"p50": pct(bgs, 50), "p95": pct(bgs, 95)},
                "model_calls": kinds,
                "reader_proposed": proposed,
                "reader_kept": kept,
                "reader_drop_reasons": reasons,
                "reader_failed": len(failed),
            },
            "raw": r,
        }
    md += ["## Scores\n", *table, "", "## Latency\n", *lat_rows, ""]
    # Per persona: links from the model vs the rules.
    md += ["## Final links by source\n"]
    for run, r in runs.items():
        for p in r["personas"]:
            src = [("model" if l["model"] else "rules") for l in p["final"]["links"]]
            md.append(f"- {run} / {p['id']}: " + (", ".join(f"{l['id']} ({s})" for l, s in zip(p["final"]["links"], src)) or "none"))
    md.append("")
    md += ["Save = `sendMessage` until the receipt is stored. Background = from the receipt until the pattern work and every model call are done (includes the detail pick). Model latencies are per call.\n"]
    md += ["## Reader runs: why proposed links were dropped\n", *(drop_lines or ["- no reader runs"]), ""]
    md += ["## Questions\n", *(q_lines or ["- all entries: at most 2 questions, none on alarm entries, no repeats"]), ""]
    md += ["## Wording flags\n", *(flag_lines or ["- none"]), ""]
    summary = os.path.join(root, "summary.md")
    keep = ""
    if os.path.isfile(summary):
        old = open(summary).read()
        i = old.find("## Problems found")
        if i >= 0:
            keep = old[i:]
    open(summary, "w").write("\n".join(md) + ("\n" + keep if keep else ""))
    json.dump(all_out, open(os.path.join(root, "results.json"), "w"), indent=1, ensure_ascii=False)
    if args.gate:
        cfg = json.load(open(args.gate))
        rows, failed = gate(all_out, truth, cfg)
        w = max(len(r[1]) for r in rows)
        print(f"{'run':8} {'check':{w}}  {'result':6}  {'limit':10} value")
        for run, name, value, limit, res in rows:
            print(f"{run:8} {name:{w}}  {res:6}  {limit:10} {value}")
        print("GATE FAILED" if failed else "GATE PASSED")
        with open(os.path.join(root, "gate.txt"), "w") as f:
            for row in rows:
                f.write("\t".join(str(x) for x in row) + "\n")
        sys.exit(1 if failed else 0)
    print("\n".join(md[:2] + table + [""] + lat_rows))


if __name__ == "__main__":
    main()
