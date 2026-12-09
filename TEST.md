# test/ailment-cap4-trace

Benchmark branch for the default effects of non-damaging ailments (branch `ailment-default-effect`, PR to `dev`). It is not meant to be merged.

## What this branch tests

A trade-off, not an adopted change: stopping the solver after 4 fused steps and returning the best point found, instead of solving to the resolution.

The solver is the one of `test/ailment-fused`, unchanged, so the results match it. A trace runs alongside and records, for every solve:

- **the gain:** the evaluations the solve actually spent, and what it would have spent stopping after the check and 4 fused steps (5 evaluations at most);
- **the cost:** for every solve that stopping would have cut short, the distance between the best of its first five points and the final value, in ailment points and in DPS.

Where the fused loop falls back to solving in turn before its 4th step, the fused steps it did not take are unknown. The best point already calculated is used, so the measured error can overstate what a real 4-step stop would give.

## What the benchmark measures

See `test/ailment-in-turn` for the builds and the cost measures. The report adds a trace column for the uniques list, and the job logs give the trace for the node power map:

`4-step stop: <solves>, <spent> -> <with the stop> evaluations (-x %); <n> solves cut short: error median / max (point); DPS median / 95th percentile / max`

## Expected

Locally, the stop saved almost nothing: from 0 to a few evaluations out of thousands. The few solves it cut short could be off by one rounding plateau of the game, up to 2.5–3.9 % DPS on the builds where that plateau weighs most.

## Open question

Is there any build where the stop saves enough to be worth a bounded loss of precision, and a warning when it happens?
