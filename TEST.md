# test/ailment-in-turn

Benchmark branch for the default effects of non-damaging ailments (branch `ailment-default-effect`, PR to `dev`). It is not meant to be merged.

## What this branch tests

The solver as proposed in the PR: when "Is the enemy Shocked?" (or Chilled, Scorched, Brittle, Sapped) is checked and the effect is left empty, the effect is the fixed point x = F(x), where F is the time average of the strongest ailment the main skill keeps on the enemy, computed with the ailment at x applied.

- One ailment: bracketed secant on g(x) = F(x) − x, warm-started from the previous solution, back to 0 if the measured slope reaches 1.
- Several ailments: solved in turn (nonlinear Gauss-Seidel) until no value moves by 1/100 of the game's step, damped when they pull against each other.
- Once per recalculation in `CalcsTab:BuildOutput`; each comparison solves its own equilibrium from that solution, checks it first in a single evaluation, and reuses the solver's last evaluation as its result.

This branch is the reference for the other `test/` branches.

## What the benchmark measures

`bench/AilmentDefaults_spec.lua`, one CI job per build of `bench/builds` (16 level 92–100 characters: Lightning Tendrils, Elemental Hit of the Spectrum, Static Strike, Exsanguinate mines, Lightning Conduit), against a Pinnacle boss, with every ailment checked:

- the predicted ailments, and whether they settled;
- the node power map (Full DPS, nodes at most 5 points away) and the uniques list (each unique in its first valid slot), once with the predicted values typed in (PoB's usual cost) and once left empty (predicted).

Costs are counted in calls to `calcs.perform`, not timed: CI timings are too noisy. The ratio predicted / typed is the cost of the feature.

## Results

Each run uploads one JSON per build, then a `bench-report` artifact:

- `report.md` / `report.html`: this branch. An overview table (predicted values against Pinnacle and Uber, cost ratios, costliest comparison, unsettled solves, totals), then a section per build: costs by mode, calls per comparison as a distribution, the ten costliest nodes and uniques.
- `compare.md` / `compare.html`: this branch next to the latest successful report of every other `test/` branch.
- `results.json`: all the numbers.

Both pages are also shown in the run summary.

## Open questions

- Comparisons that move the ailments need at least 2 evaluations (check, then result). Item lists reach ×2 to ×3.8 on unsaturated builds with two or three ailments. How much of that can a better second point remove?
- Per-hit rounding makes F a staircase on builds that hit often; secant steps can bounce between two plateaus. Is there a cheaper plateau-aware step?
- Ailments inflicted by another skill than the main one, and consumed (Lightning Conduit with Orb of Storms), are not covered: builds 15 and 16 show "none".
