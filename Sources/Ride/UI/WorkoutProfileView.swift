import SwiftUI

public struct WorkoutProfileView: View {
    @ObservedObject var engine: RideEngine
    var height: CGFloat = 68

    public init(engine: RideEngine, height: CGFloat = 68) {
        self.engine = engine
        self.height = height
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                // Translucent dark backdrop
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.black.opacity(0.48))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                    )

                Canvas { context, size in
                    let padX: CGFloat = 8
                    let padY: CGFloat = 8
                    let drawW = max(1, size.width - padX * 2)
                    let drawH = max(1, size.height - padY * 2)
                    let totalDur = max(1, engine.currentWorkout.totalDuration)
                    let bias = engine.intensityBias
                    let ftp = max(1.0, engine.ftp)
                    let maxP = max(1.25, engine.currentWorkout.maxPowerFraction * bias * 1.08)
                    let yBottom = padY + drawH

                    // 1. Draw TrainerRoad-style target power interval blocks (scaled with intensity bias)
                    let progressTime = engine.timelineProgressTime
                    var cursor: TimeInterval = 0
                    for interval in engine.currentWorkout.intervals {
                        let x0 = padX + CGFloat(cursor / totalDur) * drawW
                        let x1 = padX + CGFloat((cursor + interval.duration) / totalDur) * drawW
                        let h0 = CGFloat((interval.startPowerFraction * bias) / maxP) * drawH
                        let h1 = CGFloat((interval.endPowerFraction * bias) / maxP) * drawH

                        var path = Path()
                        path.move(to: CGPoint(x: x0, y: yBottom))
                        path.addLine(to: CGPoint(x: x0, y: yBottom - h0))
                        path.addLine(to: CGPoint(x: x1, y: yBottom - h1))
                        path.addLine(to: CGPoint(x: x1, y: yBottom))
                        path.closeSubpath()

                        let isPast = (cursor + interval.duration) <= progressTime
                        let zoneColor = interval.zone.swiftUIColor
                        context.fill(path, with: .color(zoneColor.opacity(isPast ? 0.34 : 0.72)))
                        context.stroke(path, with: .color(zoneColor.opacity(0.88)), lineWidth: 0.75)

                        cursor += interval.duration
                    }

                    // 2. Subtle generated course elevation profile curve in background
                    let course = engine.course
                    let elevSpan = max(10.0, course.maxElevation - course.minElevation)
                    var elevPath = Path()
                    var startedElev = false
                    let step = max(1, course.samples.count / 180)
                    for idx in stride(from: 0, to: course.samples.count, by: step) {
                        let s = course.samples[idx]
                        if s.time > totalDur { break }
                        let x = padX + CGFloat(s.time / totalDur) * drawW
                        let normY = (s.physicalElevation - course.minElevation) / elevSpan
                        let y = yBottom - CGFloat(normY) * (drawH * 0.85) - drawH * 0.08
                        if !startedElev {
                            elevPath.move(to: CGPoint(x: x, y: y))
                            startedElev = true
                        } else {
                            elevPath.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    context.stroke(
                        elevPath,
                        with: .color(.white.opacity(0.32)),
                        style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round, dash: [4, 3])
                    )

                    // 3. Overlay live actual power trace (gold/yellow polyline aligned to the same %FTP scale)
                    let segments = Self.buildActualPowerSegments(
                        trace: engine.activityRecorder.livePowerTrace,
                        totalDuration: totalDur,
                        ftp: ftp,
                        maxPowerFraction: maxP,
                        padX: padX,
                        drawWidth: drawW,
                        yBottom: yBottom,
                        drawHeight: drawH
                    )
                    if !segments.isEmpty {
                        var powerPath = Path()
                        for seg in segments where seg.count >= 2 {
                            powerPath.move(to: seg[0])
                            for pt in seg.dropFirst() {
                                powerPath.addLine(to: pt)
                            }
                        }

                        let powerStrokeColor = Color(red: 1.0, green: 0.90, blue: 0.18)
                        if !powerPath.isEmpty {
                            context.stroke(
                                powerPath,
                                with: .color(.black.opacity(0.65)),
                                style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round)
                            )
                            context.stroke(
                                powerPath,
                                with: .color(powerStrokeColor),
                                style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
                            )
                        }

                        if let tip = segments.last?.last {
                            let tipRect = CGRect(x: tip.x - 3.0, y: tip.y - 3.0, width: 6.0, height: 6.0)
                            context.fill(Path(ellipseIn: tipRect), with: .color(powerStrokeColor))
                            context.stroke(Path(ellipseIn: tipRect), with: .color(.black.opacity(0.75)), lineWidth: 1.0)
                        }
                    }

                    // 4. Draw playhead cursor (tracks physical road progress in Soft-ERG, highlights mint when extended)
                    let progress = CGFloat(max(0, min(1, progressTime / totalDur)))
                    let px = padX + progress * drawW
                    let cursorColor: Color
                    if engine.isExtendedRide {
                        cursorColor = .mint
                    } else if engine.ergControlMode == .softERG && engine.currentWatts > engine.targetWatts * 1.12 {
                        cursorColor = Color.orange
                    } else if engine.ergControlMode == .softERG && engine.currentWatts < engine.targetWatts * 0.88 {
                        cursorColor = Color.cyan
                    } else {
                        cursorColor = .white
                    }
                    var needle = Path()
                    needle.move(to: CGPoint(x: px, y: 3))
                    needle.addLine(to: CGPoint(x: px, y: size.height - 3))
                    context.stroke(needle, with: .color(cursorColor), lineWidth: 2.0)

                    let dotRect = CGRect(x: px - 4, y: 2, width: 8, height: 8)
                    context.fill(Path(ellipseIn: dotRect), with: .color(cursorColor))
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let padX: CGFloat = 8
                        let usableW = max(1, geo.size.width - padX * 2)
                        let frac = max(0, min(1, (value.location.x - padX) / usableW))
                        engine.seek(to: Double(frac) * engine.currentWorkout.totalDuration)
                    }
            )
            .help("Click or drag to scrub along the workout · Yellow line shows actual recorded power")
        }
        .frame(height: height)
    }

    /// Builds contiguous screen-space polyline segments for the live actual power trace.
    /// Filters to `[0, totalDuration]` before decimating so extended riding past the finish never inflates stride,
    /// and scales the continuity gap threshold with the stride so long rides keep a continuous line.
    public nonisolated static func buildActualPowerSegments(
        trace: [PowerTracePoint],
        totalDuration: TimeInterval,
        ftp: Double,
        maxPowerFraction: Double,
        padX: CGFloat,
        drawWidth: CGFloat,
        yBottom: CGFloat,
        drawHeight: CGFloat
    ) -> [[CGPoint]] {
        guard !trace.isEmpty, totalDuration > 0, drawWidth > 0, drawHeight > 0 else { return [] }
        let safeFTP = max(1.0, ftp)
        let safeMaxP = max(0.01, maxPowerFraction)
        let inRange = trace.filter { $0.workoutTime >= 0 && $0.workoutTime <= totalDuration }
        guard !inRange.isEmpty else { return [] }

        let maxPlottedPoints = max(240, Int(drawWidth * 1.5))
        let traceStride = max(1, inRange.count / maxPlottedPoints)
        let maxContinuityGap = max(15.0, Double(traceStride) * 3.0)

        var segments: [[CGPoint]] = []
        var current: [CGPoint] = []
        var prevTime: TimeInterval? = nil

        func appendPoint(_ pt: PowerTracePoint) {
            let x = padX + CGFloat(pt.workoutTime / totalDuration) * drawWidth
            let normY = max(0.0, min(1.0, (pt.watts / safeFTP) / safeMaxP))
            let cgPt = CGPoint(x: x, y: yBottom - CGFloat(normY) * drawHeight)

            if let prev = prevTime, pt.workoutTime >= prev, (pt.workoutTime - prev) <= maxContinuityGap {
                current.append(cgPt)
            } else {
                if !current.isEmpty {
                    segments.append(current)
                }
                current = [cgPt]
            }
            prevTime = pt.workoutTime
        }

        var lastIncludedIdx = -1
        for idx in stride(from: 0, to: inRange.count, by: traceStride) {
            appendPoint(inRange[idx])
            lastIncludedIdx = idx
        }
        if lastIncludedIdx < inRange.count - 1, let last = inRange.last {
            appendPoint(last)
        }
        if !current.isEmpty {
            segments.append(current)
        }
        return segments
    }
}
