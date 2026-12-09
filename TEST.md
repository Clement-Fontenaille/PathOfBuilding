# test/ailment-fused

Benchmark branch for the default effects of non-damaging ailments (branch `ailment-default-effect`, PR to `dev`). It is not meant to be merged. Compare its reports with `test/ailment-in-turn`, the reference.

## What this branch tests

Same fixed point x = F(x) as the reference, with a different way of solving several ailments at once.

In the reference, ailments are solved in turn: each evaluation of the build only moves one ailment, although it gives the average of all of them. Here, every evaluation moves every ailment:

1. The first evaluation checks the previous solution. If no ailment moves by 1/100 of the game's step, it is the answer.
2. Otherwise each ailment takes a step from its own last results: x + (F(x) − x) on the first step, then a secant through its last two results. The other ailments have moved too, so their effect on it is measured at each step, but not modelled.
3. The largest remaining move, as a share of each ailment's cap, must shrink at every step. A share of the cap is used because ailments are solved to very different resolutions (Brittle to a ten-thousandth of a point, Scorch to a hundredth), which would otherwise skew the comparison.
4. If it does not shrink, or after 12 steps, the reference method takes over: ailments solved in turn, starting from the closest values found, with the slope through the last two results for the first secant step. The final value is the same as the reference, to the resolution.

Every evaluation of a solve is kept, so returning to one costs nothing.

## What the benchmark measures

See `test/ailment-in-turn`: same builds, same measures, counts of `calcs.perform` calls with the ailments typed in and left empty. A difference from the reference comes only from the solving method.

## Expected

Locally, on the costliest builds, the uniques list went from ×3.76 to ×3.03 (Mogg_), ×2.71 to ×2.29 (Silent_Covens) and ×2.78 to ×2.47 (맞으면하앙). Most comparisons settle in 1 to 3 fused steps. Falling back happens mostly on builds with rounding plateaus, where a secant step jumps between two integer effects.

## Open questions

- Is the gain worth a second solving path in the PR?
- The fallback is what settles plateau oscillations. Is there a fused step that handles plateaus directly?
