# Repository Process & Agent Guidelines

## Parallel Worktrees & Landing

- Each parallel thread works in its own git worktree and branch. Do not edit files, git state, or build outputs in the primary checkout or in another worktree.
- Base new worktrees on local `main` (`baseRef: "main"`, `startFromOrigin: false`), not `origin/main`, since development happens locally on this machine.
- Feature worktree threads should commit reviewed changes on their own branch and stop there; do not merge into `main` unless the user asks.
- When landing a branch onto `main`, merge or rebase onto `main` and re-run `swift test -c release`. Request fresh paired reviews only if conflict resolution or integration changes are non-trivial.
- Keep tests hermetic for concurrent worktree runs: inject an isolated `UserDefaults(suiteName:)` (cleaned up in `defer` / teardown) and temp directories rather than mutating `UserDefaults.standard` or shared `Application Support` state.

## Pre-Checkin Code Review

Before every commit (docs-only commits may skip review), request **two independent reviews** via `delegate_task` with `role: "review"` and `isolation: "shared"` (which shares the current thread's worktree). Use these targets at high effort.

| Reviewer | providerInstanceId | model | options |
| --- | --- | --- | --- |
| ChatGPT 6.3 Astra | `codex` | `gpt-6.3-astra` | `{"reasoningEffort":"high"}` |
| Claude Opus 5.6 | `claudeAgent` | `claude-opus-5-6` | `{"effort":"high"}` |

1. Give both reviewers the same scope and full pending diff, including staged, unstaged and untracked files. Ask for read-only reviews with concrete failure cases, evidence and proportionate fixes. Keep the diff stable until both finish. If either reviewer is unavailable, tell the user and pause before committing. Do not substitute another model.
2. Verify findings against the requested behavior, code and tests. Fix substantive issues such as bugs, concurrency or memory safety problems, rendering regressions and meaningful test gaps. Use the simplest adequate fix. Decline speculative hardening, unrelated refactors and scope expansion, even if both reviewers recommend them.
3. Re-run `swift test -c release` after fixes. For non-trivial fixes, request fresh reviews from both models before committing.
4. Record each review in [REVIEW_LOG.md](REVIEW_LOG.md) after evaluating the round by appending new rows at the end of the table (never editing earlier rows or header text on feature branches, so parallel branches auto-merge cleanly via `.gitattributes`). Include the log update in the commit. Report each model's score and a short reason to the user, along with its running average and review count from the current branch's log.

## Post-Commit App Restart

After committing or landing changes on `main` (skip for docs-only commits and for feature worktree branches unless explicitly asked), rebuild and restart `build/Ride.app` **unless** a real trainer is attached and the app is not in Desk Simulator mode.

1. Feature worktree threads must not quit or relaunch `com.ride.indoorcycling` unless the user explicitly asks to run that branch's build (use `./scripts/run.sh --build-only` if you only need to verify app bundling).
2. Before restarting on `main` (or when explicitly asked), check whether a real trainer is connected or an active non-simulator session is running; if unsure, ask before restarting.
3. Quit any running `com.ride.indoorcycling` instance cleanly before overwriting the app bundle, then run `./scripts/run.sh` so the newly built, signed app launches.
