# ADR-0014: Show the experimental basic race on sorghum results

Status: Accepted · Date: 2026-11-30 · Decides #38 for basic-race-v1 · Amends ADR-0012 ("no UI shows it yet")

## Context
traits-v3 carries the experimental basic-race output basic-race-v1 (ADR-0012). It misses the
race gate (coverage 0.793 < 0.80; ADR-0011) on single-curator GRIN labels, so the metadata marks
it experimental and `shared/` refuses an unmarked head that misses its goal. Until now no screen
showed it, and #38 asked for the delivery decision: is race a non-gating hint, and how does it
abstain and display?

The owner asked to show race in the iOS app now, with one colour per race.

## Decision
Show the basic race as a labelled, non-gating hint on the result of a photo called sorghum.

- **When**: only when the species check returns `Sorghum`. `shared/` decides this
  (`SpeciesGate.identify`, `CaptureFlow.identifyPhoto`): the race of a photo that is not sorghum,
  or may not be, means nothing. The race comes from the same model run as the species.
- **Never gates**: the race does not change the species verdict, the capture state or any pass.
- **Abstains**: the answer rule from the metadata (`readBasicRace`) decides. One or two races give
  "Likely Caudatum" or "Caudatum or Durra"; a larger group gives "Race unclear". An unreadable
  output shows nothing. The UI never picks a race itself.
- **Labelled**: while the reading's `isExperimental` is true, the race block says "Experimental".
- **Display**: the result shows the title, all five races as one bar in proportion to their
  calibrated probability, and a legend with each race's percentage. Each race has one fixed
  colour (Bicolor violet, Caudatum yellow, Durra red, Guinea blue, Kafir pink), avoiding green
  and orange, which mean "good" and "fix something". History rows show the likeliest answered race.

## Consequences
- Users see a race on most sorghum photos, often "Race unclear": on 11 Wikimedia Commons sorghum
  photos run through the bundled model on 2026-11-30, 3 were answered and 8 unclear.
- The 89% race goal and the type evaluation (ADR-0013) are unchanged. This ADR does not claim
  the goal is met, and the "Experimental" label stays until a model's metadata says otherwise.
- Android does not show race yet; `checkSpecies` is unchanged, so its code keeps working.
- A future race model that meets its goal drops the label by metadata alone, without UI changes.
