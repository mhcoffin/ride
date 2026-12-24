# Swift build performance

This is the evidence behind "Keeping Swift Builds Fast" in [AGENTS.md](../AGENTS.md). It was measured with Swift 6.4.4 on an M2 Ultra (24 cores): most of it on 2026-12-23 at commit `72ad91f`, when the app was one module, and the sections on recompiling and modules on 2026-12-24 after the split into `RideWorld` and `Ride`. Measure again after a major Swift update: the type checker changed a lot in Swift 6.2 through 6.4, and advice written for older versions is often wrong now.

## How Swift spends the time

- **Tests, and the everyday app**, build file by file, in parallel. An edit recompiles that file, plus every file that depends on a declaration it changed. ([Swift: compilation modes](https://github.com/swiftlang/swift/blob/main/docs/CompilerPerformance.md))
- **Published apps** build in release mode, which compiles a whole module as one job. Any edit recompiles its whole module. Type-checking and Swift's own optimizer run on one core; only the last phase uses several.
- When Ride was one module, its release build was one 99 s job: 42 s of type-checking, 43 s of optimization, and the rest smaller phases.
- Type-checking looks at one expression at a time, and a whole SwiftUI modifier chain is one expression. Each overloaded function, operator or literal multiplies the combinations to try, so the worst case is exponential. ([Type checker roadmap](https://forums.swift.org/t/roadmap-for-improving-the-type-checker/82952), [Swift 6.4 changes](https://forums.swift.org/t/recent-improvements-to-the-type-checker/87048))

## Packaging the app

`run.sh` and `test.sh` share one build in `.build/tests`, with the settings in `scripts/swift-incremental.sh`, so whichever runs second compiles nothing. Measured on 2026-12-24 with `./scripts/run.sh --build-only`:

| Situation | Release build (before) | Incremental build |
| --- | ---: | ---: |
| Right after a test run | 83 s | 3 s |
| Nothing compiled yet | 83 s | 34 s |
| After an edit inside a renderer / wildlife function | 49 s / 24 s | 12 s / 17 s |
| After fast-forwarding to a commit that adds a method to `RideEngine` | not measured | 14 s |
| The same, with `--from` the worktree that tested it | not possible | 3 s |

**It runs as fast as the release build.** Riding the showcase workout at full quality, three 12 s samples per world with each build in turn (frame rate is limited by the GPU, whose work is the same):

| World | Frames per second: release, incremental | CPU time per frame: release, incremental |
| --- | ---: | ---: |
| Forest Valley | 58.5, 58.6 | 7.8 ms, 7.4 ms |
| Alpine High | 52.4, 52.9 | 8.5 ms, 7.6 ms |
| River Valley | 48.7, 48.8 | 8.7 ms, 8.5 ms |
| Sky Islands | 59.0, 59.0 | 8.0 ms, 7.6 ms |

To repeat this, open each app with `open --env MTL_HUD_ENABLED=1 --env MTL_HUD_LOG_ENABLED=1 --stdout <file> --stderr <file>`, which logs every frame.

**Only release builds are published.** The publish scripts pass `--release`, then `scripts/check-release-build.sh` fails if the app is marked `RideBuildKind` in `Info.plist` or if its executable is not the one in the release build folder.

## Expressions and types

Two SwiftUI views took 21 s of the app's 52 s of function type-checking. (That total comes from the per-function timers in a test build, so it does not match the 42 s above.) Moving their conditional colors into typed constants fixed both:

| Function | Before | After |
| --- | ---: | ---: |
| `ZwiftClickMappingCard.podButtonCap` | 12.2 s | under 0.2 s |
| `SimulatedCadenceCard.body` | 9.2 s | 0.2 s |

```swift
// Slow: every ternary multiplies the work for the whole chain.
Text(label)
    .foregroundStyle(isOn ? Color.black : (isSet ? Color.white : Color.white.opacity(0.7)))
    .background(isOn ? Color.green : Color.white.opacity(0.16), in: Capsule())

// Fast: each choice is solved alone, with a known type.
let labelColor: Color = isOn ? .black : (isSet ? .white : .white.opacity(0.7))
let fillColor: Color = isOn ? .green : .white.opacity(0.16)
Text(label)
    .foregroundStyle(labelColor)
    .background(fillColor, in: Capsule())
```

Cost per use in generated code, 40 to 100 copies each:

| Style | Slower | Faster |
| --- | ---: | ---: |
| SwiftUI chain with three conditional colors: inline, or typed constants | 39.4 ms | 2.1 ms |
| Eight styled rows: in one `body`, or as `private var` sections | 45.8 ms | 18.7 ms |
| `map`/`filter`/`reduce` with arithmetic: inferred, or typed closures | 18.7 ms | 2.4 ms |
| 16-term arithmetic: inferred, or annotated | 13.2 ms | 10.1 ms |
| Nested `min`/`max`/ternary: inferred, or annotated | 2.9 ms | 1.4 ms |
| Strings: `+`, or interpolation | 1.4 ms | 0.4 ms |
| `1 + 2 * 3.0 - 4 / 5 ...`, literals only: inferred, or annotated | does not compile | 2.6 ms |

These made no useful difference, so do not bother with them:

- Annotating a simple local (`let a: Double = 1.5`): 0.06 ms, against 0.04 ms inferred.
- Writing `SIMD3<Float>(...)` instead of `.init(...)` in a typed array: 6.5 ms, against 5.5 ms.
- Moving simple arithmetic out of a `SIMD3` initializer: 2.1 ms, against 2.2 ms.

**Properties are different from locals.** Each file in the module that uses a property with an inferred type works that type out again from its initializer. With eight properties initialized by `map`/`filter`/`reduce` chains, type-checking one file that only used them took 6.7 s. With explicit types it took 0.09 s. Properties initialized by a literal or a direct initializer call showed no difference. Other modules are not affected, because they receive the finished type.

## What an edit recompiles

These are single edits to `RideEngine` unless noted, using the settings in `scripts/swift-incremental.sh`. "Files" counts recompiled files in `RideWorld`, `Ride` and the tests.

| Edit | Files | Time |
| --- | ---: | ---: |
| Comment | 0 + 1 + 0 | 7 s |
| Change a constant inside a function | 0 + 1 + 0 | 9 s |
| Change the value in a computed `static var x: Double { 1.0 }` | 0 + 1 + 0 | 9 s |
| Change the value of a stored `static let`, private or not | 0 + 17 + 6 | 33 s |
| Add a method | 0 + 17 + 6 | 34 s |
| Add a **private** method, or change its signature | 0 + 17 + 6 | 34 s |
| Add a private stored property | 0 + 17 + 6 | 34 s |
| Add a method, in an extension in a new file | 0 + 18 + 7 | 31 s |
| Add an unrelated type in a new file | 0 + 1 + 7 | 24 s |
| Edit a function in `WildlifeSystem.swift` (8,915 lines) | 1 + 0 + 0 | 15 s |
| Add a method to `WildlifeSystem` | 3 + 2 + 1 | 47 s |
| Add a method to `Course` | 5 + 20 + 5 | 43 s |
| Edit a function in `PositionedColorWell.swift` (311 lines) | 0 + 1 + 0 | 6 s |
| Edit `RideTests.swift` (about 11,800 lines) | 0 + 0 + 1 | 24 s |
| Edit `CyclingPhysicsTests.swift` | 0 + 0 + 1 | 4 s |

- `private` does not limit recompilation here, although it is often recommended for that. Use it because it is good design. A six-file test project behaved the same way.
- To check this yourself, count the `Compile` lines in `swift build -v`. Do not compare object files: one that is recompiled to an identical result keeps its old timestamp.
- Any declaration change also recompiles most of the test files. The largest, `RideTests.swift`, takes 23 s alone, so it sets the minimum time for those edits.

## Access control

- **`final`**: a release build took 77 s with it and 77 s without. It lets the compiler call methods directly, so it is worth having for run-time speed. ([Optimization tips](https://github.com/swiftlang/swift/blob/main/docs/OptimizationTips.rst))
- **`public`**: removing nearly all of it from the app module took a release build from 77 s to 76 s, and made the executable 11% smaller, because the compiler could drop unused code.

## Modules

The package has three app targets, in the order they are built. Imports only point back up this list.

| Target | Folder | Contents |
| --- | --- | --- |
| `RideWorld` | `Sources/RideWorld` | Workouts, courses, cycling physics, units, and Forest Valley and Alpine High terrain, plants and wildlife. 11 files, about 20,600 lines. |
| `Ride` | `Sources/Ride` | Everything else, about 41,800 lines: engine, rendering, UI, Sky Islands, River Valley and all resources. |
| `RideApp` | `Sources/RideApp` | A `main.swift` that calls `RideMain.run()`. |

- **Why `RideApp` is separate**: SwiftPM builds an executable target twice in a test build, once for the app and once for the tests. With the code in a library, it is compiled once.
- **Why `RideWorld` is separate**: a release build recompiles whole modules, so an edit in `Ride` reuses the finished `RideWorld`. An edit inside a `RideWorld` function that leaves its interface alone reuses `Ride`.

Measured on 2026-12-24 by building `1aeeb8e` (one module) and the split alternately:

| Build | One module | Split |
| --- | ---: | ---: |
| Release, clean | 75 s | 77 s |
| Release, after an edit inside a renderer function | 70 s | 49 s |
| Release, after an edit inside a wildlife function | 70 s | 24 s |
| Tests, after adding a method to `RideEngine` | 50 s | 34 s |
| Tests, after an edit inside a `RideEngine` function | 19 s | 9 s |
| Tests, after an edit inside a wildlife function | 34 s | 15 s |

Run-time speed did not change. In release settings the 62 slowest ordinary tests took 294.2 s split and 294.9 s as one module, and the best frame times in the GPU timing tests agreed within 0.2 ms. Check this again after moving code that runs per vertex or per frame, because the compiler optimizes less across a module boundary.

**Names that must not change**

- The library must stay named `Ride`. macOS saves the window position under a key containing `Ride.ContentView`, and SwiftPM names the resource bundle `Ride_Ride.bundle` after the package and the target. The shader and texture lookups use that name.
- The product must stay named `Ride`, although its target is `RideApp`. `scripts/run.sh` copies the built file of that name.

**Imports**: `Sources/Ride/Exports.swift` re-exports `RideWorld`, so files in `Ride` need no import. About half of them use it. This does not cause extra recompiling, because the compiler still tracks each file's use of each declaration: adding a method to `WildlifeSystem` recompiles 2 of the 45 files in `Ride`. `@_exported` is an unofficial attribute, but if it ever stops working the fix is an `import RideWorld` in each file that reports an error. Tests need `@testable import RideWorld` to reach its internal declarations.

**Splitting further**: modules help when they are large and few. Code that depends on a module is rebuilt when that module's interface changes, so a boundary is only useful where the interface is stable. `VisualStyle`, `RideEngine`, `SkyCloudVolumes` and `SkyIslandsWorld` refer to each other in circles and would have to move together.

**Adding a target**

1. In `Package.swift`, add a `.target` with its `path` and the same `swiftSettings` as `RideWorld`. List it in `dependencies` of the targets that import it, and of `RideTests`.
2. Mark what other targets use as `package`. A struct needs a hand-written `package init`, because the automatic one stays internal.
3. Keep resources in `Ride`.
4. Run a full `./scripts/test.sh`, which finds and checks the new target by itself, and `./scripts/run.sh --build-only`.
5. Before moving a type that is saved, check that nothing stores its module name (`String(reflecting:)`, `NSKeyedArchiver`, `NSClassFromString`). Nothing does today: settings and workouts are saved as property names and raw values.

## The automatic check

A full `./scripts/test.sh` type-checks every target except the tests in a separate pass of about 9 s, using the target list from `swift package describe`. It fails if a function takes over 2.5 s or an expression takes over 1 s, twice in a row. The slowest function today takes 1.5 s, or 1.9 s with every core busy. The compiler also has limits based on step counts, which do not depend on machine speed, but they missed both of the slow views above.

`--filter`, `--release` and `--skip-build` runs skip the check. So does a full run whose app code already passed it on this Mac, unless `--force` is given. A new target is covered automatically. The check does not cover the test code, or the rules about files and modules; those rely on reviews.

## Finding slow code

List the slowest functions, in milliseconds. For expressions, use `-debug-time-expression-type-checking` instead.

```bash
sources="$PWD/Sources"
mkdir -p /tmp/ride-modules
(cd /tmp/ride-modules  # swiftc leaves files in the current folder
for module in RideWorld Ride; do
  swiftc -emit-module -emit-module-path $module.swiftmodule -I . -enable-batch-mode \
    -module-name $module -package-name ride -swift-version 5 -target arm64-apple-macos14.0 \
    -Xfrontend -debug-time-function-bodies $(find "$sources/$module" -name '*.swift') 2>&1
done) | grep -E '^[0-9.]+ms' | sort -rn | head -20
```

Show the time per compiler phase, as one JSON file per job:

```bash
mkdir -p /tmp/ride-stats
swift build -c release --scratch-path /tmp/ride-build -Xswiftc -stats-output-dir -Xswiftc /tmp/ride-stats
```

## Warm copies

`scripts/warm-copy.py` hands out private copies of a checkout that are already compiled; its header explains how it works. These are times from the request to the end of a first filtered test, measured on 2026-12-24 at `290f156` with other builds running. A fresh copy of `main` takes 47-50 s.

| Difference from the compiled copy of `main` | Warm copy |
| --- | ---: |
| None | 4 s |
| A new test file | 7 s |
| The same, and an edit inside a `RideEngine` function | 11 s |
| The same, and a new `RideEngine` method | 45 s |
| An older commit, from before the split into modules | about 55 s |

- The builds are correct, not just fast. With edits, deletions, renames, new and ignored files, and shader and texture changes together, and with the older commit, every object file and resource was identical to that of a clean build.
- A build is only reused at the path where it was made. A `.build` folder cloned to another path recompiles everything, so a new worktree cannot use one. For a quick test there, claim a warm copy of it.
- Swift's compile cache (`-cache-compile-job` with `-cas-path`) might remove that limit, but with SwiftPM in Swift 6.4.4 it fails because the compiler cannot find SwiftPM's SDK stat cache file, and SwiftPM has no option to turn that file off.
