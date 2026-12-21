import SwiftUI

enum InboxChannel: String, CaseIterable, Identifiable {
    case whatsapp = "WhatsApp"
    case messenger = "Messenger"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .whatsapp: return "phone.fill"
        case .messenger: return "bubble.left.fill"
        }
    }
}

enum ThreadFilter: String, CaseIterable, Identifiable {
    case all = "All chats"
    case needsReply = "Needs reply"
    case waiting = "Waiting on customer"
    case mine = "Mine"
    case unassigned = "Unassigned"
    case windowClosed = "Window closed"
    var id: String { rawValue }
}

enum ReplyAlert {
    static let overdueAfter: TimeInterval = 30 * 60
    static let windowWarning: TimeInterval = 2 * 60 * 60
}

struct LineAttention: Equatable {
    var needsReply = 0
    var overdue = 0
    var windowClosing = 0

    init() {}

    init(threads: [Thread], now: Date = .now) {
        for thread in threads where !thread.isMessenger {
            if thread.needsReply(at: now) { needsReply += 1 }
            if thread.overdueReply(at: now) { overdue += 1 }
            if thread.windowClosing(at: now) { windowClosing += 1 }
        }
    }

    init(conversations: [Conversation], now: Date = .now) {
        self.init(threads: conversations.map(Self.thread(from:)), now: now)
    }

    private static func thread(from conversation: Conversation) -> Thread {
        Thread(
            phone: conversation.phoneE164,
            name: conversation.displayLabel,
            preview: conversation.preview,
            lastAt: conversation.lastAt,
            unread: 0,
            tags: [],
            assignee: nil,
            group: .recent,
            lastInbound: conversation.lastInbound,
            lastDirection: conversation.lastDirection,
            userId: conversation.userId,
            initials: "IC",
            avatar: 0,
            channel: conversation.channel
        )
    }
}

enum ThreadGroup: String, CaseIterable, Identifiable {
    case needsReply = "Needs reply"
    case waiting = "Waiting on customer"
    case windowClosed = "Window closed"
    case recent = "Recent"
    var id: String { rawValue }

    var dot: Color {
        switch self {
        case .needsReply: return Theme.brandBlue
        case .waiting: return Theme.brandYellow
        case .windowClosed, .recent: return Theme.inkFaint
        }
    }
}

enum ComposerMode: String, CaseIterable, Identifiable {
    case reply = "Reply"
    case note = "Internal note"
    var id: String { rawValue }
}

enum Delivery: Equatable {
    case sent, delivered, read
}

struct ThreadTag: Hashable, Identifiable {
    var title: String
    var tone: Tone
    var id: String { "\(title)-\(tone)" }
    enum Tone: Hashable { case service, warning, muted, overdue }
}

struct Thread: Identifiable {
    var phone: String
    var name: String
    var preview: String
    var lastAt: Date
    var unread: Int
    var tags: [ThreadTag]
    var assignee: String?
    var group: ThreadGroup
    var lastInbound: Date?
    var lastDirection: String?
    var userId: String?
    var initials: String
    var avatar: Int
    var channel: String = "whatsapp"
    var id: String { channel == "messenger" ? "messenger:\(phone)" : phone }
    var isMessenger: Bool { channel == "messenger" }

    func belongs(to inbox: InboxChannel) -> Bool {
        inbox == .messenger ? isMessenger : !isMessenger
    }

    var windowClosed: Bool { isWindowClosed(at: .now) }

    var windowRemaining: TimeInterval? { windowRemaining(at: .now) }

    var effectiveGroup: ThreadGroup { effectiveGroup(at: .now) }

    var needsReply: Bool { effectiveGroup == .needsReply }

    func isWindowClosed(at now: Date) -> Bool {
        guard let lastInbound else { return group == .windowClosed }
        return lastInbound.addingTimeInterval(24 * 60 * 60) <= now
    }

    func windowRemaining(at now: Date) -> TimeInterval? {
        guard let lastInbound else { return nil }
        let remaining = lastInbound.addingTimeInterval(24 * 60 * 60).timeIntervalSince(now)
        return remaining > 0 ? remaining : 0
    }

    func effectiveGroup(at now: Date) -> ThreadGroup {
        if isWindowClosed(at: now) { return .windowClosed }
        switch lastDirection {
        case "outbound": return .waiting
        case "inbound": return .needsReply
        default: return group
        }
    }

    func needsReply(at now: Date) -> Bool {
        effectiveGroup(at: now) == .needsReply
    }

    func replyWait(at now: Date) -> TimeInterval? {
        guard needsReply(at: now) else { return nil }
        return now.timeIntervalSince(lastInbound ?? lastAt)
    }

    func overdueReply(at now: Date) -> Bool {
        guard let wait = replyWait(at: now) else { return false }
        return wait >= ReplyAlert.overdueAfter
    }

    func windowClosing(at now: Date) -> Bool {
        guard let remaining = windowRemaining(at: now), remaining > 0 else { return false }
        return remaining <= ReplyAlert.windowWarning
    }

    func waitLabel(at now: Date) -> String? {
        guard let wait = replyWait(at: now) else { return nil }
        return "Waiting \(shortDuration(wait))"
    }

    func windowLabel(at now: Date) -> String? {
        guard windowClosing(at: now), let remaining = windowRemaining(at: now) else { return nil }
        return "\(shortDuration(remaining)) left"
    }

    var rowTags: [ThreadTag] {
        var result = tags
        if assignee == nil, !windowClosed {
            result.append(ThreadTag(title: "Unassigned", tone: .warning))
        }
        if windowClosed {
            result.append(ThreadTag(title: "Window closed", tone: .muted))
        }
        if isMessenger, result.contains(where: { $0.title == "Messenger" }) == false {
            result.insert(ThreadTag(title: "Messenger", tone: .service), at: 0)
        }
        return result
    }
}

struct TranscriptEntry: Identifiable {
    enum Kind {
        case incoming(String)
        case outgoing(String, Delivery)
        case media(caption: String, outbound: Bool, delivery: Delivery?)
        case image(String)
        case note(String)
        case booking(BookingSummary)
    }

    var id: String
    var at: Date
    var kind: Kind
    var local: Bool
}

struct BookingSummary: Identifiable {
    var id = UUID().uuidString
    var service: String
    var when: String
    var address: String
    var cleaner: String
    var total: String
}

enum QuickReplies {
    static let all: [(label: String, text: String)] = [
        ("Confirm Friday", "Friday morning works. I will send a booking confirmation shortly."),
        ("Carpet add-on", "We can add a carpet clean for two bedrooms."),
        ("Ask for postcode", "Could you send the full address and postcode?"),
        ("Price list", "I can send the price list for that service.")
    ]
}

struct DisplayRow: Identifiable {
    enum Content {
        case day(String)
        case entry(TranscriptEntry)
    }
    var id: String
    var content: Content
}

func displayRows(from entries: [TranscriptEntry]) -> [DisplayRow] {
    var rows: [DisplayRow] = []
    var previous: String?
    for entry in entries {
        let label = dayLabel(entry.at)
        if label != previous {
            rows.append(DisplayRow(id: "day-\(label)-\(entry.id)", content: .day(label)))
            previous = label
        }
        rows.append(DisplayRow(id: entry.id, content: .entry(entry)))
    }
    return rows
}

func dayLabel(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today" }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}

func matches(_ thread: Thread, filter: ThreadFilter, staffName: String) -> Bool {
    switch filter {
    case .all:
        return true
    case .needsReply:
        return thread.effectiveGroup == .needsReply
    case .waiting:
        return thread.effectiveGroup == .waiting
    case .mine:
        return thread.assignee == staffName && !thread.windowClosed
    case .unassigned:
        return thread.assignee == nil && !thread.windowClosed
    case .windowClosed:
        return thread.windowClosed
    }
}

func shortDuration(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(interval.rounded()))
    if seconds < 60 { return "\(max(1, seconds))s" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60
    let leftover = minutes % 60
    if leftover == 0 { return "\(hours)h" }
    return "\(hours)h \(leftover)m"
}

func groupedThreads(_ threads: [Thread]) -> [(ThreadGroup, [Thread])] {
    let order: [ThreadGroup] = [.needsReply, .waiting, .windowClosed, .recent]
    return order.compactMap { group in
        let items = threads
            .filter { $0.effectiveGroup == group }
            .sorted { $0.lastAt > $1.lastAt }
        return items.isEmpty ? nil : (group, items)
    }
}
