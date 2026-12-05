# Repository Process & Agent Guidelines

## Pre-Checkin Code Review

Before every git commit / checkin (docs-only commits may skip review):

1. Delegate a code review of the full pending diff (including any untracked new files) via `delegate_task` using **Claude Opus 5.5** at **high** effort (`providerInstanceId: "claudeAgent"`, `model: "claude-opus-5-5"`, `options: { "effort": "high" }`, `role: "review"`, `isolation: "shared"`).
2. If that provider or model is unavailable, inform the user and pause before committing rather than silently substituting a different model.
3. Address any substantive findings (bugs, concurrency/memory safety issues, shader or rendering regressions, missing test coverage), re-run `swift test -c release`, and run a follow-up `delegate_task` re-review after non-trivial fixes before committing.
