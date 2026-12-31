import CryptoKit
import Foundation
import os

struct WhatsAppLine: Identifiable, Equatable {
    let name: String
    let phone: String
    var channel: String = "twilio"
    var id: String { phone }
    var onPhone: Bool { channel == "coexistence" }

    var shortLabel: String {
        let digits = phone.filter(\.isNumber)
        if digits.count >= 4 { return String(digits.suffix(4)) }
        return name.isEmpty ? phone : name
    }
}

struct Conversation: Codable, Identifiable, Sendable {
    let phoneE164: String
    let displayLabel: String
    let preview: String
    let lastAt: Date
    let userId: String?
    let channel: String
    let lastDirection: String?
    let lastInbound: Date?
    var id: String { channel == "messenger" ? "messenger:\(phoneE164)" : phoneE164 }

    init(
        phoneE164: String, displayLabel: String, preview: String, lastAt: Date,
        userId: String?, channel: String = "whatsapp",
        lastDirection: String? = nil, lastInbound: Date? = nil
    ) {
        self.phoneE164 = phoneE164
        self.displayLabel = displayLabel
        self.preview = preview
        self.lastAt = lastAt
        self.userId = userId
        self.channel = channel
        self.lastDirection = lastDirection
        self.lastInbound = lastInbound
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phoneE164 = try container.decode(String.self, forKey: .phoneE164)
        displayLabel = try container.decode(String.self, forKey: .displayLabel)
        preview = try container.decode(String.self, forKey: .preview)
        lastAt = try container.decode(Date.self, forKey: .lastAt)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        channel = try container.decodeIfPresent(String.self, forKey: .channel) ?? "whatsapp"
        lastDirection = try container.decodeIfPresent(String.self, forKey: .lastDirection)
        lastInbound = try container.decodeIfPresent(Date.self, forKey: .lastInbound)
    }

    private enum CodingKeys: String, CodingKey {
        case phoneE164, displayLabel, preview, lastAt, userId, channel, lastDirection, lastInbound
    }
}

struct Message: Codable, Identifiable, Sendable {
    let id: String
    let direction: String
    let body: String
    let createdAt: Date
    let userId: String?
    let businessPhoneE164: String?
    let mediaCount: Int
    var isOutbound: Bool { direction == "outbound" }

    var listPreview: String {
        if !body.isEmpty { return String(body.prefix(120)) }
        if mediaCount > 0 { return "Media" }
        return ""
    }

    init(
        id: String, direction: String, body: String, createdAt: Date,
        userId: String?, businessPhoneE164: String?, mediaCount: Int = 0
    ) {
        self.id = id
        self.direction = direction
        self.body = body
        self.createdAt = createdAt
        self.userId = userId
        self.businessPhoneE164 = businessPhoneE164
        self.mediaCount = mediaCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        direction = try container.decode(String.self, forKey: .direction)
        body = try container.decode(String.self, forKey: .body)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        businessPhoneE164 = try container.decodeIfPresent(String.self, forKey: .businessPhoneE164)
        mediaCount = try container.decodeIfPresent(Int.self, forKey: .mediaCount) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case id, direction, body, createdAt, userId, businessPhoneE164, mediaCount
    }
}

struct ChatAttachment: Identifiable, Sendable {
    enum Kind: Sendable { case image, video, audio, file }

    let sid: String
    let contentType: String
    let data: Data
    var id: String { sid }

    var kind: Kind {
        let type = contentType.split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        if type.hasPrefix("image/") { return .image }
        if type.hasPrefix("video/") { return .video }
        if type.hasPrefix("audio/") { return .audio }
        return .file
    }

    var title: String {
        switch kind {
        case .image: return "Photo"
        case .video: return "Video"
        case .audio: return "Voice message"
        case .file: return contentType.lowercased().contains("pdf") ? "PDF" : "Document"
        }
    }

    var fileExtension: String {
        switch contentType.split(separator: ";").first?.lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/png": return "png"
        case "image/webp": return "webp"
        case "image/gif": return "gif"
        case "image/heic": return "heic"
        case "video/mp4": return "mp4"
        case "video/3gpp": return "3gp"
        case "audio/mpeg": return "mp3"
        case "audio/mp4", "audio/aac": return "m4a"
        case "audio/ogg": return "ogg"
        case "audio/amr": return "amr"
        case "application/pdf": return "pdf"
        default:
            let subtype = contentType.split(separator: "/").last?.split(separator: ";").first
            let cleaned = subtype.map { String($0).lowercased() } ?? "bin"
            return cleaned == "jpeg" ? "jpg" : cleaned
        }
    }

    func fileURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InstacleanChatMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(sid).\(fileExtension)")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? data.write(to: url, options: .atomic)
        }
        return url
    }
}

private actor MithrilMediaLoader {
    static let shared = MithrilMediaLoader()
    private var cache: [String: [ChatAttachment]] = [:]
    private var inflight: [String: Task<[ChatAttachment], Error>] = [:]

    func attachments(messageID: String, session: StaffSession) async throws -> [ChatAttachment] {
        if let cached = cache[messageID] { return cached }
        if let task = inflight[messageID] { return try await task.value }
        let task = Task { try await Self.download(messageID: messageID, session: session) }
        inflight[messageID] = task
        do {
            let value = try await task.value
            cache[messageID] = value
            inflight[messageID] = nil
            return value
        } catch {
            inflight[messageID] = nil
            throw error
        }
    }

    private static func download(messageID: String, session: StaffSession) async throws -> [ChatAttachment] {
        let endpoint = InboxAPI.resolvedBaseURL.appending(path: "direct/admin/whatsapp/messages/\(messageID)/media")
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        let client = URLSession(configuration: configuration)
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw InboxError.unexpectedResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw InboxError.response(http.statusCode, http.statusCode == 404 ? "media_unavailable" : "request_failed")
        }
        guard !data.isEmpty else { return [] }
        let type = http.value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return [
            ChatAttachment(
                sid: messageID,
                contentType: (type?.isEmpty == false ? type! : "application/octet-stream"),
                data: data
            )
        ]
    }
}

struct MithrilService: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let priceGhs: Double
    let minimumDurationHours: Double
    let maximumDurationHours: Double

    enum CodingKeys: String, CodingKey {
        case id, name, priceGhs, minimumDurationHours, maximumDurationHours
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        priceGhs = try Self.number(container, .priceGhs) ?? 0
        minimumDurationHours = try Self.number(container, .minimumDurationHours) ?? 2
        maximumDurationHours = try Self.number(container, .maximumDurationHours) ?? 12
    }

    private static func number(
        _ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) throws -> Double? {
        guard container.contains(key) else { return nil }
        if let value = try? container.decode(Double.self, forKey: key) { return value }
        if let value = try? container.decode(Int.self, forKey: key) { return Double(value) }
        if let value = try? container.decode(String.self, forKey: key) { return Double(value) }
        return nil
    }
}

struct WhatsAppCustomer: Decodable {
    let userId: String
    let name: String
    let phoneE164: String
    let created: Bool
}

struct BookingOffer: Decodable, Identifiable {
    let offerId: String
    let status: String
    let serviceName: String?
    let amountMinor: Int
    let currency: String
    let address: String?
    let cleanerName: String?
    let scheduledDate: String?
    let scheduledTime: String?
    let phoneE164: String?
    var id: String { offerId }

    var isOpen: Bool { status == "offered" || status == "awaiting_time" }

    var priceLabel: String {
        let major = amountMinor / 100
        let minor = amountMinor % 100
        return "\(currency) \(major).\(String(format: "%02d", minor))"
    }
}

struct StaffSession: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
}

enum InboxError: LocalizedError {
    case response(Int, String)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .response(401, _): return "Sign in again to continue."
        case .response(403, _): return "This account does not have access to the WhatsApp inbox."
        case .response(_, "session_template_unavailable"):
            return "The WhatsApp follow-up template is unavailable."
        case .response(_, "offer_open"):
            return "This chat already has an open booking offer."
        case .response(_, "service_not_found"):
            return "That service is no longer in the Mithril catalog."
        case .response(_, "customer_not_found"):
            return "Mithril could not find this customer."
        case .response(_, "invalid_phone"):
            return "Mithril could not use this phone number."
        case .response(_, "invalid_request"):
            return "Check the service, price, and address."
        case .response(_, "not_found"):
            return "Mithril has no booking offer for this chat."
        case .response(_, "invalid_oauth_token"):
            return "Google sign-in didn’t complete. Try again."
        case .response(_, "oauth_not_configured"):
            return "Google sign-in isn’t available on this server."
        case .response(_, "twilio_not_configured"):
            return "The Twilio WhatsApp line is not configured on Mithril."
        case .response(_, "twilio_unavailable"):
            return "Mithril could not reach the Twilio WhatsApp line."
        case .response(_, "cloud_api_not_configured"):
            return "The phone line needs a Meta Cloud API token before Instaclean Chat can send from it."
        case .response(_, "session_window_closed"):
            return "Reply from the phone. Instaclean Chat can send on this number only within 24 hours of the customer’s last message."
        case .response(_, "cloud_api_rejected"):
            return "WhatsApp did not accept the message from the phone number."
        case .response(_, "sync_already_requested"):
            return "Phone chats were already imported. New messages still arrive."
        case .response(_, "sync_window_closed"):
            return "Phone history can only be imported within a day of connecting the number. New messages still arrive."
        case .response(_, "messenger_not_configured"):
            return "Messenger needs a Facebook Page token before Instaclean Chat can send a reply."
        case .response(_, "messenger_window_closed"):
            return "Reply from the Facebook Page. Instaclean Chat can send a Messenger reply only within 24 hours of the customer’s last message."
        case .response(_, "messenger_rejected"):
            return "Messenger did not accept the reply."
        case .response(_, "empty_chat"):
            return "This chat has no messages to use yet."
        case .response(_, "openai_not_configured"):
            return "AI replies need an OpenAI key on Mithril."
        case .response(_, "summary_unavailable"):
            return "The summary could not be written. Try again."
        case .response(_, "reply_unavailable"):
            return "The draft reply could not be written. Try again."
        case .response(_, "email_taken"):
            return "This Google email already has an Instaclean account. Sign in with phone or email."
        case .response(let status, let reason):
            return "Mithril returned HTTP \(status) (\(reason))."
        case .unexpectedResponse: return "Mithril returned an unexpected response."
        }
    }

    var unauthorized: Bool {
        if case .response(401, _) = self { return true }
        return false
    }

    var closesPhoneSync: Bool {
        switch self {
        case .response(_, "sync_already_requested"), .response(_, "sync_window_closed"):
            return true
        default:
            return false
        }
    }
}

enum PhoneSyncState {
    private static func fileURL(for backend: URL) -> URL {
        let key = SHA256.hash(data: Data(backend.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return InboxCache.root.appendingPathComponent("phone-sync-closed-\(key)")
    }

    static func isClosed(for backend: URL) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: backend).path)
    }

    static func close(for backend: URL) {
        try? FileManager.default.createDirectory(at: InboxCache.root, withIntermediateDirectories: true)
        try? Data().write(to: fileURL(for: backend), options: .atomic)
    }
}

struct InboxAPI: Sendable {
    private struct StaffLine: Decodable {
        let name: String
        let phone: String
        let channel: String
    }
    private struct StaffLines: Decodable { let lines: [StaffLine] }
    private struct Threads: Decodable { let threads: [Conversation] }
    private struct Messages: Decodable { let messages: [Message] }
    private struct Services: Decodable { let services: [MithrilService] }
    private struct Failure: Decodable { let error: String }
    private struct Acknowledgement: Decodable { let ok: Bool; let auditRecorded: Bool? }
    private struct SummaryResponse: Decodable { let summary: String }
    private struct SummaryBody: Encodable {
        let phoneE164: String
        let businessPhoneE164: String?
    }
    private struct DraftReplyResponse: Decodable { let reply: String }
    struct AiLineSetting: Codable, Equatable, Identifiable {
        var phone: String
        var name: String?
        var channel: String?
        var enabled: Bool
        var id: String { phone }
    }
    struct AiSettings: Codable, Equatable {
        var trainingNotes: String
        var lines: [AiLineSetting]
    }
    private struct CustomerBody: Encodable { let phoneE164: String; let name: String }
    private struct OfferBody: Encodable {
        let customerUserId: String
        let serviceId: Int
        let amountMinor: Int
        let address: String
        let durationHours: Double
    }
    private struct AnyEncodable: Encodable {
        private let encodeValue: (Encoder) throws -> Void
        init(_ value: any Encodable) {
            encodeValue = { encoder in try value.encode(to: encoder) }
        }
        func encode(to encoder: Encoder) throws { try encodeValue(encoder) }
    }

    static let productionBaseURL = URL(string: "https://api.tryinstaclean.com")!
    static let localBaseURL = URL(string: "http://127.0.0.1:4000")!
    static let baseURLEnvironmentKey = "MITHRIL_BASE_URL"
    private static let healthPath = "health"
    private static let reachabilityTimeout: TimeInterval = 8
    private static let selection = BaseURLSelection()

    /// Production unless `MITHRIL_BASE_URL` pins a host, or production does not answer and the local server is used.
    static var resolvedBaseURL: URL { selection.current }

    private let pinnedBaseURL: URL?

    init(baseURL: URL? = nil) {
        pinnedBaseURL = baseURL
    }

    /// Picks production, then the local server when production's health check does not succeed.
    func prepare() async -> URL {
        if let pinnedBaseURL { return pinnedBaseURL }
        return await Self.selection.resolve()
    }

    private var activeBaseURL: URL { pinnedBaseURL ?? Self.resolvedBaseURL }

    private static func configuredBaseURL() -> URL? {
        let configured = ProcessInfo.processInfo.environment[baseURLEnvironmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: configured), url.scheme != nil, url.host != nil else { return nil }
        return url
    }

    private static func chooseReachableBaseURL() async -> URL {
        if let configured = configuredBaseURL() { return configured }
        if await isReachable(productionBaseURL) { return productionBaseURL }
        #if DEBUG
        return localBaseURL
        #else
        return productionBaseURL
        #endif
    }

    private static func isReachable(_ baseURL: URL) async -> Bool {
        let endpoint = baseURL.appending(path: healthPath)
        var request = URLRequest(
            url: endpoint,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: reachabilityTimeout
        )
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = reachabilityTimeout
        configuration.timeoutIntervalForResource = reachabilityTimeout
        configuration.urlCache = nil
        let client = URLSession(configuration: configuration)
        defer { client.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await client.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }

    private final class BaseURLSelection: Sendable {
        private struct State {
            var url: URL
            var didResolve: Bool
            var probe: Task<URL, Never>?
        }

        private let lock: OSAllocatedUnfairLock<State>

        init() {
            let initial = InboxAPI.configuredBaseURL().map {
                State(url: $0, didResolve: true, probe: nil)
            } ?? State(url: InboxAPI.productionBaseURL, didResolve: false, probe: nil)
            lock = OSAllocatedUnfairLock(initialState: initial)
        }

        var current: URL { lock.withLock { $0.url } }

        func resolve() async -> URL {
            enum Step {
                case ready(URL)
                case wait(Task<URL, Never>)
                case start
            }

            let step = lock.withLock { state -> Step in
                if state.didResolve { return .ready(state.url) }
                if let probe = state.probe { return .wait(probe) }
                return .start
            }

            switch step {
            case .ready(let url):
                return url
            case .wait(let probe):
                let chosen = await probe.value
                store(chosen)
                return chosen
            case .start:
                let created = Task { await InboxAPI.chooseReachableBaseURL() }
                let winner = lock.withLock { state -> Task<URL, Never> in
                    if let probe = state.probe { return probe }
                    state.probe = created
                    return created
                }
                let chosen = await winner.value
                store(chosen)
                return chosen
            }
        }

        private func store(_ chosen: URL) {
            lock.withLock { state in
                state.url = chosen
                state.didResolve = true
                state.probe = nil
            }
        }
    }

    func signIn(login: String, password: String) async throws -> StaffSession {
        try await request("auth/login", body: ["login": login, "password": password])
    }

    func signInWithGoogle(idToken: String) async throws -> StaffSession {
        try await request("auth/oauth/google", body: ["id_token": idToken])
    }

    func refresh(_ session: StaffSession) async throws -> StaffSession {
        try await request("auth/refresh", body: ["refresh_token": session.refreshToken])
    }

    func signOut(_ session: StaffSession) async throws {
        let _: Acknowledgement = try await request(
            "auth/logout", body: ["refresh_token": session.refreshToken]
        )
    }

    func whatsAppLines(_ session: StaffSession) async throws -> [WhatsAppLine] {
        let result: StaffLines = try await request(
            "direct/admin/whatsapp/lines", session: session
        )
        return result.lines.map {
            WhatsAppLine(name: $0.name, phone: $0.phone, channel: $0.channel)
        }
    }

    func syncCoexistence(_ session: StaffSession) async throws {
        let _: Acknowledgement = try await request(
            "direct/admin/whatsapp/coexistence/sync", session: session, body: [String: String]()
        )
    }

    func messengerThreads(_ session: StaffSession) async throws -> [Conversation] {
        let result: Threads = try await request(
            "direct/admin/messenger/threads", session: session
        )
        return result.threads
    }

    func messengerMessages(psid: String, session: StaffSession) async throws -> [Message] {
        let result: Messages = try await request(
            "direct/admin/messenger/messages", session: session,
            query: [URLQueryItem(name: "psid", value: psid)]
        )
        return result.messages
    }

    func sendMessenger(psid: String, body: String, session: StaffSession) async throws {
        let result: Acknowledgement = try await request(
            "direct/admin/messenger/send", session: session,
            body: ["psid": psid, "body": body]
        )
        guard result.ok else { throw InboxError.unexpectedResponse }
    }

    func conversations(_ session: StaffSession, line: String? = nil) async throws -> [Conversation] {
        let result: Threads = try await request(
            "direct/admin/whatsapp/threads", session: session,
            query: lineQuery(line)
        )
        return result.threads
    }

    func messages(phone: String, line: String? = nil, session: StaffSession) async throws -> [Message] {
        var query = [URLQueryItem(name: "phone", value: phone)]
        query.append(contentsOf: lineQuery(line))
        let result: Messages = try await request(
            "direct/admin/whatsapp/messages", session: session,
            query: query
        )
        return result.messages
    }

    func whatsAppMedia(messageID: String, session: StaffSession) async throws -> [ChatAttachment] {
        try await MithrilMediaLoader.shared.attachments(messageID: messageID, session: session)
    }

    private func lineQuery(_ line: String?) -> [URLQueryItem] {
        guard let line, !line.isEmpty else { return [] }
        return [URLQueryItem(name: "business", value: line)]
    }

    func summarizeWhatsApp(phone: String, line: String?, session: StaffSession) async throws -> String {
        let result: SummaryResponse = try await request(
            "direct/admin/whatsapp/summary", session: session,
            body: SummaryBody(phoneE164: phone, businessPhoneE164: line),
            timeout: 25
        )
        let summary = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { throw InboxError.unexpectedResponse }
        return summary
    }

    func summarizeMessenger(psid: String, session: StaffSession) async throws -> String {
        let result: SummaryResponse = try await request(
            "direct/admin/messenger/summary", session: session,
            body: ["psid": psid],
            timeout: 25
        )
        let summary = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { throw InboxError.unexpectedResponse }
        return summary
    }

    func draftWhatsAppReply(phone: String, line: String?, session: StaffSession) async throws -> String {
        let result: DraftReplyResponse = try await request(
            "direct/admin/whatsapp/draft-reply", session: session,
            body: SummaryBody(phoneE164: phone, businessPhoneE164: line),
            timeout: 25
        )
        let reply = result.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { throw InboxError.unexpectedResponse }
        return reply
    }

    func aiSettings(_ session: StaffSession) async throws -> AiSettings {
        try await request("direct/admin/whatsapp/ai-settings", session: session)
    }

    func saveAiSettings(_ settings: AiSettings, session: StaffSession) async throws -> AiSettings {
        try await request(
            "direct/admin/whatsapp/ai-settings", session: session, body: settings
        )
    }

    func draftMessengerReply(psid: String, session: StaffSession) async throws -> String {
        let result: DraftReplyResponse = try await request(
            "direct/admin/messenger/draft-reply", session: session,
            body: ["psid": psid],
            timeout: 25
        )
        let reply = result.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { throw InboxError.unexpectedResponse }
        return reply
    }

    func send(phone: String, body: String, from line: String?, session: StaffSession) async throws -> Bool {
        var payload = ["phoneE164": phone, "body": body]
        if let line, !line.isEmpty { payload["businessPhoneE164"] = line }
        let result: Acknowledgement = try await request(
            "direct/admin/whatsapp/send", session: session,
            body: payload
        )
        guard result.ok else { throw InboxError.unexpectedResponse }
        return result.auditRecorded != false
    }

    func services() async throws -> [MithrilService] {
        let result: Services = try await request("direct/booking-services")
        return result.services.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func createCustomer(phone: String, name: String, session: StaffSession) async throws -> WhatsAppCustomer {
        try await request(
            "direct/admin/whatsapp/customers", session: session,
            body: CustomerBody(phoneE164: phone, name: String(name.prefix(80)))
        )
    }

    func bookingOffer(phone: String, session: StaffSession) async throws -> BookingOffer {
        try await request(
            "direct/admin/whatsapp/booking-offers", session: session,
            query: [URLQueryItem(name: "phone", value: phone)]
        )
    }

    func startBookingOffer(
        customerUserId: String, service: MithrilService, amountMinor: Int,
        address: String, durationHours: Double, session: StaffSession
    ) async throws -> BookingOffer {
        try await request(
            "direct/admin/whatsapp/booking-offers", session: session,
            body: OfferBody(
                customerUserId: customerUserId, serviceId: service.id, amountMinor: amountMinor,
                address: address, durationHours: durationHours
            )
        )
    }

    private func request<T: Decodable>(
        _ path: String, session: StaffSession? = nil,
        query: [URLQueryItem] = [], body: (any Encodable)? = nil,
        timeout: TimeInterval = 20
    ) async throws -> T {
        let endpoint = activeBaseURL.appending(path: path)
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            // Phoenix decodes query strings as form data, where a raw plus means a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let session {
            request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        let client = URLSession(configuration: configuration)
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw InboxError.unexpectedResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = path.hasPrefix("auth/") ? .convertFromSnakeCase : .useDefaultKeys
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: value) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid timestamp")
        }
        guard (200..<300).contains(response.statusCode) else {
            let reason = (try? decoder.decode(Failure.self, from: data))?.error ?? "request_failed"
            throw InboxError.response(response.statusCode, reason)
        }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw InboxError.unexpectedResponse }
    }
}
