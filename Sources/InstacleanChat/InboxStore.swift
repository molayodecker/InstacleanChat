import SwiftUI

@MainActor
final class InboxStore: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var threads: [Thread] = []
    @Published private(set) var entries: [TranscriptEntry] = []
    @Published private(set) var busy = false
    @Published private(set) var sending = false
    @Published var error: String?
    @Published var notice: String?
    @Published var selection: String? {
        didSet {
            guard selection != oldValue else { return }
            notice = nil
            composerMode = .reply
            entries = []
        }
    }
    @Published var drafts: [String: String] = [:]
    @Published var listCollapsed = false
    @Published var filter: ThreadFilter = .all
    @Published var showTemplates = false
    @Published var showBooking = false
    @Published var showInspector = false
    @Published var composerMode: ComposerMode = .reply
    @Published private(set) var staffName = ""
    @Published private(set) var staffInitials = "IC"
    @Published private(set) var services: [MithrilService] = []
    @Published private(set) var bookingOffer: BookingOffer?
    @Published private(set) var businessLine: String?
    @Published private(set) var whatsAppLines: [WhatsAppLine] = []
    private var linePinned = false

    private let api = InboxAPI()
    private var session: StaffSession?
    private var transcripts: [String: [TranscriptEntry]] = [:]

    var selectedThread: Thread? { threads.first { $0.id == selection } }

    var senderLine: String {
        if let businessLine, !businessLine.isEmpty {
            return "WhatsApp via Twilio  ·  \(businessLine)"
        }
        return "WhatsApp via Twilio"
    }

    func selectLine(_ phone: String) {
        guard whatsAppLines.contains(where: { $0.phone == phone }) else { return }
        businessLine = phone
        linePinned = true
    }

    var latestBooking: BookingSummary? {
        entries.reversed().compactMap { entry in
            if case .booking(let booking) = entry.kind { return booking }
            return nil
        }.first
    }

    func signIn(login: String, password: String) async {
        let identity = staffIdentity(login)
        await openSession(identity: identity) {
            try await api.signIn(login: login, password: password)
        }
    }

    func signInWithGoogle(idToken: String) async {
        let email = GoogleIDToken.email(from: idToken) ?? "Staff"
        await openSession(identity: staffIdentity(email)) {
            try await api.signInWithGoogle(idToken: idToken)
        }
    }

    private func openSession(
        identity: (name: String, initials: String),
        request: () async throws -> StaffSession
    ) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let candidate = try await request()
            let conversations: [Conversation]
            do {
                conversations = try await api.conversations(candidate)
            } catch {
                try? await api.signOut(candidate)
                throw error
            }
            session = candidate
            staffName = identity.name
            staffInitials = identity.initials
            apply(conversations)
            connected = true
            services = (try? await api.services()) ?? []
            if let first = threads.first {
                selection = first.id
                try await loadMessages(first.id)
            }
            await loadTwilioLines()
        } catch {
            self.error = (error as? InboxError)?.unauthorized == true
                ? "Check your staff email or phone and password."
                : error.localizedDescription
        }
    }

    func signOut() async {
        guard !busy, !sending else { return }
        let previous = session
        clearSession()
        error = nil
        guard let previous else { return }
        busy = true
        defer { busy = false }
        do { try await api.signOut(previous) }
        catch { self.error = "Signed out on this Mac. Server session revocation could not be confirmed." }
    }

    func refresh() async {
        guard connected, !busy, !sending else { return }
        busy = true
        defer { busy = false }
        do {
            let conversations = try await authorized { try await self.api.conversations($0) }
            apply(conversations)
            if let phone = selection { try await loadMessages(phone) }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func submit() async {
        guard let phone = selection else { return }
        let draft = drafts[phone, default: ""]
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.count <= 2_000 else { return }
        if composerMode == .note {
            append(TranscriptEntry(id: UUID().uuidString, at: .now, kind: .note(body), local: true), to: phone)
            if drafts[phone] == draft { drafts[phone] = "" }
            return
        }
        _ = await deliver(body, to: phone, clearing: draft)
    }

    func insertQuickReply(_ text: String) {
        guard let phone = selection else { return }
        let existing = drafts[phone, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        drafts[phone] = existing.isEmpty ? text : existing + "\n" + text
    }

    func presentTemplates() {
        showBooking = false
        showTemplates = true
    }

    func presentBooking() {
        guard selection != nil else { return }
        showTemplates = false
        showBooking = true
    }

    func deliverTemplate(_ body: String, phone: String? = nil, name: String? = nil) async -> Bool {
        let typed = phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let target = typed.isEmpty ? selection : typed
        guard let target else { return false }
        if threads.contains(where: { $0.id == target }) == false {
            let label = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (label?.isEmpty == false ? label! : target)
            threads.insert(Thread(
                phone: target, name: display, preview: body, lastAt: .now, unread: 0,
                tags: [], assignee: staffName, group: .waiting, lastInbound: nil,
                lastDirection: "outbound", initials: personInitials(display),
                avatar: avatarIndex(for: display)
            ), at: 0)
        }
        selection = target
        return await deliver(body, to: target, clearing: nil)
    }

    func prepareBookingOffer() async {
        guard connected, let phone = selection else { return }
        if services.isEmpty { services = (try? await api.services()) ?? [] }
        do {
            bookingOffer = try await authorized { try await self.api.bookingOffer(phone: phone, session: $0) }
        } catch let error as InboxError where isMissingOffer(error) {
            bookingOffer = nil
        } catch {
            bookingOffer = nil
            self.error = error.localizedDescription
        }
    }

    func sendBookingOffer(service: MithrilService, amountMajor: Double, durationHours: Double, address: String) async -> Bool {
        guard connected, !sending, let phone = selection, let thread = threads.first(where: { $0.id == phone }) else {
            return false
        }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let minor = Int((amountMajor * 100).rounded())
        guard trimmed.count >= 3, minor >= 100, (1...24).contains(Int(durationHours.rounded())) else {
            error = "Check the service, price, and address."
            return false
        }
        sending = true
        error = nil
        defer { sending = false }
        do {
            let customerId = try await customerID(for: threads.first { $0.id == phone } ?? thread)
            let offer = try await authorized {
                try await self.api.startBookingOffer(
                    customerUserId: customerId, service: service, amountMinor: minor,
                    address: trimmed, durationHours: durationHours, session: $0
                )
            }
            bookingOffer = offer
            notice = "Mithril sent the booking offer. \(thread.name.split(separator: " ").first.map(String.init) ?? "They") chooses a time on WhatsApp."
            try? await loadMessages(phone)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func customerID(for thread: Thread) async throws -> String {
        if let userId = thread.userId { return userId }
        let customer = try await authorized {
            try await self.api.createCustomer(phone: thread.phone, name: thread.name, session: $0)
        }
        if let index = threads.firstIndex(where: { $0.id == thread.phone }) {
            threads[index].userId = customer.userId
            threads[index].name = customer.name
        }
        return customer.userId
    }

    private func isMissingOffer(_ error: InboxError) -> Bool {
        if case .response(_, "not_found") = error { return true }
        return false
    }

    func assign(_ name: String?, to phone: String) {
        guard let index = threads.firstIndex(where: { $0.id == phone }) else { return }
        threads[index].assignee = name
    }

    func moveSelection(by delta: Int, within visible: [Thread]) {
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == selection } ?? (delta > 0 ? -1 : 0)
        let next = min(max(current + delta, 0), visible.count - 1)
        selection = visible[next].id
    }

    private func deliver(_ body: String, to phone: String, clearing draft: String?) async -> Bool {
        guard connected, !busy, !sending, selection == phone else { return false }
        sending = true
        error = nil
        notice = nil
        defer { sending = false }
        do {
            let audited = try await authorized {
                try await self.api.send(phone: phone, body: body, from: self.businessLine, session: $0)
            }
            if !audited {
                notice = "Twilio accepted the reply. Mithril could not add it to the inbox history."
            }
            noteOutbound(phone: phone, preview: body, at: .now)
            if let draft, drafts[phone] == draft { drafts[phone] = "" }
        } catch {
            if error is URLError || (error as? InboxError).map(isUnconfirmed) == true {
                self.error = "The send could not be confirmed. Check the conversation before sending again."
            } else {
                self.error = error.localizedDescription
            }
            return false
        }
        do {
            if selection == phone { try await loadMessages(phone) }
            apply(try await authorized { try await self.api.conversations($0) })
        } catch {
            self.error = "Twilio accepted the reply. The inbox could not refresh."
        }
        return true
    }

    private func isUnconfirmed(_ error: InboxError) -> Bool {
        switch error {
        case .unexpectedResponse: return true
        case .response(let status, _): return status >= 500
        }
    }

    private func loadMessages(_ phone: String) async throws {
        let history = try await authorized { try await self.api.messages(phone: phone, session: $0) }
        let kept = (transcripts[phone] ?? []).filter(\.local)
        let remote = history.map { message in
            TranscriptEntry(
                id: message.id,
                at: message.createdAt,
                kind: message.direction == "outbound"
                    ? .outgoing(message.body, .sent)
                    : .incoming(message.body),
                local: false
            )
        }
        transcripts[phone] = (remote + kept).sorted { $0.at < $1.at }
        if !linePinned, let line = history.reversed().compactMap(\.businessPhoneE164).first(where: { !$0.isEmpty }) {
            businessLine = line
        }
        if let index = threads.firstIndex(where: { $0.id == phone }) {
            threads[index].lastInbound = history.last { $0.direction == "inbound" }?.createdAt
            threads[index].lastDirection = history.last?.direction
            if threads[index].userId == nil {
                threads[index].userId = history.reversed().compactMap(\.userId).first
            }
            if threads[index].windowClosed {
                threads[index].group = .windowClosed
            } else if history.last?.direction == "outbound" {
                threads[index].group = .waiting
            } else if history.last?.direction == "inbound" {
                threads[index].group = .needsReply
            }
        }
        if selection == phone { showTranscript() }
    }

    private func apply(_ conversations: [Conversation]) {
        let previous = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        let fresh = conversations.map { conversation -> Thread in
            if var existing = previous[conversation.phoneE164] {
                existing.name = conversation.displayLabel
                existing.preview = conversation.preview
                existing.lastAt = conversation.lastAt
                existing.userId = conversation.userId ?? existing.userId
                existing.initials = personInitials(conversation.displayLabel)
                return existing
            }
            return Thread(
                phone: conversation.phoneE164,
                name: conversation.displayLabel,
                preview: conversation.preview,
                lastAt: conversation.lastAt,
                unread: 0,
                tags: [],
                assignee: staffName,
                group: .recent,
                lastInbound: nil,
                lastDirection: nil,
                userId: conversation.userId,
                initials: personInitials(conversation.displayLabel),
                avatar: avatarIndex(for: conversation.displayLabel)
            )
        }
        threads = fresh.sorted { $0.lastAt > $1.lastAt }
        if let selection, threads.contains(where: { $0.id == selection }) == false {
            self.selection = threads.first?.id
        }
    }

    private func authorized<T>(_ operation: (StaffSession) async throws -> T) async throws -> T {
        guard let session else { throw InboxError.response(401, "unauthorized") }
        do {
            return try await operation(session)
        } catch let error as InboxError where error.unauthorized {
            do {
                let updated = try await api.refresh(session)
                self.session = updated
                return try await operation(updated)
            } catch let error as InboxError where error.unauthorized {
                clearSession()
                throw error
            }
        }
    }

    private func append(_ entry: TranscriptEntry, to phone: String) {
        transcripts[phone, default: []].append(entry)
        if selection == phone { showTranscript() }
    }

    private func showTranscript() {
        entries = transcripts[selection ?? ""] ?? []
    }

    private func noteOutbound(phone: String, preview: String, at: Date) {
        guard let index = threads.firstIndex(where: { $0.id == phone }) else { return }
        threads[index].preview = preview
        threads[index].lastAt = at
        threads[index].lastDirection = "outbound"
        threads[index].unread = 0
        if !threads[index].windowClosed { threads[index].group = .waiting }
    }

    private func clearSession() {
        session = nil
        connected = false
        selection = nil
        threads = []
        entries = []
        drafts = [:]
        transcripts = [:]
        notice = nil
        listCollapsed = false
        filter = .all
        showTemplates = false
        showBooking = false
        showInspector = false
        composerMode = .reply
        staffName = ""
        staffInitials = "IC"
        services = []
        bookingOffer = nil
        businessLine = nil
        whatsAppLines = []
        linePinned = false
    }

    private func loadTwilioLines() async {
        do {
            var lines = try await TwilioWhatsApp.lines()
            if let businessLine, !lines.contains(where: { $0.phone == businessLine }) {
                lines.append(WhatsAppLine(name: "This chat", phone: businessLine))
            }
            whatsAppLines = lines
            if !linePinned, lines.contains(where: { $0.phone == businessLine }) == false {
                businessLine = lines.first?.phone
            }
        } catch {
            notice = error.localizedDescription
        }
    }

    private func staffIdentity(_ login: String) -> (name: String, initials: String) {
        let trimmed = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@"), let local = trimmed.split(separator: "@").first {
            let name = local.replacingOccurrences(of: ".", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
            return (name, personInitials(name))
        }
        let digits = trimmed.filter(\.isNumber)
        let tail = digits.isEmpty ? "IC" : String(digits.suffix(2))
        return (trimmed, tail)
    }
}
