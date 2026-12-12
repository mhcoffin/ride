# Ride code review log

Tracking starts with the first paired code review under the December 12, 2026 policy. Earlier reviews are excluded.

Score each review from **−10** (actually harmful) through **0** (no harm or benefit) to **+10** (very useful). Judge the net value of verified findings, useful checks and time saved against false alarms, wasted effort and unnecessary complexity. A clean review can earn credit for a specific risk it ruled out. Give both reviewers credit for independently finding the same issue and flag unique catches in the notes.

Append one row per model per round. Use the date and a short change description to match pairs. Label each round as initial or follow-up. Leave unavailable reviews unscored. Calculate each model's running average from its scored initial reviews and report follow-ups separately so repeated checks of one change do not skew the comparison.

| Date | Change | Round | Reviewer | Score | What helped or hurt |
| --- | --- | --- | --- | ---: | --- |
| 2026-12-12 | Zwift Click V2 camera controls | Initial | ChatGPT 6.3 Astra | +2 | Confirmed mirrored holds and keyboard interaction. Identified the shared focus edge case. Kept the deliberate fresh-press behavior after focus changes. |
| 2026-12-12 | Zwift Click V2 camera controls | Initial | Claude Opus 5.5 | +3 | Found the same focus case and checked subscription order, disconnect cleanup and trainer isolation in detail. Timing and subscription suggestions were optional. |
| 2026-12-12 | Optional FIT effort rating | Initial | ChatGPT 6.3 Astra | +1 | Confirmed both save paths and binary test coverage. Suggested removing the skipped-ride sync note. Kept it because it describes the enabled Activity Sync feature without claiming a successful import. |
| 2026-12-12 | Optional FIT effort rating | Initial | Claude Opus 5.5 | +3 | Checked retry and recovery paths and flagged possible clipping of the upload banner. A simulator test with a mock upload confirmed the saved rating and banner fit together. |
| 2026-12-12 | Water-centric wildlife | Initial | ChatGPT 6.3 Astra | +8 | Independently caught bent-lateral terrain mismatch/floating waders and render test gaps; uniquely caught river boulder intersections, slope-break vertical error, group interpenetration from differing angular speeds, and otter porpoising pitch/wave wrap snaps in shader. |
| 2026-12-12 | Water-centric wildlife | Initial | Claude Opus 5.5 | +7 | Independently caught bent-lateral terrain mismatch (measured 40–68% bank rejections) and test gaps; uniquely caught curved river loops exiting banks, Alpine step-pool waterfall crossings, high mammal waterline buoyancy, and unused wader walk shader branch. |
| 2026-12-12 | Water-centric wildlife | Follow-up | ChatGPT 6.3 Astra | +7 | Independently caught cross-species tarn swim collisions and unequal-segment slope-break/vacuous test; uniquely measured rendered mesh triangle vs. analytic terrain height drift (up to 77 cm) on showcase course. |
| 2026-12-12 | Water-centric wildlife | Follow-up | Claude Opus 5.5 | +5 | Verified Round 1 fixes; independently caught cross-species tarn collisions, unequal-segment slope-break math, vacuous test fixture, loose group-spacing threshold, and self-referential grounding check. |
| 2026-12-12 | Water-centric wildlife | Follow-up | ChatGPT 6.3 Astra | +5 | Verified Round 2 fixes; uniquely caught river/stream swimmers hitting coarse terrain triangles above waterY and level bank mammals clipping/floating paws on steeper 0.36 slopes. |
| 2026-12-12 | Water-centric wildlife | Follow-up | Claude Opus 5.5 | +2 | Verified all Round 2 fixes (barycentric math, tarn box disjointness, slope-break bound) and approved; suggested standalone unit test for `IndexedTerrainMesh.sampleSurface`. |
