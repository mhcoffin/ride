# Side-Issue Backlog

Out-of-scope issues, rough edges, or potential bugs noticed during other work. Append one row at the end of the table instead of dropping the observation or getting sidetracked; never edit earlier rows or header text on feature branches so parallel worktrees auto-merge cleanly via `.gitattributes`. Periodically sweep through the table and remove resolved items on `main` or a dedicated cleanup branch.

| Date | Area / File | Issue | Context / Impact |
| --- | --- | --- | --- |
| 2026-12-24 | HUDViews.swift · TopControlBar | The world switcher truncates all four world titles in the minimum 960 pt window. | Visible in an offscreen Sky Islands layout check with a standard workout and short trainer name. Consider compact icons with full names in tooltips at narrow widths. |
| 2026-12-24 | BluetoothFTMSTrainer.swift · peripheral(_:didUpdateValueFor:error:) | Incoming values are dispatched by characteristic UUID without checking the active peripheral or callback error. | Late notifications from a replaced trainer could update power or control status for the new connection. Check device identity and error handling separately from HUD behavior. |
| 2026-12-24 | TrainerRoadCaptureView.swift · TrainerRoadWebController.capturedWorkout | After a successful capture, a subsequent Capture Page error updates statusMessage but leaves the previous workout banner in place. | The banner hides the error and still offers to load the previous workout. |
