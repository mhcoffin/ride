import AppKit
import AuthenticationServices
import Darwin
import Foundation
import Network

// MARK: - Strava Models & Errors

public enum StravaAuthMode: String, Codable, Equatable, Sendable {
    case broker
    case personalApp
}

public struct StravaBrokerConfiguration: Equatable, Sendable {
    public static let infoPlistClientIDKey = "RideStravaClientID"
    public static let infoPlistBrokerURLKey = "RideStravaBrokerURL"
    public static let envClientIDKey = "RIDE_STRAVA_CLIENT_ID"
    public static let envBrokerURLKey = "RIDE_STRAVA_BROKER_URL"

    public let clientID: String
    public let baseURL: URL

    public init?(clientID: String, baseURLString: String) {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty,
              trimmedID.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !trimmedID.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }

        let trimmedURL = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty,
              var comps = URLComponents(string: trimmedURL),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(),
              !host.isEmpty,
              comps.user == nil,
              comps.password == nil,
              comps.query == nil,
              comps.fragment == nil else {
            return nil
        }

        let isAllowedScheme = (scheme == "https") || (scheme == "http" && (host == "localhost" || host == "127.0.0.1"))
        guard isAllowedScheme else { return nil }

        var normalizedPath = comps.path
        while normalizedPath.hasSuffix("/") {
            normalizedPath.removeLast()
        }
        comps.path = normalizedPath

        guard let normalizedURL = comps.url else { return nil }
        self.clientID = trimmedID
        self.baseURL = normalizedURL
    }

    public var callbackURL: URL {
        endpointURL(suffix: "/strava/callback")
    }

    public var exchangeURL: URL {
        endpointURL(suffix: "/strava/exchange")
    }

    public var refreshURL: URL {
        endpointURL(suffix: "/strava/refresh")
    }

    private func endpointURL(suffix: String) -> URL {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = comps.path + suffix
        return comps.url!
    }

    public static func loadDefault(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> StravaBrokerConfiguration? {
        let envID = environment[envClientIDKey]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let envURL = environment[envBrokerURLKey]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plistID = (bundle.object(forInfoDictionaryKey: infoPlistClientIDKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let plistURL = (bundle.object(forInfoDictionaryKey: infoPlistBrokerURLKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedID = (envID?.isEmpty == false ? envID : plistID) ?? ""
        let resolvedURL = (envURL?.isEmpty == false ? envURL : plistURL) ?? ""
        return StravaBrokerConfiguration(clientID: resolvedID, baseURLString: resolvedURL)
    }
}

public struct StravaCredentials: Codable, Equatable, Sendable {
    public var authMode: StravaAuthMode
    public var brokerBaseURL: String?
    public var clientID: String
    public var clientSecret: String
    public var accessToken: String?
    public var refreshToken: String?
    public var expiresAt: TimeInterval?
    public var athleteName: String?
    public var athleteID: Int64?

    public init(
        authMode: StravaAuthMode = .personalApp,
        brokerBaseURL: String? = nil,
        clientID: String = "",
        clientSecret: String = "",
        accessToken: String? = nil,
        refreshToken: String? = nil,
        expiresAt: TimeInterval? = nil,
        athleteName: String? = nil,
        athleteID: Int64? = nil
    ) {
        self.authMode = authMode
        self.brokerBaseURL = brokerBaseURL
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.athleteName = athleteName
        self.athleteID = athleteID
    }

    private enum CodingKeys: String, CodingKey {
        case authMode
        case brokerBaseURL
        case clientID
        case clientSecret
        case accessToken
        case refreshToken
        case expiresAt
        case athleteName
        case athleteID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.authMode = try container.decodeIfPresent(StravaAuthMode.self, forKey: .authMode) ?? .personalApp
        self.brokerBaseURL = try container.decodeIfPresent(String.self, forKey: .brokerBaseURL)
        self.clientID = try container.decodeIfPresent(String.self, forKey: .clientID) ?? ""
        self.clientSecret = try container.decodeIfPresent(String.self, forKey: .clientSecret) ?? ""
        self.accessToken = try container.decodeIfPresent(String.self, forKey: .accessToken)
        self.refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        self.expiresAt = try container.decodeIfPresent(TimeInterval.self, forKey: .expiresAt)
        self.athleteName = try container.decodeIfPresent(String.self, forKey: .athleteName)
        self.athleteID = try container.decodeIfPresent(Int64.self, forKey: .athleteID)
    }

    public var hasPersonalAppConfig: Bool {
        !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasAppConfig: Bool {
        switch authMode {
        case .broker:
            return !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .personalApp:
            return hasPersonalAppConfig
        }
    }

    public var isAuthorized: Bool {
        let hasTokens = (refreshToken?.isEmpty == false) && (accessToken?.isEmpty == false)
        switch authMode {
        case .broker:
            return hasTokens
        case .personalApp:
            return hasPersonalAppConfig && hasTokens
        }
    }

    public func needsTokenRefresh(now: Date = Date(), leewaySeconds: TimeInterval = 300) -> Bool {
        guard let expiresAt else { return true }
        return now.timeIntervalSince1970 >= (expiresAt - leewaySeconds)
    }
}

public enum StravaError: LocalizedError, Equatable, Sendable {
    case missingAppCredentials
    case brokerNotConfigured
    case notConnected
    case uploadAlreadyInProgress
    case oauthListenerFailed(reason: String)
    case oauthSessionFailed(reason: String)
    case oauthDenied(reason: String)
    case oauthStateMismatch
    case oauthTimedOut
    case httpError(statusCode: Int, message: String)
    case invalidResponse(reason: String)
    case uploadProcessingFailed(reason: String)
    case uploadTimedOut(uploadID: Int64)
    case fitFileMissing(path: String)

    public var errorDescription: String? {
        switch self {
        case .missingAppCredentials:
            return "Enter your Strava API Client ID and Client Secret first (from strava.com/settings/api)."
        case .brokerNotConfigured:
            return "1-click Strava sign-in is not configured in this build yet. Configure RIDE_STRAVA_CLIENT_ID and RIDE_STRAVA_BROKER_URL, or use Advanced: personal Strava API app."
        case .notConnected:
            return "Strava is not connected yet. Connect your Strava account in Setup → Strava & Rides."
        case .uploadAlreadyInProgress:
            return "An upload is already in progress."
        case .oauthListenerFailed(let reason):
            return "Could not start local OAuth callback listener: \(reason)"
        case .oauthSessionFailed(let reason):
            return "Strava sign-in could not start: \(reason)"
        case .oauthDenied(let reason):
            return "Strava authorization was not granted: \(reason)"
        case .oauthStateMismatch:
            return "Strava authorization state mismatch. Please try connecting again."
        case .oauthTimedOut:
            return "Timed out waiting for Strava authorization in your browser."
        case .httpError(let statusCode, let message):
            return "Strava API error (HTTP \(statusCode)): \(message)"
        case .invalidResponse(let reason):
            return "Unexpected response from Strava: \(reason)"
        case .uploadProcessingFailed(let reason):
            return "Strava could not process the ride: \(reason)"
        case .uploadTimedOut(let uploadID):
            return "Strava is still processing upload #\(uploadID). Check your Strava profile in a moment."
        case .fitFileMissing(let path):
            return "Saved .fit file not found at \(path)."
        }
    }
}

public enum StravaAuthState: Equatable, Sendable {
    case disconnected
    case waitingForBrowser
    case exchangingToken
    case connected(athleteName: String?)
    case failed(message: String)
}

public enum StravaUploadState: Equatable, Sendable {
    case idle
    case uploading
    case processing(uploadID: Int64)
    case succeeded(activityID: Int64)
    case failed(message: String)

    public var isBusy: Bool {
        switch self {
        case .uploading, .processing:
            return true
        default:
            return false
        }
    }
}

// MARK: - Strava Wire DTOs & Multipart Builder (Testable Helpers)

public struct StravaTokenResponse: Decodable, Sendable {
    public struct Athlete: Decodable, Sendable {
        public let id: Int64?
        public let firstname: String?
        public let lastname: String?

        public var fullName: String? {
            let parts = [firstname, lastname]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    public let access_token: String
    public let refresh_token: String
    public let expires_at: TimeInterval
    public let athlete: Athlete?
}

public struct StravaUploadStatusResponse: Decodable, Sendable {
    public let id: Int64
    public let external_id: String?
    public let error: String?
    public let status: String?
    public let activity_id: Int64?
}

public enum StravaMultipartBuilder {
    public static func buildFITUploadBody(
        boundary: String,
        fitData: Data,
        fileName: String,
        name: String,
        description: String,
        externalID: String,
        trainer: Bool = true
    ) -> Data {
        var body = Data()
        let crlf = "\r\n"

        func appendField(_ fieldName: String, _ value: String) {
            body.append(Data("--\(boundary)\(crlf)".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"\(crlf)\(crlf)".utf8))
            body.append(Data("\(value)\(crlf)".utf8))
        }

        appendField("data_type", "fit")
        appendField("name", name)
        if !description.isEmpty {
            appendField("description", description)
        }
        appendField("trainer", trainer ? "1" : "0")
        appendField("external_id", externalID)

        let sanitizedFileName = fileName
            .replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")

        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(sanitizedFileName)\"\(crlf)".utf8))
        body.append(Data("Content-Type: application/octet-stream\(crlf)\(crlf)".utf8))
        body.append(fitData)
        body.append(Data(crlf.utf8))
        body.append(Data("--\(boundary)--\(crlf)".utf8))
        return body
    }

    /// Parses the HTTP request line `GET /callback?code=...&state=... HTTP/1.1` from a loopback callback.
    public static func parseCallbackQuery(fromHTTPRequest requestText: String) -> (path: String, query: [String: String])? {
        guard let firstLine = requestText.split(whereSeparator: \.isNewline).first else { return nil }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        let target = String(parts[1])
        guard let comps = URLComponents(string: "http://localhost\(target)") else { return nil }
        var dict: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            dict[item.name] = item.value ?? ""
        }
        return (comps.path, dict)
    }

    /// Extracts an existing activity ID from Strava's duplicate-upload error string
    /// (e.g. `"duplicate of activity 987654321"` or `"duplicate of <a href='/activities/987654321'>..."`).
    public static func extractDuplicateActivityID(from errorText: String) -> Int64? {
        let lower = errorText.lowercased()
        guard lower.contains("duplicate") else { return nil }
        let patterns = [
            #"duplicate of activity\s+(\d+)"#,
            #"/activities/(\d+)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: errorText, range: NSRange(errorText.startIndex..., in: errorText)),
               match.numberOfRanges >= 2,
               let range = Range(match.range(at: 1), in: errorText),
               let id = Int64(errorText[range]) {
                return id
            }
        }
        return nil
    }

    /// Checks whether Strava's granted `scope` query parameter explicitly includes `activity:write`.
    public static func hasActivityWriteScope(_ scopeParam: String?) -> Bool {
        guard let scopeParam else { return false }
        let trimmed = scopeParam.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let scopes = trimmed
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return scopes.contains("activity:write")
    }

    /// Parses a custom-scheme callback URL such as `ride://strava-callback?code=...&state=...&scope=...`.
    public static func parseCallbackURL(
        _ url: URL,
        expectedScheme: String = "ride",
        expectedHost: String = "strava-callback"
    ) -> [String: String]? {
        guard url.scheme?.lowercased() == expectedScheme.lowercased(),
              url.host?.lowercased() == expectedHost.lowercased(),
              url.path.isEmpty || url.path == "/",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var dict: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            dict[item.name] = item.value ?? ""
        }
        return dict
    }

    /// Validates OAuth callback query parameters (denial, CSRF state nonce, `activity:write` scope, and code).
    public static func validateCallbackQuery(_ query: [String: String], expectedState: String) throws -> String {
        if let err = query["error"], !err.isEmpty {
            throw StravaError.oauthDenied(reason: err)
        }
        guard query["state"] == expectedState else {
            throw StravaError.oauthStateMismatch
        }
        guard hasActivityWriteScope(query["scope"]) else {
            throw StravaError.oauthDenied(
                reason: "Please enable the 'Upload your activities' permission on Strava and reconnect."
            )
        }
        guard let code = query["code"], !code.isEmpty else {
            throw StravaError.invalidResponse(reason: "Missing authorization code from Strava.")
        }
        return code
    }

    /// Builds the Strava OAuth authorize URL for either the brokered or personal-app flow.
    public static func buildAuthorizeURL(clientID: String, redirectURI: String, state: String) -> URL? {
        var comps = URLComponents(string: "https://www.strava.com/oauth/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write,read"),
            URLQueryItem(name: "state", value: state)
        ]
        return comps.url
    }
}

// MARK: - macOS ASWebAuthenticationSession Wrapper

@MainActor
public protocol StravaWebAuthSessionControlling: AnyObject {
    func start(
        authURL: URL,
        callbackURLScheme: String,
        completion: @escaping @MainActor (Result<URL, Error>) -> Void
    ) -> Bool
    func cancel()
}

@MainActor
private final class SystemStravaWebAuthSessionController: NSObject, StravaWebAuthSessionControlling, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func start(
        authURL: URL,
        callbackURLScheme: String,
        completion: @escaping @MainActor (Result<URL, Error>) -> Void
    ) -> Bool {
        let authSession = ASWebAuthenticationSession(
            url: authURL,
            callbackURLScheme: callbackURLScheme
        ) { [weak self] callbackURL, error in
            Task { @MainActor in
                self?.session = nil
                if let error {
                    completion(.failure(error))
                } else if let callbackURL {
                    completion(.success(callbackURL))
                } else {
                    completion(.failure(StravaError.invalidResponse(reason: "Missing OAuth callback URL from Strava.")))
                }
            }
        }
        authSession.presentationContextProvider = self
        authSession.prefersEphemeralWebBrowserSession = false
        self.session = authSession
        guard authSession.start() else {
            self.session = nil
            return false
        }
        return true
    }

    func cancel() {
        session?.cancel()
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            if let key = NSApp?.keyWindow { return key }
            if let main = NSApp?.mainWindow { return main }
            if let visible = NSApp?.windows.first(where: { $0.isVisible }) { return visible }
            if let any = NSApp?.windows.first { return any }
            return NSWindow()
        }
    }
}

@MainActor
private final class WebAuthContinuationBox {
    private var continuation: CheckedContinuation<URL, Error>?
    private var isFinished = false

    func attach(_ cont: CheckedContinuation<URL, Error>) -> Bool {
        if isFinished {
            cont.resume(throwing: CancellationError())
            return false
        }
        continuation = cont
        return true
    }

    func finish(with result: Result<URL, Error>) {
        guard !isFinished else { return }
        isFinished = true
        let cont = continuation
        continuation = nil
        cont?.resume(with: result)
    }
}

// MARK: - Ephemeral Localhost OAuth Callback Listener

internal final class StravaOAuthLoopbackServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ride.strava.oauth.loopback")
    private let lock = NSLock()
    private let expectedState: String
    private var listener: NWListener?
    private var completed = false
    private var portResumed = false
    private var callbackContinuation: CheckedContinuation<[String: String], Error>?

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    private func claimPortResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if portResumed { return false }
        portResumed = true
        return true
    }

    private func registerListener(_ newListener: NWListener) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if completed { return false }
        self.listener = newListener
        return true
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let newListener = try NWListener(using: params)

        guard registerListener(newListener) else {
            newListener.cancel()
            throw CancellationError()
        }

        return try await withCheckedThrowingContinuation { (portCont: CheckedContinuation<UInt16, Error>) in
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = newListener?.port?.rawValue, self.claimPortResume() {
                        portCont.resume(returning: port)
                    }
                case .failed(let error):
                    if self.claimPortResume() {
                        portCont.resume(throwing: StravaError.oauthListenerFailed(reason: error.localizedDescription))
                    } else {
                        self.finish(with: .failure(StravaError.oauthListenerFailed(reason: error.localizedDescription)))
                    }
                case .cancelled:
                    if self.claimPortResume() {
                        portCont.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
        }
    }

    func waitForCallback(timeoutSeconds: TimeInterval = 180) async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[String: String], Error>) in
                lock.lock()
                if completed {
                    lock.unlock()
                    cont.resume(throwing: CancellationError())
                    return
                }
                callbackContinuation = cont
                lock.unlock()

                queue.asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                    self?.finish(with: .failure(StravaError.oauthTimedOut))
                }
            }
        } onCancel: {
            self.stop()
        }
    }

    func stop() {
        finish(with: .failure(CancellationError()))
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequestBytes(on: connection, buffer: Data())
    }

    private func receiveRequestBytes(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] chunk, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let chunk {
                accumulated.append(chunk)
            }

            let headerEndMarker = Data("\r\n\r\n".utf8)
            let hasCompleteHeaders = accumulated.range(of: headerEndMarker) != nil
            if !hasCompleteHeaders && !isComplete && error == nil && accumulated.count < 16_384 {
                self.receiveRequestBytes(on: connection, buffer: accumulated)
                return
            }

            guard let text = String(data: accumulated, encoding: .utf8),
                  let parsed = StravaMultipartBuilder.parseCallbackQuery(fromHTTPRequest: text) else {
                self.sendHTTP(connection: connection, status: "400 Bad Request", html: "<h3>Invalid OAuth request.</h3>")
                return
            }

            guard parsed.path == "/callback" else {
                self.sendHTTP(connection: connection, status: "404 Not Found", html: "Not found")
                return
            }

            // Ignore unrelated or mismatched-state local requests without aborting the live auth wait.
            if parsed.query["error"] == nil && parsed.query["state"] != self.expectedState {
                self.sendHTTP(connection: connection, status: "400 Bad Request", html: "<h3>Unexpected OAuth state.</h3>")
                return
            }

            let html: String
            if parsed.query["error"] != nil {
                html = "<html><body style='font-family:-apple-system;padding:32px'><h2>Strava authorization cancelled</h2><p>You can close this tab and return to Ride.</p></body></html>"
            } else {
                html = "<html><body style='font-family:-apple-system;padding:32px'><h2>Authorization received</h2><p>Finishing sign-in in Ride — you can close this tab and return to Ride.</p></body></html>"
            }

            self.sendHTTP(connection: connection, status: "200 OK", html: html)
            self.finish(with: .success(parsed.query))
        }
    }

    private func sendHTTP(connection: NWConnection, status: String, html: String) {
        let body = Data(html.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func finish(with result: Result<[String: String], Error>) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let cont = callbackContinuation
        callbackContinuation = nil
        let activeListener = listener
        listener = nil
        lock.unlock()

        activeListener?.cancel()
        cont?.resume(with: result)
    }
}

// MARK: - MainActor Strava Uploader Controller

@MainActor
public final class StravaUploader: ObservableObject {
    private static let autoUploadDefaultsKey = "ride.strava.autoUploadOnFinish"

    @Published public var clientID: String = ""
    @Published public var clientSecret: String = ""
    @Published public private(set) var authState: StravaAuthState = .disconnected
    @Published public private(set) var uploadState: StravaUploadState = .idle
    @Published public var autoUploadOnFinish: Bool {
        didSet {
            userDefaults.set(autoUploadOnFinish, forKey: Self.autoUploadDefaultsKey)
        }
    }

    public let brokerConfiguration: StravaBrokerConfiguration?

    private var credentials: StravaCredentials
    private let credentialsURL: URL
    private let urlSession: URLSession
    private let userDefaults: UserDefaults
    private let webAuthSessionFactory: @MainActor () -> any StravaWebAuthSessionControlling
    private var authTask: Task<Void, Never>?
    private var activeAuthID: UUID?
    private var activeUploadID: UUID?
    private var accountGeneration: UInt64 = 0
    private var activeLoopbackServer: StravaOAuthLoopbackServer?
    private var activeWebAuthSession: (any StravaWebAuthSessionControlling)?

    public init(
        credentialsURL: URL? = nil,
        urlSession: URLSession = .shared,
        userDefaults: UserDefaults = .standard,
        brokerConfiguration: StravaBrokerConfiguration? = StravaBrokerConfiguration.loadDefault(),
        webAuthSessionFactory: (@MainActor () -> any StravaWebAuthSessionControlling)? = nil
    ) {
        self.credentialsURL = credentialsURL ?? Self.defaultCredentialsURL()
        self.urlSession = urlSession
        self.userDefaults = userDefaults
        self.brokerConfiguration = brokerConfiguration
        self.webAuthSessionFactory = webAuthSessionFactory ?? { SystemStravaWebAuthSessionController() }
        self.autoUploadOnFinish = userDefaults.bool(forKey: Self.autoUploadDefaultsKey)

        let loaded = Self.loadCredentials(from: self.credentialsURL) ?? StravaCredentials()
        self.credentials = loaded
        if loaded.authMode == .personalApp {
            self.clientID = loaded.clientID
            self.clientSecret = loaded.clientSecret
        }
        self.authState = loaded.isAuthorized ? .connected(athleteName: loaded.athleteName) : .disconnected
    }

    nonisolated public static func defaultCredentialsURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Ride", isDirectory: true)
            .appendingPathComponent("strava_credentials.json", isDirectory: false)
    }

    public var isBrokerConfigured: Bool {
        brokerConfiguration != nil
    }

    public var isConnected: Bool {
        credentials.isAuthorized
    }

    public var connectedAuthMode: StravaAuthMode? {
        credentials.isAuthorized ? credentials.authMode : nil
    }

    public var connectedAthleteName: String? {
        credentials.athleteName
    }

    public func saveAppCredentials() {
        guard !credentials.isAuthorized || credentials.authMode == .personalApp else { return }
        credentials.authMode = .personalApp
        credentials.brokerBaseURL = nil
        credentials.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        credentials.clientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        persistCredentials()
    }

    public func disconnect() {
        cancelAuthorization()
        accountGeneration &+= 1
        activeUploadID = nil
        credentials.accessToken = nil
        credentials.refreshToken = nil
        credentials.expiresAt = nil
        credentials.athleteName = nil
        credentials.athleteID = nil
        if credentials.authMode == .broker {
            credentials.brokerBaseURL = nil
            credentials.clientID = ""
            credentials.clientSecret = ""
        }
        persistCredentials()
        authState = .disconnected
        uploadState = .idle
    }

    public func cancelAuthorization() {
        activeAuthID = nil
        activeWebAuthSession?.cancel()
        activeWebAuthSession = nil
        activeLoopbackServer?.stop()
        activeLoopbackServer = nil
        authTask?.cancel()
        authTask = nil
        if case .waitingForBrowser = authState {
            authState = credentials.isAuthorized ? .connected(athleteName: credentials.athleteName) : .disconnected
        } else if case .exchangingToken = authState {
            authState = credentials.isAuthorized ? .connected(athleteName: credentials.athleteName) : .disconnected
        }
    }

    public func resetUploadState() {
        guard !uploadState.isBusy else { return }
        uploadState = .idle
    }

    internal var activeAuthTaskForTesting: Task<Void, Never>? {
        authTask
    }

    internal func waitForActiveAuthorizationForTesting() async {
        await authTask?.value
    }

    /// Launches 1-click Strava OAuth via macOS `ASWebAuthenticationSession` and the configured stateless token broker.
    public func startBrokerAuthorization() {
        guard let config = brokerConfiguration else {
            authState = .failed(message: StravaError.brokerNotConfigured.localizedDescription)
            return
        }

        cancelAuthorization()
        let stateNonce = UUID().uuidString
        let authID = UUID()
        activeAuthID = authID

        guard let authURL = StravaMultipartBuilder.buildAuthorizeURL(
            clientID: config.clientID,
            redirectURI: config.callbackURL.absoluteString,
            state: stateNonce
        ) else {
            activeAuthID = nil
            authState = .failed(message: StravaError.invalidResponse(reason: "Could not build Strava authorize URL.").localizedDescription)
            return
        }

        authState = .waitingForBrowser
        authTask = Task { [weak self] in
            guard let self else { return }
            let sessionController = self.webAuthSessionFactory()
            self.activeWebAuthSession = sessionController
            defer {
                sessionController.cancel()
                if self.activeWebAuthSession === sessionController {
                    self.activeWebAuthSession = nil
                }
            }

            do {
                let callbackURL = try await self.runWebAuthSession(
                    controller: sessionController,
                    authURL: authURL,
                    callbackURLScheme: "ride"
                )
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                guard let query = StravaMultipartBuilder.parseCallbackURL(callbackURL) else {
                    throw StravaError.invalidResponse(reason: "Unexpected Strava callback URL.")
                }
                let code = try StravaMultipartBuilder.validateCallbackQuery(query, expectedState: stateNonce)

                self.authState = .exchangingToken
                let tokenResp = try await self.postTokenRequest(
                    to: config.exchangeURL,
                    parameters: ["code": code]
                )
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                self.accountGeneration &+= 1
                self.activeUploadID = nil
                self.uploadState = .idle
                self.credentials.authMode = .broker
                self.credentials.brokerBaseURL = config.baseURL.absoluteString
                self.credentials.clientID = config.clientID
                self.credentials.clientSecret = ""
                self.credentials.accessToken = tokenResp.access_token
                self.credentials.refreshToken = tokenResp.refresh_token
                self.credentials.expiresAt = tokenResp.expires_at
                self.credentials.athleteName = tokenResp.athlete?.fullName
                self.credentials.athleteID = tokenResp.athlete?.id
                self.activeAuthID = nil
                self.persistCredentials()
                self.authState = .connected(athleteName: self.credentials.athleteName)
            } catch {
                guard self.activeAuthID == authID else { return }
                self.activeAuthID = nil
                if Self.isWebAuthCancellation(error) {
                    self.authState = self.credentials.isAuthorized
                        ? .connected(athleteName: self.credentials.athleteName)
                        : .disconnected
                } else {
                    self.authState = .failed(message: error.localizedDescription)
                }
            }
        }
    }

    /// Launches browser OAuth2 authorization with a personal Strava API app and a temporary localhost callback server.
    public func startPersonalAppAuthorization() {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !trimmedSecret.isEmpty else {
            authState = .failed(message: StravaError.missingAppCredentials.localizedDescription)
            return
        }
        saveAppCredentials()

        cancelAuthorization()
        let cid = trimmedID
        let secret = trimmedSecret
        let stateNonce = UUID().uuidString
        let authID = UUID()
        activeAuthID = authID

        authState = .waitingForBrowser
        authTask = Task { [weak self] in
            guard let self else { return }
            let server = StravaOAuthLoopbackServer(expectedState: stateNonce)
            self.activeLoopbackServer = server
            defer {
                server.stop()
                if self.activeLoopbackServer === server {
                    self.activeLoopbackServer = nil
                }
            }

            do {
                let port = try await server.start()
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                let redirectURI = "http://localhost:\(port)/callback"
                guard let authURL = StravaMultipartBuilder.buildAuthorizeURL(
                    clientID: cid,
                    redirectURI: redirectURI,
                    state: stateNonce
                ) else {
                    throw StravaError.invalidResponse(reason: "Could not build Strava authorize URL.")
                }

                NSWorkspace.shared.open(authURL)

                let query = try await server.waitForCallback(timeoutSeconds: 180)
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                let code = try StravaMultipartBuilder.validateCallbackQuery(query, expectedState: stateNonce)

                self.authState = .exchangingToken
                let tokenResp = try await self.exchangeAuthorizationCode(code: code, clientID: cid, clientSecret: secret)
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                self.accountGeneration &+= 1
                self.activeUploadID = nil
                self.uploadState = .idle
                self.credentials.authMode = .personalApp
                self.credentials.brokerBaseURL = nil
                self.credentials.clientID = cid
                self.credentials.clientSecret = secret
                self.credentials.accessToken = tokenResp.access_token
                self.credentials.refreshToken = tokenResp.refresh_token
                self.credentials.expiresAt = tokenResp.expires_at
                self.credentials.athleteName = tokenResp.athlete?.fullName
                self.credentials.athleteID = tokenResp.athlete?.id
                self.activeAuthID = nil
                self.persistCredentials()
                self.authState = .connected(athleteName: self.credentials.athleteName)
            } catch is CancellationError {
                return
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                return
            } catch {
                guard self.activeAuthID == authID else { return }
                self.activeAuthID = nil
                self.authState = .failed(message: error.localizedDescription)
            }
        }
    }

    /// Backwards-compatible alias for the personal Strava API app authorization flow.
    public func startAuthorization() {
        startPersonalAppAuthorization()
    }

    private func runWebAuthSession(
        controller: any StravaWebAuthSessionControlling,
        authURL: URL,
        callbackURLScheme: String
    ) async throws -> URL {
        let box = WebAuthContinuationBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                guard !Task.isCancelled else {
                    controller.cancel()
                    box.finish(with: .failure(CancellationError()))
                    cont.resume(throwing: CancellationError())
                    return
                }
                guard box.attach(cont) else {
                    controller.cancel()
                    return
                }
                let started = controller.start(
                    authURL: authURL,
                    callbackURLScheme: callbackURLScheme
                ) { result in
                    box.finish(with: result)
                }
                if !started {
                    box.finish(with: .failure(StravaError.oauthSessionFailed(
                        reason: "macOS could not start the Strava sign-in session."
                    )))
                }
            }
        } onCancel: {
            Task { @MainActor in
                controller.cancel()
                box.finish(with: .failure(CancellationError()))
            }
        }
    }

    private static func isWebAuthCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlErr = error as? URLError, urlErr.code == .cancelled { return true }
        let nsErr = error as NSError
        return nsErr.domain == ASWebAuthenticationSessionErrorDomain &&
            nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
    }

    /// Uploads a `.fit` file on disk to Strava, refreshing the OAuth token automatically if needed,
    /// and polls until Strava finishes processing the upload and returns the `activity_id`.
    public func uploadFITFile(
        at fileURL: URL,
        title: String,
        description: String,
        externalID: String,
        trainer: Bool = true
    ) async throws -> Int64 {
        guard !uploadState.isBusy else {
            throw StravaError.uploadAlreadyInProgress
        }
        guard credentials.isAuthorized else {
            let err = StravaError.notConnected
            uploadState = .failed(message: err.localizedDescription)
            throw err
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let err = StravaError.fitFileMissing(path: fileURL.path)
            uploadState = .failed(message: err.localizedDescription)
            throw err
        }

        let fitData = try Data(contentsOf: fileURL)
        return try await uploadFITData(
            fitData,
            fileName: fileURL.lastPathComponent,
            title: title,
            description: description,
            externalID: externalID,
            trainer: trainer
        )
    }

    public func uploadFITData(
        _ fitData: Data,
        fileName: String,
        title: String,
        description: String,
        externalID: String,
        trainer: Bool = true,
        pollIntervalNanoseconds: UInt64 = 1_500_000_000,
        maxPollAttempts: Int = 30
    ) async throws -> Int64 {
        guard !uploadState.isBusy else {
            throw StravaError.uploadAlreadyInProgress
        }
        guard credentials.isAuthorized else {
            let err = StravaError.notConnected
            uploadState = .failed(message: err.localizedDescription)
            throw err
        }

        let generationAtStart = accountGeneration
        let uploadToken = UUID()
        activeUploadID = uploadToken
        uploadState = .uploading
        defer {
            if activeUploadID == uploadToken {
                activeUploadID = nil
            }
        }

        func verifyActiveAccount() throws {
            guard accountGeneration == generationAtStart,
                  activeUploadID == uploadToken,
                  credentials.isAuthorized else {
                throw StravaError.notConnected
            }
        }

        do {
            var token = try await ensureValidAccessToken(forceRefresh: false, expectedGeneration: generationAtStart)
            try verifyActiveAccount()
            let initialResponse: StravaUploadStatusResponse
            do {
                initialResponse = try await postUpload(
                    accessToken: token,
                    fitData: fitData,
                    fileName: fileName,
                    title: title,
                    description: description,
                    externalID: externalID,
                    trainer: trainer
                )
            } catch StravaError.httpError(let code, _) where code == 401 {
                try verifyActiveAccount()
                token = try await ensureValidAccessToken(forceRefresh: true, expectedGeneration: generationAtStart)
                try verifyActiveAccount()
                initialResponse = try await postUpload(
                    accessToken: token,
                    fitData: fitData,
                    fileName: fileName,
                    title: title,
                    description: description,
                    externalID: externalID,
                    trainer: trainer
                )
            }

            try verifyActiveAccount()
            if let resolvedID = try resolveUploadResponse(initialResponse) {
                uploadState = .succeeded(activityID: resolvedID)
                return resolvedID
            }

            let uploadID = initialResponse.id
            uploadState = .processing(uploadID: uploadID)

            for _ in 0..<max(1, maxPollAttempts) {
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
                try verifyActiveAccount()
                let status = try await fetchUploadStatus(accessToken: token, uploadID: uploadID)
                try verifyActiveAccount()
                if let resolvedID = try resolveUploadResponse(status) {
                    uploadState = .succeeded(activityID: resolvedID)
                    return resolvedID
                }
            }

            throw StravaError.uploadTimedOut(uploadID: uploadID)
        } catch {
            if activeUploadID == uploadToken && accountGeneration == generationAtStart {
                uploadState = .failed(message: error.localizedDescription)
            }
            throw error
        }
    }

    private func resolveUploadResponse(_ response: StravaUploadStatusResponse) throws -> Int64? {
        if let activityID = response.activity_id {
            return activityID
        }
        if let errMsg = response.error, !errMsg.isEmpty {
            if let existingID = StravaMultipartBuilder.extractDuplicateActivityID(from: errMsg) {
                return existingID
            }
            throw StravaError.uploadProcessingFailed(reason: errMsg)
        }
        return nil
    }

    // MARK: - HTTP Requests

    private func effectiveBrokerRefreshURL() -> URL? {
        if let config = brokerConfiguration,
           credentials.clientID.isEmpty || credentials.clientID == config.clientID {
            return config.refreshURL
        }
        if let savedBaseURL = credentials.brokerBaseURL,
           let savedConfig = StravaBrokerConfiguration(
               clientID: credentials.clientID.isEmpty ? "broker" : credentials.clientID,
               baseURLString: savedBaseURL
           ) {
            return savedConfig.refreshURL
        }
        return brokerConfiguration?.refreshURL
    }

    private func ensureValidAccessToken(forceRefresh: Bool, expectedGeneration: UInt64) async throws -> String {
        guard accountGeneration == expectedGeneration, credentials.isAuthorized else {
            throw StravaError.notConnected
        }
        if !forceRefresh,
           let token = credentials.accessToken,
           !token.isEmpty,
           !credentials.needsTokenRefresh() {
            return token
        }
        guard let refreshToken = credentials.refreshToken, !refreshToken.isEmpty else {
            authState = .disconnected
            throw StravaError.notConnected
        }

        let authModeAtStart = credentials.authMode
        do {
            let refreshed: StravaTokenResponse
            switch authModeAtStart {
            case .broker:
                guard let refreshURL = effectiveBrokerRefreshURL() else {
                    throw StravaError.brokerNotConfigured
                }
                refreshed = try await postTokenRequest(
                    to: refreshURL,
                    parameters: ["refresh_token": refreshToken]
                )
            case .personalApp:
                refreshed = try await refreshAccessToken(
                    refreshToken: refreshToken,
                    clientID: credentials.clientID,
                    clientSecret: credentials.clientSecret
                )
            }

            guard accountGeneration == expectedGeneration,
                  credentials.isAuthorized,
                  credentials.authMode == authModeAtStart,
                  credentials.refreshToken == refreshToken else {
                throw StravaError.notConnected
            }

            credentials.accessToken = refreshed.access_token
            credentials.refreshToken = refreshed.refresh_token
            credentials.expiresAt = refreshed.expires_at
            if let name = refreshed.athlete?.fullName {
                credentials.athleteName = name
            }
            persistCredentials()
            authState = .connected(athleteName: credentials.athleteName)
            return refreshed.access_token
        } catch {
            if case StravaError.httpError(let code, _) = error,
               code == 400 || code == 401,
               accountGeneration == expectedGeneration,
               credentials.isAuthorized,
               credentials.refreshToken == refreshToken {
                authState = .failed(message: "Strava session expired or revoked — please reconnect.")
            }
            throw error
        }
    }

    private func exchangeAuthorizationCode(
        code: String,
        clientID: String,
        clientSecret: String
    ) async throws -> StravaTokenResponse {
        try await postTokenRequest(
            to: URL(string: "https://www.strava.com/oauth/token")!,
            parameters: [
                "client_id": clientID,
                "client_secret": clientSecret,
                "code": code,
                "grant_type": "authorization_code"
            ]
        )
    }

    private func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String
    ) async throws -> StravaTokenResponse {
        try await postTokenRequest(
            to: URL(string: "https://www.strava.com/oauth/token")!,
            parameters: [
                "client_id": clientID,
                "client_secret": clientSecret,
                "refresh_token": refreshToken,
                "grant_type": "refresh_token"
            ]
        )
    }

    private func postTokenRequest(to url: URL, parameters: [String: String]) async throws -> StravaTokenResponse {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: parameters)

        let (data, response) = try await urlSession.data(for: req)
        try validateHTTPResponse(response, data: data)
        do {
            return try JSONDecoder().decode(StravaTokenResponse.self, from: data)
        } catch {
            throw StravaError.invalidResponse(reason: error.localizedDescription)
        }
    }

    private func postUpload(
        accessToken: String,
        fitData: Data,
        fileName: String,
        title: String,
        description: String,
        externalID: String,
        trainer: Bool
    ) async throws -> StravaUploadStatusResponse {
        let boundary = "RideFIT-\(UUID().uuidString)"
        let body = StravaMultipartBuilder.buildFITUploadBody(
            boundary: boundary,
            fitData: fitData,
            fileName: fileName,
            name: title,
            description: description,
            externalID: externalID,
            trainer: trainer
        )

        var req = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let (data, response) = try await urlSession.data(for: req)
        try validateHTTPResponse(response, data: data)
        do {
            return try JSONDecoder().decode(StravaUploadStatusResponse.self, from: data)
        } catch {
            throw StravaError.invalidResponse(reason: error.localizedDescription)
        }
    }

    private func fetchUploadStatus(accessToken: String, uploadID: Int64) async throws -> StravaUploadStatusResponse {
        var req = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads/\(uploadID)")!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await urlSession.data(for: req)
        try validateHTTPResponse(response, data: data)
        do {
            return try JSONDecoder().decode(StravaUploadStatusResponse.self, from: data)
        } catch {
            throw StravaError.invalidResponse(reason: error.localizedDescription)
        }
    }

    private func validateHTTPResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw StravaError.invalidResponse(reason: "Non-HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let rawMsg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let summary = rawMsg.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: http.statusCode) : String(rawMsg.prefix(240))
            throw StravaError.httpError(statusCode: http.statusCode, message: summary)
        }
    }

    // MARK: - Owner-Only Credentials Persistence (Atomic 0o600 via POSIX open + rename)

    private static func loadCredentials(from url: URL) -> StravaCredentials? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StravaCredentials.self, from: data)
    }

    private func persistCredentials() {
        let dir = credentialsURL.deletingLastPathComponent()
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(credentials) else { return }

        // Open temp file directly with mode 0o600 (O_CREAT|O_EXCL) so it is never world-readable,
        // write all bytes, close, then atomically rename into place.
        let tmpURL = dir.appendingPathComponent(".\(credentialsURL.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return }

        let writeOK: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
                remaining -= written
            }
            return true
        }
        let closeOK = (Darwin.close(fd) == 0)

        guard writeOK, closeOK, Darwin.rename(tmpURL.path, credentialsURL.path) == 0 else {
            try? fm.removeItem(at: tmpURL)
            return
        }
    }
}
