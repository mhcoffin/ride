# Repository Process & Agent Guidelines

## Parallel Worktrees & Landing

- Each parallel thread works in its own git worktree and branch. Do not edit files, git state, or build outputs in the primary checkout or in another worktree.
- Base new worktrees on local `main` (`baseRef: "main"`, `startFromOrigin: false`), not `origin/main`, since development happens locally on this machine.
- Feature worktree threads should commit reviewed changes on their own branch and stop there; do not merge into `main` unless the user asks.
- When landing a branch onto `main`, fast-forward if possible. Otherwise merge or rebase. Either way, run `./scripts/test.sh` on the result before finishing; it answers at once if that code already passed (see Testing). Request fresh paired reviews only if conflict resolution or integration changes are non-trivial.
- Keep tests hermetic for concurrent worktree runs: inject an isolated `UserDefaults(suiteName:)` (cleaned up in `defer` / teardown) and temp directories rather than mutating `UserDefaults.standard` or shared `Application Support` state.

## Testing

- Run the suite with `./scripts/test.sh`. It builds, runs ordinary tests in parallel (one process each), then runs the timing tests alone, and fails if any test in the build reports no result. Use `--filter REGEX` while working; that is a partial run and never counts as a full pass. Plain `swift test -c release` still works but runs everything serially.
- Tests build incrementally in `.build/tests`, which `run.sh` also packages, so neither slows the other. An edit inside a function rebuilds in about 6-24 s, depending on the size of its file; adding or changing a declaration can take about 45 s. A full run adds about 9 s of checks. `./scripts/test.sh --release` uses the shipped app's compiler settings instead; the publish scripts run it, so it is not needed for ordinary commits. Do not use `#if DEBUG` in app or test code: the default test build defines it and the shipped app does not.
- A clean full pass is recorded on this Mac for exactly the code tested. While that code is unchanged, `./scripts/test.sh` reports the pass in under a second from any worktree or copy. Reviewers and landings use that answer; add `--force` only with a specific reason to doubt it. A timing failure that passes when re-run alone counts as passed (see below) but is not recorded, so the next full run is real.
- Put anything that asserts on elapsed or GPU time, or depends on real-time sleeps, in a class named `*TimingTests` so it runs alone. Keep slow scenarios (one world, one seed) in separate tests so they can run in parallel.
- Get a clean full pass of `./scripts/test.sh` before requesting reviews, and again before committing if any code changed since that pass. Changes to docs, `REVIEW_LOG.md` or `BACKLOG.md` alone do not need a re-run.
- Shaders live in `Sources/Ride/Resources/Shaders/*.metal`, joined in the order listed in `RideShaders.fileNames` and compiled at runtime. Editing one needs no Swift rebuild: run `./scripts/test.sh --filter testMetalShadersCompileCleanly` (about 3 s; errors name the file and line), then the tests or snapshots for that effect. Do not use `--skip-build` after a shader edit. Adding, removing or renaming a file means updating `fileNames`; packaging fails if the app's copies are missing or differ.
- When reporting back, give the commit hash the pass applies to and confirm that the committed code is what was tested, with nothing left uncommitted.
- If only a timing test fails, re-run it with Ride closed and no other tests running (`./scripts/test.sh --skip-build --filter TimingTests/`, plus `--release` if that was the failed run) before treating it as a real slowdown. Any thread may quit Ride for this unless a real trainer session is active. If the check then passes, count the suite as passed and mention the re-run in the report.
- For a private copy of a checkout, uncommitted changes included, run `./scripts/warm-copy.py claim`. It prints the path of a copy that is already compiled, so the first filtered test takes about 4 s, not 47 s. Edit and test in it freely, then `./scripts/warm-copy.py release PATH`; after an hour without changes, others may take it. Do not copy the tree yourself or build in a new scratch folder. After landing code on `main`, run `./scripts/warm-copy.py refresh` in the background.

## Keeping Swift Builds Fast

Follow these in new and changed code. Do not refactor unrelated code to match. Reasons, measurements and profiling commands are in [docs/swift-build-performance.md](docs/swift-build-performance.md). A full `./scripts/test.sh` fails if a function takes over 2.5 s or an expression over 1 s to type-check; fix the code, never the limit.

**Expressions and types**
- In SwiftUI, compute conditional colors, sizes and styles as `let` constants with explicit types (`let fill: Color = isOn ? .green : .white.opacity(0.1)`) before the view chain. Do not put several ternaries, or nested ones, inside one chain; a single simple one such as `.opacity(isOn ? 1 : 0)` is fine.
- Split a view `body` into smaller `View` structs or `private var` sections once it holds more than a few rows of styled content.
- Give every property (stored, `static` or global) an explicit type unless its value is a plain literal or a direct initializer call such as `Foo(...)`. An inferred type is worked out again in every file of the module that uses the property.
- Annotate locals only when the value mixes numeric literals, ternaries or `min`/`max`. Simple locals gain nothing. Break long arithmetic into named, typed steps.
- In `map`/`filter`/`reduce` chains that do arithmetic, give the closures explicit parameter and result types, or use a loop. Use string interpolation, not `+`.

**What an edit recompiles**
- Changing any declaration in a widely used type (`RideEngine`, `VisualStyle`, `RideRenderSnapshot`, `Course`) recompiles every file that uses it, even if the declaration is `private` or only a stored constant's value changed. Editing inside a function recompiles one file.
- So put new behavior in a new type in its own file and pass it the values it needs, not a `RideEngine`. Avoid adding methods or extensions to the widely used types. Add a property to them when the state truly belongs there; do not work around this with globals or duplicate state.
- Put numbers likely to be tuned inside the function that uses them, or in a computed property (`static var gain: Double { 0.4 }`), not in a stored `static let`.
- A file is the smallest unit of work. Keep new files under about 1,000 lines, and do not add new features to files over 2,000; start a new file. Put new tests in a file for their topic, not in `RideTests.swift` or `SkyIslandsTests.swift`.

**Access control and modules**
- There are three app targets: `RideWorld` (workouts, courses, physics, units, and Forest Valley and Alpine High terrain, plants and wildlife), `Ride` (engine, rendering, UI, Sky Islands, River Valley and all resources) and `RideApp` (a `main.swift` that starts `Ride`; put nothing else there).
- Put a new file in `RideWorld` if it extends what is there and needs nothing from `Ride`; otherwise in `Ride`. `RideWorld` cannot import `Ride`. Files in `Ride` see `RideWorld` without an import; tests that use its internals need `@testable import RideWorld`.
- Use `private` by default, `fileprivate` only when another type in the same file needs access, and no modifier for the rest of the module. Between modules use `package`, not `public`, which keeps dead code in the app.
- Do not rename the `Ride` target or product: saved window positions, resource lookup and packaging depend on the name.
- Mark every class `final` unless it is subclassed. This helps run-time speed, not build time.
- Keep dependencies pointing one way: models, then world generation (terrain, nature, wildlife), then engine, then rendering, then UI. Lower layers must not refer to higher ones.
- Put a large new subsystem that needs little of the app in its own SwiftPM target, following "Adding a target" in the build performance doc. Do not create small targets, and do not add package dependencies or macros without asking the user.

## Pre-Checkin Code Review

Before every commit (docs-only commits may skip review), request **two independent reviews** via `delegate_task` with `role: "review"` and `isolation: "shared"` (which shares the current thread's worktree). Use these targets at high effort.

| Reviewer | providerInstanceId | model | options |
| --- | --- | --- | --- |
| Gemini Neon | `antigravity` | `gemini-4-neon` | `{"thought_level":"high"}` |
| GPT 6.1 Sol | `codex` | `gpt-6.1-sol` | `{"reasoningEffort":"high"}` |

1. Give both reviewers the same scope and full pending diff, including staged, unstaged and untracked files. Ask for read-only reviews with concrete failure cases, evidence and proportionate fixes. Tell them to run builds and probe tests in a warm copy (`./scripts/warm-copy.py claim`, see Testing), never in the shared worktree or a copy of their own. Keep the diff stable until both finish. If either reviewer is unavailable, tell the user and pause before committing. Do not substitute another model.
2. Verify findings against the requested behavior, code and tests. Fix substantive issues such as bugs, concurrency or memory safety problems, rendering regressions and meaningful test gaps. Use the simplest adequate fix. Decline speculative hardening, unrelated refactors and scope expansion, even if both reviewers recommend them.
3. Re-run `./scripts/test.sh` after code fixes. For non-trivial fixes, request fresh reviews from both models before committing.
4. Record each review in [REVIEW_LOG.md](REVIEW_LOG.md) after evaluating the round by appending new rows at the end of the table (never editing earlier rows or header text on feature branches, so parallel branches auto-merge cleanly via `.gitattributes`). Include the log update in the commit. Report each model's score and a short reason to the user, along with its running average and review count from the current branch's log.

## Side-Issue Backlog

- When you notice something suboptimal (or potentially suboptimal) outside the current task—a rough edge, latent bug, tech debt, or missed cleanup—do not drop it and do not get sidetracked fixing it. Record it in [BACKLOG.md](BACKLOG.md) and stay on task.
- Append one row at the end of the table (`Date | Area / File | Issue | Context / Impact`), naming the specific file/symbol and why it matters. Never edit earlier rows or header text on feature branches so parallel worktrees auto-merge cleanly via `.gitattributes`.
- Include the `BACKLOG.md` update in your branch commit (or commit it on its own if no code changed; `BACKLOG.md`-only edits skip code review and test re-runs). Periodic sweeps remove resolved rows on `main` or a dedicated cleanup branch.

## Post-Commit App Restart

After committing or landing changes on `main` (skip for docs-only commits and for feature worktree branches unless explicitly asked), rebuild and restart `build/Ride.app` **unless** a real trainer is attached and the app is not in Desk Simulator mode.

1. Feature worktree threads must not quit or relaunch `com.ride.indoorcycling` unless the user explicitly asks to run that branch's build, except to quit it for a timing test re-run (see Testing) (use `./scripts/run.sh --build-only` if you only need to verify app bundling).
2. Before restarting on `main` (or when explicitly asked), check whether a real trainer is connected or an active non-simulator session is running; if unsure, ask before restarting.
3. Quit any running `com.ride.indoorcycling` instance cleanly before overwriting the app bundle, then run `./scripts/run.sh` so the newly built, signed app launches.
4. `run.sh` packages the incremental build the tests use, so it takes about 3 s after a test run in the same worktree. After a fast-forward, `./scripts/run.sh --from <worktree that tested this commit>` packages that worktree's build instead, once it has checked that both are clean and at the same commit. Only the publish scripts need the slow `--release` build; never publish or hand out any other. An everyday app has `RideBuildKind` in its `Info.plist`, a release does not.
