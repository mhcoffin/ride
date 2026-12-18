import SwiftUI

public struct QuickWorkoutBuilderView: View {
    @ObservedObject var engine: RideEngine
    var onLoaded: () -> Void

    @State private var workoutName: String = "Today's TR Workout"
    @State private var shorthandText: String = """
    Warmup: 8m 50-75%
    Easy: 2m 50%
    3x (10m 90%, 3m 45%)
    Cooldown: 5m 55-40%
    """

    public init(engine: RideEngine, onLoaded: @escaping () -> Void) {
        self.engine = engine
        self.onLoaded = onLoaded
    }

    private var parseResult: Result<Workout, Error> {
        Result {
            try WorkoutShorthandParser.parseShorthand(shorthandText, name: workoutName, ftp: engine.ftp)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Name & Quick Templates
            HStack(spacing: 10) {
                TextField("Workout Name", text: $workoutName)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)

                Menu("Templates") {
                    Button("Sweet Spot (3×10m @ 90%)") {
                        workoutName = "Sweet Spot 3×10"
                        shorthandText = """
                        Warmup: 8m 50-75%
                        Easy: 2m 50%
                        3x (10m 90%, 3m 45%)
                        Cooldown: 5m 55-40%
                        """
                    }
                    Button("VO2 Max (6×2m @ 118%)") {
                        workoutName = "VO2 Max 6×2"
                        shorthandText = """
                        Warmup: 8m 45-78%
                        Opener: 1m 105%
                        Recovery: 3m 45%
                        6x (2m 118% @98rpm, 2:30 42%)
                        Cooldown: 5m 50-38%
                        """
                    }
                    Button("Threshold Over-Unders") {
                        workoutName = "Over-Unders"
                        shorthandText = """
                        Warmup: 8m 50-80%
                        2x (2m 95%, 1m 106%, 2m 95%, 1m 108%, 2m 95%, 4m 42%)
                        Cooldown: 5m 52-38%
                        """
                    }
                    Button("Endurance Cruise (45m)") {
                        workoutName = "Endurance Cruise"
                        shorthandText = """
                        Warmup: 5m 50-65%
                        15m 68%
                        10m 74%
                        10m 65%
                        Cooldown: 5m 55-40%
                        """
                    }
                }
                .fixedSize()
            }

            // Syntax helper strip
            Text("Syntax: `10m 50-75%` (ramp) · `3x (10m 90%, 3m 45%)` (repeats) · `90s 115%` · `2:30 240w` · `@95rpm` · or paste raw TR JSON")
                .font(.caption)
                .foregroundStyle(.secondary)

            // Editor
            TextEditor(text: $shorthandText)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )
                .frame(minHeight: 145)

            // Live Course & Power Preview
            switch parseResult {
            case .success(let previewWorkout):
                let previewCourse = CourseGenerator.generate(
                    from: previewWorkout,
                    ftp: engine.ftp,
                    riderWeightKg: engine.riderWeightKg,
                    drivetrain: engine.drivetrainPreset
                )
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Live Course Preview", systemImage: "mountain.2.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(formatTime(previewWorkout.totalDuration)) · \(previewWorkout.intervals.count) steps · +\(Int(previewCourse.totalElevationGain.rounded()))m climb")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    LiveCoursePreviewCanvas(workout: previewWorkout, course: previewCourse)
                        .frame(height: 86)

                    HStack {
                        Spacer()
                        Button {
                            engine.addAndSelectWorkout(previewWorkout, persist: true)
                            onLoaded()
                        } label: {
                            Label("Generate Course & Ride", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }

            case .failure(let error):
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(18)
    }
}

private struct LiveCoursePreviewCanvas: View {
    let workout: Workout
    let course: Course

    var body: some View {
        Canvas { context, size in
            let pad: CGFloat = 8
            let w = max(1, size.width - pad * 2)
            let h = max(1, size.height - pad * 2)
            let total = max(1, workout.totalDuration)
            let maxP = max(1.25, workout.maxPowerFraction * 1.08)

            // Power blocks
            var cursor: TimeInterval = 0
            for interval in workout.intervals {
                let x0 = pad + CGFloat(cursor / total) * w
                let x1 = pad + CGFloat((cursor + interval.duration) / total) * w
                let h0 = CGFloat(interval.startPowerFraction / maxP) * h
                let h1 = CGFloat(interval.endPowerFraction / maxP) * h
                var p = Path()
                p.move(to: CGPoint(x: x0, y: pad + h))
                p.addLine(to: CGPoint(x: x0, y: pad + h - h0))
                p.addLine(to: CGPoint(x: x1, y: pad + h - h1))
                p.addLine(to: CGPoint(x: x1, y: pad + h))
                p.closeSubpath()
                context.fill(p, with: .color(interval.zone.swiftUIColor.opacity(0.68)))
                cursor += interval.duration
            }

            // Overlaid generated elevation profile
            let span = max(10.0, course.maxElevation - course.minElevation)
            var elev = Path()
            var started = false
            let step = max(1, course.samples.count / 160)
            for idx in stride(from: 0, to: course.samples.count, by: step) {
                let s = course.samples[idx]
                if s.time > total { break }
                let x = pad + CGFloat(s.time / total) * w
                let norm = (s.physicalElevation - course.minElevation) / span
                let y = pad + h - CGFloat(norm) * (h * 0.82) - h * 0.1
                if !started {
                    elev.move(to: CGPoint(x: x, y: y))
                    started = true
                } else {
                    elev.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(elev, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.14), lineWidth: 1))
    }
}
