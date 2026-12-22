import Foundation

// MARK: What travels to the server

public struct Turn: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case writer, diary }
    public var role: Role
    public var text: String
    public init(_ role: Role, _ text: String) { self.role = role; self.text = text }

    /// The conversation so far, cut to fit. Older turns are dropped whole, and the
    /// result always starts with the writer, as the server requires.
    public static func recent(_ turns: [Turn], characterBudget: Int = 60_000, limit: Int = 200) -> [Turn] {
        var merged: [Turn] = []
        for turn in turns where !turn.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Two entries in a row happen when a reply failed. The model should see one turn.
            if merged.last?.role == turn.role { merged[merged.count - 1].text += "\n" + turn.text } else { merged.append(turn) }
        }
        var kept: [Turn] = []
        var used = 0
        for turn in merged.reversed().prefix(limit) {
            used += turn.text.count
            if used > characterBudget, !kept.isEmpty { break }
            kept.append(turn)
        }
        while kept.last?.role == .diary { kept.removeLast() }
        return kept.reversed()
    }
}

public struct Personality: Codable, Equatable, Sendable {
    public enum Temperament: String, Codable, CaseIterable, Sendable {
        case balanced, gentle, challenging, playful, scholarly
    }
    public var name: String
    public var temperament: Temperament
    public var guidance: String
    public init(name: String = "", temperament: Temperament = .balanced, guidance: String = "") {
        self.name = name; self.temperament = temperament; self.guidance = guidance
    }
}

public struct ReplyRequest: Codable, Equatable, Sendable {
    public struct Passage: Codable, Equatable, Sendable {
        public var date, writer, diary: String
        public init(date: String, writer: String, diary: String) { self.date = date; self.writer = writer; self.diary = diary }
    }
    public var requestId: UUID
    public var now: String
    public var personality: Personality
    public var turns: [Turn]
    public var memories: [String]
    public var passages: [Passage]
    public init(requestId: UUID, now: String, personality: Personality, turns: [Turn], memories: [String], passages: [Passage]) {
        self.requestId = requestId; self.now = now; self.personality = personality
        self.turns = turns; self.memories = memories; self.passages = passages
    }
}

public struct Transcription: Codable, Equatable, Sendable {
    public var text: String
    public var legible: Bool
}

// MARK: What can go wrong

public enum ServiceError: Error, Equatable, Sendable {
    case notConfigured
    case offline
    case serverUnreachable
    case wrongToken
    case providerCredentials
    case busy(retryAfter: Int?)
    case unavailable
    case declined
    /// The connection or the model stopped partway through.
    case interrupted

    static func from(code: String, retryAfter: Int?) -> ServiceError {
        switch code {
        case "unauthorized": .wrongToken
        case "provider_credentials": .providerCredentials
        case "rate_limited", "provider_busy", "duplicate": .busy(retryAfter: retryAfter)
        case "declined": .declined
        case "interrupted": .interrupted
        default: .unavailable
        }
    }

    static func from(_ error: Error) -> Error {
        if error is CancellationError { return error }
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return ServiceError.offline
        case .networkConnectionLost: return ServiceError.interrupted
        default: return ServiceError.serverUnreachable
        }
    }
}

// MARK: Server-sent events

/// Assembles server-sent events from lines.
struct EventParser {
    private var name = "message"
    private var data: [String] = []

    /// Feeds one line, without its newline. Returns an event when a blank line completes one.
    mutating func feed(_ line: String) -> (name: String, data: String)? {
        if line.isEmpty {
            defer { name = "message"; data = [] }
            return data.isEmpty ? nil : (name, data.joined(separator: "\n"))
        }
        if line.hasPrefix(":") { return nil }
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.hasPrefix(" ") { value.removeFirst() }
        switch parts[0] {
        case "event": name = value
        case "data": data.append(value)
        default: break
        }
        return nil
    }
}

// MARK: Client

/// Where the diary's server is and the secret that opens it.
public struct Connection: Equatable, Sendable {
    public var url: URL
    public var token: String

    /// Accepts what a person would type. Refuses plain HTTP unless the server is on the local network,
    /// because entries and the token would otherwise cross the internet unencrypted.
    public init?(address: String, token: String) {
        var address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !token.isEmpty else { return nil }
        if !address.contains("://") {
            let host = address.split(whereSeparator: { ":/".contains($0) }).first.map(String.init) ?? ""
            address = (Self.isLocal(host) ? "http://" : "https://") + address
        }
        while address.hasSuffix("/") { address.removeLast() }
        guard let url = URL(string: address), let host = url.host(), !host.isEmpty else { return nil }
        guard url.scheme == "https" || (url.scheme == "http" && Self.isLocal(host)) else { return nil }
        self.url = url
        self.token = token
    }

    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b)) || (a == 169 && b == 254)
    }
}

public struct DiaryService: Sendable {
    public var connection: Connection
    private let session: URLSession

    public init(connection: Connection, session: URLSession? = nil) {
        self.connection = connection
        self.session = session ?? Self.privateSession
    }

    /// Keeps no cache, cookies or credentials on disk: replies are diary content.
    private static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        // The server sends a heartbeat every ten seconds, so a longer silence means a dead connection.
        configuration.timeoutIntervalForRequest = 40
        configuration.timeoutIntervalForResource = 600
        return URLSession(configuration: configuration)
    }()

    private func request(_ method: String, _ path: String, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: connection.url.appending(path: path))
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(connection.token)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    private struct Failure: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    private static func failure(_ response: HTTPURLResponse, _ data: Data) -> ServiceError {
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
        // No recognisable error body means something other than the diary's server answered.
        guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else { return .serverUnreachable }
        return .from(code: failure.error.code, retryAfter: retryAfter)
    }

    private func send<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ServiceError.serverUnreachable }
            guard http.statusCode == 200 else { throw Self.failure(http, data) }
            guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw ServiceError.serverUnreachable }
            return value
        } catch {
            throw ServiceError.from(error)
        }
    }

    private struct Check: Decodable { let ok: Bool }

    /// Confirms the address, the token and the server's own AI credentials.
    public func check() async throws {
        var request = request("GET", "v1/check")
        request.timeoutInterval = 20
        _ = try await send(request, as: Check.self)
    }

    private struct ImageBody: Encodable {
        struct Image: Encodable { let mediaType: String; let data: Data }
        let images: [Image]
    }

    public func transcribe(pngPages: [Data]) async throws -> Transcription {
        let body = ImageBody(images: pngPages.map { .init(mediaType: "image/png", data: $0) })
        var request = request("POST", "v1/transcribe", body: try JSONEncoder().encode(body))
        request.timeoutInterval = 60
        return try await send(request, as: Transcription.self)
    }

    private struct RememberBody: Encodable { let writer, diary, now: String; let known: [String] }
    private struct Suggestions: Decodable { let memories: [String] }

    /// Asks what, if anything, in an exchange is worth remembering for good.
    public func suggestMemories(writer: String, diary: String, now: String, known: [String]) async throws -> [String] {
        let body = RememberBody(writer: writer, diary: diary, now: now, known: known)
        var request = request("POST", "v1/remember", body: try JSONEncoder().encode(body))
        request.timeoutInterval = 60
        return try await send(request, as: Suggestions.self).memories
    }

    private struct TextEvent: Decodable { let text: String }
    private struct ErrorEvent: Decodable { let code: String; let retryAfter: Double? }

    /// The reply, piece by piece. Finishes normally only if the diary finished; otherwise throws.
    public func reply(to body: ReplyRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = request("POST", "v1/reply", body: try JSONEncoder().encode(body))
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw ServiceError.serverUnreachable }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes where data.count < 10_000 { data.append(byte) }
                        throw Self.failure(http, data)
                    }
                    var parser = EventParser()
                    var line = Data()
                    // Not `bytes.lines`: it swallows the blank lines that separate events.
                    for try await byte in bytes {
                        guard byte == 0x0A else { line.append(byte); continue }
                        if line.last == 0x0D { line.removeLast() }
                        let event = parser.feed(String(decoding: line, as: UTF8.self))
                        line.removeAll(keepingCapacity: true)
                        guard let event else { continue }
                        let data = Data(event.data.utf8)
                        switch event.name {
                        case "text":
                            continuation.yield(try JSONDecoder().decode(TextEvent.self, from: data).text)
                        case "done":
                            continuation.finish()
                            return
                        case "error":
                            let error = try JSONDecoder().decode(ErrorEvent.self, from: data)
                            throw ServiceError.from(code: error.code, retryAfter: error.retryAfter.map { Int($0.rounded(.up)) })
                        default: break
                        }
                    }
                    throw ServiceError.interrupted
                } catch {
                    let mapped = error is DecodingError ? ServiceError.interrupted : ServiceError.from(error)
                    continuation.finish(throwing: mapped)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
