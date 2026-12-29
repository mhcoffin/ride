import Foundation
import SwiftUI
import simd
import RideKelpWorld

/// Pluggable visual worlds for Ride's Metal renderer.
/// Each world shares the same Workout -> Course spline and live RideState.
public enum VisualStyle: Int, CaseIterable, Identifiable, Codable, Sendable {
    case forestValley = 0
    case alpineHigh = 1
    case riverValley = 2
    case skyIslands = 3
    case kelpWorld = 4

    public var id: Int { rawValue }

    /// True for open-3D worlds using tap-to-set bank trim & cadence-controlled vertical navigation
    /// instead of a virtual road spline.
    package var usesFree3DNavigation: Bool {
        self == .skyIslands || self == .kelpWorld
    }

    public var title: String {
        switch self {
        case .forestValley: return "Forest Valley"
        case .alpineHigh: return "Alpine High"
        case .riverValley: return "River Valley"
        case .skyIslands: return "Sky Islands"
        case .kelpWorld: return "Kelp World"
        }
    }

    public var subtitle: String {
        switch self {
        case .forestValley: return "Detailed sunlit woodland, natural trees & swaying meadows"
        case .alpineHigh: return "High-alpine pass, granite peaks, meadows, lakes & stone bridges"
        case .riverValley: return "Broad mountain valley with merging streams, waterfalls & hillside trail"
        case .skyIslands: return "Sunlit cloud sea with floating sky islands, thermals & jet streams"
        case .kelpWorld: return "Sunlit kelp forests, coral reefs & volcanic vents — glide as a giant manta ray"
        }
    }

    public var iconName: String {
        switch self {
        case .forestValley: return "tree.fill"
        case .alpineHigh: return "snowflake"
        case .riverValley: return "water.waves"
        case .skyIslands: return "cloud.sun.fill"
        case .kelpWorld: return "bubbles.and.sparkles.fill"
        }
    }

    public var shortcutKey: String {
        "\(rawValue + 1)"
    }

    public var accentColor: Color {
        switch self {
        case .forestValley: return Color(red: 0.24, green: 0.66, blue: 0.34)
        case .alpineHigh: return Color(red: 0.28, green: 0.56, blue: 0.88)
        case .riverValley: return Color(red: 0.16, green: 0.62, blue: 0.68)
        case .skyIslands: return Color(red: 0.90, green: 0.58, blue: 0.24)
        case .kelpWorld: return Color(red: 0.10, green: 0.72, blue: 0.64)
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

/// Controls GPU rendering workload (MSAA, shadow map resolution, and screen-space lighting passes).
public enum GraphicsQualityPreset: Int, CaseIterable, Identifiable, Codable, Sendable {
    case high = 0
    case balanced = 1
    case quiet = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .high: return "High"
        case .balanced: return "Balanced"
        case .quiet: return "Quiet"
        }
    }

    public var subtitle: String {
        switch self {
        case .high: return "4× MSAA, 2048px shadows, GTAO & water reflections"
        case .balanced: return "2× MSAA, 1024px shadows, GTAO & water reflections"
        case .quiet: return "2× MSAA, 1024px shadows, skips GTAO/SSR for minimal fan noise"
        }
    }

    public var iconName: String {
        switch self {
        case .high: return "sparkles"
        case .balanced: return "gauge.with.dots.needle.50percent"
        case .quiet: return "leaf.fill"
        }
    }

    /// Preferred MSAA sample count for the linear HDR scene pass (falls back to 4× if hardware lacks 2×).
    public var preferredSampleCount: Int {
        switch self {
        case .high: return 4
        case .balanced, .quiet: return 2
        }
    }

    /// Shadow map edge resolution (px) per CSM cascade.
    public var shadowMapSize: Int {
        switch self {
        case .high: return 2048
        case .balanced, .quiet: return 1024
        }
    }

    /// Whether half-res GTAO, bilateral blur, and screen-space water reflections run each frame.
    public var enableScreenSpaceLighting: Bool {
        switch self {
        case .high, .balanced: return true
        case .quiet: return false
        }
    }
}

/// Target Metal render frame-rate cap (`MTKView.preferredFramesPerSecond`).
/// 30, 40, and 60 divide 120Hz cleanly, and 40 divides 160Hz gaming panels cleanly!
public enum RenderFrameRateCap: Int, CaseIterable, Identifiable, Codable, Sendable {
    case fps30 = 30
    case fps40 = 40
    case fps60 = 60

    public var id: Int { rawValue }

    public var title: String { "\(rawValue) FPS" }
}

/// User-configurable graphics & power throttling settings for keeping high-DPI 4K/5K displays cool and quiet.
public struct RenderPerformanceSettings: Equatable, Codable, Sendable {
    public static let minRenderScale: Double = 0.50
    public static let maxRenderScale: Double = 1.00

    public var quality: GraphicsQualityPreset
    /// Internal linear HDR render scale relative to the backing drawable (`0.50` .. `1.00`), upscaled smoothly during tonemapping.
    public var renderScale: Double
    /// Target `MTKView.preferredFramesPerSecond` cap.
    public var maxFPS: RenderFrameRateCap

    public init(
        quality: GraphicsQualityPreset = .high,
        renderScale: Double = 1.0,
        maxFPS: RenderFrameRateCap = .fps60
    ) {
        self.quality = quality
        self.renderScale = renderScale
        self.maxFPS = maxFPS
    }

    public static let high = RenderPerformanceSettings(quality: .high, renderScale: 1.00, maxFPS: .fps60)
    public static let balanced = RenderPerformanceSettings(quality: .balanced, renderScale: 0.70, maxFPS: .fps60)
    public static let quiet = RenderPerformanceSettings(quality: .quiet, renderScale: 0.55, maxFPS: .fps40)

    /// Returns a validated copy with finite, clamped `renderScale` snapped to 5% increments.
    public func clamped() -> RenderPerformanceSettings {
        let raw = renderScale.isFinite ? renderScale : Self.maxRenderScale
        let clampedScale = max(Self.minRenderScale, min(Self.maxRenderScale, raw))
        let snapped = (clampedScale * 20.0).rounded() / 20.0
        return RenderPerformanceSettings(quality: quality, renderScale: snapped, maxFPS: maxFPS)
    }

    /// Computes internal HDR render target dimensions for a backing drawable of `(drawableWidth, drawableHeight)`.
    public func scaledDimensions(forDrawableWidth drawableWidth: Int, height drawableHeight: Int) -> (width: Int, height: Int) {
        guard drawableWidth > 0, drawableHeight > 0 else { return (max(1, drawableWidth), max(1, drawableHeight)) }
        let s = clamped().renderScale
        if s >= 0.999 {
            return (drawableWidth, drawableHeight)
        }
        func scaleAxis(_ dim: Int) -> Int {
            let scaled = Int((Double(dim) * s).rounded())
            let even = max(2, (scaled / 2) * 2)
            return min(dim, even)
        }
        return (scaleAxis(drawableWidth), scaleAxis(drawableHeight))
    }

    /// Approximate pixel shading load relative to native 100% (`0.25` .. `1.00`).
    public var relativePixelLoad: Double {
        let s = clamped().renderScale
        return s * s
    }

    /// Matches one of the three named quick presets, or `nil` if customized.
    public var matchingQuickPreset: GraphicsQualityPreset? {
        let c = clamped()
        if c == .high { return .high }
        if c == .balanced { return .balanced }
        if c == .quiet { return .quiet }
        return nil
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
    /// Customizable cyclist kit and physical appearance colors (jersey solid color, bibs, socks, shoes, hair, skin).
    public var riderAppearance: RiderAppearanceSettings = .default
    /// Active graphics quality, internal render scale, and frame-rate cap.
    public var renderPerformance: RenderPerformanceSettings = .high
    /// Active measurement unit system for 3D roadside distance signs in Soft-ERG mode.
    public var unitSystem: MeasurementUnitSystem = .metric
    /// Sky Islands flight telemetry (used only when `style == .skyIslands`).
    public var skyFlight: SkyFlightRenderState = .default
    /// Sky Islands workout-effort & upcoming-interval forecast telemetry (used only when `style == .skyIslands`).
    public var skyWorkoutCue: SkyWorkoutCueState = .default
    /// Kelp World underwater swim telemetry (used only when `style == .kelpWorld`).
    package var kelpSwim: KelpSwimRenderState = .default
    /// Kelp World independent workout-effort & upcoming-interval forecast telemetry (used only when `style == .kelpWorld`).
    package var kelpWorkoutCue: SkyWorkoutCueState = .default
    /// Kelp World marine fauna densities (used only when `style == .kelpWorld`).
    package var kelpFaunaDensities: KelpFaunaDensitySettings = .default
    /// Per-machine open-3D currents visibility multiplier (`0.50...2.50`, default `1.00`).
    public var skyCurrentsProminence: Double = 1.0
    /// Active pedaling cadence threshold (RPM) below which the rider avatar stands out of the saddle.
    public var standingCadenceThresholdRPM: Double = RiderAnimator.standingCadenceThresholdRPM

    public var powerFraction: Double {
        targetWatts / max(1, ftp)
    }

    /// 0..1 compliance score (1 = dead on ERG target)
    public var ergCompliance: Float {
        let diff = abs(actualWatts - targetWatts) / max(15, targetWatts)
        return Float(max(0, min(1, 1.0 - diff * 2.5)))
    }
}
