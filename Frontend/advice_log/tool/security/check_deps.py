"""Checks every locked package against the OSV vulnerability database.

Usage (from Frontend/advice_log):  python3 -I tool/security/check_deps.py
Reads pubspec.lock (Dart/Flutter), ios/Gemfile.lock (if there is one) and
ios/Podfile.lock (CocoaPods). Exit code 1 if anything is
known to be vulnerable. Sends only package names and versions to osv.dev.
"""
import json, re, sys, urllib.request
from pathlib import Path

root = Path(__file__).resolve().parents[2]
pkgs = []  # (ecosystem, name, version, file)

lock = (root / 'pubspec.lock').read_text()
for m in re.finditer(r'\n  (\S+):\n(?:    .*\n)*?    version: "([^"]+)"', lock):
    pkgs.append(('Pub', m.group(1), m.group(2), 'pubspec.lock'))

gems = root / 'ios/Gemfile.lock'
if gems.exists():
    for m in re.finditer(r'^    ([A-Za-z0-9_.-]+) \(([0-9][^)\s]*)\)$', gems.read_text(), re.M):
        pkgs.append(('RubyGems', m.group(1), m.group(2), 'Gemfile.lock'))

# OSV has no CocoaPods data, so pods are listed for a person to review
# rather than queried. Pods from a local folder (Flutter itself, plugins)
# are covered by pubspec.lock and left out.
pods = root / 'ios/Podfile.lock'
remote_pods = []
if pods.exists():
    text = pods.read_text()
    local = set(re.findall(r'^  ([A-Za-z0-9_+.-]+):\n    :path:', text, re.M))
    for m in re.finditer(r'^  - ([A-Za-z0-9_+.-]+(?:/[A-Za-z0-9_+.-]+)?) \(([0-9][^)]*)\)', text, re.M):
        name = m.group(1).split('/')[0]
        if name not in local:
            remote_pods.append(f'{name} {m.group(2)}')
    remote_pods = sorted(set(remote_pods))
pkgs = sorted(set(pkgs))

found = []
for i in range(0, len(pkgs), 500):
    batch = pkgs[i:i + 500]
    body = json.dumps({'queries': [
        {'package': {'ecosystem': e, 'name': n}, 'version': v} for e, n, v, _ in batch]}).encode()
    req = urllib.request.Request('https://api.osv.dev/v1/querybatch', body,
                                 {'Content-Type': 'application/json'})
    res = json.load(urllib.request.urlopen(req, timeout=60))['results']
    for (e, n, v, f), r in zip(batch, res):
        for vuln in r.get('vulns', []):
            found.append((f, n, v, vuln['id']))

print(f'Checked {len(pkgs)} locked packages '
      f'({", ".join(sorted({f for *_, f in pkgs}))}).')
if not pods.exists():
    print('Note: ios/Podfile.lock is not committed yet, so iOS native pods were not listed.')
elif remote_pods:
    print('CocoaPods to review by hand (OSV has no CocoaPods data): ' + ', '.join(remote_pods))
else:
    print('Podfile.lock has no pods from outside the project.')
for f, n, v, vid in found:
    detail = json.load(urllib.request.urlopen(f'https://api.osv.dev/v1/vulns/{vid}', timeout=60))
    print(f'VULNERABLE  {n} {v} ({f}): {vid}  {detail.get("summary", "")[:120]}')
if not found:
    print('No known vulnerabilities.')
sys.exit(1 if found else 0)
