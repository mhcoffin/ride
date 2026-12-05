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
                    let maxP = max(1.25, engine.currentWorkout.maxPowerFraction * 1.08)

                    // 1. Draw TrainerRoad-style power interval blocks
                    let progressTime = engine.timelineProgressTime
                    var cursor: TimeInterval = 0
                    for interval in engine.currentWorkout.intervals {
                        let x0 = padX + CGFloat(cursor / totalDur) * drawW
                        let x1 = padX + CGFloat((cursor + interval.duration) / totalDur) * drawW
                        let h0 = CGFloat(interval.startPowerFraction / maxP) * drawH
                        let h1 = CGFloat(interval.endPowerFraction / maxP) * drawH
                        let yBottom = padY + drawH

                        var path = Path()
                        path.move(to: CGPoint(x: x0, y: yBottom))
                        path.addLine(to: CGPoint(x: x0, y: yBottom - h0))
                        path.addLine(to: CGPoint(x: x1, y: yBottom - h1))
                        path.addLine(to: CGPoint(x: x1, y: yBottom))
                        path.closeSubpath()

                        let isPast = (cursor + interval.duration) <= progressTime
                        let zoneColor = interval.zone.swiftUIColor
                        context.fill(path, with: .color(zoneColor.opacity(isPast ? 0.32 : 0.72)))
                        context.stroke(path, with: .color(zoneColor.opacity(0.9)), lineWidth: 0.75)

                        cursor += interval.duration
                    }

                    // 2. Overlay generated course elevation profile curve
                    let course = engine.course
                    let elevSpan = max(10.0, course.maxElevation - course.minElevation)
                    var elevPath = Path()
                    var started = false
                    let step = max(1, course.samples.count / 180)
                    for idx in stride(from: 0, to: course.samples.count, by: step) {
                        let s = course.samples[idx]
                        if s.time > totalDur { break }
                        let x = padX + CGFloat(s.time / totalDur) * drawW
                        let normY = (s.physicalElevation - course.minElevation) / elevSpan
                        let y = padY + drawH - CGFloat(normY) * (drawH * 0.85) - drawH * 0.08
                        if !started {
                            elevPath.move(to: CGPoint(x: x, y: y))
                            started = true
                        } else {
                            elevPath.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    context.stroke(
                        elevPath,
                        with: .color(.white.opacity(0.92)),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                    )

                    // 3. Draw playhead cursor (tracks physical road progress in Soft-ERG, highlights mint when extended)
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
            .help("Click or drag to scrub along the workout & generated terrain")
        }
        .frame(height: height)
    }
}
