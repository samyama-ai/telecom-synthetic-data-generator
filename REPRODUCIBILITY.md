# Reproducing the telecom alarm generator paper

The paper: *Every Alarm Has a Cause: An Open Generator of Telecom Alarm Storms with Exact
Root Causes, Bound to NORIA-O, RFC 8632 and TMF642*, arXiv:2610.30004v1. It was written
against commit `367b072` of this repository (release 1.0.0).

The generator is seeded: a dataset is a function of (code, config, topology, seed), and the
same inputs give byte-identical files. So the datasets behind the paper are not shipped
here. `run.sh` regenerates them, recomputes the numbers and compares them with the expected
values committed in [`paper25-numbers.json`](paper25-numbers.json).

## Quick check (no API keys, 30 to 90 seconds)

```bash
git clone https://github.com/samyama-ai/telecom-synthetic-data-generator.git
cd telecom-synthetic-data-generator
python3 -m venv .venv && .venv/bin/pip install numpy==2.5.4 pyyaml==6.0.3
PYTHON=.venv/bin/python ./run.sh
```

`run.sh` needs `bash`, `curl`, `sha256sum`, `git` and Python 3.12 with numpy and pyyaml.
The versions it was checked with are the ones `uv.lock` pins for Python 3.12: numpy 2.5.4
and pyyaml 6.0.3. It needs network access once, to download two Internet Topology Zoo
backbones (CC BY 4.0). To run offline, put `Geant2012.graphml` and `Cogentco.graphml` in a
directory and set `TOPOLOGY_ZOO_DIR` to it. Either way the files are checked against
`SHA256SUMS`.

It:

1. checks the committed inputs against [`SHA256SUMS`](SHA256SUMS): the two configs, the
   Abilene backbone and the vocabulary builds under `tests/fixtures/ontology-build/`. A
   changed input stops the run before anything is generated;
2. downloads the GÉANT 2012 and Cogentco backbones from the Topology Zoo repository
   (`github.com/mroughan/InternetTopologyZoo`, pinned to commit `0965a35`) and checks them
   against `SHA256SUMS`;
3. generates and validates 21 datasets with `sdg generate` and `sdg validate`:
   `configs/telecom/small.yaml` and `large.yaml` on GÉANT at seed 20261019, the five
   one-knob ablations (`--set`) of `small.yaml`, and `small.yaml` on three backbones at
   seeds 20261019 to 20261023;
4. computes the numbers below from those datasets into `paper25-numbers.json`;
5. fails unless `paper25-numbers.json` comes out byte-for-byte as committed. On a mismatch
   it prints the diff.

How the data is pinned: every run uses a fixed seed. Every input file is pinned by sha256.
`paper25-numbers.json` also records the sha256 of the four GÉANT small output files, so the
check covers the dataset bytes as well as the numbers taken from them.

| Run | Feeds (paper, v1) | In `paper25-numbers.json` |
|---|---|---|
| `small.yaml`, GÉANT, seed 20261019 | Section 3: 4 alarm types, 21 probable causes, 4 severities; alarms per fault median 3, p90 41.1, max 103; 30 history and 40 eval faults. Table 3: 1,572 alarms. Section 8: 11,659 nodes and 14,793 edges. Section 9: background share 0.471 | `geant_small_n40.dataset` |
| same run, `sdg validate` | Table 4, the four "rules we did not design" rows at n = 40 (earliest critical 0.625, most alarmed 0.250, random 0.225, most recent change 0.225) | `geant_small_n40.rules` |
| `large.yaml`, GÉANT, seed 20261019 | Table 4, the same four rows at n = 200, top-1 and top-3 (earliest critical 0.650 / 0.650) | `geant_large_n200.rules` |
| same run, per fault type | Figure 5 (top-1 per fault type), the four rule rows; Figure 4, the earliest-critical and most-alarmed rows (0.000 on power loss) | `geant_large_n200.rules_top1_by_fault_type` |
| five ablations of `small.yaml` | Table 6, the earliest-critical column (+0.150, +0.000, +0.000, +0.000, +0.050) | `ablation_earliest_critical_top1_delta` |
| `small.yaml` on GÉANT, Abilene, Cogentco, five seeds each | Table 5, the earliest-critical row: mean, sd and range per backbone (GÉANT 0.585 ± 0.038, Abilene 0.620 ± 0.048, Cogentco 0.595 ± 0.054) | `sweep_earliest_critical_top1` |

Every value in `paper25-numbers.json` that the table names was compared with the paper and
matches.

## What the quick check does not re-run

- **The methods in Tables 4, 5 and 6 other than the four rules.** The temporal and
  neighbourhood methods, `thp_causal`, `thp_nograph` and `pagerank_alarmed` are scored by the
  benchmark scripts, which are not in this repository (the paper's Release section lists
  them as forthcoming). The same goes for the counts that need them, such as "the rule wins
  13 of 15 runs".
- **`llm_ranker` and `llm_agent`.** They call a hosted LLM, need an API key, and were run
  once each. Their rows are a sample, not a repeatable number.
- **The realism study (Table 3) and the transfer test.** They compare the generated stream
  with the Huawei PCIC 2021 alarm data, which is not in this repository.
- **The field-leak scan (Table 2).** It runs on the benchmark side. Its top row was measured
  on a dataset version from before the release, which this commit cannot produce.
- **Other platforms.** The check was run on Linux x86-64 with Python 3.12.3. NumPy does not
  promise identical random streams across versions. With other versions the numbers may
  move, and `run.sh` will then report a mismatch instead of passing.

The figures in the "Measured on" section of [`README.md`](README.md) were recorded before
the release. They do not match what this commit generates (for example, 11,701 nodes
against 11,659). `paper25-numbers.json` holds the numbers this commit generates.
