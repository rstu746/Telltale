# 3D body: upstream source and update checks

The body used by the pain map comes from
[human-atlas](https://github.com/ashemag/human-atlas) (code: MIT), whose anatomy
data is BodyParts3D 4.0 (CC BY 4.0, adult male reference). The app's credit for
it is shown in Settings → About.

## The pin

`upstream.json` pins one upstream commit and the SHA-256 of every upstream file
we build from. Nothing in the app is taken from any other upstream version.
Builds of the body asset should check their input first:

```bash
python3 -I tool/body_model/check_upstream.py --verify /path/to/human-atlas
```

## Checking for updates

```bash
python3 -I tool/body_model/check_upstream.py --out /tmp/human-atlas-report.md
```

Exit code 0 means up to date, 10 means upstream has new commits, and 2 means the
check failed (network, rewritten history, missing pinned commit). The report
lists new commits and which of our files changed. It compares the anatomy data
(sex, parts, Skin mesh size, named structures), shows any licence or
attribution diff, and ends with a "Worth taking?" list. It changes nothing.

The weekly Monday security check runs this script and includes the result in
its report. That check runs as a Claude scheduled task, so it uses no GitHub
Actions minutes.

## Taking an update

1. Read any licence or attribution change first; update the in-app credit if
   the wording changed.
2. Rebuild the body asset from the new commit, then compare the map
   screenshots, asset size and frame time with the current one.
3. In one commit, update `commit`, `commit_date`, `pinned_on`, the `files`
   hashes and `baseline` in `upstream.json`, together with the rebuilt asset.
