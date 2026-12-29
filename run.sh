#!/usr/bin/env bash
# Reproduce the generator-side numbers in the telecom alarm generator paper
# (arXiv:2610.30004v1) from this repository. No API keys, no graph engine, no LLM.
# Needs Python 3.12 with numpy and pyyaml (pinned in uv.lock), and network access only
# to download two Internet Topology Zoo files, unless TOPOLOGY_ZOO_DIR already holds
# them. See REPRODUCIBILITY.md for what this does and does not re-run.
set -euo pipefail
cd "$(dirname "$0")"

PY="${PYTHON:-python3}"
# Pinned to a Topology Zoo commit, so an upstream edit cannot break the reproducer.
ZOO_COMMIT="0965a35e7e3fec2cdbe679d3ab5864abfe852951"
ZOO_URL="https://raw.githubusercontent.com/mroughan/InternetTopologyZoo/$ZOO_COMMIT/graphml"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export PYTHONPATH="$PWD/src" PYTHONDONTWRITEBYTECODE=1

echo "1/5  checking the committed inputs against SHA256SUMS"
grep -v '  topology-zoo/' SHA256SUMS | sha256sum -c --quiet -

echo "2/5  fetching the backbones and checking them against SHA256SUMS"
mkdir -p "$WORK/topology-zoo"
cp tests/fixtures/Abilene.graphml "$WORK/topology-zoo/"
for net in Geant2012 Cogentco; do
    if [ -n "${TOPOLOGY_ZOO_DIR:-}" ]; then
        cp "$TOPOLOGY_ZOO_DIR/$net.graphml" "$WORK/topology-zoo/"
    else
        curl -fsSL "$ZOO_URL/$net.graphml" -o "$WORK/topology-zoo/$net.graphml"
    fi
done
grep '  topology-zoo/' SHA256SUMS | (cd "$WORK" && sha256sum -c --quiet -)

"$PY" -c 'import numpy, yaml; print("     numpy", numpy.__version__, "pyyaml", yaml.__version__)'

# --ontologies wants a directory whose build/ holds the vocabulary builds.
mkdir -p "$WORK/ontologies"
ln -s "$PWD/tests/fixtures/ontology-build" "$WORK/ontologies/build"

mkdir -p "$WORK/out"
run() {  # run NAME CONFIG TOPOLOGY SEED [--set KEY=VALUE ...]
    local name=$1 config=$2 topo=$3 seed=$4 log="$WORK/out/$1.log"
    shift 4
    if ! { "$PY" -m sdg.cli generate "configs/telecom/$config.yaml" \
               --topology "$WORK/topology-zoo/$topo.graphml" --seed "$seed" \
               --ontologies "$WORK/ontologies" --out "$WORK/out/$name" "$@" \
           && "$PY" -m sdg.cli validate "$WORK/out/$name"; } > "$log" 2>&1; then
        echo "FAILED: dataset $name" >&2
        tail -n 20 "$log" >&2
        exit 1
    fi
}

echo "3/5  generating and validating 21 datasets (GEANT small and large, 5 ablations, 15-run sweep)"
SEED=20261019
run small small Geant2012 $SEED
run large large Geant2012 $SEED
run no_background small Geant2012 $SEED --set alarms.background_per_hour=0
run no_neighbour_alarms small Geant2012 $SEED --set alarms.emit_prob.neighbour=0
run no_misgrouping small Geant2012 $SEED --set tickets.misgroup_prob=0 --set tickets.background_attach_prob=0
run no_clock_skew small Geant2012 $SEED --set alarms.clock_skew_ms=0
run no_missing_alarms small Geant2012 $SEED \
    --set alarms.emit_prob.root=1.0 --set alarms.emit_prob.loss-of-signal=1.0 \
    --set alarms.emit_prob.isolation=1.0 --set alarms.emit_prob.service=1.0 \
    --set alarms.emit_prob.congestion=1.0 --set alarms.emit_prob.neighbour=1.0
for topo in Geant2012 Abilene Cogentco; do
    for seed in 20261019 20261020 20261021 20261022 20261023; do
        [ "$topo/$seed" = "Geant2012/$SEED" ] && continue   # that run is "small" above
        run "sweep-$topo-$seed" small "$topo" "$seed"
    done
done

echo "4/5  computing the paper's numbers from those datasets"
"$PY" - "$WORK/out" > paper25-numbers.json <<'EOF'
import json, statistics, sys
from collections import Counter
from pathlib import Path

out = Path(sys.argv[1])
SEED, SEEDS = 20261019, range(20261019, 20261024)
load = lambda name, f: json.loads((out / name / f).read_text())
lines = lambda name, f: [json.loads(x) for x in (out / name / f).open()]
summary = lambda name: load(name, "realism.json")["summary"]

def dataset(name):
    m, r = load(name, "manifest.json"), load(name, "realism.json")
    rl, truth = r["realism"], lines(name, "ground_truth.jsonl")
    events = Counter(e["event"] for e in lines(name, "alarms.stream.jsonl"))
    alarms = [n for n in lines(name, "nodes.jsonl") if n["label"] == "Alarm"]
    return {
        "nodes": sum(m["counts"]["labels"].values()),
        "edges": sum(m["counts"]["relations"].values()),
        "alarms_raised": events["raise"], "alarms_cleared": events["clear"],
        "faults_total": len(truth),
        "faults_history": sum(t["split"] == "history" for t in truth),
        "faults_eval": sum(t["split"] == "eval" for t in truth),
        "fault_types": len({t["fault_type"] for t in truth}),
        "alarms_per_fault": rl["alarms_per_fault"],
        "background_share": rl["background_share"],
        "faults_whose_root_raised_an_alarm": rl["faults_whose_root_raised_an_alarm"],
        "alarm_types_used": len({a["alarm_type"] for a in alarms}),
        "probable_causes_used": len({a["probable_cause"] for a in alarms}),
        "severities_used": len({a["perceived_severity"] for a in alarms}),
        "labels_bound": len(load(name, "binding.json")["labels"]),
        "synthetic_share": m["synthetic_share"],
        "conformance_errors": r["summary"]["conformance_errors"],
        "eval_incidents_scored": r["summary"]["eval_incidents_scored"],
        "output_sha256": m["outputs"],
    }

def ec_top1(name):
    return summary(name)["baselines"]["earliest_critical"]["top1"]

def spread(xs):
    return {"mean": round(statistics.mean(xs), 3), "sd": round(statistics.stdev(xs), 3),
            "min": min(xs), "max": max(xs)}

sweep = {}
for topo in ("Geant2012", "Abilene", "Cogentco"):
    runs = {s: ec_top1("small" if (topo, s) == ("Geant2012", SEED) else f"sweep-{topo}-{s}")
            for s in SEEDS}
    sweep[topo] = {"per_seed": {str(s): v for s, v in runs.items()}, **spread(list(runs.values()))}

base = ec_top1("small")
abl = ("no_missing_alarms", "no_background", "no_clock_skew", "no_neighbour_alarms", "no_misgrouping")
numbers = {
    "geant_small_n40": {"dataset": dataset("small"), "rules": summary("small")["baselines"]},
    "geant_large_n200": {
        "eval_incidents_scored": summary("large")["eval_incidents_scored"],
        "rules": summary("large")["baselines"],
        "rules_top1_by_fault_type": {
            ft: {rule: v["top1"] for rule, v in d.items()}
            for ft, d in summary("large")["baselines_by_fault_type"].items()},
    },
    "ablation_earliest_critical_top1_delta": {a: round(ec_top1(a) - base, 3) for a in abl},
    "sweep_earliest_critical_top1": sweep,
}
print(json.dumps(numbers, indent=1, sort_keys=True))
EOF

echo "5/5  comparing with the committed numbers"
git ls-files --error-unmatch paper25-numbers.json > /dev/null   # an untracked file would always "match"
if git diff --quiet -- paper25-numbers.json; then
    echo "OK: paper25-numbers.json regenerates byte-for-byte."
else
    echo "MISMATCH: the regenerated numbers differ from the committed ones:" >&2
    git --no-pager diff -- paper25-numbers.json >&2
    exit 1
fi
