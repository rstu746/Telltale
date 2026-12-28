#!/usr/bin/env python3
"""Index and contact sheets for the pattern trial's screens.

Usage: shots_index.py SHOTS_RUN_DIR

SHOTS_RUN_DIR holds one folder per persona, each with the PNGs and the
shots.json the trial wrote (integration_test/pattern_trial_test.dart).
Writes SHOTS_RUN_DIR/index.md (every screen, grouped by persona and
checkpoint, with what was written last), one contact sheet per persona
(SHOTS_RUN_DIR/<persona>/contact-sheet.png: a row per checkpoint) and
updates the index of runs one folder up (shots/index.md).
"""
import json
import os
import sys

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:  # the index still works without Pillow
    Image = None

THUMB_W = 234  # 30% of a 780 px wide screen
FONTS = ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
         "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"]


def font(size):
    for f in FONTS:
        if os.path.isfile(f):
            return ImageFont.truetype(f, size)
    return ImageFont.load_default()


def contact_sheet(folder, persona, shots):
    rows = {}
    for s in shots:
        key = s["checkpoint"] + (" (dark)" if s["dark"] else "")
        rows.setdefault(key, []).append(s)
    order = sorted(rows, key=lambda k: (k.split("-")[0], "dark" in k))
    thumbs = {}
    for s in shots:
        im = Image.open(os.path.join(folder, s["file"])).convert("RGB")
        h = round(im.height * THUMB_W / im.width)
        thumbs[s["file"]] = im.resize((THUMB_W, h), Image.LANCZOS)
    th = max(t.height for t in thumbs.values())
    cols = max(len(v) for v in rows.values())
    pad, label_h, head_h, row_head = 12, 22, 44, 30
    width = pad + cols * (THUMB_W + pad)
    height = head_h + len(order) * (row_head + label_h + th + pad) + pad
    sheet = Image.new("RGB", (width, height), (246, 246, 244))
    d = ImageDraw.Draw(sheet)
    d.text((pad, 10), persona, fill=(20, 20, 20), font=font(22))
    y = head_h
    small, mid = font(13), font(15)
    for key in order:
        first = rows[key][0]
        text = first.get("text", "")
        if len(text) > 120:
            text = text[:117] + "..."
        d.text((pad, y + 6), f"{key}  ·  entry {first.get('entry')}/{first.get('entries')} on {first.get('date')}: “{text}”",
               fill=(40, 40, 40), font=mid)
        y += row_head
        for i, s in enumerate(rows[key]):
            x = pad + i * (THUMB_W + pad)
            d.text((x, y + 3), s["screen"], fill=(70, 70, 70), font=small)
            sheet.paste(thumbs[s["file"]], (x, y + label_h))
            d.rectangle([x - 1, y + label_h - 1, x + THUMB_W, y + label_h + thumbs[s["file"]].height],
                        outline=(200, 200, 200))
        y += label_h + th + pad
    out = os.path.join(folder, "contact-sheet.png")
    sheet.save(out, optimize=True)
    return out


def main():
    root = os.path.abspath(sys.argv[1])
    run = os.path.basename(root)
    md = [f"# Pattern trial screens: {run}\n",
          "Phone 390×844 at 2×, light mode, the persona's language; one dark set "
          "at the end for one English and one Dutch persona. Checkpoints: after "
          "entry 1, entry 5, half-way (replays, the checkpoint entry written "
          "yesterday) and the end. `write-receipt` is the entry screen right after "
          "saving (receipt and question chips); `entry` the same entry after the "
          "questions were answered.\n"]
    total = 0
    for persona in sorted(os.listdir(root)):
        folder = os.path.join(root, persona)
        man = os.path.join(folder, "shots.json")
        if not os.path.isfile(man):
            continue
        shots = json.load(open(man))
        shots = [s for s in shots if os.path.isfile(os.path.join(folder, s["file"]))]
        if not shots:
            continue
        total += len(shots)
        md.append(f"## {persona}\n")
        if Image is not None:
            contact_sheet(folder, persona, shots)
            md.append(f"Contact sheet: [{persona}/contact-sheet.png]({persona}/contact-sheet.png)\n")
        by_cp = {}
        for s in shots:
            by_cp.setdefault(s["checkpoint"], []).append(s)
        for cp in sorted(by_cp, key=lambda k: k.split("-")[0]):
            first = by_cp[cp][0]
            md.append(f"- **{cp}** (entry {first.get('entry')}/{first.get('entries')}, {first.get('date')}: "
                      f"“{first.get('text', '')}”)")
            for s in by_cp[cp]:
                md.append(f"  - [{s['screen']}{' (dark)' if s['dark'] else ''}]({persona}/{s['file']})")
        md.append("")
    md.insert(1, f"{total} screens.\n")
    open(os.path.join(root, "index.md"), "w").write("\n".join(md) + "\n")

    top = os.path.dirname(root)
    runs = sorted(r for r in os.listdir(top) if os.path.isfile(os.path.join(top, r, "index.md")))
    lines = ["# Pattern trial screens\n"]
    for r in runs:
        folder = os.path.join(top, r)
        people = sorted(p for p in os.listdir(folder) if os.path.isfile(os.path.join(folder, p, "shots.json")))
        lines.append(f"- [{r}]({r}/index.md): " + ", ".join(
            f"[{p}]({r}/{p}/contact-sheet.png)" for p in people))
    open(os.path.join(top, "index.md"), "w").write("\n".join(lines) + "\n")
    print(f"{total} screens indexed in {root}/index.md")


if __name__ == "__main__":
    main()
