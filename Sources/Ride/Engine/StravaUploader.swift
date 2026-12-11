import AppKit
import Darwin
import Foundation
import Network

// MARK: - Strava Models & Errors

public struct StravaCredentials: Codable, Equatable, Sendable {
    public var clientID: String
    public var clientSecret: String
    public var accessToken: String?
    public var refreshToken: String?
    public var expiresAt: TimeInterval?
    public var athleteName: String?
    public var athleteID: Int64?

    public init(
        clientID: String = "",
        clientSecret: String = "",
        accessToken: String? = nil,
        refreshToken: String? = nil,
        expiresAt: TimeInterval? = nil,
        athleteName: String? = nil,
        athleteID: Int64? = nil
    ) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.athleteName = athleteName
        self.athleteID = athleteID
    }

    public var hasAppConfig: Bool {
        !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isAuthorized: Bool {
        hasAppConfig &&
        (refreshToken?.isEmpty == false) &&
        (accessToken?.isEmpty == false)
    }

    public func needsTokenRefresh(now: Date = Date(), leewaySeconds: TimeInterval = 300) -> Bool {
        guard let expiresAt else { return true }
        return now.timeIntervalSince1970 >= (expiresAt - leewaySeconds)
    }
}

public enum StravaError: LocalizedError, Equatable, Sendable {
    case missingAppCredentials
    case notConnected
    case uploadAlreadyInProgress
    case oauthListenerFailed(reason: String)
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
        case .notConnected:
            return "Strava is not connected yet. Connect your Strava account in Setup → Strava & Rides."
        case .uploadAlreadyInProgress:
            return "An upload is already in progress."
        case .oauthListenerFailed(let reason):
            return "Could not start local OAuth callback listener: \(reason)"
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
        trainer: Bool = false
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

    /// Checks whether Strava's granted `scope` query parameter includes `activity:write`.
    public static func hasActivityWriteScope(_ scopeParam: String?) -> Bool {
        guard let scopeParam, !scopeParam.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        let scopes = scopeParam
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return scopes.contains("activity:write")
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

    private var credentials: StravaCredentials
    private let credentialsURL: URL
    private let urlSession: URLSession
    private let userDefaults: UserDefaults
    private var authTask: Task<Void, Never>?
    private var activeAuthID: UUID?
    private var activeLoopbackServer: StravaOAuthLoopbackServer?

    public init(
        credentialsURL: URL? = nil,
        urlSession: URLSession = .shared,
        userDefaults: UserDefaults = .standard
    ) {
        self.credentialsURL = credentialsURL ?? Self.defaultCredentialsURL()
        self.urlSession = urlSession
        self.userDefaults = userDefaults
        self.autoUploadOnFinish = userDefaults.bool(forKey: Self.autoUploadDefaultsKey)

        let loaded = Self.loadCredentials(from: self.credentialsURL) ?? StravaCredentials()
        self.credentials = loaded
        self.clientID = loaded.clientID
        self.clientSecret = loaded.clientSecret
        self.authState = loaded.isAuthorized ? .connected(athleteName: loaded.athleteName) : .disconnected
    }

    nonisolated public static func defaultCredentialsURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Ride", isDirectory: true)
            .appendingPathComponent("strava_credentials.json", isDirectory: false)
    }

    public var isConnected: Bool {
        credentials.isAuthorized
    }

    public var connectedAthleteName: String? {
        credentials.athleteName
    }

    public func saveAppCredentials() {
        credentials.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        credentials.clientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        persistCredentials()
    }

    public func disconnect() {
        cancelAuthorization()
        credentials.accessToken = nil
        credentials.refreshToken = nil
        credentials.expiresAt = nil
        credentials.athleteName = nil
        credentials.athleteID = nil
        persistCredentials()
        authState = .disconnected
        uploadState = .idle
    }

    public func cancelAuthorization() {
        activeAuthID = nil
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

    /// Launches browser OAuth2 authorization with a temporary localhost callback server.
    public func startAuthorization() {
        saveAppCredentials()
        guard credentials.hasAppConfig else {
            authState = .failed(message: StravaError.missingAppCredentials.localizedDescription)
            return
        }

        cancelAuthorization()
        let cid = credentials.clientID
        let secret = credentials.clientSecret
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
                var comps = URLComponents(string: "https://www.strava.com/oauth/authorize")!
                comps.queryItems = [
                    URLQueryItem(name: "client_id", value: cid),
                    URLQueryItem(name: "response_type", value: "code"),
                    URLQueryItem(name: "redirect_uri", value: redirectURI),
                    URLQueryItem(name: "approval_prompt", value: "auto"),
                    URLQueryItem(name: "scope", value: "activity:write,read"),
                    URLQueryItem(name: "state", value: stateNonce)
                ]
                guard let authURL = comps.url else {
                    throw StravaError.invalidResponse(reason: "Could not build Strava authorize URL.")
                }

                NSWorkspace.shared.open(authURL)

                let query = try await server.waitForCallback(timeoutSeconds: 180)
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                if let err = query["error"], !err.isEmpty {
                    throw StravaError.oauthDenied(reason: err)
                }
                guard query["state"] == stateNonce else {
                    throw StravaError.oauthStateMismatch
                }
                guard StravaMultipartBuilder.hasActivityWriteScope(query["scope"]) else {
                    throw StravaError.oauthDenied(
                        reason: "Please enable the 'Upload your activities' permission on Strava and reconnect."
                    )
                }
                guard let code = query["code"], !code.isEmpty else {
                    throw StravaError.invalidResponse(reason: "Missing authorization code from Strava.")
                }

                self.authState = .exchangingToken
                let tokenResp = try await self.exchangeAuthorizationCode(code: code, clientID: cid, clientSecret: secret)
                try Task.checkCancellation()
                guard self.activeAuthID == authID else { return }

                self.credentials.clientID = cid
                self.credentials.clientSecret = secret
                self.credentials.accessToken = tokenResp.access_token
                self.credentials.refreshToken = tokenResp.refresh_token
                self.credentials.expiresAt = tokenResp.expires_at
                self.credentials.athleteName = tokenResp.athlete?.fullName ?? self.credentials.athleteName
                self.credentials.athleteID = tokenResp.athlete?.id ?? self.credentials.athleteID
                self.persistCredentials()
                self.authState = .connected(athleteName: self.credentials.athleteName)
            } catch is CancellationError {
                return
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                return
            } catch {
                guard self.activeAuthID == authID else { return }
                self.authState = .failed(message: error.localizedDescription)
            }
        }
    }

    /// Uploads a `.fit` file on disk to Strava, refreshing the OAuth token automatically if needed,
    /// and polls until Strava finishes processing the upload and returns the `activity_id`.
    public func uploadFITFile(
        at fileURL: URL,
        title: String,
        description: String,
        externalID: String,
        trainer: Bool = false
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
        trainer: Bool = false,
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

        uploadState = .uploading
        do {
            var token = try await ensureValidAccessToken(forceRefresh: false)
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
                token = try await ensureValidAccessToken(forceRefresh: true)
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

            if let resolvedID = try resolveUploadResponse(initialResponse) {
                uploadState = .succeeded(activityID: resolvedID)
                return resolvedID
            }

            let uploadID = initialResponse.id
            uploadState = .processing(uploadID: uploadID)

            for _ in 0..<max(1, maxPollAttempts) {
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
                let status = try await fetchUploadStatus(accessToken: token, uploadID: uploadID)
                if let resolvedID = try resolveUploadResponse(status) {
                    uploadState = .succeeded(activityID: resolvedID)
                    return resolvedID
                }
            }

            throw StravaError.uploadTimedOut(uploadID: uploadID)
        } catch {
            uploadState = .failed(message: error.localizedDescription)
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

    private func ensureValidAccessToken(forceRefresh: Bool) async throws -> String {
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

        do {
            let refreshed = try await refreshAccessToken(
                refreshToken: refreshToken,
                clientID: credentials.clientID,
                clientSecret: credentials.clientSecret
            )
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
            if case StravaError.httpError(let code, _) = error, code == 400 || code == 401 {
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
        try await postTokenRequest(parameters: [
            "client_id": clientID,
            "client_secret": clientSecret,
            "code": code,
            "grant_type": "authorization_code"
        ])
    }

    private func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String
    ) async throws -> StravaTokenResponse {
        try await postTokenRequest(parameters: [
            "client_id": clientID,
            "client_secret": clientSecret,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ])
    }

    private func postTokenRequest(parameters: [String: String]) async throws -> StravaTokenResponse {
        var req = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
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
