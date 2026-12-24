import Foundation

/// Display unit system for speed, distance, elevation gain, and rider weight.
public enum MeasurementUnitSystem: String, CaseIterable, Identifiable, Codable, Sendable {
    case metric = "metric"
    case imperial = "imperial"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .metric: return "Metric"
        case .imperial: return "Imperial"
        }
    }

    public var detailedTitle: String {
        switch self {
        case .metric: return "Metric (km/h, km, m, kg)"
        case .imperial: return "Imperial (mph, mi, ft, lb)"
        }
    }

    public static let metersPerMile: Double = 1609.344
    public static let feetPerMeter: Double = 3.280839895013123
    public static let poundsPerKilogram: Double = 2.2046226218487757

    // MARK: - Speed

    public var speedUnitLabel: String {
        switch self {
        case .metric: return "KM/H"
        case .imperial: return "MPH"
        }
    }

    public func speedValue(fromKmh kmh: Double) -> Double {
        let clamped = max(0, kmh)
        switch self {
        case .metric: return clamped
        case .imperial: return clamped / 1.609344
        }
    }

    public func formatSpeedValue(fromKmh kmh: Double) -> String {
        String(format: "%.1f", speedValue(fromKmh: kmh))
    }

    // MARK: - Distance

    public var distanceUnitLabel: String {
        switch self {
        case .metric: return "km"
        case .imperial: return "mi"
        }
    }

    public func distanceValue(fromMeters meters: Double) -> Double {
        let clamped = max(0, meters)
        switch self {
        case .metric: return clamped / 1000.0
        case .imperial: return clamped / Self.metersPerMile
        }
    }

    public func formatDistance(meters: Double, decimals: Int = 1) -> String {
        let value = distanceValue(fromMeters: meters)
        return String(format: "%.\(decimals)f \(distanceUnitLabel)", value)
    }

    /// Live distance countdown string for the Soft-ERG HUD (1 m / 1 ft precision near zero).
    public func formatShortDistance(meters: Double) -> String {
        let clamped = max(0, meters)
        switch self {
        case .metric:
            if clamped >= 1000.0 {
                let km = clamped / 1000.0
                return km >= 10.0 ? String(format: "%.1f km", km) : String(format: "%.2f km", km)
            }
            return "\(Int(clamped.rounded())) m"
        case .imperial:
            let miles = clamped / Self.metersPerMile
            if miles >= 0.25 {
                return miles >= 10.0 ? String(format: "%.1f mi", miles) : String(format: "%.2f mi", miles)
            }
            let feet = clamped * Self.feetPerMeter
            return "\(Int(feet.rounded())) ft"
        }
    }

    /// Roadside-sign distance string rounded cleanly to 10 m / 10 ft increments.
    public func formatSignDistance(meters: Double) -> String {
        let clamped = max(0, meters)
        switch self {
        case .metric:
            if clamped >= 1000.0 {
                return String(format: "%.2f km", clamped / 1000.0)
            }
            let rounded = Int((clamped / 10.0).rounded()) * 10
            return "\(max(10, rounded)) m"
        case .imperial:
            let miles = clamped / Self.metersPerMile
            if miles >= 0.25 {
                return miles >= 10.0 ? String(format: "%.1f mi", miles) : String(format: "%.2f mi", miles)
            }
            let feet = clamped * Self.feetPerMeter
            let rounded = Int((feet / 10.0).rounded()) * 10
            return "\(max(10, rounded)) ft"
        }
    }

    // MARK: - Elevation

    public var elevationUnitLabel: String {
        switch self {
        case .metric: return "M"
        case .imperial: return "FT"
        }
    }

    public var elevationUnitLowercaseLabel: String {
        switch self {
        case .metric: return "m"
        case .imperial: return "ft"
        }
    }

    public func elevationValue(fromMeters meters: Double) -> Double {
        switch self {
        case .metric: return meters
        case .imperial: return meters * Self.feetPerMeter
        }
    }

    public func formatElevation(meters: Double) -> String {
        "\(Int(elevationValue(fromMeters: meters).rounded())) \(elevationUnitLowercaseLabel)"
    }

    // MARK: - Rider Weight

    public var weightUnitLabel: String {
        switch self {
        case .metric: return "kg"
        case .imperial: return "lb"
        }
    }

    public func weightDisplayValue(fromKg kg: Double) -> Double {
        switch self {
        case .metric: return kg
        case .imperial: return kg * Self.poundsPerKilogram
        }
    }

    public func kg(fromDisplayWeight value: Double) -> Double {
        switch self {
        case .metric: return value
        case .imperial: return value / Self.poundsPerKilogram
        }
    }

    public func formatWeight(kg: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.1f kg", kg)
        case .imperial:
            return "\(Int((kg * Self.poundsPerKilogram).rounded())) lb"
        }
    }
}
