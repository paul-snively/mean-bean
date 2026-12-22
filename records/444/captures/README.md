# records/444/captures — Part 444 measurement artifacts

- `batt_gt444.conf`-driven official battery (runner `records/441/batt_run.sh`, carrier-only):
  `official444.log` (labels, raw rc, walls) and `off444/*.err` (official stderr; the rejection
  messages print on stdout → `official_<name>.out`, copied at first measurement).
- `beanmean444.log` + `bm444/*.err` — bean and mean on the four fixtures against the final
  binary (`batt444.conf`), rc=1 each; messages identical direction to official.
- `corpcheck444_run1.log` — corpora-check.sh full corpus: `corpcheck: all 529 pinned fixtures
  match`, rc=0 (slow-row lines only, per corpora-check conventions).
- `mean444_sweep.log` — scripts/mean-corpus-sweep.sh: `mean-sweep: 529 fixtures, 0 divergences
  from bean pins`, rc=0.
- `runtest444.log` — `dune runtest --force` rc=0 (4 groups, 65 tests).
- `purity444.log` — scripts/purity-check.sh rc=0 (307 audited occurrences).
