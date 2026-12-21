import Foundation

/// Local inbox store, modeled on Messages: disk is the source for drawing,
/// and the network only fills gaps or threads whose last activity changed.
enum InboxCache {
    struct Snapshot: Codable {
        var threads: [CachedThread]
        var messages: [String: [Message]]
    }

    struct CachedThread: Codable {
        var phone: String
        var name: String
        var preview: String
        var lastAt: Date
        var lastInbound: Date?
        var lastDirection: String?
        var userId: String?
        var channel: String
    }

    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("InstacleanChat", isDirectory: true)
    }

    static func load(staff: String, line: String?) -> Snapshot {
        migrateLegacyCacheIfNeeded(staff: staff, line: line)
        let url = fileURL(staff: staff, line: line)
        guard let data = try? Data(contentsOf: url) else {
            return Snapshot(threads: [], messages: [:])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(Snapshot.self, from: data))
            ?? Snapshot(threads: [], messages: [:])
    }

    static func save(_ snapshot: Snapshot, staff: String, line: String?) {
        let url = fileURL(staff: staff, line: line)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            return
        }
    }

    private static func migrateLegacyCacheIfNeeded(staff: String, line: String?) {
        let destination = fileURL(staff: staff, line: line)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }
        let legacyRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/InstacleanChat", isDirectory: true)
        let staffKey = sanitize(staff.isEmpty ? "staff" : staff)
        let lineKey = sanitize((line?.isEmpty == false ? line! : "all"))
        let source = legacyRoot
            .appendingPathComponent(staffKey, isDirectory: true)
            .appendingPathComponent("\(lineKey).json")
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        try? FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.copyItem(at: source, to: destination)
    }

    private static func fileURL(staff: String, line: String?) -> URL {
        let staffKey = sanitize(staff.isEmpty ? "staff" : staff)
        let lineKey = sanitize((line?.isEmpty == false ? line! : "all"))
        return root
            .appendingPathComponent(staffKey, isDirectory: true)
            .appendingPathComponent("\(lineKey).json")
    }

    private static func sanitize(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+-_"))
        let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let cleaned = String(scalars)
        return cleaned.isEmpty ? "item" : cleaned
    }
}

extension InboxCache.CachedThread {
    init(_ thread: Thread) {
        phone = thread.phone
        name = thread.name
        preview = thread.preview
        lastAt = thread.lastAt
        lastInbound = thread.lastInbound
        lastDirection = thread.lastDirection
        userId = thread.userId
        channel = thread.channel
    }
}
