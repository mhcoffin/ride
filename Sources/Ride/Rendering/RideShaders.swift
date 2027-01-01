import Foundation

private final class RideShadersBundleToken {}

/// The Metal shader source, kept in `Resources/Shaders/*.metal` and compiled at runtime with `makeLibrary(source:)`.
///
/// All files are joined into one translation unit, so a file can use anything defined in the files listed before it.
/// Editing a `.metal` file needs no Swift rebuild; adding, removing or renaming one means updating `fileNames`.
public enum RideShaders {
    static let fileNames = [
        "Common", // uniforms, vertex layouts, hashes and noise
        "Ground", // rock, snow and meadow detail
        "RiverValleyAtmosphere", // fixed 48 km watershed destination
        "Atmosphere", // physical sky, cumulus, distant ranges, image-based lighting
        "Water", // riverbed, streams and tarns
        "Fog", // Forest Valley, River Valley and Alpine High aerial perspective
        "SkyIslandsAtmosphere", // workout-driven weather, sky dome and haze
        "SkyClouds", // 3D cloud field, baked volumes and cloud lighting
        "ShadowSampling",
        "Sky", // fullscreen sky pass
        "WorldTextures", // world vertex shader and photographic PBR sampling
        "Cyclist",
        "SkyIslandRock", // proximity-filtered fractures, minerals and scree
        "World", // main terrain, road and rider fragment shader for all worlds
        "Nature", // trees, ferns and grass
        "ShadowPass",
        "Wildlife",
        "SectionSign",
        "Post", // ambient occlusion, reflections, TAA, bloom and tonemapping
        "PBRAssets", // imported USDZ / glTF models
        "SkyCloudPasses", // cloud raymarch, upsample and near whiteout
        "SkyEffects", // waterfalls, thermals, jet streams and wing sails
        "KelpCommon", // underwater optics, Beer-Lambert scattering, caustics & KelpUniforms
        "KelpSky", // Snell's window overhead ocean surface & pelagic backdrop
        "KelpWorld", // 4-biome underwater seabed, arches, chimneys, manta ray & shadow vertex shader
        "KelpEffects", // volumetric god-rays, translucent hydrothermal plumes, currents, bubbles, forecast & marine snow
        "KelpFloraAndFauna" // instanced giant kelp, corals, tube worms & marine fauna with toroidal manta-wake parting
    ].map { $0 + ".metal" }

    public static let source: String = {
        do { return try bundled.get() } catch { fatalError(error.localizedDescription) }
    }()

    /// Checked at launch so an incomplete app reports what is missing instead of crashing.
    static let bundled = Result { try load(from: bundledDirectory()) }

    struct MissingFileError: LocalizedError {
        let fileName: String
        let directory: URL
        var errorDescription: String? {
            "Ride is incomplete: the shader file “\(fileName)” could not be read from \(directory.path). Please reinstall Ride."
        }
    }

    static func load(from directory: URL) throws -> String {
        try fileNames.map { name in
            guard let text = try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8) else {
                throw MissingFileError(fileName: name, directory: directory)
            }
            return "#line 1 \"\(name)\"\n" + text // compile errors then name the file and its own line
        }.joined(separator: "\n")
    }

    /// `Ride.app` only ever uses its own `Contents/Resources`. Command-line and test builds use SwiftPM's `Ride_Ride.bundle`,
    /// found without `Bundle.module`, which traps when that bundle is absent.
    static func bundledDirectory() -> URL {
        // `Bundle.main` is wrong when the app's binary is started through a symlink; the bundle that owns this code is not.
        let hosts = [Bundle(for: RideShadersBundleToken.self), Bundle.main]
        let app = hosts.first { $0.bundleURL.pathExtension.lowercased() == "app" }
        let host = app ?? Bundle.main
        let ownShaders = (host.resourceURL ?? host.bundleURL).appendingPathComponent("Shaders", isDirectory: true)
        guard app == nil else { return ownShaders }
        let parents = hosts.flatMap { [$0.resourceURL, $0.bundleURL, $0.bundleURL.deletingLastPathComponent()].compactMap { $0 } }
        let found = parents.lazy
            .compactMap { Bundle(url: $0.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL }
            .map { $0.appendingPathComponent("Shaders", isDirectory: true) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        return found ?? ownShaders
    }
}
