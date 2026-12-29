# Kelp World — Architecture & Implementation Plan

> **Status**: Reviewed across two rounds by Gemini Neon and GPT 6.1 Sol; all architectural, physics, camera, Metal pipeline, TAA, and testability findings have been verified and incorporated below.

## 1. Vision & Player Experience

**Kelp World** (`VisualStyle.kelpWorld`) is an open-3D underwater cycling world where the rider transforms into a **giant oceanic manta ray** (*Mobula birostris*, ~6.0 m wingspan) gliding and banking freely through a luminous, seamless toroidal ocean basin.

- **Movement & Controls**: Shares Sky Islands' intuitive free-3D control model—tap-to-set bank trim notches (`-3...3`, `±10° / ±20° / ±30°`) via keyboard (`←`/`→`, `A`/`D`) or Zwift Click (`lookLeft`/`lookRight`, both simultaneously to level), cadence-controlled ascent/dive anchored to `preferredCadenceRPM` (including the power-gated standing climb boost, hydrodynamically scaled for ocean depths), and effort-responsive visual swim speed that never alters ERG wattage targets, workout timers, or Soft-ERG physical course distance.
- **Under-Sea Landscape**: Four interlocking biomes across a seamless `3200 m × 3200 m` periodic ocean basin (`seaSurfaceY = 0.0`, depths down to `-132 m`):
  1. **Sunlit Kelp Forests** — towering flexible giant kelp (*Macrocystis*) cathedrals that sway in the swell and part gracefully around the manta's wings as you swim through them.
  2. **Vibrant Coral Reefs & Swim-Through Arches** — terraced carbonate shelves, sculpted coral clusters, sponges, sea fans, sandy channels with dancing caustics, and freestanding natural reef arches built over authored low channels.
  3. **Volcanic Hydrothermal Vent Trenches** — fractured dark basalt canyons, terraced black-smoker chimneys, subtle HDR magma fissures, tube-worm colonies, and rising warm mineral/bubble updraft plumes.
  4. **Pelagic Blue Drop-Offs & Seamount Spires** — sunlit-to-twilight open water corridors traversed by sweeping ocean jet currents, whales, sharks, and shimmering bait-ball fish schools.
- **Marine Fauna**: Animated, obstacle-aware **whales**, **sharks**, **schools of fish** (dynamically parting around the manta), **octopuses**, and **squid**, with per-species density controls in Settings.
- **Underwater Optics**: Physically motivated wavelength-dependent Beer-Lambert absorption/in-scattering (warm colors close up, emerald-turquoise mid-range, deep sapphire/indigo distance), overhead **Snell's window** rippling ocean surface, depth-attenuated animated **sunlight caustics**, lightweight half-res volumetric **god-rays**, and drifting **marine snow / bubble trails**.

---

## 2. Module, Access & File Architecture (Build-Speed-First)

Following [AGENTS.md](../AGENTS.md) and [docs/swift-build-performance.md](swift-build-performance.md):
- **Do not grow large existing files** (`MetalRideRenderer.swift` is 5,104 lines, `WildlifeSystem.swift` is 8,915 lines, `RiderRig.swift` is 2,397 lines, `SkyIslandsWorld.swift` is 4,701 lines).
- **Create a dedicated SwiftPM target `RideKelpWorld`** under `Sources/RideKelpWorld/` depending only on `RideWorld` (reusing `Course`, `Workout`, `PowerZone`, `RideVertex`, `NatureInstance`, `WildlifeInstance`, plus a small extracted pure cadence-climb math helper in `RideWorld`). `Ride` adds `RideKelpWorld` to its dependencies; `RideTests` adds `RideKelpWorld` to its dependencies.
- **Access Control & Module Boundaries**:
  - Cross-target APIs in `RideKelpWorld` use `package` access (with explicit `package init` on structs), never `public`.
  - New Kelp properties added to `RideRenderSnapshot` (`VisualStyle.swift`) and `RideEngine` (`RideEngine.swift`) are declared `package` (not `public`) so they cleanly accept `package` types from `RideKelpWorld` while remaining visible across `Ride`, `RideApp`, and `RideTests`.
  - Files in `Ride` that reference Kelp types use explicit `import RideKelpWorld` (avoiding unnecessary global re-export recompilation).
  - Keep `SkyWorkoutCueState` and `SkyWorkoutCueController` in `Ride` (they depend on `ErgControlMode` in `Ride`); pass only scalar effort/swell/calm/horizon values into `RideKelpWorld` and build the dynamic ahead-of-nose workout forecast current ribbon from a small `package` forecast-sample value struct (or inside `KelpWorldRenderer.swift`).
  - Mark every class `final`, explicitly annotate non-trivial stored/static properties, and keep every new Swift file under ~900 lines.
- **Keep all Metal shaders in `Sources/Ride/Resources/Shaders/`** (matching `scripts/check-shaders.sh` and `scripts/run.sh`) and append them to `RideShaders.fileNames` **after `Post.metal`** (with `KelpCommon.metal` first among them) so shared post helpers (`PostOut`, `sanitizeHDR`, `reconstructCamRelFromDepth`) are in scope without helper name collisions.

### Proposed File Map

| Target | File | Purpose | Est. Lines |
| --- | --- | --- | ---: |
| `Package.swift` | `Package.swift` | Add `RideKelpWorld` target (`dependencies: ["RideWorld"]`); add to `Ride` & `RideTests` | ~20 diff |
| `RideWorld` | `Sources/RideWorld/Free3DCadenceCurve.swift` | Pure stateless `cadenceClimbRateMS(...)` extracted so `SkyFlightController`, `KelpSwimController`, and `SimulatedCadencePresets` share one exact formula | ~70 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpOceanField.swift` | `3200×3200 m` periodic toroidal basin, 4-biome field, seabed heightfield, hydrothermal vents, downwellings, ocean jet currents, solid obstacles (spires, chimneys, freestanding arches over low channels), swept/3D clearance queries | ~850 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpSwimController.swift` | `KelpSwimRenderState`, `KelpSwimController` (bank trim spring, coordinated yaw, hydrodynamically scaled cadence ascent/dive, vent/current forces, swept/displaced clearance with priority resolution & safe fallback) | ~650 |
| `RideKelpWorld` | `Sources/RideKelpWorld/MantaRayMeshBuilder.swift` | `MantaRayPoseState`, `MantaRayAnimator` (sub-harmonic traveling-wave pectoral beat, deterministic offline snapshot evaluator, tail lag, cephalic curl), procedural `RideVertex` manta ray mesh + wingtip bubble ribbons | ~750 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpTerrainMeshBuilder.swift` | `16×16` periodic Near/Far LOD seabed chunks with error-bounded transition skirts, sculpted freestanding coral arches, basalt chimneys, magma fissures, vent/current/forecast effect meshes | ~750 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpFloraMeshBuilder.swift` | Procedural giant kelp (3 variants), bull kelp, table/staghorn/brain coral, sponges, sea fans, tube worms + per-chunk toroidal `KelpChunkFloraSlices` scatter grounded to Near-LOD triangles | ~750 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpFaunaTypes.swift` | `KelpFaunaSpecies`, `KelpFaunaDensitySettings` (`default = 0.60`, Codable), `KelpFaunaInstance`, species clearance & swimming specs | ~250 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpPelagicFaunaMeshes.swift` | Procedural `RideVertex` archetype meshes for `whale`, `shark`, and schooling `fish` with spine-encoded deformation weights | ~600 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpCephalopodMeshes.swift` | Procedural `RideVertex` archetype meshes for 8-armed `octopus` and jet-propulsion `squid` with per-arm/tentacle weights | ~550 |
| `RideKelpWorld` | `Sources/RideKelpWorld/KelpFaunaSimulator.swift` | Deterministic O(N) toroidal time-parameterized swimmers (whales, sharks, parting fish schools, squid) & ledge-grounded octopuses with full-body clearance, fade-in/out bands, and camera-shifted GPU upload | ~750 |
| `Ride` (Shaders) | `Sources/Ride/Resources/Shaders/KelpCommon.metal` | `KelpUniforms`, toroidal minimum-image helpers, Beer-Lambert absorption/baseline scatter, periodic caustics, Snell's window optics | ~300 |
| `Ride` (Shaders) | `Sources/Ride/Resources/Shaders/KelpSky.metal` | Fullscreen underwater backdrop (rippling overhead Snell's window, deep-water gradient matching Beer-Lambert asymptote) | ~180 |
| `Ride` (Shaders) | `Sources/Ride/Resources/Shaders/KelpWorld.metal` | Seabed sand/carbonate/basalt PBR + shadow-modulated caustics + magma fissures + manta ray countershaded PBR & bioluminescent rim | ~380 |
| `Ride` (Shaders) | `Sources/Ride/Resources/Shaders/KelpFloraAndFauna.metal` | Instanced kelp swell (`canonPos`) + toroidal manta-wake parting + backlit blades; coral/tube-worm shading; GPU-deformed fauna shaders + depth-only shadow vertex shaders | ~580 |
| `Ride` (Shaders) | `Sources/Ride/Resources/Shaders/KelpEffects.metal` | Half-res additive volumetric god-rays (checkerboard min/max depth) + MSAA-aware bilateral composite; translucent plumes, currents, wingtip bubbles, workout forecast current, marine snow | ~480 |
| `Ride` | `Sources/Ride/Rendering/KelpWorldRenderer.swift` | Explicit `KelpWorldRenderer` contract (2×/4× MSAA pipelines, shadow/opaque/post-resolve encoding, `computeKelpChaseCamera` with obstacle sweep, `kelpFOVDegrees`, workout-ID chunk cache) | ~880 |
| `Ride` | `Sources/Ride/UI/KelpHUDViews.swift` | `KelpSwimVariometerHUD` + `KelpWorldSettingsSection` (currents prominence copy + Marine Life sliders) | ~260 |
| `Ride` (Edits) | `VisualStyle.swift`, `RideShaders.swift`, `RideEngine.swift`, `MetalRideRenderer.swift`, `ZwiftClickController.swift`, `ContentView.swift`, `HUDViews.swift`, `SetupSheetView.swift`, `RideMain.swift`, `Post.metal` | Thin wiring for `VisualStyle.kelpWorld = 4`, shortcut `"5"`, Click action, independent Kelp lifecycle/resume/clock/cue in `RideEngine`, TAA wrap (`3200 m`) + manta reprojection + post-fog GTAO fade + SSR skip, `SnapshotRunner` support, 960 px TopControlBar check | ~380 total diff |
| `RideTests` | `Tests/RideTests/KelpOceanFieldTests.swift`, `KelpSwimPhysicsTests.swift`, `KelpResumeAndLifecycleTests.swift`, `KelpFaunaTests.swift`, `KelpWorldRenderTests.swift`, `KelpWorldTimingTests.swift` | Topic-scoped periodicity, mesh-vs-SDF arch parity, banked-wing clearance, cross-world resume, fauna clearance/grounding, Metal pipeline/render/TAA wrap, and isolated GPU timing tests | ~2,000 total |

---

## 3. Coordinate System, Toroidal Basin & Under-Sea Landscape

### 3.1 Toroidal Periodic Ocean Space & Single Coordinate Contract
- **Horizontal extent**: `worldExtent = 3200.0 m`, `halfWorldExtent = 1600.0 m`, wrapped in `[-1600, +1600)` along both X and Z.
  - Underwater visibility extinguishes opaque geometry by `~420–480 m` (`farZ = 650.0 m`), so `3200 m` provides `> 6.5×` the full sightline in every direction.
  - Every spatial wave uses exact integer multiples of `k0 = 2π / 3200.0`, and every feature grid evenly divides `3200` (`16×16` chunks of `200 m`, `8×8` macro biome cells of `400 m`).
- **Toroidal Shader & Physics Contract** (prevents `±1600 m` seam pops across terrain, kelp, shadows, and TAA):
  - All world-space procedural patterns (sand ripples, caustics, rock strata) use **periodic coordinates** whose period evenly divides `3200 * scale` or canonical pre-shift coordinates (`canonPos`, matching `Nature.metal`).
  - Kelp swell evaluates on pre-shift `canonPos` so flipping a chunk's `tileShift` by `±3200 m` never snaps frond phase.
  - Manta-to-kelp wake parting computes **minimum-image toroidal deltas** (`wrapDeltaXZ` in `[-1600, +1600)`) between `mantaPos` and frond position (both in main pass and shadow pass so kelp shadows deform identically to visible kelp!).
  - All camera, obstacle, and fauna queries wrap XZ coordinates toroidally before sampling `KelpOceanField`.
  - Seeding: `KelpOceanField` is seeded solely from `course.workout.id` (matching Sky Islands), and `KelpWorldRenderer` caches built GPU buffers by `workout.id` (not `courseVersion`) so mid-ride FTP/weight adjustments never stall to rebuild identical seabed chunks.
- **Vertical coordinate convention**:
  - `seaSurfaceY = 0.0` (`depthMeters = -worldY`).
  - **Dynamic surface swim ceiling**: `maxSwimY = -0.5 - verticalHalfExtent` (with `surfaceWaveMinY = -0.5 m` and soft buoyancy cushion ramping over the `5.0 m` band immediately below `maxSwimY`), guaranteeing that even at worst-case `30°` bank + pitch + stroke, the dorsal wingtip stays strictly submerged below wave troughs (`Y <= -0.5 m`).
  - **Abyssal floor limit**: `minSwimY = -132.0 m` (local seabed clearance always overrides higher).
- **Authored Opening Vista**:
  - Spawn at `(0, -24.0, 0)` facing `-Z` (`headingRadians = 0`), kept clear of solid obstacles within a `40 m` safety bubble.
  - Looking forward along `-Z`, deterministic biome weights frame a **sunlit giant kelp cathedral alley** (`z ≈ -40…-140 m`) opening onto a **coral reef ridge with a freestanding swim-through limestone arch** (`z ≈ -170 m`), a **volcanic hydrothermal trench drop-off** visible off to one side, and a **cruising whale + schooling fish** crossing mid-distance god-rays.

### 3.2 Four Interlocking Under-Sea Biomes
A smooth periodic 4-weight biome field `(wKelp, wCoral, wVent, wPelagic)` (`sum = 1`) blends seabed elevation, material weights, lighting mood, and flora/fauna:

1. **Sunlit Kelp Forests (`Y ≈ -32 m` to `-64 m`)**:
   - Undulating rocky shelves and pale sandy lanes between towering giant kelp stands.
   - **Giant Kelp (*Macrocystis*)**: 3 procedural archetype variants (`22–44 m` tall, anchored to Near-LOD seabed triangles and clamped below `Y = -3.5 m`), with tapering stipes, gas-bladder pneumatocysts, and spiraled translucent amber-olive blades.
   - **Non-solid pass-through**: Kelp stalks are non-solid and part radially around the manta in `KelpFloraAndFauna.metal`.
2. **Coral Reefs & Freestanding Swim-Through Arches (`Y ≈ -18 m` to `-44 m`)**:
   - Terraced carbonate plateaus with bright caustic-lit sand channels and reef drop-offs.
   - **Freestanding Swim-Through Arches (Explicit Heightfield Relationship)**:
     - Arches are placed exclusively over **authored low channels** (where `seabedHeight` is smoothly depressed to form a flat sandy/coral floor beneath the opening; the heightfield never occupies the tunnel opening!).
     - Each arch is defined by two solid flanking pillar capsules + a curved overhead lintel sequence of capsules (`archClearWidth >= 24 m`, `archClearHeight >= 18 m` measured strictly from `max(seabed)` across the entire tunnel footprint!).
     - Analytical pillar and lintel radii explicitly include **procedural rock displacement + attached decorative coral height + mesh tessellation chord margin**, guaranteeing 1:1 parity so no rendered arch/coral triangle can ever intrude inside the analytical clear tunnel!
     - Generator enforces a **minimum `18 m` navigable gap** between any two solid obstacles (arches, chimneys, seamount spires) so the 6 m manta can never wedge between them.
   - **Instanced Coral Flora**: Table corals, branching staghorn clusters, brain-coral domes, tubular sponges, and swaying sea fans in sunlit warm pigments that naturally attenuate with Beer-Lambert distance.
3. **Volcanic Hydrothermal Vent Trenches (`Y ≈ -75 m` to `-132 m`)**:
   - Deep fractured dark-basalt rifts with stepped walls and rocky talus aprons.
   - **Black-Smoker Chimneys**: Layered mineral spires (`8–24 m` tall) anchored to trench floors with analytical cylinder/cone bounds (including rock displacement + chord margin); active chimneys drive rising warm mineral/bubble updraft columns (`+2.5` to `+4.5 m/s`).
   - **Magma Fissures**: Narrow HDR glowing orange-amber cracks in trench crevices (`~3.0–6.0` linear) triggering restrained Kawase bloom against abyssal indigo water.
   - **Vent Ecology**: Clusters of red-plumed hydrothermal tube worms and mineral mats around warm bases.
4. **Pelagic Blue Drop-Offs & Seamount Spires (`Y ≈ -65 m` to `-118 m`)**:
   - Sheer reef walls plunging into deep cobalt water punctuated by isolated rocky seamounts rising to `-20 m`; primary corridors for ocean jet currents, whales, pelagic sharks, and bait-ball fish schools.

### 3.3 Chunked Seabed Geometry, Watertight LOD Borders & Hysteresis
- Partition `3200 × 3200 m` into `16 × 16` chunks (`200 m × 200 m`, 256 chunks total).
- **Near vs Far LOD**:
  - Near (`< 260 m` enter / `> 285 m` exit — **`25 m` hysteresis band** preventing LOD popping, matching `MetalRideRenderer.swift:2374`): `32 × 32` quads (`6.25 m` spacing, `2,048` tris/chunk).
  - Far (`260–600 m`): `8 × 8` quads (`25 m` spacing, `128` tris/chunk).
- **Guaranteed Watertight Near/Far Borders**:
  - Equal-resolution neighbor borders share exact periodic grid vertices (zero cracks).
  - At Near/Far chunk transitions (`6.25 m` vs `25 m` edge), Far LOD chunks either emit **stitched edge skirts whose drop depth is computed per edge from the exact measured maximum fine-vs-coarse height discrepancy plus safety margin** (never a hardcoded `2.5 m` constant that fails on steep trench walls!) or stitch border rings cleanly; tests explicitly assert zero visible cracks across steep drop-offs.
- **Chunked Flora Grounding**:
  - Each chunk owns a `KelpChunkFloraSlices` struct indexing contiguous ranges in shared `NatureInstance` buffers.
  - All flora holdfasts/bases are grounded to exact **barycentric Near-LOD triangle heights** (with a small embedded holdfast skirt) and culled strictly before the `260 m` Near->Far LOD switch so nothing floats or sinks at LOD boundaries.

---

## 4. Giant Manta Ray Rider Avatar (`MantaRayMeshBuilder` + `MantaRayAnimator`)

### 4.1 Anatomy, Scale & Collision Envelope
- **Dimensions**: `6.0 m` wingspan (`±3.0 m` lateral), body length `~3.8 m` (snout to pelvic tail base), tapering whip tail `~2.4 m` (extending `~4.3 m` behind center).
- **Procedural Geometry (`RideVertex` triple-buffered ring per frame)**:
  - **Swept Pectoral Wings**: Smooth lofted airfoil cross-sections (~18 spanwise × 10 chordwise stations per wing) with analytical deformed surface normals, convex leading edge, gently scalloped trailing edge.
  - **Central Disc, Cephalic Fins & Tail**: Broad rhomboid torso, dorsal ridge & small fin, twin curved cephalic lobes flanking the terminal mouth, ventral gill slits, 14-segment tapered whip tail.
  - **Coloration & Subtle Effort Accents**: Oceanic slate-indigo dorsal countershading with organic pale shoulder chevrons/spots and pearlescent ivory belly; subtle bioluminescent trailing-edge rim shimmer modulated by `PowerZone` / `workoutEffort` + translucent **wingtip bubble/vortex trails** during high-effort surges or jet currents.
- **Conservative Full-Motion Bounding Envelope (Parity with Physics)**:
  - At `30°` bank, a `3.0 m` half-wingspan moves `±1.50 m` vertically **before** pitch (`±20°` adds `±0.65 m` at nose/body) and pectoral wingbeat excursion (`±0.85 m` max tip sweep!).
  - Define an explicit, mathematically verified clearance envelope around the manta center:
    - Horizontal disk radius: `wingRadius = 3.5 m` (enclosing `3.0 m` half-span + margin), plus a dedicated rear **whip-tail clearance contract**: the flexible tail (`~2.4 m`, reaching `~4.3 m` behind center) is either collision-constrained away from nearby seabed/chimney/pillar surfaces during pose generation OR enclosed by a trailing swept tail probe (`-4.4 m` aft along heading) in `KelpSwimController`.
    - Vertical half-extent: **dynamic bank-, pitch-, and stroke-aware bound** `verticalHalfExtent = bodyHalfThickness + 3.0 * abs(sin(bankAngle)) + bodyHalfLen * abs(sin(pitchAngle)) + clampedWingbeatTipAmp` (e.g., `~0.45 + 1.50 + 0.65 + 0.85 = 3.45 m` worst-case at full 30° bank + 20° pitch + peak stroke, tighter `~1.30 m` when gliding level), with wingbeat tip amplitude smoothly damped near boundaries.
  - Unit tests independently transform **every emitted `MantaRayMeshBuilder` vertex (torso, wings, cephalic fins, AND whip tail)** across max bank (`±30°`), max pitch, and full stroke phase `[0, 2π)` to prove zero vertices penetrate seabed, arch pillars/lintels, chimneys, or breach `Y > -0.5 m`!

### 4.2 Biomechanical Animation & Deterministic Offline Evaluation
- **Sub-Harmonic Cadence-Driven Wingbeat**:
  - Real mantas flap slowly and majestically (`~0.34–0.72 Hz`), never at 90 RPM.
  - `MantaRayAnimator` maps cadence to `strokeHz = 0.34 + 0.36 * smoothstep(25, 115, cadenceRPM)` (~0.56 Hz at 85 RPM), transitioning smoothly to a serene current-undulating glide when coasting (`< 12 RPM`) or paused, and increasing stroke depth (`×1.20`) during out-of-saddle climbing.
  - Traveling-wave kinematics: vertical wing displacement combines spanwise flexure (`spanU^1.55`) with spanwise (`-1.15 rad`) and chordwise (`-0.72 rad`) phase lags, asymmetric downstroke/upstroke power curve, damped tail yaw/pitch lag, and cephalic flare.
- **Deterministic Offline Snapshot Path**:
  - When `frameDelta == nil` (headless `renderSnapshot` / `SnapshotRunner` / unit tests), `MantaRayAnimator.snapPose(visualTime:cadenceRPM:bankAngle:pitchAngle:workoutEffort:...)` computes `strokePhase` directly as a pure function of `visualTime` and `cadenceRPM` (zero dependence on prior render calls!).

### 4.3 Obstacle-Aware Underwater Chase Camera (`computeKelpChaseCamera`)
- Desired position: `~8.4 m` behind and `~2.4 m` above the manta (smoothly lowering vertical offset when the manta swims near the surface `Y > -8 m` so the camera never approaches wave crests), with smooth lateral bank lead (`bankAngle * 4.4 m`).
- **Full Solid-Geometry Camera Sphere Sweep**:
  - Traces a `0.85 m` sphere along the toroidal segment from `mantaPos` to `desiredCamPos` against **all** solid geometry in `KelpOceanField` (seabed + chord margin, reef arch pillars & lintels, volcanic chimneys, seamount spires) AND enforces the wave-crest surface ceiling (`camPos.y <= -0.85 m`).
  - If blocked (e.g., swimming closely beneath an arch lintel or banking beside a chimney), pulls/lowers the camera cleanly along the unobstructed sightline while keeping minimum rear standoff `>= 5.2 m` behind manta center (or shifting laterally/vertically if compressed) so `nearZ = 0.4 m` never clips the `~4.3 m` whip tail!
  - Applies damped smoothing to camera offsets followed by a **strict final post-smoothing safety projection** so the camera can never penetrate rock, arch roofs, seabed, or sea surface even during transient convergence. When `frameDelta == nil` (headless `renderSnapshot` / `SnapshotRunner` / world-entry cut), snaps camera smoothing state immediately for 100% deterministic offline framing.

---

## 5. 3D Underwater Swim Physics & Lifecycle (`KelpSwimController`)

### 5.1 Hydrodynamic Swim Kinematics & Shared Cadence Feel
- **Bank Trim Steering**: Same tap-to-set notches `-3...3` (`±10°, ±20°, ±30°`), cascaded 1st-order filter (`5.5`) + critically-damped 2nd-order roll spring (`omega 7.5`), coordinated yaw rate (`turnRateScale ≈ 0.215`, slightly more agile than the 10 m Gossamer for reef arches).
- **Hydrodynamically Scaled Cadence Ascent/Dive**:
  - Calls the shared pure `Free3DCadenceCurve.cadenceClimbRateMS(...)` (preserving Sky Islands' exact `±2.5 RPM` deadband, coasting roll-off, power-gated standing climb, and `SimulatedCadencePresets.modeBadge` parity), then applies an ocean vertical scale factor **`0.45×`** (`~+4.5 m/s` seated climb, `-3.8 m/s` dive, `+4.7 m/s` standing climb). This keeps depth control silky and controllable across `14–40 m` coral reef shelves without slamming floor-to-surface in 1.5 s!
- **Effort-Responsive Swim Speed**: Smooth mapping from road speed + `workoutEffort` + `transitionSwell` (`~6.5 m/s` tranquil recovery -> `~11.8 m/s` brisk VO2; boosted up to `~1.75×` in ocean jet currents; max `~20.6 m/s`), never altering ERG watts, workout timer, or Soft-ERG physical course distance.

### 5.2 Oceanic Currents (Thermals & Jet Streams Equivalents)
- **Hydrothermal Vent Updrafts**: Above active volcanic chimneys (`radius 14–22 m`, `height 45–85 m`, peak **`+2.5` to `+4.5 m/s`** — balanced with the `0.45×` hydrodynamic vertical scale).
- **Cold Trench Downwellings**: Along steep reef-to-trench drop-off walls (`-2.2` to `-4.0 m/s`).
- **Ocean Jet Currents**: 10–14 toroidally continuous 3D flow tunnels (`length 260–440 m`, `tubeRadius 16–22 m`, speed boost `+55%…+75%`) routed cleanly through open pelagic corridors, kelp alleys, and selected reef arch tunnels (verified obstacle-free at generation time!).

### 5.3 Swept Collision, Displacement-Bounded Substeps & Priority Resolution
- **Displacement-Bounded Substeps**: In addition to the `maxSubstep = 0.05 s` time cap, subdivide each step so horizontal/vertical displacement per substep never exceeds **`maxStepDist = 0.45 m`** (smaller than the thinnest arch lintel/chimney feature radius `>= 2.2 m`), eliminating tunnelling even at `12×` desk playback and max jet-current speed!
- **Swept Segment & Multi-Probe Clearance**:
  - Tests both endpoint multi-probe wingspan disks (using the bank/stroke-aware vertical envelope from §4.1) AND swept segment clearance from `prevPos` to `nextPos` against seabed (+ Near-LOD chord margin), arch pillars/lintels, volcanic chimneys, and seamount spires.
  - Smooth ground-effect buoyancy cushion below `5.5 m` above seabed (reduced smoothly inside arch tunnels so floor lift never pushes the manta upward into an arch lintel!).
- **Explicit Constraint Priority & Safe Fallback**:
  1. Resolve horizontal solid-obstacle deflection (pillars, chimneys, spires) with bounded back-push cap (`-0.60 * speed`) so the manta glides smoothly around obstacles without hovering/freezing.
  2. Resolve vertical constraints in priority order: **arch lintel ceiling** (when inside an arch footprint) and **dynamic surface ceiling (`Y <= -0.5 - verticalHalfExtent`)** vs **seabed hard floor** (since arch tunnels guarantee `>= 18 m` clear height above `max(seabed)`, these constraints are always jointly feasible!).
  3. Final strict safety fallback: if any unexpected overlap persists after iterative resolution, project to the nearest verified clear point along the obstacle normal (never allowing penetration or teleportation).

### 5.4 Independent Free-3D Lifecycle & Resume-on-Return in `RideEngine`
Because `Next World` (`buttonY`) cycles directly `.skyIslands <-> .kelpWorld`, Kelp World maintains **completely independent state** from Sky Islands inside `RideEngine` (never mutating Sky Islands' saved flight position, `wispPhaseOffset`, or `skyVisualClockOrigin`):
- Separate `kelpSwimController`, `kelpSwimState`, `kelpSwimResumedAt`, `kelpVisualClockOrigin`, `kelpWorkoutCueController`, and `kelpWorkoutCueState` (plus `package var kelpWorkoutCue: SkyWorkoutCueState = .default` on `RideRenderSnapshot`, populated alongside `kelpSwim` in both live ticks and `SnapshotRunner.runAt`).
- Cache `RideEngine.ensureKelpOceanField()` by `course.workout.id` (not `courseVersion`) so it matches `KelpWorldRenderer.ensureUploaded` and never regenerates identical terrain on FTP/weight edits.
- Mirror all Sky cue refresh/snap hooks in `RideEngine.swift` (`intensityBias` didSet, `ergControlMode` didSet, `seek`, `skipInterval`) and update the `NEXT:` interval banner road-grade checks (`RideEngine.swift:3071, 3104`) to `visualStyle.usesFree3DNavigation`.
- `visualStyle.didSet` explicitly handles leaving one free-3D world and entering another in the same transition (clearing active cue state of the exited world, leveling bank trim & draining pending bank transitions, recording `resumedAt` for split-tick clamping, and refreshing workout lookahead before the next tick).
- All 4 pause/auto-pause/wait sites call `kelpSwimController.resetCadenceSmoothing()`; `selectWorkout` and `resumeRecoveredRide` call `resetKelpSwimIfActive()` even when currently viewing another world.
- Bank-trim feedback uses a world-appropriate icon (`"airplane"` in Sky Islands, `"bubbles.and.sparkles.fill"` in Kelp World) and never mutates the inactive world's paused controller.

---

## 6. Marine Fauna System (`KelpFauna*`)

### 6.1 Decoupling & Settings Consistency
- Define `KelpFaunaSpecies` and `KelpFaunaDensitySettings` in `RideKelpWorld/KelpFaunaTypes.swift` (leaving the 8,915-line `WildlifeSystem.swift` and `WildlifeSpecies.allCases` untouched!).
- Default every species density to **`0.60`** (matching `SetupSheetView`'s `"Balanced"` preset exact value, alongside `"All Off" (0.0)`, `"Sparse" (0.25)`, and `"Abundant" (1.0)`).
- Persist under `ride.kelpFaunaDensities.v1` in `UserDefaults`.
- Update `SetupSheetView`'s quick presets, `isUniformMatch` highlight check, and active-species summary text to include both land and marine fauna cleanly.

### 6.2 Core Species Roster, Procedural Meshes & O(N) Toroidal Simulation

| Species | Scale | Biome & Depth | Procedural Mesh & Deformation | Deterministic O(N) Locomotion & Clearance |
| --- | --- | --- | --- | --- |
| **Humpback / Blue Whale** (`whale`) | 14–18 m | Pelagic drop-offs & kelp edges (`-18…-68 m`) | Sculpted hydrofoil torso, scalloped pectoral flippers, broad horizontal fluke, throat pleats; `uv.x` = spine `[0…1]` | Deterministic closed toroidal 3D loops (`~2.2 m/s`) validated at spawn for full `18 m` length + `5 m` flipper clearance against seabed, arches (including lintels), chimneys, and surface (`<= -8 m`); GPU vertical fluke pitch wave + gentle avoidance nudge near manta |
| **Reef & Pelagic Shark** (`shark`) | 2.8–4.5 m | Coral rims, kelp edges, drop-offs (`-10…-72 m`) | Fusiform body, swept dorsal fin, pectorals, heterocercal tail, gill slits; `uv.x` = spine `[0…1]` | Deterministic 3D patrol circuits (`~3.4 m/s`) with full-body clearance; GPU lateral S-curve undulation + turn roll; smooth radial veer-off when manta approaches within `14 m` |
| **Schools of Fish** (`fishSchool`) | 0.25–0.45 m (60–120/school, 20–26 schools) | Sunlit kelp alleys, coral arches, pelagic god-rays (`-8…-58 m`) | Diamond/fusiform reef & silver baitfish with forked tail, metallic caustic glint, per-instance hue shift | **Strict O(N)** parametric school-anchor path + deterministic harmonic vortex offsets + smooth radial **manta-parting** via `wrapDelta3D` (`radius 9 m`) with obstacle/seabed clamping per fish (zero O(N²) neighbor loops on `@MainActor`!) |
| **Octopus** (`octopus`) | 1.6–2.4 m span | Coral shelves, kelp boulders, trench ledges (`-16…-85 m`) | Sculpted bulbous mantle, eyes, **8 curved tapering arms** (`extra.y` = arm `0..7`, `extra.z` = length `[0…1]`) | Perched on verified low-slope (`< 22°`) ledges grounded to actual rendered Near-LOD seabed OR boulder/coral support surfaces (culled before `260 m` LOD switch) alternating with short pulsing mid-water hops; GPU 8-arm wave + mantle pulse + chromatophore shift |
| **Squid** (`squid`) | 0.9–1.6 m (shoals of 6–12) | Mid-water pelagic & deep volcanic trenches (`-30…-105 m`) | Torpedo mantle, diamond lateral fins, large eyes, trailing tentacle bundle (`extra.z` = length `[0…1]`) | Deterministic shoal cruise + rhythmic jet-propulsion surge (`vel(t)` analytic integral for zero snap); GPU mantle contraction, fin wave, tentacle ripple, and subtle trench bioluminescent photophores |

### 6.3 Streaming, Fade-In/Out & Deterministic Re-Entry Contract
- **No Pop-In or Stale Re-Entry**: All cruise/orbit/school trajectories are evaluated deterministically as a function of `visualTime` (with bounded local reaction offsets for manta parting/avoidance that decay smoothly back to zero beyond `28 m`). Re-entering a region always yields continuous, live positions matching headless snapshots 1:1!
- **Active Streaming & Smooth Distance Fade**:
  - Simulate and upload instances within `420 m` toroidal distance into triple-buffered shared Metal ring buffers, uploading **camera-shifted** positions (`canonPos + toroidalShiftXZ(canonPos, near: camPos)`) so schools straddling `±1600 m` render and part seamlessly.
  - Apply smooth opacity/scale fade over `340–420 m` (where Beer-Lambert water fog already absorbs `> 90%` of light), eliminating hard culling pops at the streaming boundary.

---

## 7. Underwater Rendering, Metal Contracts & GPU Budget

### 7.1 Explicit `KelpWorldRenderer` Integration Contract
`MetalRideRenderer` retains ownership of shared GPU targets (`hdrMSAATex`, `hdrResolveTex`, `hdrDepthTex`, `hdrDepthResolveTex`, `waterMaskMSAATex`, `waterMaskResolveTex`, `gtao*`, `skyCloudHalfColorTex`, `skyCloudHalfDepthTex`, `activeShadowTex`, TAA/Bloom/Tonemap) and delegates Kelp World through five narrow, explicit methods on `KelpWorldRenderer`:

1. `ensureUploaded(course: Course)` — lazily builds/uploads `KelpOceanField` + chunk/flora/fauna GPU buffers keyed by `course.workout.id` (never rebuilding on FTP/weight changes).
2. `prepareFrame(course:snapshot:aspect:frameDelta:) -> KelpFrameContext` — steps/snaps `MantaRayAnimator`, updates manta vertex ring buffer, computes obstacle-safe `camPos`/`lookTarget`/`forward`/`gazeHorizFwd`/`fovDeg`/`mantaModelMatrix`, steps/snaps `KelpFaunaSimulator` into dynamic ring buffers, and packs `KelpUniforms`.
3. `encodeShadowCascade(encoder:cascadeIndex:spec:cascadeUniforms:frame:densities:)` — encodes underwater shadow casters using standard-Z (`shadowDepthState`, `.lessEqual`).
4. `encodeMainScenePass(encoder:sampleCount:uniforms:frame:shadowTex:densities:)` — encodes Near/Far seabed, arches, chimneys, kelp/coral flora, marine fauna, giant manta ray (`riderAlpha = 0.0`), and fullscreen `KelpSky` last at `z = 0.0` (`.equal` depth test) using Reversed-Z (`worldDepthState`, `.greaterEqual`) and dual color attachments (`.rgba16Float` + `.r8Unorm` `waterMask = 0.0`).
5. `encodePostResolvePass(commandBuffer:postLightingHDRTex:pingPongTargetTex:depthResolveTex:halfColorTex:halfDepthTex:ssInvVPRel:uniforms:frame:quality:enableTAA:taaFrameIndex:) -> MTLTexture` — runs half-res volumetric god-rays (reusing `skyCloudHalfColorTex`/`skyCloudHalfDepthTex` with TAA-jittered `ssInvVPRel` in `High`/`Balanced`, or a dedicated analytic zero-raymarch pipeline in `Quiet` that never reads stale half-res textures), MSAA-aware bilateral composite, and Pass B translucent effects (single-sample `.rgba16Float`, preserving coverage alpha in `.a`), returning the final HDR texture for TAA / Bloom / Tonemap (`lastPostLightingHDRTex`).

In `.kelpWorld`, `MetalRideRenderer.encodeFrame` skips cyclist/Gossamer meshing, land-wildlife stepping, roadside section signs (`!style.usesFree3DNavigation`), and Sky cloud raymarching, passes `farZ = 650.0` to **both** projection and `SSLightingParams.projAndStyle.z`, explicitly assigns `riderUniforms.modelMatrix = frame.mantaModelMatrix`, and skips cyclist jersey/appearance TAA resets (`appearanceChanged`) for `.kelpWorld`.

### 7.2 Explicit Metal Pipeline & Buffer Binding Table
All Kelp shaders live in `Sources/Ride/Resources/Shaders/Kelp*.metal`, appended after `Post.metal` in `RideShaders.fileNames`:

| Stage / Pass | Sample Count & Attachments | Depth State | Buffer Bindings |
| --- | --- | --- | --- |
| **Shadow Pass** (seabed, arches, chimneys, manta, depth-only kelp & fauna) | `1×`, Depth-only (`depth32Float`, `fragmentFunction = nil`) | Standard-Z (`.lessEqual`, `clear = 1.0`, depth clamp) | `vBuf(0)` = `VertexIn`, `vBuf(1)` = `RideUniforms`, `vBuf(2)` = `NatureInstance`/`KelpFaunaInstance` (instanced), `vBuf(3)` = `KelpUniforms` |
| **Main Scene Pass** (seabed, arches, manta, kelp, coral, fauna, `KelpSky`) | Both **`4×` and `2×` MSAA** pipeline sets (`rgba16Float` + `r8Unorm`, `depth32Float`); any alpha-to-coverage pipeline sets `isAlphaToOneEnabled = true` so foliage never writes `< 0.90` alpha | Reversed-Z (`.greaterEqual`, `clear = 0.0`); `KelpSky` uses `.equal`, writes off | `vBuf(0)` = `VertexIn`, `vBuf(1)` = `RideUniforms`, `vBuf(2)` = instance array (instanced), `vBuf(3)` = `KelpUniforms`; `fBuf(0)` = `RideUniforms`, `fBuf(1)` = `KelpUniforms`, `fTex(0)` = shadow map |
| **Post-Resolve Pass A** (Half-Res God-Rays + Full-Res Bilateral Composite) | `1×`, single `rgba16Float` (+ half-res `rgba16Float` & `r32Float` reusing `skyCloudHalf*Tex`, never reading memoryless MSAA targets) | None (fullscreen triangle) | `fBuf(0)` = `KelpGodRayParams` (includes `ssInvVPRel`, `camPos`, `sunDir`, quality rung, TAA frame), `fTex(0..3)` = HDR / resolved depth / half-res color & depth |
| **Post-Resolve Pass B** (Translucent plumes, currents, wingtip bubbles, workout forecast, marine snow) | `1×`, single `rgba16Float` (blend preserves destination `.a` coverage via `destinationAlpha` / `alphaBlendOperation = .add`, `sourceAlphaBlendFactor = .zero`, `destinationAlphaBlendFactor = .one`) | Reversed-Z read-only (`.greaterEqual`, depth writes off against `hdrDepthResolveTex`) | `vBuf(0)` = `VertexIn`, `vBuf(1)` = `RideUniforms`, `vBuf(3)` = `KelpUniforms`; `fBuf(0)` = `RideUniforms`, `fBuf(1)` = `KelpUniforms` |

### 7.3 Underwater Optics, GTAO, TAA & Shadow Cascade Contracts
- **No Double-Scattering or Post-Fog GTAO Muddying**:
  - **Opaque pass** (`KelpWorld.metal` / `KelpFloraAndFauna.metal`) owns baseline Beer-Lambert spectral absorption `exp(-dist * sigmaRGB)` + baseline depth-stratified ambient in-scattering.
  - **God-Ray pass** (`KelpEffects.metal`) adds only **directional sunlit shaft excess** (fast periodic-wave shafts—never 18-cell Voronoi inside the raymarch loop!—modulated by Mie phase toward `sunDir` and depth decay), never re-adding baseline medium fog.
  - **Half-Res Silhouette Safety**: Uses **checkerboard min/max 2×2 depth selection** + depth-aware bilateral upsample + MSAA fractional-alpha edge handling (matching `SkyCloudPasses.metal:44-56, 212-298`) to prevent halos around manta wings and thin kelp stipes.
  - **`Post.metal` (`style == 4`)**: Skips land `waterMask` SSR (`style == 3 || style == 4`), AND fades GTAO smoothly over `viewDist ∈ [28 m, 72 m]` (instead of `195 m`) so GTAO grounds close coral/boulders/chimneys crisply without darkening mid/far Beer-Lambert water haze!
- **TAA Stability Across Toroidal Wraps & Deforming Manta Wings**:
  - Extend `MetalRideRenderer.swift:4308` toroidal wrap compensation to handle `.kelpWorld` using `KelpOceanField.toroidalShiftXZ` (`3200 m` period) for `prevCameraPos`, `prevLookTarget`, and `prevRiderModelMatrix`.
  - Pass `frame.mantaModelMatrix` into `riderUniforms.modelMatrix` for `riderReprojMatrix`, and **repurpose `TAAParams._pad` in both Swift (`MetalRideRenderer.swift:137-143`) and Metal (`Post.metal:10-16`) as `float deformingRiderClip`** (set to `1.0` in `.kelpWorld`, `0.0` otherwise, since `taaResolveFragment` binds only `TAAParams` and not `RideUniforms`). When `deformingRiderClip > 0.5 && isRiderPixel`, `taaResolveFragment` applies tighter neighborhood color clamping / reduced history weight on wingtip pixels so pectoral wingbeat deformation stays crisp without ghosting (while `isAlphaToOneEnabled = true` guarantees kelp/coral pixels are never misclassified as `isRiderPixel`).
- **Underwater Directional Sun & Shadow Cascades**:
  - Sun direction tilted `~28°` off zenith (`sunDir = normalize(0.32, 0.88, -0.35)`): comfortably inside Snell's `48.6°` critical cone, avoids `ShadowCascadeBuilder`'s `up = (0, 1, 0)` zenith degeneracy, and casts dramatic diagonal god-rays & shadows.
  - Dedicated underwater `ShadowCascadeSpec` set (matching `ShadowCascadeBuilder.buildLightVP`'s full parameter set, with `nearZ = 10 m` and Cascade 0 `farZ = 340 m` so a manta near the surface at `-4 m` over a `-132 m` trench floor retains full `>= 150 m` vertical down-sun shadow reach!):
    - Cascade 0 (Near): `halfExtent = 28 m`, `forwardOffset = 14 m`, `splitDist = 36 m`, `lightBackDist = 160 m`, `nearZ = 10 m`, `farZ = 340 m`, casters: seabed, arches, chimneys, manta, nearby kelp/coral/fauna.
    - Cascade 1 (Mid): `halfExtent = 85 m`, `forwardOffset = 55 m`, `splitDist = 120 m`, `lightBackDist = 180 m`, `nearZ = 10 m`, `farZ = 380 m`, casters: seabed, arches, chimneys, kelp, coral, whales, sharks.
    - Cascade 2 (Far): `halfExtent = 210 m`, `forwardOffset = 150 m`, `splitDist = 300 m`, `lightBackDist = 200 m`, `nearZ = 10 m`, `farZ = 460 m`, casters: **only** seabed, arches, chimneys, spires, and whales (excluding thin kelp blades & 35 cm schooling fish).
  - Restrict crisp dual-layer Voronoi caustics to seabed/arches/manta within `< 140 m`, falling back to cheap analytic wave interference on overlapping kelp & distant terrain.

### 7.4 Resource & Performance Budget
- **Measured Metrics** (tracked separately in Phase 5):
  - App launch overhead: minimal (only extra shader source compilation + Kelp pipeline creation; note `SkyCloudVolumes` still bakes at renderer init independently of Kelp World; no new 3D textures baked for Kelp World, and half-res god-rays reuse existing `skyCloudHalf*Tex`).
  - First-switch lazy world build time: **`< 1.8 s`** across seeds.
  - Sustained GPU frame time (target `< 12.0 ms` @ `2880×1720` Retina TAA-on High, `< 7.5 ms` @ `1440×860`; automated `KelpWorldTimingTests` asserts `< max(16.0, forestRetina.minMS * 1.35)` matching `SkyIslandsTimingTests` so CI/warm Macs don't flake).
  - Quality scaling: `High` (4× MSAA, 2048px shadows, 16-step half-res god-rays), `Balanced` (2× MSAA, 1024px shadows, 10-step half-res god-rays), `Quiet` (2× MSAA, 1024px shadows, GTAO off, analytic zero-raymarch god-rays).

---

## 8. UI, Input, Persistence & CLI Integration

- **`VisualStyle.kelpWorld = 4`**:
  - Title: `"Kelp World"`, Subtitle: `"Sunlit kelp forests, coral reefs & volcanic vents — glide as a giant manta ray"`, Icon: `"bubbles.and.sparkles.fill"`, Shortcut: `"5"`, Accent: teal-emerald (`Color(red: 0.10, green: 0.72, blue: 0.64)`).
  - `var usesFree3DNavigation: Bool { self == .skyIslands || self == .kelpWorld }` (used for road-sign suppression, road-grade replacement in `IntervalBannerHUD` / Minimal HUD / `NEXT:` banner in `RideEngine.swift:3071, 3104`, bank-trim steering enablement, and free-3D cadence guidance).
- **`TopControlBar` Width Safety (`960 × 620` minimum window, addressed in Phase 1)**:
  - At `960 px` minimum window width, 5 full-title world pills alongside Workout/Transport/Freeze/Finish/Trainer/Settings/Eye buttons will clip. Implement a compact world-pill fallback for narrow window widths (e.g., icon-only inactive world pills with tooltip/accessibility label when `hostWindowSize.width < 1140`) in Phase 1 when `.kelpWorld` is added.
- **Zwift Click (`ZwiftClickController.swift`)**:
  - Add `case worldKelpWorld` (`"World: Kelp World"`, short `"Kelp"`, icon `"bubbles.and.sparkles.fill"`).
  - Update `ZwiftClickTests` world-cycle assertions (forward wrap, reverse wrap, and frozen-state guard).
- **HUD (`KelpHUDViews.swift`)**:
  - `KelpSwimVariometerHUD`: Depth below surface (`-24m`), vertical rate (`+1.8 m/s` / `-1.4 m/s` / `GLIDE`), active badges (`VENT`, `CURRENT ×1.6`, `SHEAR`), and bank trim (`L 20° / LEVEL / R 20°`).
- **Settings (`SetupSheetView.swift`)**:
  - Update Sky-only copy for Preferred Cadence, Standing Cadence Threshold, and Currents Visibility (`SetupSheetView.swift:334, 358, 959, 996`) to cover both Sky Islands and Kelp World.
  - Add **"Marine Life"** sliders (Whales, Sharks, Fish Schools, Octopuses, Squid) backed by `engine.kelpFaunaDensities`, keeping SwiftUI bodies split into `KelpWorldSettingsSection` with explicit typed `let` constants.
- **CLI Snapshots (`SnapshotRunner` in `RideMain.swift`)**:
  - Support `--snapshot-at kelp ...` (`"kelp"`, `"kelpworld"`, `"kelp_world"`) in `SnapshotRunner.runAt`, passing `kelpSwim: engine.kelpSwimState`, `kelpWorkoutCue: engine.kelpWorkoutCueState`, and `kelpFaunaDensities: engine.kelpFaunaDensities`.
  - Add deterministic multi-pose visual-tour fixtures (kelp alley, coral arch swim-through, volcanic vent trench, close manta bank/stroke phases, marine fauna encounters) in `KelpWorldRenderTests` since `--snapshot-at` runs paused at zero cadence.

---

## 9. Phased Implementation Roadmap & Verification

Each phase ends with a clean full `./scripts/test.sh` pass and paired code reviews:

### Phase 1: Target Scaffolding, Underwater Optics, Toroidal Seabed & Core Swim Loop
- Extract `Free3DCadenceCurve.swift` in `RideWorld`; create `RideKelpWorld` target in `Package.swift`; verify `scripts/type_check_time.py` and `scripts/run.sh --build-only`.
- Add `VisualStyle.kelpWorld = 4`, `ClickAction.worldKelpWorld`, shortcut `"5"`, `SnapshotRunner` `"kelp"` wiring, `package` snapshot/engine properties (`kelpSwim`, `kelpWorkoutCue`, `kelpFaunaDensities`), independent Kelp lifecycle/resume/clock/cue state in `RideEngine` (cached by `course.workout.id`), `KelpSwimVariometerHUD`, and the narrow-window compact `TopControlBar` world-pill fallback (`960 × 620`).
- Implement `KelpOceanField` (periodic `3200×3200 m` 4-biome seabed + opening vista), `KelpTerrainMeshBuilder` (`16×16` Near/Far LOD chunks with error-bounded transition skirts + hysteresis + magma fissures), `KelpCommon.metal`, `KelpSky.metal`, `KelpWorld.metal`, `Post.metal` (SSR skip + underwater GTAO distance fade), and `KelpWorldRenderer.swift` (both 4× and 2× MSAA pipelines + `3200 m` TAA wrap).
- **Tests**: `KelpOceanFieldTests` (periodicity, watertight borders, LOD skirt coverage), `KelpResumeAndLifecycleTests` (including `.skyIslands <-> .kelpWorld` direct switches, held-button switches, 12× late taps, reset while inactive), `ZwiftClickTests` updates, shader compile + pipeline instantiation + initial Metal render tests.

### Phase 2: Giant Manta Ray Avatar, Freestanding Reef Arches, Chimneys & Currents
- Implement `MantaRayAnimator` (sub-harmonic traveling-wave beat + deterministic offline `snapPose`) + `MantaRayMeshBuilder` + deforming-wing TAA stability tuning.
- Add freestanding **coral/limestone swim-through arches** (over authored low channels, `>= 18 m` clear height above `max(seabed)`, `>= 18 m` obstacle separation) and **volcanic black-smoker chimneys** to `KelpOceanField` & `KelpTerrainMeshBuilder`.
- Add **hydrothermal updrafts**, **cold downwellings**, **ocean jet currents**, **manta wingtip bubble trails**, and **25 s ahead-of-nose workout forecast current** (`KelpEffects.metal` Pass B).
- Implement full displacement-bounded (`<= 0.45 m`) swept clearance with bank/stroke-aware manta envelope + priority resolution + `computeKelpChaseCamera` sphere sweep & post-smoothing safety clamp.
- **Tests**: `KelpSwimPhysicsTests` (transformed manta vertex-vs-envelope parity across torso, wings, AND whip tail, arch mesh-vs-SDF tunnel parity, 360° multi-seed soak with zero clipping/tunnelling, camera obstacle/tail clearance & offline determinism, sub-harmonic stroke bounds across `0…140 RPM`, multi-frame deforming-wing TAA clip & toroidal wrap test).

### Phase 3: Giant Kelp Forests, Coral Reefs & Volumetric Underwater God-Rays
- Implement `KelpFloraMeshBuilder` (3 giant kelp variants, bull kelp, table/staghorn/brain corals, sponges, sea fans, tube worms) grounded to Near-LOD triangles + per-chunk toroidal slices.
- Implement `KelpFloraAndFauna.metal` kelp swell (`canonPos`) + toroidal manta-wake parting (matched in shadow pass) + depth-only kelp shadows (Cascades 0–1 only) + `isAlphaToOneEnabled = true`.
- Implement `KelpEffects.metal` Pass A (half-res periodic-wave volumetric god-rays with checkerboard min/max depth + MSAA-aware bilateral composite) + drifting camera-local marine snow.
- **Tests**: Multi-seed Near-LOD flora grounding tests, manta-wake parting across `±1600 m` seam, god-ray edge-halo & quality-preset (`High`/`Balanced`/`Quiet`) Metal render tests.

### Phase 4: Marine Fauna Ecosystem
- Implement `KelpFaunaTypes.swift`, `KelpPelagicFaunaMeshes.swift` (whale, shark, fish), `KelpCephalopodMeshes.swift` (8-armed octopus, squid), and `KelpFaunaSimulator.swift` (O(N) deterministic toroidal simulation, smooth `340–420 m` fade, camera-shifted uploads, manta fish-parting, Near-LOD/coral-support octopus grounding).
- Add GPU vertex deformation, countershading/caustics/chromatophore/photophore shading, and shadow pass in `KelpFloraAndFauna.metal`.
- Wire `kelpFaunaDensities` persistence + `SetupSheetView` Marine Life sliders, quick-preset matching, active-species summary, and updated Sky+Kelp Settings copy.
- **Tests**: `KelpFaunaTests` (spawn validation, full-body animated clearance including whales & arch lintels, octopus support grounding, fish-school parting across `±1600 m`, activation-boundary continuity, hermetic `UserDefaults` persistence) + Metal fauna render snapshots.

### Phase 5: Visual Tour, Layout Check & GPU Timing Verification
- Add `KelpWorldTimingTests` (isolated `*TimingTests` class measuring world build time `< 1.8 s`, Retina `2880×1720` TAA-on GPU time `< max(16.0, forestRetina.minMS * 1.35)` targeting `< 12.0 ms`, and `1440×860` across kelp, coral arch, volcanic trench, and dense-fauna poses).
- Verify `TopControlBar` layout at `960 × 620` minimum window width, all 3 quality presets, `renderScale`, TAA wing stability, and full `./scripts/test.sh` Swift type-check pass.
- Capture and inspect deterministic hero visual snapshots across all 4 biomes, fauna encounters, and HUD states.

---

## 10. Key Technical Risks & Mitigations

| Risk | Concrete Mitigation |
| --- | --- |
| **Banked/flapping manta wings clipping rock or arch roofs** | Bank/pitch/stroke-aware vertical clearance envelope + transformed-vertex unit test against the physics envelope + displacement-bounded (`<= 0.45 m`) swept substeps. |
| **Chase camera clipping arch lintels, chimneys, or whip tail** | Toroidal `0.85 m` sphere sweep from manta to desired camera against all solid geometry + surface wave-crest clamp + `>= 5.2 m` standoff + strict post-smoothing clamp. |
| **Arch heightfield conflict or mesh-vs-SDF drift** | Freestanding arches over authored low channels (`>= 18 m` clear above `max(seabed)`), analytical radii include displacement + coral + chord margin, verified by triangle-vs-tunnel parity tests. |
| **Near/Far LOD cracks or flora floating at `260 m` seam** | Per-edge error-bounded transition skirts + `25 m` LOD hysteresis; flora grounded to Near-LOD triangles and culled strictly inside Near range. |
| **TAA ghosting on flapping wings & flashes across `±1600 m` wrap** | `3200 m` toroidal TAA compensation in `MetalRideRenderer`, manta `modelMatrix` reprojection + tighter wing variance clipping, `isAlphaToOneEnabled = true` on foliage pipelines, preserved coverage alpha across god-ray & translucent passes. |
| **Post-fog GTAO halos & god-ray double-scattering** | Opaque pass owns baseline Beer-Lambert scatter; god-rays add only directional shaft excess with checkerboard min/max bilateral upsample; `Post.metal` fades GTAO over `28–72 m` in `.kelpWorld`. |
| **Shallow-reef vertical twitchiness** | Reuse pure `Free3DCadenceCurve` for identical deadband/standing feel, scaled `0.45×` hydrodynamically (`+4.5 / -3.8 m/s`) with matching `+2.5…+4.5 m/s` vent updrafts. |
| **Build-time & GPU regressions** | >90% of code isolated in `RideKelpWorld` target + `KelpWorldRenderer.swift`; `package` access; `< 900`-line files; depth-only kelp shadows excluded from Cascade 2; periodic-wave god-rays (no Voronoi in raymarch); guarded by `KelpWorldTimingTests` & `./scripts/test.sh`. |
