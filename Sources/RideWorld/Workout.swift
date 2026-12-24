import Foundation
import SwiftUI
import simd

public enum PowerZone: Int, CaseIterable, Codable, Sendable {
    case recovery = 1      // < 55% FTP
    case endurance = 2     // 55 - 75%
    case tempo = 3         // 75 - 88%
    case sweetSpot = 4     // 88 - 95%
    case threshold = 5     // 95 - 106%
    case vo2Max = 6        // 106 - 121%
    case anaerobic = 7     // >= 121%

    public static func from(ftpFraction: Double) -> PowerZone {
        switch ftpFraction {
        case ..<0.55: return .recovery
        case 0.55..<0.75: return .endurance
        case 0.75..<0.88: return .tempo
        case 0.88..<0.95: return .sweetSpot
        case 0.95..<1.06: return .threshold
        case 1.06..<1.21: return .vo2Max
        default: return .anaerobic
        }
    }

    public var label: String {
        switch self {
        case .recovery: return "Recovery"
        case .endurance: return "Endurance"
        case .tempo: return "Tempo"
        case .sweetSpot: return "Sweet Spot"
        case .threshold: return "Threshold"
        case .vo2Max: return "VO2 Max"
        case .anaerobic: return "Anaerobic"
        }
    }

    public var shortCode: String {
        switch self {
        case .recovery: return "Z1"
        case .endurance: return "Z2"
        case .tempo: return "Z3"
        case .sweetSpot: return "SS"
        case .threshold: return "Z4"
        case .vo2Max: return "Z5"
        case .anaerobic: return "Z6"
        }
    }

    public var rgb: SIMD3<Float> {
        switch self {
        case .recovery:  return SIMD3<Float>(0.35, 0.75, 0.95)
        case .endurance: return SIMD3<Float>(0.18, 0.82, 0.62)
        case .tempo:     return SIMD3<Float>(0.55, 0.88, 0.25)
        case .sweetSpot: return SIMD3<Float>(0.98, 0.78, 0.14)
        case .threshold: return SIMD3<Float>(1.00, 0.45, 0.12)
        case .vo2Max:    return SIMD3<Float>(1.00, 0.18, 0.36)
        case .anaerobic: return SIMD3<Float>(0.82, 0.20, 1.00)
        }
    }

    public var swiftUIColor: Color {
        let c = rgb
        return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }
}

public struct WorkoutInterval: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var duration: TimeInterval        // seconds
    public var startPowerFraction: Double    // fraction of FTP (e.g., 0.90 = 90% FTP)
    public var endPowerFraction: Double      // supports ramps when != startPowerFraction
    public var targetCadence: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        duration: TimeInterval,
        startPowerFraction: Double,
        endPowerFraction: Double? = nil,
        targetCadence: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.duration = max(1, duration)
        self.startPowerFraction = max(0.25, startPowerFraction)
        self.endPowerFraction = max(0.25, endPowerFraction ?? startPowerFraction)
        self.targetCadence = targetCadence
    }

    public func powerFraction(atOffset offset: TimeInterval) -> Double {
        let t = max(0, min(1, offset / duration))
        return startPowerFraction + (endPowerFraction - startPowerFraction) * t
    }

    public var averagePowerFraction: Double {
        (startPowerFraction + endPowerFraction) * 0.5
    }

    public var zone: PowerZone {
        PowerZone.from(ftpFraction: averagePowerFraction)
    }

    public var isRamp: Bool {
        abs(endPowerFraction - startPowerFraction) > 0.015
    }
}

public struct Workout: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var subtitle: String
    public var category: String
    public var intervals: [WorkoutInterval]

    public init(
        id: UUID = UUID(),
        name: String,
        subtitle: String = "",
        category: String = "Custom",
        intervals: [WorkoutInterval]
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.category = category
        self.intervals = intervals
    }

    public var totalDuration: TimeInterval {
        intervals.reduce(0) { $0 + $1.duration }
    }

    public var maxPowerFraction: Double {
        intervals.map { max($0.startPowerFraction, $0.endPowerFraction) }.max() ?? 1.0
    }

    public func interval(at elapsed: TimeInterval) -> (index: Int, interval: WorkoutInterval, offset: TimeInterval, remaining: TimeInterval)? {
        guard !intervals.isEmpty else { return nil }
        var cursor: TimeInterval = 0
        for (idx, interval) in intervals.enumerated() {
            let end = cursor + interval.duration
            if elapsed < end || idx == intervals.count - 1 {
                let offset = max(0, min(interval.duration, elapsed - cursor))
                let remaining = max(0, interval.duration - offset)
                return (idx, interval, offset, remaining)
            }
            cursor = end
        }
        return nil
    }

    public func targetPowerFraction(at elapsed: TimeInterval) -> Double {
        guard let info = interval(at: elapsed) else { return 0.5 }
        return info.interval.powerFraction(atOffset: info.offset)
    }

    public func targetWatts(at elapsed: TimeInterval, ftp: Double, intensityBias: Double = 1.0) -> Double {
        return max(30, (targetPowerFraction(at: elapsed) * ftp * intensityBias).rounded())
    }
}

public extension Workout {
    static let arcadeShowcaseID = UUID(uuidString: "A1D00001-5A3B-4E1C-9F01-000000000001")!
    static let sweetSpotClimbID = UUID(uuidString: "A1D00002-5A3B-4E1C-9F01-000000000002")!
    static let thresholdOverUndersID = UUID(uuidString: "A1D00003-5A3B-4E1C-9F01-000000000003")!
    static let vo2MaxSummitRepeatsID = UUID(uuidString: "A1D00004-5A3B-4E1C-9F01-000000000004")!
    static let enduranceAlpineTourID = UUID(uuidString: "A1D00005-5A3B-4E1C-9F01-000000000005")!

    static let sampleLibraryIDs: Set<UUID> = [
        arcadeShowcaseID,
        sweetSpotClimbID,
        thresholdOverUndersID,
        vo2MaxSummitRepeatsID,
        enduranceAlpineTourID
    ]

    var isBuiltInSample: Bool {
        Self.sampleLibraryIDs.contains(id)
    }

    static let sampleLibrary: [Workout] = [
        .arcadeShowcase,
        .sweetSpotClimb,
        .thresholdOverUnders,
        .vo2MaxSummitRepeats,
        .enduranceAlpineTour
    ]

    /// Fast-paced 12-minute workout showcasing every terrain/power zone rapidly.
    static var arcadeShowcase: Workout {
        Workout(
            id: arcadeShowcaseID,
            name: "Summit Sprint Showcase",
            subtitle: "Fast tour of climbs, descents, over-unders & a VO2max kicker",
            category: "Showcase",
            intervals: [
                WorkoutInterval(name: "Warmup Roll", duration: 60, startPowerFraction: 0.50, endPowerFraction: 0.72, targetCadence: 88),
                WorkoutInterval(name: "Tempo Foothills", duration: 75, startPowerFraction: 0.84, targetCadence: 90),
                WorkoutInterval(name: "Valley Descent", duration: 45, startPowerFraction: 0.45, targetCadence: 82),
                WorkoutInterval(name: "Threshold Pass", duration: 90, startPowerFraction: 1.00, targetCadence: 92),
                WorkoutInterval(name: "Summit Kicker", duration: 45, startPowerFraction: 1.22, targetCadence: 98),
                WorkoutInterval(name: "Alpine Descent", duration: 60, startPowerFraction: 0.42, targetCadence: 80),
                WorkoutInterval(name: "Over-Under Ridge", duration: 45, startPowerFraction: 0.94, targetCadence: 90),
                WorkoutInterval(name: "Redline Crest", duration: 45, startPowerFraction: 1.12, targetCadence: 96),
                WorkoutInterval(name: "Over-Under Ridge", duration: 45, startPowerFraction: 0.94, targetCadence: 90),
                WorkoutInterval(name: "Final Sprint Wall", duration: 35, startPowerFraction: 1.32, targetCadence: 102),
                WorkoutInterval(name: "Cooldown Glide", duration: 75, startPowerFraction: 0.55, endPowerFraction: 0.38, targetCadence: 80)
            ]
        )
    }

    /// Classic TrainerRoad-style Sweet Spot (3x10 min @ 88-92% FTP).
    static var sweetSpotClimb: Workout {
        Workout(
            id: sweetSpotClimbID,
            name: "Mount Goode — Sweet Spot",
            subtitle: "3 × 10 min steady alpine climbs at 90% FTP with valley recoveries",
            category: "Sweet Spot",
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 300, startPowerFraction: 0.50, endPowerFraction: 0.78, targetCadence: 88),
                WorkoutInterval(name: "Easy Spin", duration: 120, startPowerFraction: 0.50, targetCadence: 85),
                WorkoutInterval(name: "Climb 1 — Lower Pass", duration: 600, startPowerFraction: 0.89, targetCadence: 90),
                WorkoutInterval(name: "Descent 1", duration: 180, startPowerFraction: 0.45, targetCadence: 82),
                WorkoutInterval(name: "Climb 2 — Mid Ridge", duration: 600, startPowerFraction: 0.91, targetCadence: 90),
                WorkoutInterval(name: "Descent 2", duration: 180, startPowerFraction: 0.45, targetCadence: 82),
                WorkoutInterval(name: "Climb 3 — High Summit", duration: 600, startPowerFraction: 0.93, targetCadence: 92),
                WorkoutInterval(name: "Cooldown Descent", duration: 300, startPowerFraction: 0.55, endPowerFraction: 0.40, targetCadence: 80)
            ]
        )
    }

    /// Classic TrainerRoad-style Over-Unders (Palisade-inspired).
    static var thresholdOverUnders: Workout {
        var list: [WorkoutInterval] = [
            WorkoutInterval(name: "Progressive Warmup", duration: 360, startPowerFraction: 0.48, endPowerFraction: 0.82, targetCadence: 88),
            WorkoutInterval(name: "Primer Roll", duration: 120, startPowerFraction: 0.50, targetCadence: 85)
        ]
        for set in 1...3 {
            list.append(WorkoutInterval(name: "Set \(set) Under", duration: 120, startPowerFraction: 0.95, targetCadence: 90))
            list.append(WorkoutInterval(name: "Set \(set) Over", duration: 60, startPowerFraction: 1.06, targetCadence: 95))
            list.append(WorkoutInterval(name: "Set \(set) Under", duration: 120, startPowerFraction: 0.95, targetCadence: 90))
            list.append(WorkoutInterval(name: "Set \(set) Over", duration: 60, startPowerFraction: 1.08, targetCadence: 96))
            list.append(WorkoutInterval(name: "Set \(set) Under", duration: 120, startPowerFraction: 0.95, targetCadence: 90))
            if set < 3 {
                list.append(WorkoutInterval(name: "Valley Recovery", duration: 240, startPowerFraction: 0.42, targetCadence: 82))
            }
        }
        list.append(WorkoutInterval(name: "Long Cooldown", duration: 300, startPowerFraction: 0.52, endPowerFraction: 0.38, targetCadence: 80))
        return Workout(
            id: thresholdOverUndersID,
            name: "Palisade Ridge — Over-Unders",
            subtitle: "3 sets alternating 95% and 106–108% FTP terraced mountain ramps",
            category: "Threshold",
            intervals: list
        )
    }

    /// Punchy VO2max 2-minute climbs.
    static var vo2MaxSummitRepeats: Workout {
        var list: [WorkoutInterval] = [
            WorkoutInterval(name: "Warmup Ramp", duration: 300, startPowerFraction: 0.45, endPowerFraction: 0.80, targetCadence: 88),
            WorkoutInterval(name: "Opener Surge", duration: 60, startPowerFraction: 1.05, targetCadence: 96),
            WorkoutInterval(name: "Easy Valley", duration: 180, startPowerFraction: 0.45, targetCadence: 84)
        ]
        for rep in 1...6 {
            list.append(WorkoutInterval(name: "VO2 Kicker \(rep)/6", duration: 120, startPowerFraction: 1.18, targetCadence: 98))
            list.append(WorkoutInterval(name: "Fast Descent \(rep)/6", duration: 150, startPowerFraction: 0.42, targetCadence: 82))
        }
        list.append(WorkoutInterval(name: "Cooldown Cruise", duration: 240, startPowerFraction: 0.50, endPowerFraction: 0.38, targetCadence: 80))
        return Workout(
            id: vo2MaxSummitRepeatsID,
            name: "Baird Peaks — VO2 Max",
            subtitle: "6 × 2 min steep 118% FTP climbs with exhilarating descents",
            category: "VO2 Max",
            intervals: list
        )
    }

    /// Rolling Endurance ride.
    static var enduranceAlpineTour: Workout {
        Workout(
            id: enduranceAlpineTourID,
            name: "Pettit Pass — Endurance",
            subtitle: "45 min rolling endurance terrain at 62–72% FTP",
            category: "Endurance",
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 300, startPowerFraction: 0.50, endPowerFraction: 0.65, targetCadence: 86),
                WorkoutInterval(name: "Rolling Valley", duration: 480, startPowerFraction: 0.65, targetCadence: 88),
                WorkoutInterval(name: "False Flat", duration: 420, startPowerFraction: 0.72, targetCadence: 90),
                WorkoutInterval(name: "Valley Cruise", duration: 480, startPowerFraction: 0.64, targetCadence: 88),
                WorkoutInterval(name: "Tempo Crest", duration: 420, startPowerFraction: 0.76, targetCadence: 90),
                WorkoutInterval(name: "Homeward Glide", duration: 360, startPowerFraction: 0.62, targetCadence: 86),
                WorkoutInterval(name: "Cooldown", duration: 240, startPowerFraction: 0.55, endPowerFraction: 0.40, targetCadence: 82)
            ]
        )
    }
}
