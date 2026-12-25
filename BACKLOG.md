# Side-Issue Backlog

Out-of-scope issues, rough edges, or potential bugs noticed during other work. Append one row at the end of the table instead of dropping the observation or getting sidetracked; never edit earlier rows or header text on feature branches so parallel worktrees auto-merge cleanly via `.gitattributes`. Periodically sweep through the table and remove resolved items on `main` or a dedicated cleanup branch.

| Date | Area / File | Issue | Context / Impact |
| --- | --- | --- | --- |
| 2026-12-24 | TrainerRoadCaptureView.swift · TrainerRoadWebController.capturedWorkout | After a successful capture, a subsequent Capture Page error updates statusMessage but leaves the previous workout banner in place. | The banner hides the error and still offers to load the previous workout. |
