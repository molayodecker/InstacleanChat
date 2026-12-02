import Foundation

struct WhatsAppLine: Identifiable, Equatable {
    let name: String
    let phone: String
    var id: String { phone }
}

enum TwilioWhatsApp {
    static func lines() async throws -> [WhatsAppLine] {
        let environment = ProcessInfo.processInfo.environment
        let sid = environment["TWILIO_ACCOUNT_SID"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let token = environment["TWILIO_AUTH_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sid.isEmpty, !token.isEmpty else { throw InboxError.response(0, "twilio_not_configured") }

        var components = URLComponents(string: "https://messaging.twilio.com/v2/Channels/Senders")!
        components.queryItems = [
            URLQueryItem(name: "Channel", value: "whatsapp"),
            URLQueryItem(name: "PageSize", value: "50")
        ]
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        let credentials = Data("\(sid):\(token)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw InboxError.response((response as? HTTPURLResponse)?.statusCode ?? 0, "twilio_unavailable")
        }
        return parseLines(data)
    }

    static func parseLines(_ data: Data) -> [WhatsAppLine] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["senders"] as? [[String: Any]] else { return [] }
        let parsed: [(WhatsAppLine, Bool)] = rows.compactMap { row in
            guard let sender = row["sender_id"] as? String else { return nil }
            let phone = sender.replacingOccurrences(of: "whatsapp:", with: "", options: .caseInsensitive)
            guard phone.hasPrefix("+"), phone.count > 4 else { return nil }
            let profile = row["profile"] as? [String: Any]
            let profileName = (profile?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let friendly = (row["friendly_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = [profileName, friendly].compactMap { value in
                value?.isEmpty == false ? value : nil
            }.first ?? phone
            let online = (row["status"] as? String)?.uppercased() == "ONLINE"
            return (WhatsAppLine(name: name, phone: phone), online)
        }
        let online = parsed.filter(\.1)
        return (online.isEmpty ? parsed : online)
            .map(\.0)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct Conversation: Decodable, Identifiable {
    let phoneE164: String
    let displayLabel: String
    let preview: String
    let lastAt: Date
    let userId: String?
    var id: String { phoneE164 }
}

struct Message: Decodable, Identifiable {
    let id: String
    let direction: String
    let body: String
    let createdAt: Date
    let userId: String?
    let businessPhoneE164: String?
    var isOutbound: Bool { direction == "outbound" }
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

struct StaffSession: Decodable {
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
            return "Twilio credentials are not set, so the WhatsApp numbers cannot be loaded."
        case .response(_, "twilio_unavailable"):
            return "WhatsApp numbers could not be loaded from Twilio."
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
}

struct InboxAPI {
    private struct Threads: Decodable { let threads: [Conversation] }
    private struct Messages: Decodable { let messages: [Message] }
    private struct Services: Decodable { let services: [MithrilService] }
    private struct Failure: Decodable { let error: String }
    private struct Acknowledgement: Decodable { let ok: Bool; let auditRecorded: Bool? }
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

    /// `MITHRIL_BASE_URL` when the process was started with it, otherwise the
    /// local Mithril server for debug builds and production for release builds.
    static var resolvedBaseURL: URL {
        let configured = ProcessInfo.processInfo.environment["MITHRIL_BASE_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let url = URL(string: configured), url.scheme != nil, url.host != nil {
            return url
        }
        #if DEBUG
        return localBaseURL
        #else
        return productionBaseURL
        #endif
    }

    private let baseURL: URL

    init(baseURL: URL = InboxAPI.resolvedBaseURL) {
        self.baseURL = baseURL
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

    func conversations(_ session: StaffSession) async throws -> [Conversation] {
        let result: Threads = try await request(
            "direct/admin/whatsapp/threads", session: session
        )
        return result.threads
    }

    func messages(phone: String, session: StaffSession) async throws -> [Message] {
        let result: Messages = try await request(
            "direct/admin/whatsapp/messages", session: session,
            query: [URLQueryItem(name: "phone", value: phone)]
        )
        return result.messages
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
        query: [URLQueryItem] = [], body: (any Encodable)? = nil
    ) async throws -> T {
        let endpoint = baseURL.appending(path: path)
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            // Phoenix decodes query strings as form data, where a raw plus means a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 20)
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
