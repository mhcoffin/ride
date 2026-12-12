# Repository Process & Agent Guidelines

## Pre-Checkin Code Review

Before every commit (docs-only commits may skip review), request **two independent reviews** via `delegate_task` with `role: "review"` and `isolation: "shared"`. Use these targets at high effort.

| Reviewer | providerInstanceId | model | options |
| --- | --- | --- | --- |
| ChatGPT 6.3 Astra | `codex` | `gpt-6.3-astra` | `{"reasoningEffort":"high"}` |
| Claude Opus 5.5 | `claudeAgent` | `claude-opus-5-5` | `{"effort":"high"}` |

1. Give both reviewers the same scope and full pending diff, including staged, unstaged and untracked files. Ask for read-only reviews with concrete failure cases, evidence and proportionate fixes. Keep the diff stable until both finish. If either reviewer is unavailable, tell the user and pause before committing. Do not substitute another model.
2. Verify findings against the requested behavior, code and tests. Fix substantive issues such as bugs, concurrency or memory safety problems, rendering regressions and meaningful test gaps. Use the simplest adequate fix. Decline speculative hardening, unrelated refactors and scope expansion, even if both reviewers recommend them.
3. Re-run `swift test -c release` after fixes. For non-trivial fixes, request fresh reviews from both models before committing.
4. Record each review in [REVIEW_LOG.md](REVIEW_LOG.md) after evaluating the round. Include the log update in the commit. Report each model's score and a short reason to the user, along with its running average and review count.
