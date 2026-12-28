#!/usr/bin/env python3
"""Check whether human-atlas has changed since the version we pinned.

The 3D body used by the pain map is built from human-atlas
(https://github.com/ashemag/human-atlas), pinned to one commit in
upstream.json next to this file. This script never changes anything in the
app. It compares the pin with the latest upstream commit and writes a short
report saying what changed and whether it looks worth taking.

Usage (from Frontend/advice_log):
  python3 -I tool/body_model/check_upstream.py            # report to stdout
  python3 -I tool/body_model/check_upstream.py --out r.md # also save it
  python3 -I tool/body_model/check_upstream.py --verify /path/to/human-atlas
      # check a local checkout matches the pinned file hashes

Exit codes: 0 up to date (or verify passed), 10 update available,
2 error (network, pinned commit gone, hash mismatch).

Only the standard library is used, so it runs anywhere with python3 and git.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
PIN_FILE = HERE / "upstream.json"

UP_TO_DATE, UPDATE, ERROR = 0, 10, 2

# Paths that matter to us, in the order we care about them.
LICENCE_PATHS = ("LICENSE", "public/ATTRIBUTION.md")
DATA_PREFIXES = ("public/models/",)
PIPELINE_PREFIXES = ("scripts/",)


def git(*args: str, cwd: Path | None = None) -> str:
    out = subprocess.run(
        ["git", *args], cwd=cwd, check=True, capture_output=True, text=True
    )
    return out.stdout


def git_bytes(*args: str, cwd: Path) -> bytes:
    return subprocess.run(
        ["git", *args], cwd=cwd, check=True, capture_output=True
    ).stdout


def load_pin() -> dict:
    return json.loads(PIN_FILE.read_text())


def latest_commit(repo: str) -> str:
    line = git("ls-remote", repo, "HEAD").strip()
    if not line:
        raise RuntimeError(f"no HEAD reported by {repo}")
    return line.split()[0]


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def verify(pin: dict, checkout: Path) -> int:
    bad = []
    for rel, want in pin["files"].items():
        p = checkout / rel
        if not p.exists():
            bad.append(f"missing: {rel}")
            continue
        got = sha256(p.read_bytes())
        if got != want:
            bad.append(f"changed: {rel} ({got[:12]} != pinned {want[:12]})")
    if bad:
        print("human-atlas checkout does NOT match the pin:")
        for b in bad:
            print(f"  - {b}")
        return ERROR
    print(f"human-atlas checkout matches pin {pin['commit'][:12]}.")
    return UP_TO_DATE


def classify(path: str) -> str:
    if path in LICENCE_PATHS:
        return "licence"
    if path.startswith(DATA_PREFIXES):
        return "data"
    if path.startswith(PIPELINE_PREFIXES):
        return "pipeline"
    return "viewer"


def atlas_summary(raw: bytes) -> dict:
    d = json.loads(raw)
    parts = d.get("parts", [])
    skin = next((p for p in parts if p.get("name") == "Skin"), None)
    return {
        "version": d.get("version"),
        "sex": d.get("sex"),
        "scope": d.get("scope"),
        "source": d.get("source"),
        "parts": len(parts),
        "triangles": d.get("triangles"),
        "systems": Counter(p.get("system") for p in parts),
        "names": {p.get("name") for p in parts},
        "skin_vertices": skin.get("vertexCount") if skin else None,
        "skin_triangles": (skin.get("indexCount", 0) // 3) if skin else None,
        "chunks": len(d.get("chunks", [])),
        "keys": sorted(d.keys()),
    }


def show(repo_dir: Path, rev: str, path: str) -> bytes | None:
    try:
        return git_bytes("show", f"{rev}:{path}", cwd=repo_dir)
    except subprocess.CalledProcessError:
        return None


def report(pin: dict, head: str) -> tuple[str, int]:
    pinned = pin["commit"]
    repo = pin["repo"]
    lines = [f"# human-atlas upstream check", ""]
    lines.append(f"- Pinned: `{pinned[:12]}` ({pin.get('commit_date', '?')})")
    lines.append(f"- Latest: `{head[:12]}`")
    if head == pinned:
        lines += ["", "**Up to date.** Nothing to review."]
        return "\n".join(lines) + "\n", UP_TO_DATE

    with tempfile.TemporaryDirectory(prefix="human-atlas-") as tmp:
        d = Path(tmp) / "repo"
        git("clone", "--quiet", "--filter=blob:none", "--no-checkout", repo,
            str(d))
        try:
            git("cat-file", "-e", f"{pinned}^{{commit}}", cwd=d)
        except subprocess.CalledProcessError:
            lines += ["", "**Pinned commit no longer exists upstream** "
                      "(history was rewritten). Keep the copy we have; "
                      "re-pin only after checking the licence and data again."]
            return "\n".join(lines) + "\n", ERROR

        log = git("log", "--format=%h %ad %s", "--date=short",
                  f"{pinned}..HEAD", cwd=d).strip().splitlines()
        changed = [l.split("\t") for l in git(
            "diff", "--name-status", "--no-renames", pinned, "HEAD", cwd=d
        ).strip().splitlines() if l]
        groups: dict[str, list[str]] = {}
        for status, path in ((c[0], c[-1]) for c in changed):
            groups.setdefault(classify(path), []).append(f"{status} {path}")

        lines.append(f"- {len(log)} new commit(s), {len(changed)} file(s) "
                     "changed")
        lines += ["", "## New commits", ""]
        lines += [f"- {l}" for l in log[:40]] or ["- (none)"]
        if len(log) > 40:
            lines.append(f"- … and {len(log) - 40} more")

        lines += ["", "## Files we use", ""]
        ours_changed = []
        for rel, want in pin["files"].items():
            data = show(d, "HEAD", rel)
            if data is None:
                state = "**removed**"
                ours_changed.append(rel)
            elif sha256(data) == want:
                state = "unchanged"
            else:
                state = "**changed**"
                ours_changed.append(rel)
            lines.append(f"- `{rel}`: {state}")

        hints: list[str] = []

        # Licence and attribution: always read these before updating.
        lic = [p for p in LICENCE_PATHS if p in ours_changed]
        if lic:
            hints.append("Licence or attribution changed: read it before "
                         "taking anything, and update the in-app credit.")
            for p in lic:
                lines += ["", f"### {p} (old → new)", "", "```diff"]
                lines += git("diff", "--no-color", "-U1", pinned, "HEAD",
                             "--", p, cwd=d).splitlines()[4:80]
                lines.append("```")

        # Anatomy data.
        old_atlas = show(d, pinned, "public/models/atlas.json")
        new_atlas = show(d, "HEAD", "public/models/atlas.json")
        if old_atlas and new_atlas and old_atlas != new_atlas:
            a, b = atlas_summary(old_atlas), atlas_summary(new_atlas)
            lines += ["", "## Anatomy data (atlas.json)", "",
                      "| | pinned | latest |", "|---|---|---|"]
            for k in ("version", "source", "sex", "scope", "parts",
                      "triangles", "chunks", "skin_vertices",
                      "skin_triangles"):
                mark = "" if a[k] == b[k] else " ←"
                lines.append(f"| {k} | {a[k]} | {b[k]}{mark} |")
            added = sorted(b["names"] - a["names"])
            removed = sorted(a["names"] - b["names"])
            if added:
                lines.append(f"\nNew parts ({len(added)}): "
                             + ", ".join(added[:25])
                             + (" …" if len(added) > 25 else ""))
            if removed:
                lines.append(f"\nRemoved parts ({len(removed)}): "
                             + ", ".join(removed[:25])
                             + (" …" if len(removed) > 25 else ""))
            sys_diff = {s: (a["systems"].get(s, 0), b["systems"].get(s, 0))
                        for s in set(a["systems"]) | set(b["systems"])
                        if a["systems"].get(s, 0) != b["systems"].get(s, 0)}
            if sys_diff:
                lines.append("\nSystems changed: " + ", ".join(
                    f"{s} {x}→{y}" for s, (x, y) in sorted(
                        sys_diff.items(), key=lambda i: str(i[0]))))
            new_keys = set(b["keys"]) - set(a["keys"])
            if new_keys:
                lines.append("\nNew top-level fields: "
                             + ", ".join(sorted(new_keys)))
            if a["sex"] != b["sex"] or "female" in json.dumps(
                    sorted(new_keys)).lower():
                hints.append("The body's sex or reference set changed: "
                             "check whether a female body is now offered.")
            if (a["skin_vertices"], a["skin_triangles"]) != (
                    b["skin_vertices"], b["skin_triangles"]):
                hints.append("The Skin mesh changed: rebuild the app's body "
                             "asset from the new commit and compare the "
                             "map screenshots and asset size before "
                             "switching.")
            if a["version"] != b["version"] or a["source"] != b["source"]:
                hints.append("Different anatomy source or version: check "
                             "its licence and credit wording.")
            if added and not removed:
                hints.append("More named structures: could make spot "
                             "descriptions in the doctor's report more "
                             "precise.")

        data_files = groups.get("data", [])
        gone = [f for f in data_files if f.startswith("D ")]
        if any(f[2:] in pin["files"] for f in gone):
            hints.append("A model file we build from was removed upstream: "
                         "keep our pin until we know why.")
        if any("female" in f.lower() for f in gone):
            hints.append("Female body files were removed upstream (they "
                         "remain available at the pinned commit's history).")
        new_models = [f for f in data_files if f.startswith("A ")]
        if new_models:
            lines += ["", "## New model files", ""]
            lines += [f"- `{f[2:]}`" for f in new_models[:30]]
            if any("female" in f.lower() or "hubmap" in f.lower()
                   for f in new_models):
                hints.append("A female or HuBMAP body seems to have been "
                             "added: worth checking for a male/female "
                             "choice in the map.")

        for g, title in (("pipeline", "Conversion scripts"),
                         ("data", "Model files"),
                         ("viewer", "Web viewer (not used by us)")):
            items = groups.get(g, [])
            if items:
                lines += ["", f"## {title} ({len(items)})", ""]
                lines += [f"- {i}" for i in items[:30]]
                if len(items) > 30:
                    lines.append(f"- … and {len(items) - 30} more")
        if groups.get("pipeline") and "Skin" not in " ".join(hints):
            hints.append("The conversion scripts changed: may affect mesh "
                         "quality or the binary layout; read before "
                         "re-pinning.")

    if not hints:
        hints.append("Only the web viewer changed. Probably nothing for us; "
                     "no need to update the pin.")
    verdict = ["", "## Worth taking?", ""] + [f"- {h}" for h in hints]
    at = lines.index("## New commits") - 1
    lines[at:at] = verdict
    lines += ["", "To take an update: rebuild the body asset from the new "
              "commit, compare screenshots and size, then change `commit`, "
              "`commit_date`, `pinned_on`, `files` hashes and `baseline` in "
              "tool/body_model/upstream.json in the same commit."]
    return "\n".join(lines) + "\n", UPDATE


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--out", type=Path, help="also write the report here")
    ap.add_argument("--verify", type=Path, metavar="CHECKOUT",
                    help="check a local human-atlas checkout against the pin")
    args = ap.parse_args()
    pin = load_pin()
    if args.verify:
        return verify(pin, args.verify)
    try:
        head = latest_commit(pin["repo"])
        text, code = report(pin, head)
    except (subprocess.CalledProcessError, RuntimeError, OSError) as e:
        err = getattr(e, "stderr", "") or str(e)
        print(f"human-atlas check failed: {err.strip()}", file=sys.stderr)
        return ERROR
    sys.stdout.write(text)
    if args.out:
        args.out.write_text(text)
    return code


if __name__ == "__main__":
    sys.exit(main())
