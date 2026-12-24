# Swift build performance

This is the evidence behind "Keeping Swift Builds Fast" in [AGENTS.md](../AGENTS.md). It was measured on 2026-12-23 at commit `72ad91f`, with Swift 6.4.4 on an M2 Ultra (24 cores). Measure again after a major Swift update: the type checker changed a lot in Swift 6.2 through 6.4, and advice written for older versions is often wrong now.

## How Swift spends the time

- **Tests** build file by file, in parallel. An edit recompiles that file, plus every file that depends on a declaration it changed. ([Swift: compilation modes](https://github.com/swiftlang/swift/blob/main/docs/CompilerPerformance.md))
- **The app** builds in release mode, which compiles a whole module as one job. Any Swift edit recompiles everything. Type-checking and Swift's own optimizer run on one core; only the last phase uses several.
- Ride is one module, so its release build was one 99 s job: 42 s of type-checking, 43 s of optimization, and the rest smaller phases.
- Type-checking looks at one expression at a time, and a whole SwiftUI modifier chain is one expression. Each overloaded function, operator or literal multiplies the combinations to try, so the worst case is exponential. ([Type checker roadmap](https://forums.swift.org/t/roadmap-for-improving-the-type-checker/82952), [Swift 6.4 changes](https://forums.swift.org/t/recent-improvements-to-the-type-checker/87048))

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

These are single edits to `RideEngine` unless noted, using the settings in `scripts/test.sh`. "Files" counts app files and test files. The first group was timed with today's layout, the second with the prototype layouts described below, so compare times only within a group.

| Edit | Files | Time |
| --- | ---: | ---: |
| Comment | 1 + 0 | 17 s |
| Add a method | 17 + 6 | 54 s |
| Add a **private** method | 17 + 6 | 54 s |
| Add a private stored property | 17 + 6 | 53 s |
| Add a method, in an extension in a new file | 19 + 7 | 47 s |
| Add an unrelated type in a new file | 2 + 7 | 32 s |

| Edit, prototype layouts | Files | Time |
| --- | ---: | ---: |
| Change the value of a stored `static let`, private or not | 17 + 6 | 33 s |
| Change the signature of a private method | 17 + 6 | 33 s |
| Change the value in a computed `static var x: Double { 1.0 }` | 1 + 0 | 9 s |
| Change a constant inside a function | 1 + 0 | 9 s |
| Edit a function in `WildlifeSystem.swift` (8,915 lines) | 1 + 0 | 17 s |
| Edit `PositionedColorWell.swift` (311 lines) | 1 + 0 | 6 s |
| Edit `RideTests.swift` (about 11,800 lines) | 0 + 1 | 18 s |
| Edit `CyclingPhysicsTests.swift` | 0 + 1 | 3 s |

- `private` does not limit recompilation here, although it is often recommended for that. Use it because it is good design. A six-file test project behaved the same way.
- To check this yourself, count the `Compile` lines in `swift build -v`. Do not compare object files: one that is recompiled to an identical result keeps its old timestamp.
- Any declaration change also recompiles most of the test files. The largest, `RideTests.swift`, takes 23 s alone, so it sets the minimum time for those edits.

## Access control

- **`final`**: a release build took 77 s with it and 77 s without. It lets the compiler call methods directly, so it is worth having for run-time speed. ([Optimization tips](https://github.com/swiftlang/swift/blob/main/docs/OptimizationTips.rst))
- **`public`**: removing nearly all of it from the app module took a release build from 77 s to 76 s, and made the executable 11% smaller, because the compiler could drop unused code.

## Modules

The app module currently compiles twice in a test build, because SwiftPM builds an executable target once for the app and once for tests. Two prototypes were measured. Neither is in the project yet.

| Build | Today | Thin executable | Also a world-generation module |
| --- | ---: | ---: | ---: |
| Release, clean | 90 s or more | 77 s | 76 s |
| Release, after a renderer edit | same as clean | same as clean | 46 s |
| Release, after a wildlife edit | same as clean | same as clean | 23 s |
| Tests, after adding a method to `RideEngine` | 54 s | 36 s | 33 s |

- **Thin executable**: the app's code becomes a library target, and the executable target is a two-line `main.swift` that calls it. Both prototypes also include the two view fixes above, which account for part of the release gain.
- **World-generation module**: `Workout`, `CyclingPhysics`, `MeasurementUnits`, `Course`, `RideVertex`, `TerrainDetailNoise`, `LandAnimalBiomechanics`, `AlpineHighMeshBuilder`, `HydrologyTerrain`, `NatureMeshBuilder` and `WildlifeSystem`, about 20,600 lines. It needed only three initializers and three functions opened up. In 62 of the slower tests with release settings, run time was the same: 267.5 s against 267.4 s.

Modules help when they are large and few. Code that depends on a module is rebuilt when that module's interface changes, so a boundary is only useful where the interface is stable. Two groups of files refer to each other in circles and would have to move together: `VisualStyle`, `RideEngine`, `SkyCloudVolumes` and `SkyIslandsWorld`; and the terrain, nature and wildlife files.

## The automatic check

A full `./scripts/test.sh` type-checks the app in a separate pass of about 5 s. It fails if a function takes over 2.5 s or an expression takes over 1 s, twice in a row. The slowest function today takes 1.5 s, or 1.9 s with every core busy. The compiler also has limits based on step counts, which do not depend on machine speed, but they missed both of the slow views above.

`--filter`, `--release` and `--skip-build` runs skip the check. It covers only the `Ride` target, so a new target must be added to `time_type_checking()` in `scripts/run_tests.py`. It does not cover the test code, or the rules about files and modules; those rely on reviews.

## Finding slow code

List the slowest functions, in milliseconds. For expressions, use `-debug-time-expression-type-checking` instead.

```bash
swiftc -typecheck $(find Sources/Ride -name '*.swift') -module-name Ride -swift-version 5 \
  -target arm64-apple-macos14.0 -Xfrontend -debug-time-function-bodies 2>&1 |
  grep -E '^[0-9.]+ms' | sort -rn | head -20
```

Show the time per compiler phase, as one JSON file per job:

```bash
mkdir -p /tmp/ride-stats
swift build -c release --scratch-path /tmp/ride-build -Xswiftc -stats-output-dir -Xswiftc /tmp/ride-stats
```
