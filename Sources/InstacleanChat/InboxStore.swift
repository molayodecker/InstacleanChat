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
    @Published private(set) var chatSummary: String?
    @Published private(set) var summarizing = false
    @Published private(set) var draftingReply = false
    @Published var aiLines: [InboxAPI.AiLineSetting] = []
    @Published var aiTrainingNotes = ""
    @Published private(set) var savingAiSettings = false
    @Published var selection: String? {
        didSet {
            guard selection != oldValue else { return }
            notice = nil
            chatSummary = nil
            composerMode = .reply
            showCachedTranscript()
        }
    }
    @Published var drafts: [String: String] = [:]
    @Published var listCollapsed = false
    @Published var filter: ThreadFilter = .all
    @Published var channel: InboxChannel = .whatsapp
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
    @Published private(set) var lineAttention: [String: LineAttention] = [:]
    @Published private(set) var serverURL = InboxAPI.resolvedBaseURL
    @Published private(set) var messengerNote: String?
    private var linePinned = false
    private var inboxGeneration = 0
    @Published private var phoneSyncClosed = false

    private let api = InboxAPI()
    private var session: StaffSession?
    private var transcripts: [String: [TranscriptEntry]] = [:]

    var selectedThread: Thread? { threads.first { $0.id == selection } }

    var senderLine: String {
        if selectedThread?.isMessenger == true { return "Messenger" }
        guard let businessLine, !businessLine.isEmpty else { return "WhatsApp" }
        if whatsAppLines.first(where: { $0.phone == businessLine })?.onPhone == true {
            return "WhatsApp on phone  ·  \(businessLine)"
        }
        return "WhatsApp via Twilio  ·  \(businessLine)"
    }

    var phoneLineAvailable: Bool { whatsAppLines.contains(where: \.onPhone) && !phoneSyncClosed }

    var otherLinesWaiting: [(line: WhatsAppLine, attention: LineAttention)] {
        whatsAppLines.compactMap { line in
            guard line.phone != businessLine else { return nil }
            guard let attention = lineAttention[line.phone], attention.needsReply > 0 else { return nil }
            return (line, attention)
        }
    }

    func attention(for phone: String) -> LineAttention {
        lineAttention[phone] ?? LineAttention()
    }

    func selectChannel(_ channel: InboxChannel) {
        guard self.channel != channel else { return }
        self.channel = channel
        let visible = threads.filter { $0.belongs(to: channel) }
        if let selection, visible.contains(where: { $0.id == selection }) { return }
        selection = visible.max { $0.lastAt < $1.lastAt }?.id
    }

    func selectLine(_ phone: String, opening threadID: String? = nil) {
        guard !sending else { return }
        guard whatsAppLines.contains(where: { $0.phone == phone }) else { return }
        if businessLine == phone {
            if let threadID { selection = threadID }
            return
        }
        businessLine = phone
        linePinned = true
        inboxGeneration += 1
        transcripts = [:]
        entries = []
        threads = []
        selection = threadID
        notice = nil
        bookingOffer = nil
        restoreCache()
        restoreOtherLineAttentionFromCache()
        busy = true
        let generation = inboxGeneration
        Task { await reloadInbox(generation: generation, reuseLineMatches: true) }
    }

    var latestBooking: BookingSummary? {
        entries.reversed().compactMap { entry in
            if case .booking(let booking) = entry.kind { return booking }
            return nil
        }.first
    }

    func prepareConnection() async {
        serverURL = await api.prepare()
        phoneSyncClosed = PhoneSyncState.isClosed(for: serverURL)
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
            serverURL = await api.prepare()
            phoneSyncClosed = PhoneSyncState.isClosed(for: serverURL)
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
            restoreCache()
            apply(conversations)
            await attachMessenger()
            connected = true
            InboxAlerts.shared.prepare()
            syncAlerts()
            services = (try? await api.services()) ?? []
            await loadAiSettings()
            if let first = threads.first {
                selection = first.id
                showCachedTranscript()
                try await loadMessages(first.id)
            }
            let generation = inboxGeneration
            await loadLines()
            guard generation == inboxGeneration else { return }
            restoreCache()
            restoreOtherLineAttentionFromCache()
            persistCache()
            if businessLine != nil {
                await reloadInbox(generation: generation, reuseLineMatches: true)
            } else {
                await refreshOtherLines(generation: generation)
            }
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
        await reloadInbox(generation: inboxGeneration, reuseLineMatches: true)
    }

    private func reloadInbox(generation: Int, reuseLineMatches: Bool) async {
        guard connected, generation == inboxGeneration else { return }
        let line = businessLine
        busy = true
        defer { if generation == inboxGeneration { busy = false } }
        do {
            let conversations = try await authorized { try await self.api.conversations($0, line: line) }
            guard generation == inboxGeneration else { return }
            apply(conversations)
            mergeCachedDirections(reuseMatches: reuseLineMatches)
            await attachMessenger()
            guard generation == inboxGeneration else { return }
            if selection == nil || threads.contains(where: { $0.id == selection }) == false {
                selection = threads.first?.id
            }
            if let phone = selection {
                showCachedTranscript()
                try await loadMessages(phone, generation: generation, line: line)
            } else {
                entries = []
            }
            guard generation == inboxGeneration else { return }
            persistCache()
            await refreshOtherLines(generation: generation)
        } catch {
            if generation == inboxGeneration, !Task.isCancelled, !(error is CancellationError) {
                self.error = error.localizedDescription
            }
        }
    }

    func showSelectedThread() async {
        guard connected, let phone = selection else { return }
        showCachedTranscript()
        try? await loadMessages(phone)
    }

    func summarizeSelected() async {
        guard connected, let thread = selectedThread, !summarizing else { return }
        summarizing = true
        notice = nil
        defer { summarizing = false }
        let threadID = thread.id
        do {
            let summary: String
            if thread.isMessenger {
                summary = try await authorized {
                    try await self.api.summarizeMessenger(psid: thread.phone, session: $0)
                }
            } else {
                let line = businessLine
                summary = try await authorized {
                    try await self.api.summarizeWhatsApp(phone: thread.phone, line: line, session: $0)
                }
            }
            guard selection == threadID else { return }
            chatSummary = summary
        } catch {
            guard selection == threadID else { return }
            notice = error.localizedDescription
        }
    }

    func dismissSummary() {
        chatSummary = nil
    }

    func loadAiSettings() async {
        do {
            let settings = try await authorized { try await self.api.aiSettings($0) }
            aiLines = settings.lines
            aiTrainingNotes = settings.trainingNotes
        } catch {
            notice = error.localizedDescription
        }
    }

    func saveAiSettings() async {
        guard connected, !savingAiSettings else { return }
        savingAiSettings = true
        defer { savingAiSettings = false }
        do {
            let settings = try await authorized {
                try await self.api.saveAiSettings(
                    InboxAPI.AiSettings(trainingNotes: self.aiTrainingNotes, lines: self.aiLines),
                    session: $0
                )
            }
            aiLines = settings.lines
            aiTrainingNotes = settings.trainingNotes
            let on = settings.lines.filter(\.enabled).map { $0.phone }
            notice = on.isEmpty
                ? "AI replies are off for every WhatsApp number."
                : "AI replies are on for \(on.joined(separator: ", "))."
        } catch {
            notice = error.localizedDescription
        }
    }

    func draftReplySelected() async {
        guard connected, let thread = selectedThread, !draftingReply, !thread.windowClosed else { return }
        draftingReply = true
        notice = nil
        defer { draftingReply = false }
        let threadID = thread.id
        do {
            let reply: String
            if thread.isMessenger {
                reply = try await authorized {
                    try await self.api.draftMessengerReply(psid: thread.phone, session: $0)
                }
            } else {
                let line = businessLine
                reply = try await authorized {
                    try await self.api.draftWhatsAppReply(phone: thread.phone, line: line, session: $0)
                }
            }
            guard selection == threadID else { return }
            composerMode = .reply
            drafts[threadID] = reply
            notice = "Draft ready. Edit it, then send."
        } catch {
            guard selection == threadID else { return }
            notice = error.localizedDescription
        }
    }

    func attachments(for messageID: String) async throws -> [ChatAttachment] {
        try await authorized { session in
            try await self.api.whatsAppMedia(messageID: messageID, session: session)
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
        if threads.first(where: { $0.id == phone })?.isMessenger == true {
            return await deliverMessenger(body, to: phone, clearing: draft)
        }
        sending = true
        error = nil
        notice = nil
        defer { sending = false }
        let line = businessLine
        let generation = inboxGeneration
        do {
            let audited = try await authorized {
                try await self.api.send(phone: phone, body: body, from: line, session: $0)
            }
            guard generation == inboxGeneration else { return true }
            if !audited {
                notice = "The reply was sent. Mithril could not add it to the inbox history."
            }
            noteOutbound(phone: phone, preview: body, at: .now)
            if let draft, drafts[phone] == draft { drafts[phone] = "" }
        } catch {
            guard generation == inboxGeneration else { return false }
            if error is URLError || (error as? InboxError).map(isUnconfirmed) == true {
                self.error = "The send could not be confirmed. Check the conversation before sending again."
            } else {
                self.error = error.localizedDescription
            }
            return false
        }
        do {
            guard generation == inboxGeneration else { return true }
            if selection == phone {
                try await loadMessages(phone, generation: generation, line: line)
                guard generation == inboxGeneration else { return true }
                let conversations = try await authorized { try await self.api.conversations($0, line: line) }
                guard generation == inboxGeneration else { return true }
                apply(conversations)
            }
        } catch {
            if generation == inboxGeneration {
                self.error = "The reply was sent. The inbox could not refresh."
            }
        }
        return true
    }

    private func deliverMessenger(_ body: String, to phone: String, clearing draft: String?) async -> Bool {
        guard let psid = threads.first(where: { $0.id == phone })?.phone else { return false }
        sending = true
        error = nil
        notice = nil
        defer { sending = false }
        do {
            try await authorized { try await self.api.sendMessenger(psid: psid, body: body, session: $0) }
            noteOutbound(phone: phone, preview: body, at: .now)
            if let draft, drafts[phone] == draft { drafts[phone] = "" }
            try await loadMessages(phone)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        return true
    }

    private func attachMessenger() async {
        guard let session else { return }
        let generation = inboxGeneration
        let rows: [Conversation]
        do {
            rows = try await api.messengerThreads(session)
            guard generation == inboxGeneration else { return }
            messengerNote = nil
        } catch let error as InboxError {
            guard generation == inboxGeneration else { return }
            if case .response(404, _) = error {
                messengerNote = "Messenger is not on this server yet."
            } else {
                messengerNote = error.localizedDescription
            }
            syncAlerts()
            return
        } catch {
            guard generation == inboxGeneration else { return }
            messengerNote = error.localizedDescription
            syncAlerts()
            return
        }
        let previous = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        let messenger = rows.map { conversation -> Thread in
            if var existing = previous[conversation.id] {
                existing.name = conversation.displayLabel
                existing.preview = conversation.preview
                existing.lastAt = conversation.lastAt
                existing.channel = "messenger"
                existing.lastDirection = conversation.lastDirection ?? existing.lastDirection
                existing.lastInbound = conversation.lastInbound ?? existing.lastInbound
                return existing
            }
            return Thread(
                phone: conversation.phoneE164,
                name: conversation.displayLabel,
                preview: conversation.preview,
                lastAt: conversation.lastAt,
                unread: 0,
                tags: [ThreadTag(title: "Messenger", tone: .service)],
                assignee: staffName,
                group: .recent,
                lastInbound: conversation.lastInbound,
                lastDirection: conversation.lastDirection,
                userId: nil,
                initials: personInitials(conversation.displayLabel),
                avatar: avatarIndex(for: conversation.displayLabel),
                channel: "messenger"
            )
        }
        let rest = threads.filter { !$0.isMessenger }
        threads = (rest + messenger).sorted { $0.lastAt > $1.lastAt }
        syncAlerts()
    }

    private func isUnconfirmed(_ error: InboxError) -> Bool {
        switch error {
        case .unexpectedResponse: return true
        case .response(let status, _): return status >= 500
        }
    }

    private func loadMessages(_ phone: String, generation: Int? = nil, line explicitLine: String? = nil) async throws {
        let generation = generation ?? inboxGeneration
        if threads.first(where: { $0.id == phone })?.isMessenger == true {
            let psid = threads.first { $0.id == phone }?.phone ?? phone
            let history = try await authorized { try await self.api.messengerMessages(psid: psid, session: $0) }
            guard generation == inboxGeneration, selection == phone else { return }
            show(history, for: phone, generation: generation, line: nil)
            return
        }
        let line = explicitLine ?? businessLine
        if let cached = cachedMessages[phone], !cached.isEmpty, selection == phone {
            show(cached, for: phone, generation: generation, line: line)
        }
        let history = try await authorized { try await self.api.messages(phone: phone, line: line, session: $0) }
        guard generation == inboxGeneration, selection == phone else { return }
        cachedMessages[phone] = history
        show(history, for: phone, generation: generation, line: line)
        persistCache()
    }

    private func show(_ history: [Message], for phone: String, generation: Int, line: String?) {
        let scoped = line == nil ? history : history.filter { belongs($0, to: line) }
        let kept = (transcripts[phone] ?? []).filter(\.local)
        let remote = scoped.map(transcript(from:))
        transcripts[phone] = (remote + kept).sorted { $0.at < $1.at }
        if !linePinned, let detected = scoped.reversed().compactMap(\.businessPhoneE164).first(where: { !$0.isEmpty }) {
            businessLine = detected
        }
        if let index = threads.firstIndex(where: { $0.id == phone }) {
            threads[index].lastInbound = scoped.last { $0.direction == "inbound" }?.createdAt
            threads[index].lastDirection = scoped.last?.direction
            if threads[index].userId == nil {
                threads[index].userId = scoped.reversed().compactMap(\.userId).first
            }
            if threads[index].windowClosed {
                threads[index].group = .windowClosed
            } else if scoped.last?.direction == "outbound" {
                threads[index].group = .waiting
            } else if scoped.last?.direction == "inbound" {
                threads[index].group = .needsReply
            }
        }
        if selection == phone, generation == inboxGeneration { showTranscript() }
        syncAlerts()
    }

    private func belongs(_ message: Message, to line: String?) -> Bool {
        guard let line, !line.isEmpty else { return true }
        guard let business = message.businessPhoneE164, !business.isEmpty else { return false }
        return digits(business) == digits(line)
    }

    private func digits(_ phone: String) -> String {
        phone.filter(\.isNumber)
    }

    private func apply(_ conversations: [Conversation]) {
        let previous = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        let keptMessenger = threads.filter(\.isMessenger)
        let fresh = conversations.map { conversation -> Thread in
            if var existing = previous[conversation.id] {
                existing.name = conversation.displayLabel
                existing.preview = conversation.preview
                existing.lastAt = conversation.lastAt
                existing.userId = conversation.userId ?? existing.userId
                existing.initials = personInitials(conversation.displayLabel)
                existing.lastDirection = conversation.lastDirection ?? existing.lastDirection
                existing.lastInbound = conversation.lastInbound ?? existing.lastInbound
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
                lastInbound: conversation.lastInbound,
                lastDirection: conversation.lastDirection,
                userId: conversation.userId,
                initials: personInitials(conversation.displayLabel),
                avatar: avatarIndex(for: conversation.displayLabel),
                channel: conversation.channel
            )
        }
        threads = (fresh + keptMessenger).sorted { $0.lastAt > $1.lastAt }
        if let selection, threads.contains(where: { $0.id == selection }) == false {
            self.selection = threads.first?.id
        }
        syncAlerts()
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
        syncAlerts()
    }

    func syncAlerts() {
        guard connected else { return }
        updateCurrentLineAttention()
        InboxAlerts.shared.sync(
            selectedLine: businessLine,
            threads: threads,
            otherLines: otherLineAlertRows()
        )
    }

    private func otherLineAlertRows() -> [(phone: String, label: String, threads: [Thread])] {
        whatsAppLines.compactMap { line in
            guard line.phone != businessLine else { return nil }
            return (line.phone, line.phone, otherLineThreads[line.phone] ?? [])
        }
    }

    private func updateCurrentLineAttention() {
        guard let businessLine else { return }
        lineAttention[businessLine] = LineAttention(threads: threads)
    }

    private func restoreOtherLineAttentionFromCache() {
        for line in whatsAppLines where line.phone != businessLine {
            let cached = InboxCache.load(staff: staffName, line: line.phone).threads.map { cached in
                Thread(
                    phone: cached.phone,
                    name: cached.name,
                    preview: cached.preview,
                    lastAt: cached.lastAt,
                    unread: 0,
                    tags: [],
                    assignee: staffName,
                    group: .recent,
                    lastInbound: cached.lastInbound,
                    lastDirection: cached.lastDirection,
                    userId: cached.userId,
                    initials: personInitials(cached.name),
                    avatar: avatarIndex(for: cached.name),
                    channel: cached.channel
                )
            }
            otherLineThreads[line.phone] = cached
            lineAttention[line.phone] = LineAttention(threads: cached)
        }
        updateCurrentLineAttention()
    }

    private func refreshOtherLines(generation: Int) async {
        guard connected, generation == inboxGeneration else { return }
        restoreOtherLineAttentionFromCache()
        for line in whatsAppLines where line.phone != businessLine {
            do {
                let conversations = try await authorized { try await self.api.conversations($0, line: line.phone) }
                guard generation == inboxGeneration else { return }
                let mapped = conversations.map { conversation in
                    Thread(
                        phone: conversation.phoneE164,
                        name: conversation.displayLabel,
                        preview: conversation.preview,
                        lastAt: conversation.lastAt,
                        unread: 0,
                        tags: [],
                        assignee: staffName,
                        group: .recent,
                        lastInbound: conversation.lastInbound,
                        lastDirection: conversation.lastDirection,
                        userId: conversation.userId,
                        initials: personInitials(conversation.displayLabel),
                        avatar: avatarIndex(for: conversation.displayLabel),
                        channel: conversation.channel
                    )
                }
                otherLineThreads[line.phone] = mapped
                lineAttention[line.phone] = LineAttention(threads: mapped)
                let existing = InboxCache.load(staff: staffName, line: line.phone)
                InboxCache.save(
                    InboxCache.Snapshot(
                        threads: mapped.map(InboxCache.CachedThread.init),
                        messages: existing.messages
                    ),
                    staff: staffName,
                    line: line.phone
                )
            } catch {
                continue
            }
        }
        updateCurrentLineAttention()
        syncAlerts()
    }

    private func clearSession() {
        inboxGeneration += 1
        busy = false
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
        aiLines = []
        aiTrainingNotes = ""
        staffName = ""
        staffInitials = "IC"
        services = []
        bookingOffer = nil
        businessLine = nil
        whatsAppLines = []
        lineAttention = [:]
        otherLineThreads = [:]
        linePinned = false
        cachedMessages = [:]
        InboxAlerts.shared.reset()
    }

    private var cachedMessages: [String: [Message]] = [:]
    private var otherLineThreads: [String: [Thread]] = [:]

    private func restoreCache() {
        let snapshot = InboxCache.load(staff: staffName, line: businessLine)
        cachedMessages = snapshot.messages
        transcripts = snapshot.messages.mapValues { history in
            history.map(transcript(from:))
        }
        if threads.isEmpty, !snapshot.threads.isEmpty {
            threads = snapshot.threads.map { cached in
                Thread(
                    phone: cached.phone,
                    name: cached.name,
                    preview: cached.preview,
                    lastAt: cached.lastAt,
                    unread: 0,
                    tags: [],
                    assignee: staffName,
                    group: .recent,
                    lastInbound: cached.lastInbound,
                    lastDirection: cached.lastDirection,
                    userId: cached.userId,
                    initials: personInitials(cached.name),
                    avatar: avatarIndex(for: cached.name),
                    channel: cached.channel
                )
            }.sorted { $0.lastAt > $1.lastAt }
        } else {
            mergeCachedDirections(reuseMatches: true)
        }
        showCachedTranscript()
    }

    private func persistCache() {
        guard connected || !staffName.isEmpty else { return }
        let snapshot = InboxCache.Snapshot(
            threads: threads.filter { !$0.isMessenger }.map(InboxCache.CachedThread.init),
            messages: cachedMessages
        )
        InboxCache.save(snapshot, staff: staffName, line: businessLine)
    }

    private func mergeCachedDirections(reuseMatches: Bool) {
        guard reuseMatches else { return }
        let cached = Dictionary(uniqueKeysWithValues: InboxCache.load(staff: staffName, line: businessLine).threads.map {
            ($0.phone, $0)
        })
        for index in threads.indices where !threads[index].isMessenger {
            guard let row = cached[threads[index].phone] else { continue }
            if threads[index].lastDirection == nil { threads[index].lastDirection = row.lastDirection }
            if threads[index].lastInbound == nil { threads[index].lastInbound = row.lastInbound }
        }
    }

    private func showCachedTranscript() {
        guard let phone = selection else {
            entries = []
            return
        }
        if let history = cachedMessages[phone], !history.isEmpty {
            transcripts[phone] = history.map(transcript(from:)) + (transcripts[phone] ?? []).filter(\.local)
        }
        showTranscript()
    }

    private func transcript(from message: Message) -> TranscriptEntry {
        TranscriptEntry(
            id: message.id,
            at: message.createdAt,
            kind: message.mediaCount > 0
                ? .media(
                    caption: mediaCaption(message.body),
                    outbound: message.direction == "outbound",
                    delivery: message.direction == "outbound" ? .sent : nil
                )
                : (message.direction == "outbound"
                    ? .outgoing(message.body, .sent)
                    : .incoming(message.body)),
            local: false
        )
    }

    private func mediaCaption(_ body: String) -> String {
        let placeholders = ["[Media message]", "[Image]", "[Video]", "[Audio]", "[Document]", "[Sticker]"]
        return placeholders.contains(body) ? "" : body
    }

    func syncCoexistence() async {
        guard connected, !busy, !sending else { return }
        let generation = inboxGeneration
        let line = businessLine
        busy = true
        error = nil
        defer { if generation == inboxGeneration { busy = false } }
        do {
            try await authorized { try await self.api.syncCoexistence($0) }
        } catch let error as InboxError {
            guard generation == inboxGeneration else { return }
            if error.closesPhoneSync {
                phoneSyncClosed = true
                PhoneSyncState.close(for: serverURL)
                notice = error.localizedDescription
            } else if case .response(502, _) = error {
                notice = "Meta did not accept another phone history import. New messages still arrive."
            } else {
                self.error = error.localizedDescription
            }
            return
        } catch {
            if generation == inboxGeneration { self.error = error.localizedDescription }
            return
        }

        guard generation == inboxGeneration else { return }
        notice = "Phone chats are syncing. Refresh in a moment to see them."
        do {
            let conversations = try await authorized { try await self.api.conversations($0, line: line) }
            guard generation == inboxGeneration else { return }
            apply(conversations)
            persistCache()
        } catch {
            if generation == inboxGeneration { self.error = error.localizedDescription }
        }
    }

    private func loadLines() async {
        var lines: [WhatsAppLine] = []
        if let session {
            lines = (try? await api.whatsAppLines(session)) ?? []
        }
        if let businessLine, !lines.contains(where: { $0.phone == businessLine }) {
            lines.append(WhatsAppLine(name: "This chat", phone: businessLine))
        }
        whatsAppLines = lines
        mergeAiLines(from: lines)
        if !linePinned, lines.contains(where: { $0.phone == businessLine }) == false {
            businessLine = lines.first?.phone
        }
        if lines.isEmpty {
            notice = "WhatsApp numbers could not be loaded."
        }
    }

    private func mergeAiLines(from lines: [WhatsAppLine]) {
        let enabled = Dictionary(uniqueKeysWithValues: aiLines.map { ($0.phone, $0.enabled) })
        aiLines = lines.map { line in
            InboxAPI.AiLineSetting(
                phone: line.phone,
                name: line.name,
                channel: line.channel,
                enabled: enabled[line.phone] ?? false
            )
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
