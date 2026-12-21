import AppKit
import Foundation
import UserNotifications

extension Notification.Name {
    static let openInboxThread = Notification.Name("openInboxThread")
}

@MainActor
final class InboxAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = InboxAlerts()

    private var primed = false
    private var seenInbound: [String: Date] = [:]
    private var overdueIDs: Set<String> = []
    private var closingIDs: Set<String> = []
    private var otherLineCounts: [String: Int] = [:]

    func prepare() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func reset() {
        primed = false
        seenInbound = [:]
        overdueIDs = []
        closingIDs = []
        otherLineCounts = [:]
        NSApplication.shared.dockTile.badgeLabel = nil
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func sync(selectedLine: String?, threads: [Thread], otherLines: [(phone: String, label: String, threads: [Thread])] = []) {
        let now = Date()
        let pending = threads.filter { $0.needsReply(at: now) }
        let otherPending = otherLines.reduce(0) { $0 + $1.threads.filter { $0.needsReply(at: now) }.count }
        let total = pending.count + otherPending
        NSApplication.shared.dockTile.badgeLabel = total == 0 ? nil : "\(total)"

        let overdue = Set(threads.filter { $0.overdueReply(at: now) }.map { inboundKey($0.id, line: selectedLine) })
        let closing = Set(threads.filter { $0.windowClosing(at: now) }.map { inboundKey($0.id, line: selectedLine) })

        if let selectedLine { otherLineCounts[selectedLine] = pending.count }
        if !primed {
            primed = true
            remember(threads, line: selectedLine)
            for line in otherLines { remember(line.threads, line: line.phone) }
            overdueIDs = overdue
            closingIDs = closing
            for line in otherLines {
                otherLineCounts[line.phone] = line.threads.filter { $0.needsReply(at: now) }.count
            }
            return
        }

        for thread in threads {
            notifyIfNeeded(thread, line: selectedLine, now: now, overdue: overdue, closing: closing)
        }
        for line in otherLines {
            let count = line.threads.filter { $0.needsReply(at: now) }.count
            if count > (otherLineCounts[line.phone] ?? 0) {
                notify(
                    id: "line-\(line.phone)-\(count)",
                    title: "\(count) chat\(count == 1 ? "" : "s") need a reply on \(line.label)",
                    body: "Someone is waiting on another WhatsApp number.",
                    threadID: line.threads.first { $0.needsReply(at: now) }?.id,
                    line: line.phone
                )
            }
            otherLineCounts[line.phone] = count
            for thread in line.threads {
                notifyIfNeeded(thread, line: line.phone, now: now, overdue: [], closing: [])
            }
            remember(line.threads, line: line.phone)
        }

        remember(threads, line: selectedLine)
        overdueIDs = overdue
        closingIDs = closing
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let threadID = info["threadID"] as? String
        let line = info["line"] as? String
        await MainActor.run {
            NSApplication.shared.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(
                name: .openInboxThread,
                object: threadID,
                userInfo: line.map { ["line": $0] }
            )
        }
    }

    private func notifyIfNeeded(
        _ thread: Thread,
        line: String?,
        now: Date,
        overdue: Set<String>,
        closing: Set<String>
    ) {
        let key = inboundKey(thread.id, line: line)
        if thread.needsReply(at: now), let inbound = thread.lastInbound, seenInbound[key].map({ inbound > $0 }) ?? true {
            let prefix = line.map { "On \($0), " } ?? ""
            notify(
                id: "reply-\(key)-\(inbound.timeIntervalSince1970)",
                title: "\(thread.name) needs a reply",
                body: prefix + thread.preview,
                threadID: thread.id,
                line: line
            )
        }
        if overdue.contains(key), !overdueIDs.contains(key) {
            notify(
                id: "overdue-\(key)",
                title: "\(thread.name) has waited too long",
                body: thread.waitLabel(at: now) ?? "This chat still needs a reply.",
                threadID: thread.id,
                line: line
            )
        }
        if closing.contains(key), !closingIDs.contains(key) {
            let remaining = thread.windowRemaining(at: now).map(shortDuration) ?? "soon"
            notify(
                id: "window-\(key)",
                title: "\(thread.name)'s reply window is closing",
                body: "About \(remaining) left before the 24-hour window closes.",
                threadID: thread.id,
                line: line
            )
        }
    }

    private func remember(_ threads: [Thread], line: String?) {
        for thread in threads {
            if let inbound = thread.lastInbound {
                let key = inboundKey(thread.id, line: line)
                seenInbound[key] = max(seenInbound[key] ?? inbound, inbound)
            }
        }
    }

    private func inboundKey(_ threadID: String, line: String?) -> String {
        "\(line ?? "current")|\(threadID)"
    }

    private func notify(id: String, title: String, body: String, threadID: String?, line: String?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body.isEmpty ? "Open Instaclean Chat to reply." : body
        content.sound = .default
        var info: [String: String] = [:]
        if let threadID { info["threadID"] = threadID }
        if let line { info["line"] = line }
        content.userInfo = info
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
