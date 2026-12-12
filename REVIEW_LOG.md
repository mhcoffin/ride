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
