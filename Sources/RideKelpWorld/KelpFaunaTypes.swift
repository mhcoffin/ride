import Foundation

/// Marine fauna species inhabiting Kelp World, decoupled from land/river `WildlifeSpecies`.
package enum KelpFaunaSpecies: Int, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case whale = 0
    case shark = 1
    case fishSchool = 2
    case octopus = 3
    case squid = 4

    package var id: Int { rawValue }

    package var storageKey: String {
        switch self {
        case .whale: return "whale"
        case .shark: return "shark"
        case .fishSchool: return "fishSchool"
        case .octopus: return "octopus"
        case .squid: return "squid"
        }
    }

    package var displayName: String {
        switch self {
        case .whale: return "Whales"
        case .shark: return "Sharks"
        case .fishSchool: return "Fish Schools"
        case .octopus: return "Octopuses"
        case .squid: return "Squid"
        }
    }

    /// Matches `WildlifeSpecies.defaultDensity` (`0.60`, Balanced preset).
    package var defaultDensity: Double { 0.60 }
}

/// Per-species marine fauna density settings (`0.0` off through `1.0` abundant), persisted independently of land wildlife.
package struct KelpFaunaDensitySettings: Equatable, Codable, Sendable {
    private var values: [String: Double]

    package init(values: [String: Double] = [:]) {
        var cleaned: [String: Double] = [:]
        for species in KelpFaunaSpecies.allCases {
            let raw = values[species.storageKey] ?? species.defaultDensity
            cleaned[species.storageKey] = Self.clamp(raw, fallback: species.defaultDensity)
        }
        self.values = cleaned
    }

    package static let `default`: KelpFaunaDensitySettings = KelpFaunaDensitySettings()

    package static func uniform(_ density: Double) -> KelpFaunaDensitySettings {
        let clamped = clamp(density, fallback: 0.60)
        var map: [String: Double] = [:]
        for species in KelpFaunaSpecies.allCases {
            map[species.storageKey] = clamped
        }
        return KelpFaunaDensitySettings(values: map)
    }

    package subscript(_ species: KelpFaunaSpecies) -> Double {
        get {
            values[species.storageKey] ?? species.defaultDensity
        }
        set {
            values[species.storageKey] = Self.clamp(newValue, fallback: species.defaultDensity)
        }
    }

    package var anyEnabled: Bool {
        KelpFaunaSpecies.allCases.contains { self[$0] > 0.005 }
    }

    package var averageDensity: Double {
        let species = KelpFaunaSpecies.allCases
        guard !species.isEmpty else { return 0.0 }
        var sum = 0.0
        for sp in species { sum += self[sp] }
        return sum / Double(species.count)
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode([String: Double].self)) ?? [:]
        self.init(values: raw)
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    private static func clamp(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return max(0.0, min(1.0, value))
    }
}
