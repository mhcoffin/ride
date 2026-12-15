import AppKit
import Foundation
import SwiftUI
import simd

/// Persisted sRGB color (0...1 per channel) for a customizable part of the 3D cyclist.
public struct RiderColor: Equatable, Codable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(swiftUIColor: Color) {
        let nsColor = NSColor(swiftUIColor)
        guard let srgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        self.red = max(0.0, min(1.0, Double(srgb.redComponent)))
        self.green = max(0.0, min(1.0, Double(srgb.greenComponent)))
        self.blue = max(0.0, min(1.0, Double(srgb.blueComponent)))
    }

    /// Returns a copy with all RGB components clamped to finite `0.0...1.0` sRGB values.
    public func clamped(fallback: RiderColor = RiderColor(red: 0.5, green: 0.5, blue: 0.5)) -> RiderColor {
        RiderColor(
            red: max(0.0, min(1.0, red.isFinite ? red : fallback.red)),
            green: max(0.0, min(1.0, green.isFinite ? green : fallback.green)),
            blue: max(0.0, min(1.0, blue.isFinite ? blue : fallback.blue))
        )
    }

    public var simd4: SIMD4<Float> {
        let c = clamped()
        return SIMD4<Float>(Float(c.red), Float(c.green), Float(c.blue), 1.0)
    }

    public var swiftUIColor: Color {
        let c = clamped()
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1.0)
    }

    public var hexString: String {
        let c = clamped()
        let r = Int((c.red * 255.0).rounded())
        let g = Int((c.green * 255.0).rounded())
        let b = Int((c.blue * 255.0).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Approximate sRGB channel equality used to highlight matching preset swatches in the UI.
    public func isClose(to other: RiderColor, tolerance: Double = 0.025) -> Bool {
        abs(red - other.red) <= tolerance &&
        abs(green - other.green) <= tolerance &&
        abs(blue - other.blue) <= tolerance
    }
}

/// Named preset swatch shown in the Rider Appearance color picker.
public struct RiderColorSwatch: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let color: RiderColor

    public init(_ name: String, r: Double, g: Double, b: Double) {
        self.id = name
        self.name = name
        self.color = RiderColor(red: r, green: g, blue: b)
    }
}

/// Persisted rider kit & physical appearance colors for the 3D cyclist.
public struct RiderAppearanceSettings: Equatable, Codable, Sendable {
    /// When `true` (and no custom jersey photo is active), renders the jersey in `jerseyColor` instead of live power-zone color.
    public var useCustomJerseyColor: Bool
    public var jerseyColor: RiderColor
    public var bibColor: RiderColor
    public var sockColor: RiderColor
    public var shoeColor: RiderColor
    public var hairColor: RiderColor
    public var skinColor: RiderColor

    public static let defaultJerseyColor = RiderColor(red: 0.16, green: 0.44, blue: 0.84)
    public static let defaultBibColor    = RiderColor(red: 0.16, green: 0.17, blue: 0.20)
    public static let defaultSockColor   = RiderColor(red: 0.93, green: 0.94, blue: 0.95)
    public static let defaultShoeColor   = RiderColor(red: 0.92, green: 0.93, blue: 0.95)
    public static let defaultHairColor   = RiderColor(red: 0.22, green: 0.17, blue: 0.13)
    public static let defaultSkinColor   = RiderColor(red: 0.83, green: 0.66, blue: 0.54)

    public static let `default` = RiderAppearanceSettings()

    public init(
        useCustomJerseyColor: Bool = false,
        jerseyColor: RiderColor = RiderAppearanceSettings.defaultJerseyColor,
        bibColor: RiderColor = RiderAppearanceSettings.defaultBibColor,
        sockColor: RiderColor = RiderAppearanceSettings.defaultSockColor,
        shoeColor: RiderColor = RiderAppearanceSettings.defaultShoeColor,
        hairColor: RiderColor = RiderAppearanceSettings.defaultHairColor,
        skinColor: RiderColor = RiderAppearanceSettings.defaultSkinColor
    ) {
        self.useCustomJerseyColor = useCustomJerseyColor
        self.jerseyColor = jerseyColor
        self.bibColor = bibColor
        self.sockColor = sockColor
        self.shoeColor = shoeColor
        self.hairColor = hairColor
        self.skinColor = skinColor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        useCustomJerseyColor = try c.decodeIfPresent(Bool.self, forKey: .useCustomJerseyColor) ?? false
        jerseyColor = try c.decodeIfPresent(RiderColor.self, forKey: .jerseyColor) ?? Self.defaultJerseyColor
        bibColor = try c.decodeIfPresent(RiderColor.self, forKey: .bibColor) ?? Self.defaultBibColor
        sockColor = try c.decodeIfPresent(RiderColor.self, forKey: .sockColor) ?? Self.defaultSockColor
        shoeColor = try c.decodeIfPresent(RiderColor.self, forKey: .shoeColor) ?? Self.defaultShoeColor
        hairColor = try c.decodeIfPresent(RiderColor.self, forKey: .hairColor) ?? Self.defaultHairColor
        skinColor = try c.decodeIfPresent(RiderColor.self, forKey: .skinColor) ?? Self.defaultSkinColor
    }

    public func clamped() -> RiderAppearanceSettings {
        RiderAppearanceSettings(
            useCustomJerseyColor: useCustomJerseyColor,
            jerseyColor: jerseyColor.clamped(fallback: Self.defaultJerseyColor),
            bibColor: bibColor.clamped(fallback: Self.defaultBibColor),
            sockColor: sockColor.clamped(fallback: Self.defaultSockColor),
            shoeColor: shoeColor.clamped(fallback: Self.defaultShoeColor),
            hairColor: hairColor.clamped(fallback: Self.defaultHairColor),
            skinColor: skinColor.clamped(fallback: Self.defaultSkinColor)
        )
    }

    // MARK: - Curated Cycling Swatch Palettes

    public static let jerseyPresets: [RiderColorSwatch] = [
        RiderColorSwatch("Cobalt Blue", r: 0.16, g: 0.44, b: 0.84),
        RiderColorSwatch("Alpine Red", r: 0.84, g: 0.17, b: 0.20),
        RiderColorSwatch("Racing Green", r: 0.13, g: 0.46, b: 0.29),
        RiderColorSwatch("Tour Yellow", r: 0.94, g: 0.77, b: 0.12),
        RiderColorSwatch("Sunset Orange", r: 0.92, g: 0.41, b: 0.14),
        RiderColorSwatch("Giro Pink", r: 0.88, g: 0.30, b: 0.56),
        RiderColorSwatch("Pearl White", r: 0.93, g: 0.94, b: 0.96),
        RiderColorSwatch("Stealth Black", r: 0.15, g: 0.16, b: 0.19)
    ]

    public static let bibPresets: [RiderColorSwatch] = [
        RiderColorSwatch("Charcoal", r: 0.16, g: 0.17, b: 0.20),
        RiderColorSwatch("Jet Black", r: 0.08, g: 0.08, b: 0.10),
        RiderColorSwatch("Deep Navy", r: 0.13, g: 0.19, b: 0.34),
        RiderColorSwatch("Forest Green", r: 0.14, g: 0.27, b: 0.20),
        RiderColorSwatch("Olive", r: 0.28, g: 0.31, b: 0.21),
        RiderColorSwatch("Burgundy", r: 0.38, g: 0.13, b: 0.18),
        RiderColorSwatch("Espresso", r: 0.25, g: 0.18, b: 0.15),
        RiderColorSwatch("Slate Gray", r: 0.34, g: 0.37, b: 0.42)
    ]

    public static let sockPresets: [RiderColorSwatch] = [
        RiderColorSwatch("Pro White", r: 0.93, g: 0.94, b: 0.95),
        RiderColorSwatch("Jet Black", r: 0.12, g: 0.13, b: 0.15),
        RiderColorSwatch("Hi-Vis Volt", r: 0.84, g: 0.94, b: 0.18),
        RiderColorSwatch("Racing Red", r: 0.85, g: 0.18, b: 0.20),
        RiderColorSwatch("Cobalt Blue", r: 0.18, g: 0.46, b: 0.88),
        RiderColorSwatch("Mint Teal", r: 0.18, g: 0.76, b: 0.68),
        RiderColorSwatch("Hot Pink", r: 0.92, g: 0.28, b: 0.58),
        RiderColorSwatch("Sky Blue", r: 0.46, g: 0.76, b: 0.95)
    ]

    public static let shoePresets: [RiderColorSwatch] = [
        RiderColorSwatch("Pro White", r: 0.92, g: 0.93, b: 0.95),
        RiderColorSwatch("Carbon Black", r: 0.13, g: 0.14, b: 0.16),
        RiderColorSwatch("Metallic Silver", r: 0.72, g: 0.75, b: 0.79),
        RiderColorSwatch("Crimson", r: 0.84, g: 0.17, b: 0.21),
        RiderColorSwatch("Electric Blue", r: 0.16, g: 0.44, b: 0.88),
        RiderColorSwatch("Hi-Vis Volt", r: 0.86, g: 0.93, b: 0.16),
        RiderColorSwatch("Flame Orange", r: 0.94, g: 0.39, b: 0.14),
        RiderColorSwatch("Emerald", r: 0.14, g: 0.62, b: 0.42)
    ]

    public static let hairPresets: [RiderColorSwatch] = [
        RiderColorSwatch("Jet Black", r: 0.09, g: 0.08, b: 0.08),
        RiderColorSwatch("Dark Brown", r: 0.22, g: 0.17, b: 0.13),
        RiderColorSwatch("Chestnut", r: 0.38, g: 0.24, b: 0.16),
        RiderColorSwatch("Auburn", r: 0.58, g: 0.24, b: 0.14),
        RiderColorSwatch("Ginger", r: 0.76, g: 0.36, b: 0.16),
        RiderColorSwatch("Honey Blonde", r: 0.76, g: 0.58, b: 0.32),
        RiderColorSwatch("Platinum", r: 0.88, g: 0.85, b: 0.78),
        RiderColorSwatch("Silver Gray", r: 0.60, g: 0.62, b: 0.65)
    ]

    public static let skinPresets: [RiderColorSwatch] = [
        RiderColorSwatch("Porcelain", r: 0.95, g: 0.84, b: 0.77),
        RiderColorSwatch("Fair", r: 0.90, g: 0.76, b: 0.66),
        RiderColorSwatch("Light Warm", r: 0.83, g: 0.66, b: 0.54),
        RiderColorSwatch("Golden Tan", r: 0.76, g: 0.57, b: 0.43),
        RiderColorSwatch("Olive Bronze", r: 0.66, g: 0.47, b: 0.34),
        RiderColorSwatch("Warm Brown", r: 0.53, g: 0.36, b: 0.25),
        RiderColorSwatch("Deep Chestnut", r: 0.39, g: 0.25, b: 0.17),
        RiderColorSwatch("Espresso", r: 0.26, g: 0.16, b: 0.11)
    ]
}
