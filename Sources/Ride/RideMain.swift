import SwiftUI
import AppKit

/// Everything the app does at launch, called by the `RideApp` executable target.
package enum RideMain {
    @MainActor package static func run() {
        // Check for CLI TrainerRoad JSON parse check: `Ride --parse-tr <path>`
        if let flagIdx = CommandLine.arguments.firstIndex(of: "--parse-tr"),
           flagIdx + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[flagIdx + 1]
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: path))
                let w = try WorkoutShorthandParser.parseTrainerRoadJSON(data)
                print("Workout: \(w.name) | \(formatTime(w.totalDuration)) | \(w.intervals.count) intervals")
                for (i, iv) in w.intervals.enumerated() {
                    let p0 = Int((iv.startPowerFraction * 100).rounded())
                    let p1 = Int((iv.endPowerFraction * 100).rounded())
                    let pStr = p0 == p1 ? "\(p0)%" : "\(p0)%->\(p1)%"
                    print("  \(i + 1). \(iv.name) | \(formatTime(iv.duration)) | \(pStr) FTP")
                }
                exit(0)
            } catch {
                fputs("Parse error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        // Check for single-scene/sequence debug capture: `Ride --snapshot-at <style> <elapsedSec> <outputDir> [frameCount] [visualTime]`
        if let flagIdx = CommandLine.arguments.firstIndex(of: "--snapshot-at") {
            guard flagIdx + 3 < CommandLine.arguments.count else {
                fputs("Usage: Ride --snapshot-at <style> <elapsedSec> <outputDir> [frameCount] [visualTime]\n", stderr)
                exit(1)
            }
            let styleArg = CommandLine.arguments[flagIdx + 1]
            let elapsedArg = Double(CommandLine.arguments[flagIdx + 2]) ?? 143.0
            let outDir = CommandLine.arguments[flagIdx + 3]
            let frameCount = (flagIdx + 4 < CommandLine.arguments.count) ? (Int(CommandLine.arguments[flagIdx + 4]) ?? 1) : 1
            let startVisualTime = (flagIdx + 5 < CommandLine.arguments.count) ? (Double(CommandLine.arguments[flagIdx + 5]) ?? 12.0) : 12.0
            MainActor.assumeIsolated {
                SnapshotRunner.runAt(styleName: styleArg, elapsed: elapsedArg, outputDirectory: outDir, frameCount: frameCount, startVisualTime: startVisualTime)
            }
            exit(0)
        }

        // Check for headless Metal snapshot mode: `Ride --snapshot <output-dir>`
        if let flagIdx = CommandLine.arguments.firstIndex(of: "--snapshot") {
            let outDir: String
            if flagIdx + 1 < CommandLine.arguments.count {
                outDir = CommandLine.arguments[flagIdx + 1]
            } else {
                outDir = FileManager.default.currentDirectoryPath
            }
            MainActor.assumeIsolated {
                SnapshotRunner.run(outputDirectory: outDir)
            }
            exit(0)
        } else {
            if case .failure(let error) = RideShaders.bundled {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                MainActor.assumeIsolated {
                    NSApplication.shared.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.alertStyle = .critical
                    alert.messageText = "Ride can’t start"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
                exit(1)
            }
            RideGUIApp.main()
        }
    }
}

struct RideGUIApp: App {
    @StateObject private var engine = RideEngine(workout: .arcadeShowcase, startPlaying: false, persistTrainerMode: true)
    @StateObject private var updater = AppUpdater()
    @StateObject private var strava = StravaUploader()
    @State private var showUpdateSheet = false
    @State private var showFinishSheet = false

    init() {
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        WindowGroup("Ride") {
            ContentView(
                engine: engine,
                updater: updater,
                strava: strava,
                showUpdateSheet: $showUpdateSheet,
                showFinishSheet: $showFinishSheet
            )
            .onOpenURL { url in
                engine.handleIncomingURL(url)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    guard !engine.isFrozen, !engine.clickActivation.isPresented, !showFinishSheet else { return }
                    showUpdateSheet = true
                    updater.checkForUpdates(userInitiated: true)
                }
                .disabled(engine.isFrozen || showFinishSheet)

                Divider()

                Button("Finish & Save Ride…") {
                    guard !engine.isFrozen, !engine.clickActivation.isPresented, !showUpdateSheet else { return }
                    showFinishSheet = true
                }
                .disabled(engine.isFrozen || showUpdateSheet)
            }
        }
    }
}

@MainActor
enum SnapshotRunner {
    static func run(outputDirectory: String) {
        let dirURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        guard let renderer = MetalRideRenderer(engine: nil) else {
            fputs("Error: Could not initialize Metal renderer.\n", stderr)
            exit(1)
        }

        let workout = Workout.arcadeShowcase
        let course = CourseGenerator.generate(from: workout)

        let alpineTerrain = AlpineHighTerrain.generate(for: course)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        // Find exact timestamp approaching the first scenic bridge crossing (~30m ahead), glacial tarn, and wildlife encounters
        func timeForDistance(_ targetDist: Double) -> TimeInterval {
            for s in course.samples where s.distance >= targetDist {
                return s.time
            }
            return 120.0
        }
        let bridgeApproachTime: TimeInterval = alpineTerrain.bridgeCrossings.first.map {
            timeForDistance(max(20.0, Double($0.courseDist) - 30.0))
        } ?? 150.0
        let tarnApproachTime: TimeInterval = alpineTerrain.tarns.first.map {
            timeForDistance(max(20.0, Double($0.courseDist) - 36.0))
        } ?? 200.0
        let dinoApproachTime: TimeInterval = alpineData.wildlife.instances[.brachiosaurus]?.first.map {
            timeForDistance(max(25.0, Double($0.motionParams.w) - 34.0))
        } ?? 180.0
        let triceratopsApproachTime: TimeInterval = alpineData.wildlife.instances[.triceratops]?.first.map {
            timeForDistance(max(25.0, Double($0.motionParams.w) - 24.0))
        } ?? 210.0
        let stagApproachTime: TimeInterval = alpineData.wildlife.instances[.stag]?.dropFirst().first.map {
            timeForDistance(max(25.0, Double($0.motionParams.w) - 22.0))
        } ?? 160.0
        let bearApproachTime: TimeInterval = alpineData.wildlife.instances[.bear]?.first.map {
            timeForDistance(max(25.0, Double($0.motionParams.w) - 22.0))
        } ?? 240.0
        let steadySignApproachTime: TimeInterval = course.gates.first(where: { !$0.isFinish && !$0.isRamp && $0.time >= 200.0 }).map {
            timeForDistance(max(10.0, $0.distance - 15.0))
        } ?? 267.0
        let rampSignApproachTime: TimeInterval = course.gates.first(where: { $0.isRamp }).map {
            timeForDistance(max(10.0, $0.distance - 15.0))
        } ?? 542.0

        let preview = makeIsolatedPreviewContext()
        defer { preview.cleanup() }

        // Pick dramatic moments along the Showcase workout:
        // t = 258s -> climbing the Threshold Pass approaching the Summit Kicker gate (+8-11% climb!)
        // t = 335s -> flying down the Alpine Descent (-4% downhill!)
        let shots: [(filename: String, style: VisualStyle, time: TimeInterval, cadence: Double?, visualTime: Double, wildlifeDensity: Double, isPaused: Bool, markerStyle: SectionMarkerStyle, ergMode: ErgControlMode, effort: Double)] = [
            ("forest_valley_climb.png", .forestValley, 258.0, 91.0, 12.22, 0.85, false, .roadSign, .strictERG, 1.0),
            ("forest_valley_standing.png", .forestValley, 278.0, 42.0, 12.35, 0.85, false, .roadSign, .strictERG, 1.0),
            ("forest_valley_descent.png", .forestValley, 335.0, 84.0, 12.4, 0.85, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_climb.png", .alpineHigh, 258.0, 91.0, 12.22, 0.85, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_descent.png", .alpineHigh, 335.0, 84.0, 12.4, 0.85, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_bridge.png", .alpineHigh, bridgeApproachTime, 88.0, 12.4, 0.90, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_tarn.png", .alpineHigh, tarnApproachTime, 86.0, 12.4, 0.90, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_brachiosaurus.png", .alpineHigh, dinoApproachTime, 86.0, 12.4, 0.95, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_triceratops.png", .alpineHigh, triceratopsApproachTime, 88.0, 12.4, 0.95, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_stag.png", .alpineHigh, stagApproachTime, 88.0, 12.4, 0.95, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_bear.png", .alpineHigh, bearApproachTime, 88.0, 12.4, 0.95, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_paused.png", .alpineHigh, bearApproachTime, 0.0, 13.8, 0.95, true, .roadSign, .strictERG, 1.0),
            ("alpine_high_sign_steady.png", .alpineHigh, steadySignApproachTime, 92.0, 12.4, 0.80, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_sign_ramp.png", .alpineHigh, rampSignApproachTime, 96.0, 12.4, 0.80, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_extended_ride.png", .alpineHigh, workout.totalDuration + 42.0, 82.0, 12.4, 0.85, false, .roadSign, .strictERG, 1.0),
            ("alpine_high_soft_erg_punch.png", .alpineHigh, steadySignApproachTime, 98.0, 12.4, 0.85, false, .roadSign, .softERG, 1.35)
        ]

        let width = 1440
        let height = 860

        for shot in shots {
            let engine = preview.makeEngine(workout: workout)
            engine.visualStyle = shot.style
            engine.wildlifeDensities = .uniform(shot.wildlifeDensity)
            engine.sectionMarkerStyle = shot.markerStyle
            engine.ergControlMode = shot.ergMode
            engine.simulatedEffortMultiplier = shot.effort
            engine.seek(to: shot.time)
            let sample = course.sample(atTime: shot.time)
            let cad = shot.cadence ?? (sample.powerFraction > 1.0 ? 96 : (sample.powerFraction < 0.55 ? 82 : 91))
            engine.snapSimulatedTelemetryToTarget(cadenceOverride: cad)
            if shot.isPaused {
                engine.togglePlayPause()
                engine.injectTelemetryForTesting(TrainerTelemetry(watts: 0, cadenceRPM: 0, heartRateBPM: 118, timestamp: Date()))
            }
            let snap = RideRenderSnapshot(
                elapsed: shot.time,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: shot.isPaused ? 0.0 : (shot.ergMode == .softERG ? engine.currentSpeedKmh / 3.6 : sample.speed),
                targetWatts: engine.targetWatts,
                actualWatts: shot.isPaused ? 0.0 : engine.currentWatts,
                ftp: engine.ftp,
                cadenceRPM: shot.isPaused ? 0.0 : cad,
                zone: sample.zone,
                style: shot.style,
                isPaused: shot.isPaused,
                visualTime: shot.visualTime,
                wildlifeDensities: engine.wildlifeDensities,
                sectionMarkerStyle: shot.markerStyle,
                ergControlMode: shot.ergMode,
                intensityBias: engine.intensityBias,
                skyFlight: engine.skyFlightState,
                skyWorkoutCue: engine.skyWorkoutCueState,
                kelpSwim: engine.kelpSwimState,
                kelpWorkoutCue: engine.kelpWorkoutCueState,
                kelpFaunaDensities: engine.kelpFaunaDensities
            )

            guard let metalImage = renderer.renderSnapshot(course: course, snapshot: snap, width: width, height: height) else {
                fputs("Failed to render \(shot.filename)\n", stderr)
                continue
            }

            // Composite live SwiftUI HUD on top of the exact Metal render!
            let composed = compositeHUD(metalImage: metalImage, engine: engine, size: CGSize(width: width, height: height)) ?? metalImage

            let fileURL = dirURL.appendingPathComponent(shot.filename)
            if let tiff = composed.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                do {
                    try png.write(to: fileURL)
                    print("Wrote \(fileURL.path)")
                } catch {
                    fputs("Failed writing \(fileURL.path): \(error)\n", stderr)
                }
            }
        }
    }

    static func runAt(styleName: String, elapsed: TimeInterval, outputDirectory: String, frameCount: Int, startVisualTime: Double = 12.0) {
        let dirURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        guard let renderer = MetalRideRenderer(engine: nil) else {
            fputs("Error: Could not initialize Metal renderer.\n", stderr)
            exit(1)
        }
        let style: VisualStyle = switch styleName.lowercased() {
        case "forest", "forestvalley", "forest_valley": .forestValley
        case "alpine", "alpinehigh", "alpine_high": .alpineHigh
        case "river", "rivervalley", "river_valley": .riverValley
        case "sky", "skyislands", "sky_islands": .skyIslands
        case "kelp", "kelpworld", "kelp_world": .kelpWorld
        default: .alpineHigh
        }

        let preview = makeIsolatedPreviewContext()
        defer { preview.cleanup() }

        let workout = Workout.arcadeShowcase
        let engine = preview.makeEngine(workout: workout)
        let course = engine.course
        let sample = course.sample(atTime: elapsed)
        engine.visualStyle = style
        engine.wildlifeDensities = .uniform(0.85)
        engine.sectionMarkerStyle = .roadSign
        engine.ergControlMode = .strictERG
        engine.seek(to: elapsed)
        engine.togglePlayPause()
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 0, cadenceRPM: 0, heartRateBPM: 118, timestamp: Date()))

        let width = 1440
        let height = 860
        let count = max(1, min(frameCount, 24))
        for f in 0..<count {
            let vTime = startVisualTime + Double(f) * 0.20
            let snap = RideRenderSnapshot(
                elapsed: elapsed,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 0.0,
                targetWatts: engine.targetWatts,
                actualWatts: 0.0,
                ftp: engine.ftp,
                cadenceRPM: 0.0,
                zone: sample.zone,
                style: style,
                isPaused: true,
                visualTime: vTime,
                wildlifeDensities: engine.wildlifeDensities,
                sectionMarkerStyle: .roadSign,
                ergControlMode: .strictERG,
                intensityBias: engine.intensityBias,
                skyFlight: engine.skyFlightState,
                skyWorkoutCue: engine.skyWorkoutCueState,
                kelpSwim: engine.kelpSwimState,
                kelpWorkoutCue: engine.kelpWorkoutCueState,
                kelpFaunaDensities: engine.kelpFaunaDensities
            )
            guard let metalImage = renderer.renderSnapshot(course: course, snapshot: snap, width: width, height: height) else { continue }
            let fileURL = dirURL.appendingPathComponent(String(format: "shot_%@_%03d_f%02d.png", styleName, Int(elapsed), f))
            if let tiff = metalImage.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: fileURL)
                print("Wrote \(fileURL.path)")
            }
        }
    }

    private struct IsolatedPreviewContext {
        let suiteName: String
        let userDefaults: UserDefaults
        let tempRoot: URL

        @MainActor
        func makeEngine(workout: Workout) -> RideEngine {
            let recorder = ActivityRecorder(
                activitiesDirectory: tempRoot.appendingPathComponent("Activities", isDirectory: true),
                iCloudMirrorDirectory: nil
            )
            return RideEngine(
                workout: workout,
                loadPersistedCustomJersey: false,
                activityRecorder: recorder,
                bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: userDefaults, persistRememberedDevices: false),
                userDefaults: userDefaults,
                appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
            )
        }

        func cleanup() {
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    private static func makeIsolatedPreviewContext() -> IsolatedPreviewContext {
        let suiteName = "com.ride.preview.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fputs("Error: Could not initialize isolated preview UserDefaults suite '\(suiteName)'.\n", stderr)
            exit(1)
        }
        defaults.removePersistentDomain(forName: suiteName)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-preview-\(UUID().uuidString)", isDirectory: true)
        return IsolatedPreviewContext(suiteName: suiteName, userDefaults: defaults, tempRoot: tempRoot)
    }

    private static func compositeHUD(metalImage: NSImage, engine: RideEngine, size: CGSize) -> NSImage? {
        let view = ZStack {
            Image(nsImage: metalImage)
                .resizable()
                .frame(width: size.width, height: size.height)

            VStack(spacing: 12) {
                TopControlBar(engine: engine, showSetupSheet: .constant(false))
                IntervalBannerHUD(engine: engine)
                Spacer()
                VStack(spacing: 10) {
                    PowerAndMetricsHUD(engine: engine)
                    WorkoutProfileView(engine: engine, height: 68)
                }
            }
            .padding(18)
        }
        .frame(width: size.width, height: size.height)
        .colorScheme(.dark)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        return renderer.nsImage
    }
}
