import Foundation
import SwiftUI
import simd

/// Pluggable visual worlds for Ride's Metal renderer.
/// Each world shares the same Workout -> Course spline and live RideState.
public enum VisualStyle: Int, CaseIterable, Identifiable, Codable, Sendable {
    case forestValley = 0
    case alpineHigh = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .forestValley: return "Forest Valley"
        case .alpineHigh: return "Alpine High"
        }
    }

    public var subtitle: String {
        switch self {
        case .forestValley: return "Detailed sunlit woodland, natural trees & swaying meadows"
        case .alpineHigh: return "High-alpine pass, granite peaks, meadows, lakes & stone bridges"
        }
    }

    public var iconName: String {
        switch self {
        case .forestValley: return "tree.fill"
        case .alpineHigh: return "snowflake"
        }
    }

    public var shortcutKey: String {
        "\(rawValue + 1)"
    }

    public var accentColor: Color {
        switch self {
        case .forestValley: return Color(red: 0.24, green: 0.66, blue: 0.34)
        case .alpineHigh: return Color(red: 0.28, green: 0.56, blue: 0.88)
        }
    }
}

/// Controls how interval section transitions are marked along the course.
public enum SectionMarkerStyle: Int, CaseIterable, Identifiable, Codable, Sendable {
    case roadSign = 0
    case overheadGate = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .roadSign: return "Road Sign"
        case .overheadGate: return "Overhead Gate"
        }
    }

    public var subtitle: String {
        switch self {
        case .roadSign: return "Compact roadside sign showing next wattage & duration"
        case .overheadGate: return "Classic two-post crossbeam archway spanning the road"
        }
    }

    public var iconName: String {
        switch self {
        case .roadSign: return "signpost.right.fill"
        case .overheadGate: return "rectangle.topthird.inset.filled"
        }
    }
}

/// Controls whether workout intervals are strictly time-locked (Strict ERG) or location-based
/// with elastic resistance & live effort-responsive speed (Soft-ERG).
public enum ErgControlMode: Int, CaseIterable, Identifiable, Codable, Sendable {
    case strictERG = 0
    case softERG = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .strictERG: return "Strict ERG"
        case .softERG: return "Soft-ERG"
        }
    }

    public var subtitle: String {
        switch self {
        case .strictERG: return "Time-based intervals with fixed ERG wattage lock"
        case .softERG: return "Location-based summits with auto-geared resistance (no shifting needed) — spin faster to crest sooner, ease up to recover"
        }
    }

    public var iconName: String {
        switch self {
        case .strictERG: return "lock.fill"
        case .softERG: return "dial.medium.fill"
        }
    }
}

/// Snapshot passed to any renderer every frame (keeps renderer decoupled from SwiftUI/BLE).
public struct RideRenderSnapshot: Sendable {
    public var elapsed: TimeInterval
    public var distance: Double
    public var physicalElevation: Double
    public var grade: Double
    public var speedMS: Double
    public var targetWatts: Double
    public var actualWatts: Double
    public var ftp: Double
    public var cadenceRPM: Double
    public var zone: PowerZone
    public var style: VisualStyle
    public var isPaused: Bool
    public var visualTime: Double
    public var wildlifeDensities: WildlifeDensitySettings = .default
    public var sectionMarkerStyle: SectionMarkerStyle = .roadSign
    public var ergControlMode: ErgControlMode = .strictERG
    public var intensityBias: Double = 1.0
    /// Target rider head & chase-camera glance yaw in radians (- = look left, + = look right, 0 = straight ahead).
    public var lookYaw: Float = 0.0
    /// True when the cyclist's jersey should sample the user's custom photo atlas instead of active zone color.
    public var customJerseyEnabled: Bool = false

    public var powerFraction: Double {
        targetWatts / max(1, ftp)
    }

    /// 0..1 compliance score (1 = dead on ERG target)
    public var ergCompliance: Float {
        let diff = abs(actualWatts - targetWatts) / max(15, targetWatts)
        return Float(max(0, min(1, 1.0 - diff * 2.5)))
    }
}
