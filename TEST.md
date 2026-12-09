# test/ailment-cap4-trace

Benchmark branch for the default effects of non-damaging ailments (branch `ailment-default-effect`, PR to `dev`). It is not meant to be merged.

## What this branch tests

A trade-off, not an adopted change: stopping the solver after 4 fused steps and returning the best point found, instead of solving to the resolution.

The solver is the one of `test/ailment-fused`, unchanged, so the results match it. A trace runs alongside and records, for every solve:

- **the gain:** the evaluations the solve actually spent, and what it would have spent stopping after the check and 4 fused steps (5 evaluations at most);
- **the cost:** for every solve that stopping would have cut short, the distance between the best of its first five points and the final value, in ailment points and in DPS.

Where the fused loop falls back to solving in turn before its 4th step, the fused steps it did not take are unknown. The best point already calculated is used, so the measured error can overstate what a real 4-step stop would give.

## What the benchmark measures

See `test/ailment-in-turn` for the builds and the cost measures. The trace adds:

- in the overview of `report.md` / `report.html`: for the uniques list, the evaluations a 4-step stop would save, the number of solves it would cut short, and the largest DPS error it would cause;
- in the section of each build: the same for the node power map and the uniques list, with the error in ailment points (median, max) and in DPS (median, 95th percentile, max);
- in `compare.md` / `compare.html`: a table of the trade-off per build.

## Expected

Locally, the stop saved almost nothing: from 0 to a few evaluations out of thousands. The few solves it cut short could be off by one rounding plateau of the game, up to 2.5–3.9 % DPS on the builds where that plateau weighs most.

## Open question

Is there any build where the stop saves enough to be worth a bounded loss of precision, and a warning when it happens?
