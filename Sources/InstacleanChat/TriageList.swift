import SwiftUI

struct TriageList: View {
    let threads: [Thread]
    let search: String
    @ObservedObject var store: InboxStore

    private var groups: [(ThreadGroup, [Thread])] { groupedThreads(threads) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(store.filter.rawValue)
                    .font(AppFont.listTitle)
                    .tracking(-0.2)
                    .foregroundStyle(Theme.ink)
                Text("\(count(for: store.filter))")
                    .font(AppFont.control)
                    .foregroundStyle(Theme.inkFaint)
                Spacer()
                Button {
                    withAnimation(.snappy) { store.listCollapsed = true }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(IconButtonStyle())
                .help("Hide list (⌃⌘S)")
            }
            FlowLayout(spacing: 6) {
                ForEach(ThreadFilter.allCases) { filter in
                    Button {
                        store.filter = filter
                    } label: {
                        Text("\(filter.rawValue) · \(count(for: filter))")
                    }
                    .buttonStyle(PillButtonStyle(selected: store.filter == filter))
                }
            }
            if !store.otherLinesWaiting.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(store.otherLinesWaiting, id: \.line.phone) { item in
                        Button {
                            store.selectLine(item.line.phone)
                            store.filter = .needsReply
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(Theme.overdue).frame(width: 7, height: 7)
                                Text(waitingCopy(item))
                                    .font(AppFont.meta)
                                    .foregroundStyle(Theme.overdueInk)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Text("Open")
                                    .font(AppFont.meta)
                                    .foregroundStyle(Theme.overdueInk)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Theme.overdueBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if threads.isEmpty {
                            VStack(spacing: 8) {
                                if store.busy {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "tray")
                                        .font(.system(size: 22))
                                        .foregroundStyle(Theme.inkFaint)
                                }
                                Text(emptyTitle)
                                    .font(AppFont.meta)
                                    .foregroundStyle(Theme.inkMuted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 280)
                            .padding(.top, 48)
                        } else {
                            ForEach(groups, id: \.0.id) { group, items in
                                section(group, count: items.count)
                                ForEach(items) { thread in
                                    ConversationRow(
                                        thread: thread,
                                        selected: store.selection == thread.id,
                                        now: context.date
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .onTapGesture { store.selection = thread.id }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
            .id(store.businessLine ?? "all")
            .refreshable { await store.refresh() }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.upArrow) {
                store.moveSelection(by: -1, within: threads)
                return .handled
            }
            .onKeyPress(.downArrow) {
                store.moveSelection(by: 1, within: threads)
                return .handled
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
    }

    private func section(_ group: ThreadGroup, count: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(group.dot).frame(width: 6, height: 6)
            Text(group.rawValue)
                .font(AppFont.group)
                .tracking(0.66)
                .textCase(.uppercase)
                .foregroundStyle(Theme.inkFaint)
            Text("\(count)")
                .font(AppFont.group)
                .foregroundStyle(Theme.inkFaint)
            Spacer()
        }
        .padding(.top, 10)
        .padding(.leading, 6)
    }

    private var emptyTitle: String {
        if store.busy { return "Loading chats…" }
        if !search.isEmpty { return "No matching conversations" }
        if store.channel == .messenger { return store.messengerNote ?? "No Messenger chats yet." }
        if store.businessLine != nil { return "No chats on this number." }
        return "No conversations here."
    }

    private func count(for filter: ThreadFilter) -> Int {
        store.threads.filter { thread in
            thread.belongs(to: store.channel) && matches(thread, filter: filter, staffName: store.staffName)
        }.count
    }

    private func waitingCopy(_ item: (line: WhatsAppLine, attention: LineAttention)) -> String {
        let count = item.attention.needsReply
        let noun = count == 1 ? "chat needs" : "chats need"
        return "\(count) \(noun) a reply on \(item.line.phone)"
    }
}

private struct ConversationRow: View {
    let thread: Thread
    let selected: Bool
    let now: Date
    @State private var hover = false

    private var overdue: Bool { thread.overdueReply(at: now) }
    private var needsReply: Bool { thread.needsReply(at: now) }
    private var closing: Bool { thread.windowClosing(at: now) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarBubble(initials: thread.initials, avatar: thread.avatar, size: 40)
                .overlay(alignment: .topTrailing) {
                    if needsReply {
                        Circle()
                            .fill(overdue ? Theme.overdue : Theme.brandBlue)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .offset(x: 2, y: -1)
                            .pulseFlash(closing)
                            .allowsHitTesting(false)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(thread.name)
                        .font(AppFont.name)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(listClock(thread.lastAt))
                            .font(AppFont.meta)
                            .foregroundStyle(needsReply || thread.unread > 0 ? Theme.link : Theme.inkFaint)
                        if overdue {
                            Text("!")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Theme.overdue, in: Capsule())
                        } else if needsReply || thread.unread > 0 {
                            Text(thread.unread > 0 ? "\(thread.unread)" : "1")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Theme.brandBlue, in: Capsule())
                        }
                    }
                }
                Text(thread.preview)
                    .font(AppFont.control)
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !statusTags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(statusTags) { tag in
                            TagChip(tag: tag)
                                .pulseFlash(tag.title.hasSuffix("left"))
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(
            selected ? Theme.selection : (hover ? Theme.subtle : Color.clear),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(closing ? Theme.overdue.opacity(0.7) : Color.clear, lineWidth: 1.5)
                .pulseFlash(closing)
                .allowsHitTesting(false)
        )
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(accessibilityText)
    }

    private var statusTags: [ThreadTag] {
        var result = thread.rowTags
        if overdue, let wait = thread.waitLabel(at: now) {
            result.insert(ThreadTag(title: wait, tone: .overdue), at: 0)
        } else if needsReply {
            result.insert(ThreadTag(title: "Needs reply", tone: .service), at: 0)
        }
        if let window = thread.windowLabel(at: now) {
            result.insert(ThreadTag(title: window, tone: .overdue), at: 0)
        }
        return result
    }

    private var accessibilityText: String {
        var parts = [thread.name, thread.preview]
        if overdue, let wait = thread.waitLabel(at: now) { parts.append(wait) }
        else if needsReply { parts.append("Needs reply") }
        if let window = thread.windowLabel(at: now) { parts.append("Window \(window)") }
        return parts.joined(separator: ", ")
    }
}

struct TagChip: View {
    let tag: ThreadTag

    var body: some View {
        Text(tag.title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(background, in: Capsule())
    }

    private var background: Color {
        switch tag.tone {
        case .service: return Theme.selection
        case .warning: return Theme.warnBackground
        case .muted: return Theme.subtle
        case .overdue: return Theme.overdueBackground
        }
    }

    private var foreground: Color {
        switch tag.tone {
        case .service: return Theme.link
        case .warning: return Theme.warnInk
        case .muted: return Theme.inkMuted
        case .overdue: return Theme.overdueInk
        }
    }
}

struct AvatarBubble: View {
    var initials: String
    var avatar: Int
    var size: CGFloat

    var body: some View {
        let colors = Theme.avatarColors(avatar)
        Text(initials)
            .font(.system(size: size * 0.34, weight: .semibold))
            .foregroundStyle(colors.1)
            .frame(width: size, height: size)
            .background(colors.0, in: Circle())
    }
}

struct QueueStrip: View {
    let threads: [Thread]
    @ObservedObject var store: InboxStore

    var body: some View {
        VStack(spacing: 14) {
            Button {
                withAnimation(.snappy) { store.listCollapsed = false }
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 32)
                    .background(Theme.stripButton, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Show list (⌃⌘S)")
            .padding(.top, 12)
            ForEach(InboxChannel.allCases) { channel in
                Button {
                    store.selectChannel(channel)
                } label: {
                    Image(systemName: channel.symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(store.channel == channel ? Theme.brandYellow : .white)
                        .frame(width: 36, height: 32)
                        .background(Theme.stripButton, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(channel.rawValue)
            }
            Text("QUEUE")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.stripLabel)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(threads) { thread in
                            Button {
                                store.selection = thread.id
                            } label: {
                                queueAvatar(thread, now: context.date)
                            }
                            .buttonStyle(.plain)
                            .help(queueHelp(thread, now: context.date))
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
            .refreshable { await store.refresh() }
        }
        .frame(maxHeight: .infinity)
        .background(Theme.strip)
    }

    private func queueAvatar(_ thread: Thread, now: Date) -> some View {
        let selected = store.selection == thread.id
        let overdue = thread.overdueReply(at: now)
        let needsReply = thread.needsReply(at: now)
        let closing = thread.windowClosing(at: now)
        return AvatarBubble(initials: thread.initials, avatar: thread.avatar, size: 46)
            .overlay(Circle().stroke(selected ? Theme.brandYellow : (closing ? Theme.overdue : Color.clear), lineWidth: 2).allowsHitTesting(false))
            .pulseFlash(closing)
            .overlay(alignment: .topTrailing) {
                if overdue || needsReply || thread.unread > 0 {
                    Text(overdue ? "!" : (thread.unread > 0 ? "\(thread.unread)" : "1"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(overdue ? Theme.overdue : Theme.brandBlue, in: Circle())
                        .offset(x: 4, y: -2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if thread.isWindowClosed(at: now) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Theme.inkMuted, in: Circle())
                        .offset(x: 3, y: 2)
                } else if closing {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Theme.overdue, in: Circle())
                        .offset(x: 3, y: 2)
                        .pulseFlash(true)
                }
            }
    }

    private func queueHelp(_ thread: Thread, now: Date) -> String {
        var parts = [thread.name]
        if thread.overdueReply(at: now), let wait = thread.waitLabel(at: now) {
            parts.append(wait)
        } else if thread.needsReply(at: now) {
            parts.append("Needs reply")
        }
        if let window = thread.windowLabel(at: now) {
            parts.append("Window \(window)")
        }
        return parts.joined(separator: " · ")
    }
}

struct CaughtUp: View {
    @ObservedObject var store: InboxStore

    var body: some View {
        VStack(spacing: 14) {
            MarkTile(side: 72, corner: 18)
            Text("You're all caught up")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.ink)
            Text("No unread or unassigned chats. New WhatsApp\nmessages will appear here as they arrive.")
                .font(AppFont.body)
                .foregroundStyle(Theme.inkMuted)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button {
                    store.presentTemplates()
                } label: {
                    Label("Message a customer", systemImage: "paperplane.fill")
                }
                .buttonStyle(InkButtonStyle())
                Button("View all chats") { store.filter = .all }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}
