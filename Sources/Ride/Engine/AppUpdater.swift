import AppKit
import CryptoKit
import Foundation

// MARK: - Version & Manifest Models

/// Comparable app version composed of semantic version string (`CFBundleShortVersionString`)
/// and monotonic integer build number (`CFBundleVersion`).
public struct AppVersion: Equatable, Comparable, Sendable, CustomStringConvertible {
    public let shortVersion: String
    public let build: Int

    public init(shortVersion: String, build: Int) {
        self.shortVersion = shortVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        self.build = build
    }

    public var description: String {
        "v\(shortVersion) (build \(build))"
    }

    public var numericComponents: [Int] {
        shortVersion
            .split(separator: ".")
            .map { part in
                let digits = part.prefix(while: { $0.isNumber })
                return Int(digits) ?? 0
            }
    }

    private static func normalizedComponents(_ lhs: [Int], _ rhs: [Int]) -> ([Int], [Int]) {
        let count = max(lhs.count, rhs.count)
        let a = lhs + Array(repeating: 0, count: max(0, count - lhs.count))
        let b = rhs + Array(repeating: 0, count: max(0, count - rhs.count))
        return (a, b)
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let (a, b) = normalizedComponents(lhs.numericComponents, rhs.numericComponents)
        return a == b && lhs.build == rhs.build
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let (a, b) = normalizedComponents(lhs.numericComponents, rhs.numericComponents)
        for i in 0..<a.count where a[i] != b[i] {
            return a[i] < b[i]
        }
        return lhs.build < rhs.build
    }

    public static func current(bundle: Bundle = .main) -> AppVersion {
        let short = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let buildStr = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AppVersion(
            shortVersion: (short?.isEmpty == false ? short! : "0.1.0"),
            build: Int(buildStr ?? "") ?? 1
        )
    }

    public static func currentGitCommit(bundle: Bundle = .main) -> String? {
        guard let commit = (bundle.object(forInfoDictionaryKey: "RideGitCommit") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !commit.isEmpty else {
            return nil
        }
        return commit
    }
}

/// Release metadata parsed either from GitHub Releases or from a local `<releasesDir>/latest.json`.
public struct AppReleaseManifest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let version: String
    public let build: Int
    public let gitCommit: String?
    public let publishedAt: Date?
    public let archiveFile: String
    public let sha256: String
    public let sizeBytes: Int64?
    public let minimumOSVersion: String?
    public let notes: String?
    /// Runtime-only remote asset URL populated exclusively from GitHub Releases API responses (never decoded from local JSON).
    public let downloadURL: URL?
    /// Runtime-only GitHub release page URL (never decoded from local JSON).
    public let releasePageURL: URL?
    /// Runtime-only indicator of whether a GitHub release specified an explicit integer build number (always true for local manifests).
    public let buildSpecified: Bool?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case version
        case build
        case gitCommit
        case publishedAt
        case archiveFile
        case sha256
        case sizeBytes
        case minimumOSVersion
        case notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        self.version = try c.decode(String.self, forKey: .version)
        self.build = try c.decode(Int.self, forKey: .build)
        self.gitCommit = try c.decodeIfPresent(String.self, forKey: .gitCommit)
        self.publishedAt = try c.decodeIfPresent(Date.self, forKey: .publishedAt)
        self.archiveFile = try c.decode(String.self, forKey: .archiveFile)
        self.sha256 = try c.decode(String.self, forKey: .sha256)
        self.sizeBytes = try c.decodeIfPresent(Int64.self, forKey: .sizeBytes)
        self.minimumOSVersion = try c.decodeIfPresent(String.self, forKey: .minimumOSVersion)
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes)
        self.downloadURL = nil
        self.releasePageURL = nil
        self.buildSpecified = nil
    }

    public init(
        schemaVersion: Int,
        version: String,
        build: Int,
        gitCommit: String?,
        publishedAt: Date?,
        archiveFile: String,
        sha256: String,
        sizeBytes: Int64?,
        minimumOSVersion: String?,
        notes: String?,
        downloadURL: URL? = nil,
        releasePageURL: URL? = nil,
        buildSpecified: Bool? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.version = version
        self.build = build
        self.gitCommit = gitCommit
        self.publishedAt = publishedAt
        self.archiveFile = archiveFile
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.minimumOSVersion = minimumOSVersion
        self.notes = notes
        self.downloadURL = downloadURL
        self.releasePageURL = releasePageURL
        self.buildSpecified = buildSpecified
    }

    public var hasExplicitBuild: Bool {
        buildSpecified ?? true
    }

    public var displayVersionLabel: String {
        hasExplicitBuild ? "v\(version) (build \(build))" : "v\(version)"
    }

    public var appVersion: AppVersion {
        AppVersion(shortVersion: version, build: build)
    }

    public var formattedSize: String? {
        guard let sizeBytes, sizeBytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: sizeBytes)
    }

    public func validate() throws {
        guard schemaVersion == 1 else {
            throw AppUpdaterError.invalidManifest(reason: "Unsupported manifest schemaVersion \(schemaVersion).")
        }
        let trimmedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionParts = trimmedVersion.split(separator: ".", omittingEmptySubsequences: false)
        guard !versionParts.isEmpty,
              versionParts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            throw AppUpdaterError.invalidManifest(reason: "Invalid version '\(version)'.")
        }
        guard build >= 1 else {
            throw AppUpdaterError.invalidManifest(reason: "Build number must be >= 1.")
        }
        try validateArchiveFileName()

        let normalizedHash = sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isHex = normalizedHash.count == 64 && normalizedHash.allSatisfy {
            ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f")
        }
        guard isHex else {
            throw AppUpdaterError.invalidManifest(reason: "Invalid SHA-256 checksum in manifest.")
        }
    }

    public func validateArchiveFileName() throws {
        let name = archiveFile
        guard !name.isEmpty,
              !name.contains("/"),
              !name.contains("\\"),
              !name.hasPrefix("."),
              name != "..",
              name.lowercased().hasSuffix(".zip") else {
            throw AppUpdaterError.invalidManifest(reason: "Unsafe or invalid archiveFile '\(archiveFile)'.")
        }
    }

    public func isCompatible(with osVersion: OperatingSystemVersion) -> Bool {
        guard let minStr = minimumOSVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !minStr.isEmpty else {
            return true
        }
        return Self.isOSVersion(osVersion, atLeast: minStr)
    }

    public static func isOSVersion(_ osVersion: OperatingSystemVersion, atLeast minimumVersionString: String) -> Bool {
        let trimmed = minimumVersionString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let parts = trimmed.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return true }
        let reqMajor = parts[0]
        let reqMinor = parts.count > 1 ? parts[1] : 0
        let reqPatch = parts.count > 2 ? parts[2] : 0
        if osVersion.majorVersion != reqMajor { return osVersion.majorVersion > reqMajor }
        if osVersion.minorVersion != reqMinor { return osVersion.minorVersion > reqMinor }
        return osVersion.patchVersion >= reqPatch
    }
}

public enum AppUpdaterError: LocalizedError, Equatable, Sendable {
    case releasesFolderMissing(path: String)
    case manifestMissing(path: String)
    case noPublishedRelease
    case networkError(reason: String)
    case invalidDownloadURL(url: String)
    case invalidManifest(reason: String)
    case incompatibleOS(required: String)
    case archiveMissing(fileName: String)
    case icloudDownloadTimedOut(fileName: String)
    case checksumMismatch(expected: String, actual: String)
    case notRunningFromAppBundle
    case installDestinationNotWritable(path: String)
    case extractionFailed(reason: String)
    case invalidAppBundle(reason: String)
    case relaunchHelperFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .releasesFolderMissing(let path):
            return "Releases folder not found at \(path)."
        case .manifestMissing(let path):
            return "No published release manifest found at \(path)."
        case .noPublishedRelease:
            return "No published GitHub release is available yet."
        case .networkError(let reason):
            return "Could not reach GitHub Releases: \(reason)"
        case .invalidDownloadURL(let url):
            return "Refused untrusted update download URL: \(url)"
        case .invalidManifest(let reason):
            return "Release metadata is invalid: \(reason)"
        case .incompatibleOS(let required):
            return "This update requires macOS \(required) or newer."
        case .archiveMissing(let fileName):
            return "Release archive '\(fileName)' is not in the releases folder yet."
        case .icloudDownloadTimedOut(let fileName):
            return "Timed out waiting for iCloud Drive to download '\(fileName)'. Check Wi-Fi and iCloud Drive status, then try again."
        case .checksumMismatch(let expected, let actual):
            return "Archive checksum mismatch (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .notRunningFromAppBundle:
            return "In-app updates only apply when running a packaged Ride.app bundle (not `swift run`)."
        case .installDestinationNotWritable(let path):
            return "Cannot update Ride.app because \(path) is not writable."
        case .extractionFailed(let reason):
            return "Failed to extract update archive: \(reason)"
        case .invalidAppBundle(let reason):
            return "Extracted Ride.app failed verification: \(reason)"
        case .relaunchHelperFailed(let reason):
            return "Failed to launch updater helper: \(reason)"
        }
    }
}

public enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(AppReleaseManifest)
    case downloadingFromICloud(AppReleaseManifest)
    case installing(AppReleaseManifest, stage: String)
    case folderUnavailable(path: String)
    case failed(message: String)

    public var isBusy: Bool {
        switch self {
        case .checking, .downloadingFromICloud, .installing:
            return true
        default:
            return false
        }
    }

    public var isCancellable: Bool {
        switch self {
        case .checking, .downloadingFromICloud:
            return true
        case .installing(_, let stage):
            return stage != AppUpdaterCore.relaunchStageTitle
        default:
            return false
        }
    }

    public var availableRelease: AppReleaseManifest? {
        switch self {
        case .updateAvailable(let manifest),
             .downloadingFromICloud(let manifest),
             .installing(let manifest, _):
            return manifest
        default:
            return nil
        }
    }
}

public enum ManifestCheckOutcome: Equatable, Sendable {
    case upToDate(AppReleaseManifest)
    case updateAvailable(AppReleaseManifest)
}

public struct StagedAppUpdate: Equatable, Sendable {
    public let targetAppURL: URL
    public let stagedAppURL: URL
    public let stagingRootURL: URL
}

// MARK: - Thread-Safe Data Accumulator for Async Process Pipes

private final class LockedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        let copy = data
        lock.unlock()
        return copy
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func testAndSet() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if value { return false }
        value = true
        return true
    }
}

// MARK: - Core File, iCloud, Verification & Staging Logic

public enum AppUpdaterCore {
    public static let expectedBundleIdentifier = "com.ride.indoorcycling"
    public static let manifestFileName = "latest.json"
    public static let stagingDirectoryPrefix = ".Ride-update-"
    public static let relaunchStageTitle = "Relaunching Ride…"
    public static let defaultGitHubRepo = "mhcoffin/ride"
    public static let defaultGitHubLatestReleaseURL = URL(string: "https://api.github.com/repos/mhcoffin/ride/releases/latest")!
    public static let defaultGitHubReleasesPageURL = URL(string: "https://github.com/mhcoffin/ride/releases")!

    public static var currentHostArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    /// Validates that a remote download URL uses HTTPS on an official GitHub release host.
    public static func isAllowedRemoteDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        return host == "github.com"
            || host == "api.github.com"
            || host == "githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    private struct GitHubReleaseAssetPayload: Decodable {
        let name: String
        let size: Int64?
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case size
            case browserDownloadURL = "browser_download_url"
        }
    }

    private struct GitHubReleasePayload: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let publishedAt: String?
        let htmlURL: String?
        let assets: [GitHubReleaseAssetPayload]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case draft
            case prerelease
            case publishedAt = "published_at"
            case htmlURL = "html_url"
            case assets
        }
    }

    /// Selects the preferred macOS zip asset compatible with `hostArchitecture` from a GitHub Release payload.
    private static func selectMacOSZipAsset(
        from assets: [GitHubReleaseAssetPayload],
        version: String,
        hostArchitecture: String = currentHostArchitecture
    ) -> GitHubReleaseAssetPayload? {
        let arch = hostArchitecture.lowercased()
        let zips = assets.filter { asset in
            let lower = asset.name.lowercased()
            guard lower.hasSuffix(".zip") else { return false }
            let isUniversal = lower.contains("universal")
            if isUniversal { return true }
            let mentionsArm = lower.contains("arm64") || lower.contains("aarch64")
            let mentionsX64 = lower.contains("x86_64") || lower.contains("amd64") || lower.contains("intel")
            if arch == "arm64" && mentionsX64 && !mentionsArm { return false }
            if arch == "x86_64" && mentionsArm && !mentionsX64 { return false }
            if arch != "arm64" && arch != "x86_64" && (mentionsArm || mentionsX64) { return false }
            return true
        }
        let preferredName = "ride-\(version.lowercased())-macos-\(arch).zip"
        if let exact = zips.first(where: { $0.name.lowercased() == preferredName }) {
            return exact
        }
        if let archMatch = zips.first(where: {
            let lower = $0.name.lowercased()
            return lower.contains("macos") && lower.contains(arch)
        }) {
            return archMatch
        }
        if let universal = zips.first(where: {
            let lower = $0.name.lowercased()
            return lower.contains("macos") && lower.contains("universal")
        }) {
            return universal
        }
        if let macOS = zips.first(where: { $0.name.lowercased().contains("macos") }) {
            return macOS
        }
        return zips.first(where: { $0.name.lowercased().hasPrefix("ride-") })
    }

    private static func parseISO8601Date(_ string: String?) -> Date? {
        guard let str = string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty else {
            return nil
        }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: str) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: str)
    }

    private static func firstRegexMatch(_ pattern: String, in text: String, captureGroup: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              captureGroup < match.numberOfRanges,
              let swiftRange = Range(match.range(at: captureGroup), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    /// Task delegate that blocks HTTP redirects to untrusted non-GitHub hosts before following them.
    private final class AllowedGitHubRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var _rejectedURL: String?

        var rejectedURL: String? {
            lock.lock()
            defer { lock.unlock() }
            return _rejectedURL
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let destination = request.url,
                  AppUpdaterCore.isAllowedRemoteDownloadURL(destination) else {
                lock.lock()
                _rejectedURL = request.url?.absoluteString ?? response.value(forHTTPHeaderField: "Location") ?? "<unknown>"
                lock.unlock()
                completionHandler(nil)
                task.cancel()
                return
            }
            completionHandler(request)
        }
    }

    private static func extractSHA256(
        forArchive archiveName: String,
        from text: String,
        allowBareDigest: Bool
    ) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: archiveName)
        // Require a full checksum line with exact archive filename boundary so other assets
        // (e.g. `.zip.sha256` or another arch zip) never match.
        if let exact = firstRegexMatch("(?m)^[ \\t]*([0-9a-f]{64})[ \\t]+\\*?\(escapedName)[ \\t\\r]*$", in: text) {
            return exact.lowercased()
        }
        guard allowBareDigest else { return nil }
        // Accept a bare digest only when the entire companion `.sha256` payload is that 64-hex hash.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let bare = firstRegexMatch("^([0-9a-f]{64})$", in: trimmed) {
            return bare.lowercased()
        }
        return nil
    }

    /// Returns the trusted companion `.sha256` asset URL from a GitHub Release JSON payload, if present.
    public static func extractGitHubSHA256AssetURL(
        from data: Data,
        hostArchitecture: String = currentHostArchitecture
    ) -> URL? {
        guard let payload = try? JSONDecoder().decode(GitHubReleasePayload.self, from: data) else {
            return nil
        }
        let version = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]+", with: "", options: .regularExpression)
        guard let zipAsset = selectMacOSZipAsset(from: payload.assets, version: version, hostArchitecture: hostArchitecture) else {
            return nil
        }
        let expectedChecksumName = (zipAsset.name + ".sha256").lowercased()
        guard let shaAsset = payload.assets.first(where: { $0.name.lowercased() == expectedChecksumName }),
              let url = URL(string: shaAsset.browserDownloadURL),
              isAllowedRemoteDownloadURL(url) else {
            return nil
        }
        return url
    }

    /// Decodes a GitHub Releases `/releases/latest` JSON payload into a validated `AppReleaseManifest`.
    public static func parseGitHubReleaseManifest(
        from data: Data,
        sha256AssetText: String? = nil,
        hostArchitecture: String = currentHostArchitecture
    ) throws -> AppReleaseManifest {
        let payload: GitHubReleasePayload
        do {
            payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw AppUpdaterError.invalidManifest(reason: error.localizedDescription)
        }

        if payload.draft == true {
            throw AppUpdaterError.noPublishedRelease
        }

        let cleanVersion = payload.tagName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]+", with: "", options: .regularExpression)
        guard !cleanVersion.isEmpty else {
            throw AppUpdaterError.invalidManifest(reason: "GitHub release tag_name is empty.")
        }

        guard let zipAsset = selectMacOSZipAsset(from: payload.assets, version: cleanVersion, hostArchitecture: hostArchitecture) else {
            throw AppUpdaterError.invalidManifest(
                reason: "GitHub release '\(payload.tagName)' does not contain a macOS (\(hostArchitecture)) .zip asset."
            )
        }

        guard let downloadURL = URL(string: zipAsset.browserDownloadURL),
              isAllowedRemoteDownloadURL(downloadURL) else {
            throw AppUpdaterError.invalidDownloadURL(url: zipAsset.browserDownloadURL)
        }

        let body = payload.body ?? ""
        let sha256: String
        if let assetText = sha256AssetText,
           let fromAsset = extractSHA256(forArchive: zipAsset.name, from: assetText, allowBareDigest: true) {
            sha256 = fromAsset
        } else if let fromBody = extractSHA256(forArchive: zipAsset.name, from: body, allowBareDigest: false) {
            sha256 = fromBody
        } else {
            throw AppUpdaterError.invalidManifest(reason: "Release '\(payload.tagName)' is missing a SHA-256 checksum for \(zipAsset.name).")
        }

        let parsedBuild: Int? = firstRegexMatch("\\*{0,2}Build:\\*{0,2}\\s*([0-9]+)", in: body).flatMap(Int.init)
        let parsedCommit = firstRegexMatch("\\*{0,2}Build:\\*{0,2}\\s*[0-9]+\\s*\\(`?([0-9a-f]{6,40})`?\\)", in: body)
        let parsedMinOS = firstRegexMatch("macOS\\s+([0-9]+(?:\\.[0-9]+){0,2})\\+", in: body)
        let releasePageURL: URL? = payload.htmlURL
            .flatMap(URL.init(string:))
            .flatMap { isAllowedRemoteDownloadURL($0) ? $0 : nil }

        let trimmedNotes = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let manifest = AppReleaseManifest(
            schemaVersion: 1,
            version: cleanVersion,
            build: parsedBuild ?? 1,
            gitCommit: parsedCommit,
            publishedAt: parseISO8601Date(payload.publishedAt),
            archiveFile: zipAsset.name,
            sha256: sha256,
            sizeBytes: zipAsset.size,
            minimumOSVersion: parsedMinOS,
            notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
            downloadURL: downloadURL,
            releasePageURL: releasePageURL,
            buildSpecified: parsedBuild != nil
        )
        try manifest.validate()
        return manifest
    }

    public static func inspectGitHubLatestRelease(
        apiURL: URL = defaultGitHubLatestReleaseURL,
        currentVersion: AppVersion,
        currentOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        hostArchitecture: String = currentHostArchitecture,
        session: URLSession = .shared
    ) async throws -> ManifestCheckOutcome {
        guard isAllowedRemoteDownloadURL(apiURL) else {
            throw AppUpdaterError.invalidDownloadURL(url: apiURL.absoluteString)
        }

        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ride-macOS-Updater", forHTTPHeaderField: "User-Agent")

        let apiRedirectDelegate = AllowedGitHubRedirectDelegate()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: apiRedirectDelegate)
        } catch is CancellationError {
            if let rejected = apiRedirectDelegate.rejectedURL {
                throw AppUpdaterError.invalidDownloadURL(url: rejected)
            }
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            if let rejected = apiRedirectDelegate.rejectedURL {
                throw AppUpdaterError.invalidDownloadURL(url: rejected)
            }
            throw CancellationError()
        } catch {
            if let rejected = apiRedirectDelegate.rejectedURL {
                throw AppUpdaterError.invalidDownloadURL(url: rejected)
            }
            throw AppUpdaterError.networkError(reason: error.localizedDescription)
        }

        if let rejected = apiRedirectDelegate.rejectedURL {
            throw AppUpdaterError.invalidDownloadURL(url: rejected)
        }
        if let finalAPIURL = response.url, !isAllowedRemoteDownloadURL(finalAPIURL) {
            throw AppUpdaterError.invalidDownloadURL(url: finalAPIURL.absoluteString)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdaterError.networkError(reason: "Unexpected response from GitHub.")
        }
        if http.statusCode == 404 {
            throw AppUpdaterError.noPublishedRelease
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            throw AppUpdaterError.networkError(reason: "GitHub API rate limit reached (HTTP \(http.statusCode)). Try again shortly.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw AppUpdaterError.networkError(reason: "HTTP \(http.statusCode)")
        }

        let manifest: AppReleaseManifest
        do {
            manifest = try parseGitHubReleaseManifest(from: data, hostArchitecture: hostArchitecture)
        } catch let initialError as AppUpdaterError {
            if case .invalidManifest = initialError,
               let shaURL = extractGitHubSHA256AssetURL(from: data, hostArchitecture: hostArchitecture) {
                var shaReq = URLRequest(url: shaURL)
                shaReq.timeoutInterval = 15
                shaReq.cachePolicy = .reloadIgnoringLocalCacheData
                shaReq.setValue("Ride-macOS-Updater", forHTTPHeaderField: "User-Agent")
                let shaRedirectDelegate = AllowedGitHubRedirectDelegate()
                let shaData: Data
                let shaResp: URLResponse
                do {
                    (shaData, shaResp) = try await session.data(for: shaReq, delegate: shaRedirectDelegate)
                } catch is CancellationError {
                    if let rejected = shaRedirectDelegate.rejectedURL {
                        throw AppUpdaterError.invalidDownloadURL(url: rejected)
                    }
                    throw CancellationError()
                } catch let urlErr as URLError where urlErr.code == .cancelled {
                    if let rejected = shaRedirectDelegate.rejectedURL {
                        throw AppUpdaterError.invalidDownloadURL(url: rejected)
                    }
                    throw CancellationError()
                } catch {
                    if let rejected = shaRedirectDelegate.rejectedURL {
                        throw AppUpdaterError.invalidDownloadURL(url: rejected)
                    }
                    throw AppUpdaterError.networkError(reason: error.localizedDescription)
                }
                if let rejected = shaRedirectDelegate.rejectedURL {
                    throw AppUpdaterError.invalidDownloadURL(url: rejected)
                }
                if let finalShaURL = shaResp.url, !isAllowedRemoteDownloadURL(finalShaURL) {
                    throw AppUpdaterError.invalidDownloadURL(url: finalShaURL.absoluteString)
                }
                guard let shaHTTP = shaResp as? HTTPURLResponse,
                      (200...299).contains(shaHTTP.statusCode),
                      let shaText = String(data: shaData, encoding: .utf8) else {
                    throw AppUpdaterError.invalidManifest(reason: "Failed to download release SHA-256 checksum asset.")
                }
                manifest = try parseGitHubReleaseManifest(
                    from: data,
                    sha256AssetText: shaText,
                    hostArchitecture: hostArchitecture
                )
            } else {
                throw initialError
            }
        }

        if manifest.appVersion > currentVersion {
            if let required = manifest.minimumOSVersion, !manifest.isCompatible(with: currentOSVersion) {
                throw AppUpdaterError.incompatibleOS(required: required)
            }
            return .updateAvailable(manifest)
        } else {
            return .upToDate(manifest)
        }
    }

    public static func defaultICloudReleasesDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Mobile Documents", isDirectory: true)
            .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
            .appendingPathComponent("RideReleases", isDirectory: true)
    }

    public static func decodeManifest(from data: Data) throws -> AppReleaseManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            let withFractional = ISO8601DateFormatter()
            withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFractional.date(from: str) {
                return date
            }
            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: str) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(str)"
            )
        }

        let manifest: AppReleaseManifest
        do {
            manifest = try decoder.decode(AppReleaseManifest.self, from: data)
        } catch {
            throw AppUpdaterError.invalidManifest(reason: error.localizedDescription)
        }
        try manifest.validate()
        return manifest
    }

    /// Streams `fileURL` in 1 MB chunks and returns lowercase hex SHA-256.
    public static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1024 * 1024
        while true {
            let chunk: Data = try autoreleasepool {
                try handle.read(upToCount: chunkSize) ?? Data()
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Ensures a file in iCloud Drive is downloaded locally (handles both FileProvider dataless files
    /// and legacy `.filename.icloud` stub files).
    /// - Parameters:
    ///   - preferCurrent: When `true` (e.g. for `latest.json`), if iCloud reports `.downloaded`
    ///     (stale local copy), requests a refresh and waits briefly for `.current` before falling back.
    ///   - missingGracePeriod: Optional grace window to wait if the file has not appeared yet
    ///     (useful when `latest.json` arrived moments before the archive).
    public static func materializeUbiquitousFileIfNeeded(
        at fileURL: URL,
        timeout: TimeInterval,
        pollInterval: TimeInterval = 0.25,
        preferCurrent: Bool = false,
        missingGracePeriod: TimeInterval = 0,
        onWaitingForICloud: (@MainActor @Sendable () -> Void)? = nil
    ) async throws -> Bool {
        let fm = FileManager.default
        let placeholderURL = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(fileURL.lastPathComponent).icloud")

        let sleepNs = UInt64(max(0.05, pollInterval) * 1_000_000_000)
        var notifiedWaiting = false

        // Wait briefly if neither the file nor a placeholder has appeared yet and a grace period was requested.
        if missingGracePeriod > 0,
           !fm.fileExists(atPath: fileURL.path),
           !fm.fileExists(atPath: placeholderURL.path) {
            let graceDeadline = Date().addingTimeInterval(missingGracePeriod)
            while Date() < graceDeadline {
                try Task.checkCancellation()
                if fm.fileExists(atPath: fileURL.path) || fm.fileExists(atPath: placeholderURL.path) {
                    break
                }
                if !notifiedWaiting {
                    notifiedWaiting = true
                    if let onWaitingForICloud { await onWaitingForICloud() }
                }
                try await Task.sleep(nanoseconds: sleepNs)
            }
        }

        let fileExists = fm.fileExists(atPath: fileURL.path)
        let placeholderExists = fm.fileExists(atPath: placeholderURL.path)
        guard fileExists || placeholderExists else {
            return false
        }

        if fileExists {
            let status = ubiquitousStatus(at: fileURL)
            if status == nil || status == .current {
                return true
            }
            if status == .downloaded && !preferCurrent {
                try? fm.startDownloadingUbiquitousItem(at: fileURL)
                return true
            }
            if status == .downloaded && preferCurrent {
                // Stale copy: nudge iCloud and wait briefly for `.current`, falling back to local copy if offline.
                try? fm.startDownloadingUbiquitousItem(at: fileURL)
                let refreshDeadline = Date().addingTimeInterval(min(5.0, timeout))
                while Date() < refreshDeadline {
                    try Task.checkCancellation()
                    if ubiquitousStatus(at: fileURL) == .current {
                        return true
                    }
                    try await Task.sleep(nanoseconds: sleepNs)
                }
                return true
            }
        }

        if !notifiedWaiting {
            notifiedWaiting = true
            if let onWaitingForICloud { await onWaitingForICloud() }
        }

        // Apple's API expects the real file URL; if that throws on a legacy stub, fall back to the stub URL.
        if (try? fm.startDownloadingUbiquitousItem(at: fileURL)) == nil, placeholderExists {
            try? fm.startDownloadingUbiquitousItem(at: placeholderURL)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try Task.checkCancellation()
            if fm.fileExists(atPath: fileURL.path) {
                let status = ubiquitousStatus(at: fileURL)
                if status == nil || status == .current || (status == .downloaded && !preferCurrent) {
                    return true
                }
            }
            try await Task.sleep(nanoseconds: sleepNs)
        }

        if fm.fileExists(atPath: fileURL.path) {
            let status = ubiquitousStatus(at: fileURL)
            if status == nil || status != .notDownloaded {
                return true
            }
        }
        throw AppUpdaterError.icloudDownloadTimedOut(fileName: fileURL.lastPathComponent)
    }

    private static func ubiquitousStatus(at url: URL) -> URLUbiquitousItemDownloadingStatus? {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true else {
            return nil
        }
        return values.ubiquitousItemDownloadingStatus
    }

    public static func inspectManifest(
        in releasesDirectory: URL,
        currentVersion: AppVersion,
        currentOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        downloadTimeout: TimeInterval = 15
    ) async throws -> ManifestCheckOutcome {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: releasesDirectory.path, isDirectory: &isDir), isDir.boolValue else {
            throw AppUpdaterError.releasesFolderMissing(path: releasesDirectory.path)
        }

        let manifestURL = releasesDirectory.appendingPathComponent(manifestFileName, isDirectory: false)
        let exists = try await materializeUbiquitousFileIfNeeded(
            at: manifestURL,
            timeout: downloadTimeout,
            preferCurrent: true
        )
        guard exists else {
            throw AppUpdaterError.manifestMissing(path: manifestURL.path)
        }

        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw AppUpdaterError.invalidManifest(reason: error.localizedDescription)
        }
        let manifest = try decodeManifest(from: data)

        if manifest.appVersion > currentVersion {
            if let required = manifest.minimumOSVersion, !manifest.isCompatible(with: currentOSVersion) {
                throw AppUpdaterError.incompatibleOS(required: required)
            }
            return .updateAvailable(manifest)
        } else {
            return .upToDate(manifest)
        }
    }

    /// Downloads (if evicted in iCloud), copies locally to avoid TOCTOU/eviction, verifies SHA-256,
    /// extracts with `ditto`, validates bundle metadata & code signature, strips quarantine attributes,
    /// and stages the extracted `Ride.app` into a sibling directory on the same filesystem as `targetAppURL`.
    public static func stageVerifiedUpdate(
        manifest: AppReleaseManifest,
        releasesDirectory: URL,
        targetAppURL: URL,
        expectedBundleID: String = expectedBundleIdentifier,
        currentOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        downloadTimeout: TimeInterval = 120,
        missingGracePeriod: TimeInterval = 0,
        onWaitingForICloud: (@MainActor @Sendable () -> Void)? = nil,
        onStage: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> StagedAppUpdate {
        try manifest.validate()
        if let required = manifest.minimumOSVersion, !manifest.isCompatible(with: currentOSVersion) {
            throw AppUpdaterError.incompatibleOS(required: required)
        }

        let resolvedTarget = targetAppURL.standardizedFileURL
        guard resolvedTarget.pathExtension.lowercased() == "app" else {
            throw AppUpdaterError.notRunningFromAppBundle
        }

        let fm = FileManager.default
        let targetParent = resolvedTarget.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: targetParent.path) else {
            throw AppUpdaterError.installDestinationNotWritable(path: targetParent.path)
        }

        let archiveURL = releasesDirectory.appendingPathComponent(manifest.archiveFile, isDirectory: false)
        let archiveExists = try await materializeUbiquitousFileIfNeeded(
            at: archiveURL,
            timeout: downloadTimeout,
            preferCurrent: false,
            missingGracePeriod: missingGracePeriod,
            onWaitingForICloud: onWaitingForICloud
        )
        guard archiveExists else {
            throw AppUpdaterError.archiveMissing(fileName: manifest.archiveFile)
        }

        let uuid = UUID().uuidString
        let tempExtractDir = fm.temporaryDirectory.appendingPathComponent("ride-extract-\(uuid)", isDirectory: true)
        try fm.createDirectory(at: tempExtractDir, withIntermediateDirectories: true)

        do {
            // Copy archive into local temp first so hashing and extraction read the exact same immutable file.
            if let onStage { await onStage("Copying archive…") }
            let localArchiveURL = tempExtractDir.appendingPathComponent("archive.zip", isDirectory: false)
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.copyItem(at: archiveURL, to: localArchiveURL)
            }.value

            return try await verifyAndStageLocalArchive(
                localArchiveURL: localArchiveURL,
                tempExtractDir: tempExtractDir,
                manifest: manifest,
                resolvedTarget: resolvedTarget,
                expectedBundleID: expectedBundleID,
                currentOSVersion: currentOSVersion,
                onStage: onStage
            )
        } catch {
            try? fm.removeItem(at: tempExtractDir)
            throw error
        }
    }

    /// Downloads a verified release zip from GitHub Releases, verifies SHA-256, extracts with `ditto`,
    /// validates bundle metadata & code signature, strips quarantine attributes, and stages `Ride.app`
    /// into a sibling directory on the same filesystem as `targetAppURL`.
    public static func stageVerifiedRemoteUpdate(
        manifest: AppReleaseManifest,
        targetAppURL: URL,
        session: URLSession = .shared,
        expectedBundleID: String = expectedBundleIdentifier,
        currentOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        onStage: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> StagedAppUpdate {
        try manifest.validate()
        if let required = manifest.minimumOSVersion, !manifest.isCompatible(with: currentOSVersion) {
            throw AppUpdaterError.incompatibleOS(required: required)
        }
        guard let downloadURL = manifest.downloadURL, isAllowedRemoteDownloadURL(downloadURL) else {
            throw AppUpdaterError.invalidDownloadURL(url: manifest.downloadURL?.absoluteString ?? "<missing>")
        }

        let resolvedTarget = targetAppURL.standardizedFileURL
        guard resolvedTarget.pathExtension.lowercased() == "app" else {
            throw AppUpdaterError.notRunningFromAppBundle
        }

        let fm = FileManager.default
        let targetParent = resolvedTarget.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: targetParent.path) else {
            throw AppUpdaterError.installDestinationNotWritable(path: targetParent.path)
        }

        let uuid = UUID().uuidString
        let tempExtractDir = fm.temporaryDirectory.appendingPathComponent("ride-extract-\(uuid)", isDirectory: true)
        try fm.createDirectory(at: tempExtractDir, withIntermediateDirectories: true)

        do {
            try Task.checkCancellation()
            if let onStage { await onStage("Downloading \(manifest.archiveFile)…") }
            var request = URLRequest(url: downloadURL)
            request.timeoutInterval = 300
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Ride-macOS-Updater", forHTTPHeaderField: "User-Agent")

            let downloadRedirectDelegate = AllowedGitHubRedirectDelegate()
            let downloadedTempURL: URL
            let response: URLResponse
            do {
                (downloadedTempURL, response) = try await session.download(for: request, delegate: downloadRedirectDelegate)
            } catch is CancellationError {
                if let rejected = downloadRedirectDelegate.rejectedURL {
                    throw AppUpdaterError.invalidDownloadURL(url: rejected)
                }
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if let rejected = downloadRedirectDelegate.rejectedURL {
                    throw AppUpdaterError.invalidDownloadURL(url: rejected)
                }
                throw CancellationError()
            } catch {
                if let rejected = downloadRedirectDelegate.rejectedURL {
                    throw AppUpdaterError.invalidDownloadURL(url: rejected)
                }
                throw AppUpdaterError.networkError(reason: error.localizedDescription)
            }

            defer {
                try? FileManager.default.removeItem(at: downloadedTempURL)
            }

            if let rejected = downloadRedirectDelegate.rejectedURL {
                throw AppUpdaterError.invalidDownloadURL(url: rejected)
            }
            if let finalURL = response.url, !isAllowedRemoteDownloadURL(finalURL) {
                throw AppUpdaterError.invalidDownloadURL(url: finalURL.absoluteString)
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                throw AppUpdaterError.networkError(reason: "Download failed (HTTP \(code)).")
            }

            let localArchiveURL = tempExtractDir.appendingPathComponent("archive.zip", isDirectory: false)
            try fm.moveItem(at: downloadedTempURL, to: localArchiveURL)

            return try await verifyAndStageLocalArchive(
                localArchiveURL: localArchiveURL,
                tempExtractDir: tempExtractDir,
                manifest: manifest,
                resolvedTarget: resolvedTarget,
                expectedBundleID: expectedBundleID,
                currentOSVersion: currentOSVersion,
                onStage: onStage
            )
        } catch {
            try? fm.removeItem(at: tempExtractDir)
            throw error
        }
    }

    private static func verifyAndStageLocalArchive(
        localArchiveURL: URL,
        tempExtractDir: URL,
        manifest: AppReleaseManifest,
        resolvedTarget: URL,
        expectedBundleID: String,
        currentOSVersion: OperatingSystemVersion,
        onStage: (@MainActor @Sendable (String) -> Void)?
    ) async throws -> StagedAppUpdate {
        let fm = FileManager.default
        let targetParent = resolvedTarget.deletingLastPathComponent()
        let uuid = UUID().uuidString
        var siblingStagingRoot: URL?
        do {
            try Task.checkCancellation()
            if let onStage { await onStage("Verifying checksum…") }
            let actualHash = try await Task.detached(priority: .userInitiated) {
                try sha256Hex(of: localArchiveURL)
            }.value
            let expectedHash = manifest.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard actualHash == expectedHash else {
                throw AppUpdaterError.checksumMismatch(expected: expectedHash, actual: actualHash)
            }

            try Task.checkCancellation()
            if let onStage { await onStage("Extracting Ride.app…") }

            let dittoResult = try await runProcess(
                executablePath: "/usr/bin/ditto",
                arguments: ["-x", "-k", localArchiveURL.path, tempExtractDir.path]
            )
            guard dittoResult.exitCode == 0 else {
                let msg = dittoResult.stderr.isEmpty ? "ditto exited with status \(dittoResult.exitCode)" : dittoResult.stderr
                throw AppUpdaterError.extractionFailed(reason: msg)
            }

            try Task.checkCancellation()
            if let onStage { await onStage("Verifying extracted bundle…") }
            let extractedApp = try locateAndValidateExtractedApp(
                in: tempExtractDir,
                expectedManifest: manifest,
                expectedBundleID: expectedBundleID,
                currentOSVersion: currentOSVersion
            )

            // Verify code signature integrity if the extracted bundle (or installed bundle) carries a signature.
            let extractedHasSig = fm.fileExists(
                atPath: extractedApp.appendingPathComponent("Contents/_CodeSignature").path
            )
            let installedHasSig = fm.fileExists(
                atPath: resolvedTarget.appendingPathComponent("Contents/_CodeSignature").path
            )
            if extractedHasSig || installedHasSig {
                let verifyResult = try await runProcess(
                    executablePath: "/usr/bin/codesign",
                    arguments: ["--verify", "--deep", "--strict", extractedApp.path]
                )
                guard verifyResult.exitCode == 0 else {
                    let detail = verifyResult.stderr.isEmpty ? "codesign verification failed" : verifyResult.stderr
                    throw AppUpdaterError.invalidAppBundle(reason: "Code signature check failed: \(detail)")
                }
            }

            // Strip any quarantine attributes that Finder/iCloud/browser may have attached.
            _ = try? await runProcess(
                executablePath: "/usr/bin/xattr",
                arguments: ["-dr", "com.apple.quarantine", extractedApp.path]
            )

            try Task.checkCancellation()
            if let onStage { await onStage("Staging update…") }
            let stagingRoot = targetParent.appendingPathComponent("\(stagingDirectoryPrefix)\(uuid)", isDirectory: true)
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            siblingStagingRoot = stagingRoot

            let stagedApp = stagingRoot.appendingPathComponent("Ride.app", isDirectory: true)
            try fm.moveItem(at: extractedApp, to: stagedApp)
            try? fm.removeItem(at: tempExtractDir)

            return StagedAppUpdate(
                targetAppURL: resolvedTarget,
                stagedAppURL: stagedApp,
                stagingRootURL: stagingRoot
            )
        } catch {
            try? fm.removeItem(at: tempExtractDir)
            if let root = siblingStagingRoot {
                try? fm.removeItem(at: root)
            }
            throw error
        }
    }

    /// Removes any leftover `.Ride-update-*` staging directories next to `appURL` from interrupted runs.
    public static func cleanupStaleStagingDirectories(nextTo appURL: URL) {
        let resolved = appURL.standardizedFileURL
        guard resolved.pathExtension.lowercased() == "app" else { return }
        let parent = resolved.deletingLastPathComponent()
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) else {
            return
        }
        for entry in entries where entry.lastPathComponent.hasPrefix(stagingDirectoryPrefix) {
            try? fm.removeItem(at: entry)
        }
    }

    private static func locateAndValidateExtractedApp(
        in directory: URL,
        expectedManifest: AppReleaseManifest,
        expectedBundleID: String,
        currentOSVersion: OperatingSystemVersion
    ) throws -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent("Ride.app", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
            throw AppUpdaterError.invalidAppBundle(reason: "Archive did not contain Ride.app at its root.")
        }

        let infoPlistURL = candidate
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plistObj = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let info = plistObj as? [String: Any] else {
            throw AppUpdaterError.invalidAppBundle(reason: "Missing or unreadable Contents/Info.plist.")
        }

        if let minOS = (info["LSMinimumSystemVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !minOS.isEmpty,
           !AppReleaseManifest.isOSVersion(currentOSVersion, atLeast: minOS) {
            throw AppUpdaterError.incompatibleOS(required: minOS)
        }

        guard let bundleID = info["CFBundleIdentifier"] as? String, bundleID == expectedBundleID else {
            throw AppUpdaterError.invalidAppBundle(
                reason: "Unexpected bundle identifier '\(info["CFBundleIdentifier"] as? String ?? "<missing>")'."
            )
        }

        guard let shortVersion = info["CFBundleShortVersionString"] as? String,
              shortVersion == expectedManifest.version else {
            throw AppUpdaterError.invalidAppBundle(
                reason: "Extracted version '\(info["CFBundleShortVersionString"] as? String ?? "<missing>")' did not match manifest '\(expectedManifest.version)'."
            )
        }

        let extractedBuild = (info["CFBundleVersion"] as? String).flatMap(Int.init)
        if expectedManifest.hasExplicitBuild {
            guard extractedBuild == expectedManifest.build else {
                throw AppUpdaterError.invalidAppBundle(
                    reason: "Extracted build '\(info["CFBundleVersion"] as? String ?? "<missing>")' did not match manifest '\(expectedManifest.build)'."
                )
            }
        } else {
            guard let extractedBuild, extractedBuild >= 1 else {
                throw AppUpdaterError.invalidAppBundle(
                    reason: "Extracted build '\(info["CFBundleVersion"] as? String ?? "<missing>")' is missing or invalid."
                )
            }
        }

        guard let execName = info["CFBundleExecutable"] as? String, !execName.isEmpty else {
            throw AppUpdaterError.invalidAppBundle(reason: "Missing CFBundleExecutable in Info.plist.")
        }
        let execURL = candidate
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(execName, isDirectory: false)
        guard fm.isExecutableFile(atPath: execURL.path) else {
            throw AppUpdaterError.invalidAppBundle(reason: "Executable Contents/MacOS/\(execName) is missing or not executable.")
        }

        return candidate
    }

    /// Writes a self-cleaning sibling-directory swap-and-relaunch script that receives all paths as
    /// positional arguments (never interpolated into shell code):
    /// - Waits up to `WAIT_TENTHS` (default 600 = 60s) for `WAIT_PID` to exit; if still alive, aborts
    ///   without swapping and cleans up `STAGING_ROOT`.
    /// - Moves `TARGET_APP` to a backup inside `STAGING_ROOT`, then moves `STAGED_APP` into `TARGET_APP`.
    /// - On any failure, restores the backup if needed, relaunches `TARGET_APP` (when `DO_RELAUNCH=1`),
    ///   and removes `STAGING_ROOT`.
    public static func writeSwapAndRelaunchScript(at scriptURL: URL) throws {
        let script = """
        #!/usr/bin/env bash
        set -euo pipefail
        trap '' HUP

        WAIT_PID="$1"
        TARGET_APP="$2"
        STAGED_APP="$3"
        STAGING_ROOT="$4"
        DO_RELAUNCH="$5"
        WAIT_TENTHS="${6:-600}"

        BACKUP_APP="$STAGING_ROOT/Ride.app.backup"
        HAD_TARGET=0
        SWAP_STARTED=0
        RELAUNCHED=0

        cleanup_on_exit() {
            local status=$?
            if [[ "$status" -ne 0 && "$SWAP_STARTED" -eq 1 ]]; then
                if [[ "$HAD_TARGET" -eq 1 && ! -e "$TARGET_APP" && -e "$BACKUP_APP" ]]; then
                    mv "$BACKUP_APP" "$TARGET_APP" || true
                fi
                if [[ "$DO_RELAUNCH" == "1" && "$RELAUNCHED" -eq 0 && -e "$TARGET_APP" ]]; then
                    /usr/bin/open "$TARGET_APP" || true
                    RELAUNCHED=1
                fi
            fi
            rm -rf "$STAGING_ROOT" || true
            exit "$status"
        }
        trap cleanup_on_exit EXIT

        if [[ "$WAIT_PID" =~ ^[0-9]+$ ]] && [[ "$WAIT_PID" -gt 0 ]]; then
            EXITED=0
            for _ in $(seq 1 "$WAIT_TENTHS"); do
                if ! kill -0 "$WAIT_PID" 2>/dev/null; then
                    EXITED=1
                    break
                fi
                sleep 0.1
            done
            if [[ "$EXITED" -eq 0 ]]; then
                # App did not quit in time; leave the running bundle untouched.
                exit 1
            fi
            sleep 0.2
        fi

        if [[ ! -d "$STAGED_APP" ]]; then
            SWAP_STARTED=1
            exit 1
        fi

        SWAP_STARTED=1
        if [[ -e "$TARGET_APP" ]]; then
            HAD_TARGET=1
            mv "$TARGET_APP" "$BACKUP_APP"
        fi

        mv "$STAGED_APP" "$TARGET_APP"

        if [[ "$DO_RELAUNCH" == "1" ]]; then
            /usr/bin/open "$TARGET_APP" || true
            RELAUNCHED=1
        fi
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
    }

    /// Launches the detached swap-and-relaunch helper script.
    public static func launchSwapHelper(
        for staged: StagedAppUpdate,
        waitForPID pid: Int32,
        relaunch: Bool,
        waitTimeoutTenths: Int = 600
    ) throws -> Process {
        let scriptURL = staged.stagingRootURL.appendingPathComponent("apply-update.sh", isDirectory: false)
        try writeSwapAndRelaunchScript(at: scriptURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            scriptURL.path,
            String(pid),
            staged.targetAppURL.path,
            staged.stagedAppURL.path,
            staged.stagingRootURL.path,
            relaunch ? "1" : "0",
            String(max(1, waitTimeoutTenths))
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw AppUpdaterError.relaunchHelperFailed(reason: error.localizedDescription)
        }
        return process
    }

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    /// Runs a subprocess asynchronously without blocking Swift's cooperative thread pool,
    /// and terminates the child process if the enclosing Swift Task is cancelled.
    private static func runProcess(executablePath: String, arguments: [String]) async throws -> ProcessOutput {
        try Task.checkCancellation()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let outBuffer = LockedDataBuffer()
        let errBuffer = LockedDataBuffer()
        let resumed = LockedFlag()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                outPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        outBuffer.append(chunk)
                    }
                }
                errPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        errBuffer.append(chunk)
                    }
                }

                process.terminationHandler = { terminated in
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    // Drain any remaining unread bytes after EOF.
                    let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remainingOut.isEmpty { outBuffer.append(remainingOut) }
                    let remainingErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remainingErr.isEmpty { errBuffer.append(remainingErr) }

                    guard resumed.testAndSet() else { return }
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let stdout = String(data: outBuffer.snapshot(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let stderr = String(data: errBuffer.snapshot(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(returning: ProcessOutput(
                        exitCode: terminated.terminationStatus,
                        stdout: stdout,
                        stderr: stderr
                    ))
                }

                do {
                    try process.run()
                } catch {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    if resumed.testAndSet() {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}

// MARK: - Observable MainActor Updater Controller

@MainActor
public final class AppUpdater: ObservableObject {
    private static let autoCheckDefaultsKey = "ride.updater.autoCheckOnLaunch"
    private static let customFolderDefaultsKey = "ride.updater.customReleasesFolderPath"

    @Published public private(set) var state: UpdateState = .idle
    @Published public var autoCheckOnLaunch: Bool {
        didSet {
            userDefaults.set(autoCheckOnLaunch, forKey: Self.autoCheckDefaultsKey)
        }
    }
    @Published public private(set) var customReleasesFolderPath: String?

    public let currentVersion: AppVersion
    public let currentGitCommit: String?

    private let bundle: Bundle
    private let userDefaults: UserDefaults
    private let urlSession: URLSession
    private let gitHubLatestReleaseURL: URL
    private let terminateHandler: @MainActor () -> Void
    private var hasPerformedStartupCheck = false
    private var activeTask: Task<Void, Never>?
    private var activeOperationID: UUID?

    public init(
        bundle: Bundle = .main,
        userDefaults: UserDefaults = .standard,
        urlSession: URLSession = .shared,
        gitHubLatestReleaseURL: URL = AppUpdaterCore.defaultGitHubLatestReleaseURL,
        terminateHandler: (@MainActor () -> Void)? = nil
    ) {
        self.bundle = bundle
        self.userDefaults = userDefaults
        self.urlSession = urlSession
        self.gitHubLatestReleaseURL = gitHubLatestReleaseURL
        self.terminateHandler = terminateHandler ?? AppUpdater.terminateApplicationForUpdate
        self.currentVersion = AppVersion.current(bundle: bundle)
        self.currentGitCommit = AppVersion.currentGitCommit(bundle: bundle)

        if userDefaults.object(forKey: Self.autoCheckDefaultsKey) == nil {
            self.autoCheckOnLaunch = true
        } else {
            self.autoCheckOnLaunch = userDefaults.bool(forKey: Self.autoCheckDefaultsKey)
        }

        let storedPath = userDefaults.string(forKey: Self.customFolderDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.customReleasesFolderPath = (storedPath?.isEmpty == false) ? storedPath : nil
    }

    public var releasesDirectory: URL {
        if let customPath = customReleasesFolderPath, !customPath.isEmpty {
            return URL(fileURLWithPath: customPath, isDirectory: true)
        }
        return AppUpdaterCore.defaultICloudReleasesDirectory()
    }

    public var isUsingCustomFolder: Bool {
        customReleasesFolderPath != nil
    }

    public var isUsingGitHubReleases: Bool {
        customReleasesFolderPath == nil
    }

    public var displayReleasesPath: String {
        if !isUsingCustomFolder {
            return "GitHub Releases (\(AppUpdaterCore.defaultGitHubRepo))"
        }
        let path = releasesDirectory.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let defaultICloud = AppUpdaterCore.defaultICloudReleasesDirectory().standardizedFileURL.path
        if path == defaultICloud {
            return "iCloud Drive / RideReleases"
        }
        if path == home {
            return "~"
        }
        let homePrefix = home.hasSuffix("/") ? home : home + "/"
        if path.hasPrefix(homePrefix) {
            return "~/" + path.dropFirst(homePrefix.count)
        }
        return path
    }

    public var canInstallInPlace: Bool {
        bundle.bundleURL.pathExtension.lowercased() == "app"
    }

    public var availableRelease: AppReleaseManifest? {
        state.availableRelease
    }

    public func setCustomReleasesFolder(_ url: URL?) {
        guard !state.isBusy else { return }
        let path = url?.standardizedFileURL.path
        customReleasesFolderPath = path
        if let path, !path.isEmpty {
            userDefaults.set(path, forKey: Self.customFolderDefaultsKey)
        } else {
            userDefaults.removeObject(forKey: Self.customFolderDefaultsKey)
        }
        checkForUpdates(userInitiated: true)
    }

    public func performStartupCheckIfEnabled() {
        guard !hasPerformedStartupCheck else { return }
        hasPerformedStartupCheck = true

        // Clean up any stale `.Ride-update-*` sibling directories left by an interrupted update.
        AppUpdaterCore.cleanupStaleStagingDirectories(nextTo: bundle.bundleURL)

        guard autoCheckOnLaunch else { return }

        let opID = UUID()
        activeOperationID = opID
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, self.activeOperationID == opID else { return }
            await self.runCheck(operationID: opID, userInitiated: false)
        }
    }

    public func checkForUpdates(userInitiated: Bool = true) {
        guard !state.isBusy else { return }
        let opID = UUID()
        activeOperationID = opID
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runCheck(operationID: opID, userInitiated: userInitiated)
        }
    }

    public func cancelActiveOperation() {
        guard state.isCancellable else { return }
        let manifestToRestore = state.availableRelease
        activeOperationID = nil
        activeTask?.cancel()
        activeTask = nil
        if let manifestToRestore {
            state = .updateAvailable(manifestToRestore)
        } else {
            state = .idle
        }
    }

    /// Exposed internally for unit testing state transitions deterministically.
    internal func runCheckNow(userInitiated: Bool) async {
        let opID = UUID()
        activeOperationID = opID
        await runCheck(operationID: opID, userInitiated: userInitiated)
    }

    private func runCheck(operationID: UUID, userInitiated: Bool) async {
        let useCustomFolder = isUsingCustomFolder
        let dir = releasesDirectory
        let version = currentVersion
        let session = urlSession
        let apiURL = gitHubLatestReleaseURL
        state = .checking

        do {
            let outcome: ManifestCheckOutcome
            if useCustomFolder {
                outcome = try await AppUpdaterCore.inspectManifest(
                    in: dir,
                    currentVersion: version
                )
            } else {
                outcome = try await AppUpdaterCore.inspectGitHubLatestRelease(
                    apiURL: apiURL,
                    currentVersion: version,
                    session: session
                )
            }
            guard !Task.isCancelled, activeOperationID == operationID else { return }
            switch outcome {
            case .updateAvailable(let manifest):
                state = .updateAvailable(manifest)
            case .upToDate:
                state = .upToDate(checkedAt: Date())
            }
        } catch is CancellationError {
            return
        } catch let error as AppUpdaterError {
            guard !Task.isCancelled, activeOperationID == operationID else { return }
            switch error {
            case .releasesFolderMissing(let path):
                state = .folderUnavailable(path: path)
            default:
                if userInitiated {
                    state = .failed(message: error.localizedDescription)
                } else {
                    state = .idle
                }
            }
        } catch {
            guard !Task.isCancelled, activeOperationID == operationID else { return }
            if userInitiated {
                state = .failed(message: error.localizedDescription)
            } else {
                state = .idle
            }
        }
    }

    public func installAvailableUpdate() {
        guard let manifest = state.availableRelease, !state.isBusy else { return }
        let useRemoteSource = isUsingGitHubReleases
        let dir = releasesDirectory
        let targetAppURL = bundle.bundleURL
        let session = urlSession
        let opID = UUID()
        activeOperationID = opID

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            self.state = .installing(manifest, stage: "Preparing update…")

            var stagedUpdate: StagedAppUpdate?
            do {
                let staged: StagedAppUpdate
                if useRemoteSource {
                    staged = try await AppUpdaterCore.stageVerifiedRemoteUpdate(
                        manifest: manifest,
                        targetAppURL: targetAppURL,
                        session: session,
                        onStage: { [weak self] stage in
                            guard let self, self.activeOperationID == opID, self.state.isBusy else { return }
                            self.state = .installing(manifest, stage: stage)
                        }
                    )
                } else {
                    staged = try await AppUpdaterCore.stageVerifiedUpdate(
                        manifest: manifest,
                        releasesDirectory: dir,
                        targetAppURL: targetAppURL,
                        missingGracePeriod: 8.0,
                        onWaitingForICloud: { [weak self] in
                            guard let self, self.activeOperationID == opID, self.state.isBusy else { return }
                            self.state = .downloadingFromICloud(manifest)
                        },
                        onStage: { [weak self] stage in
                            guard let self, self.activeOperationID == opID, self.state.isBusy else { return }
                            self.state = .installing(manifest, stage: stage)
                        }
                    )
                }
                stagedUpdate = staged

                guard !Task.isCancelled, self.activeOperationID == opID else {
                    try? FileManager.default.removeItem(at: staged.stagingRootURL)
                    return
                }

                self.state = .installing(manifest, stage: AppUpdaterCore.relaunchStageTitle)
                _ = try AppUpdaterCore.launchSwapHelper(
                    for: staged,
                    waitForPID: ProcessInfo.processInfo.processIdentifier,
                    relaunch: true
                )
                // Dismiss any open sheets (which otherwise cause AppKit to silently ignore NSApp.terminate)
                // and terminate cleanly so the detached helper swaps Ride.app and relaunches it.
                self.terminateHandler()
            } catch is CancellationError {
                if let staged = stagedUpdate {
                    try? FileManager.default.removeItem(at: staged.stagingRootURL)
                }
                return
            } catch {
                if let staged = stagedUpdate {
                    try? FileManager.default.removeItem(at: staged.stagingRootURL)
                }
                guard !Task.isCancelled, self.activeOperationID == opID else { return }
                self.state = .failed(message: error.localizedDescription)
            }
        }
    }

    /// Ends all attached AppKit sheets so `NSApp.terminate(nil)` is never silently vetoed by an open modal sheet.
    public static func dismissAttachedSheets(in windows: [NSWindow]) {
        for window in windows {
            for sheet in window.sheets.reversed() {
                window.endSheet(sheet)
                sheet.orderOut(nil)
            }
        }
    }

    /// Reliably terminates Ride for an in-place update handoff:
    /// 1. Ends all attached sheets (macOS ignores `NSApp.terminate(nil)` while a sheet is presented).
    /// 2. Calls `NSApp.terminate(nil)` on the next run-loop tick (and retries after ordering out windows if needed).
    /// 3. Falls back to posting `willTerminateNotification` + `exit(0)` after 1.5 s so the updater can never wedge.
    public static func terminateApplicationForUpdate() {
        dismissAttachedSheets(in: NSApp.windows)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated {
                NSApp.terminate(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            MainActor.assumeIsolated {
                dismissAttachedSheets(in: NSApp.windows)
                for window in NSApp.windows {
                    window.orderOut(nil)
                }
                NSApp.terminate(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.50) {
            MainActor.assumeIsolated {
                NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
                Foundation.exit(0)
            }
        }
    }
}
