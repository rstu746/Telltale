#!/usr/bin/env bash
# Runs the pattern trial and its regression gate.
#
#   tool/patterns/run_trial.sh --quick [OUT]        routine: 6 personas, 15
#       entries each, rules only, with screens; then the gate.
#   tool/patterns/run_trial.sh --full model [OUT]   on demand: all 20
#       personas with the on-device model (about 1.5 h on CPU).
#   tool/patterns/run_trial.sh --full rules [OUT]
#
# OUT defaults to $TRIAL_DIR or build/trial. Results go to OUT/<run>/
# (OUT/quick/rules/ for --quick), screens to OUT/shots/<quick|model|rules>/
# with an index and a contact sheet per persona. The gate's thresholds are
# in tool/patterns/trial_gate.json; it exits non-zero on failure and does
# not look at the screens. Extra flutter flags: TRIAL_FLAGS="...".
set -euo pipefail
cd "$(dirname "$0")/../.."
here=tool/patterns
gate=$here/trial_gate.json
mode=${1:---quick}
case "$mode" in
  --quick)
    out=${2:-${TRIAL_DIR:-build/trial}}
    run=$(python3 -c "import json;print(json.load(open('$gate'))['quick']['run'])")
    personas=$(python3 -c "import json;print(','.join(json.load(open('$gate'))['quick']['personas']))")
    max=$(python3 -c "import json;print(json.load(open('$gate'))['quick']['max_entries'])")
    root=$out/quick
    shots=$out/shots/quick
    ;;
  --full)
    run=${2:?--full model|rules}
    out=${3:-${TRIAL_DIR:-build/trial}}
    personas=""
    max=0
    root=$out
    shots=$out/shots/$run
    ;;
  *) echo "usage: $0 --quick [OUT] | --full model|rules [OUT]" >&2; exit 2 ;;
esac
mkdir -p "$root/$run" "$shots"
log=$root/log-$run.txt
echo "trial: $mode run=$run -> $root/$run, screens -> $shots (log: $log)"
xvfb-run -a flutter test integration_test/pattern_trial_test.dart -d linux \
  --dart-define=TRIAL_OUT="$(realpath "$root")" \
  --dart-define=TRIAL_RUN="$run" \
  --dart-define=TRIAL_PERSONAS="$personas" \
  --dart-define=TRIAL_MAX_ENTRIES="$max" \
  --dart-define=TRIAL_SHOTS="${TRIAL_SHOTS:-all}" \
  --dart-define=TRIAL_SHOTS_OUT="$(realpath "$shots")" \
  ${TRIAL_FLAGS:-} >"$log" 2>&1 || { tail -40 "$log"; echo "trial run failed" >&2; exit 3; }
python3 "$here/shots_index.py" "$shots" || echo "(screens index failed; the gate does not depend on it)"
python3 "$here/score_trial.py" "$root" --gate "$gate"
