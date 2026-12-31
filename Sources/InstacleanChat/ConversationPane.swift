import SwiftUI

struct ConversationPane: View {
    let thread: Thread
    @ObservedObject var store: InboxStore

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.border)
            if let summary = store.chatSummary {
                summaryCard(summary)
                Divider().overlay(Theme.border)
            }
            transcript
            if !thread.windowClosed {
                quickReplies
            }
            if let notice = store.notice {
                Text(notice)
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
            }
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .id(thread.id)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AvatarBubble(initials: thread.initials, avatar: thread.avatar, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(thread.name)
                    .font(AppFont.headerName)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: thread.isMessenger ? "bubble.left.fill" : "phone.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(thread.isMessenger ? Theme.brandBlue : Theme.whatsApp, in: Circle())
                    Text(thread.isMessenger ? "Messenger" : thread.phone)
                        .font(AppFont.meta)
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                WindowChip(thread: thread, now: context.date)
            }
            Button {
                Task { await store.summarizeSelected() }
            } label: {
                if store.summarizing {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Summarize", systemImage: "text.alignleft")
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(store.summarizing)
            .help("Summarize this chat (⌘U)")
            if !thread.windowClosed {
                Button {
                    Task { await store.draftReplySelected() }
                } label: {
                    if store.draftingReply {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Draft reply", systemImage: "text.badge.plus")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(store.draftingReply || store.summarizing)
                .help("Draft a reply from the FAQ (⌘D)")
            }
            if !thread.isMessenger {
                Button { store.presentBooking() } label: {
                    Label("Book", systemImage: "calendar")
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("New booking (⌘B)")
            }
            assigneeMenu
            Button { store.showInspector.toggle() } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(IconButtonStyle(side: 32))
            .help("Customer details (⌘I)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.canvas)
    }

    private func summaryCard(_ summary: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.brandBlue)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text("Summary")
                    .font(AppFont.controlStrong)
                    .foregroundStyle(Theme.ink)
                Text(summary)
                    .font(AppFont.body)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button { store.dismissSummary() } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(side: 24))
            .help("Dismiss summary")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.selection)
    }

    private var assigneeMenu: some View {
        Menu {
            Button(store.staffName) { store.assign(store.staffName, to: thread.id) }
            Divider()
            Button("Unassigned") { store.assign(nil, to: thread.id) }
        } label: {
            HStack(spacing: 6) {
                if let name = thread.assignee {
                    AvatarBubble(initials: personInitials(name), avatar: avatarIndex(for: name), size: 20)
                    Text(name).lineLimit(1)
                } else {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                    Text("Unassigned")
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .font(AppFont.control)
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(.white, in: Capsule())
        .overlay(Capsule().stroke(Theme.borderStrong, lineWidth: 1))
        .fixedSize()
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if store.entries.isEmpty {
                        if store.busy {
                            ProgressView().controlSize(.small).padding(.top, 24)
                        } else {
                            Text("No messages to display")
                                .font(AppFont.control)
                                .foregroundStyle(Theme.inkMuted)
                                .padding(.top, 24)
                        }
                    }
                    ForEach(displayRows(from: store.entries)) { row in
                        switch row.content {
                        case .day(let label):
                            Text(label)
                                .font(AppFont.meta)
                                .foregroundStyle(Theme.inkMuted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Theme.surface, in: Capsule())
                                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                        case .entry(let entry):
                            entryView(entry)
                        }
                    }
                    Color.clear.frame(height: 1).id("conversation-bottom")
                }
                .padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: store.entries.last?.id) { _, _ in
                proxy.scrollTo("conversation-bottom", anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func entryView(_ entry: TranscriptEntry) -> some View {
        switch entry.kind {
        case .incoming(let body):
            bubble(body, outbound: false, at: entry.at, delivery: nil)
        case .outgoing(let body, let delivery):
            bubble(body, outbound: true, at: entry.at, delivery: delivery)
        case .media(let caption, let outbound, let delivery):
            MediaBubble(
                messageID: entry.id, caption: caption, outbound: outbound,
                at: entry.at, delivery: delivery, store: store
            )
        case .image(let name):
            HStack {
                imagePlaceholder(name, at: entry.at)
                Spacer(minLength: 80)
            }
        case .note(let body):
            note(body, at: entry.at)
        case .booking(let booking):
            HStack {
                Spacer(minLength: 80)
                bookingCard(booking)
            }
        }
    }

    private func bubble(_ body: String, outbound: Bool, at: Date, delivery: Delivery?) -> some View {
        HStack {
            if outbound { Spacer(minLength: 80) }
            VStack(alignment: .leading, spacing: 6) {
                Text(body)
                    .font(AppFont.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 4) {
                    Spacer(minLength: 16)
                    Text(bubbleClock(at))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.inkFaint)
                    if let delivery { DeliveryTicks(delivery: delivery) }
                }
            }
            .padding(12)
            .background(
                outbound ? Theme.outgoing : Theme.surface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(outbound ? Theme.outgoingBorder : Theme.border, lineWidth: 1)
            )
            .frame(maxWidth: 480, alignment: outbound ? .trailing : .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(outbound ? "Staff reply" : "Customer message")
            if !outbound { Spacer(minLength: 80) }
        }
    }

    private func imagePlaceholder(_ name: String, at: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            StripeFill()
                .frame(width: 180, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    Text(name)
                        .font(AppFont.meta)
                        .foregroundStyle(Theme.inkFaint)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
            Text(bubbleClock(at))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.inkFaint)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(width: 180)
        .accessibilityLabel("Photo \(name)")
    }

    private func note(_ body: String, at: Date) -> some View {
        HStack {
            Spacer(minLength: 80)
            VStack(alignment: .leading, spacing: 6) {
                Label("Internal note", systemImage: "lock.fill")
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.warnInk)
                Text(body)
                    .font(AppFont.body)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                Text(bubbleClock(at))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.warnInk.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(12)
            .background(Theme.warnBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(maxWidth: 480, alignment: .trailing)
        }
    }

    private func bookingCard(_ booking: BookingSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Booking confirmed")
                .font(AppFont.name)
                .foregroundStyle(Theme.ink)
            bookingLine("calendar", booking.when)
            bookingLine("mappin.and.ellipse", booking.address)
            bookingLine("person", booking.cleaner)
            Divider()
            HStack {
                Text("Total").font(AppFont.control).foregroundStyle(Theme.inkMuted)
                Spacer()
                Text(booking.total).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink)
            }
        }
        .padding(12)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }

    private func bookingLine(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(AppFont.control)
            .foregroundStyle(Theme.inkMuted)
            .labelStyle(.titleAndIcon)
    }

    private var quickReplies: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuickReplies.all, id: \.label) { reply in
                    Button {
                        store.insertQuickReply(reply.text)
                    } label: {
                        Label(reply.label, systemImage: "bolt.fill")
                            .font(AppFont.meta)
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(Theme.borderStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var composer: some View {
        if thread.windowClosed {
            closedWindow
        } else {
            replyComposer
        }
    }

    private var replyComposer: some View {
        let draft = Binding(
            get: { store.drafts[thread.id, default: ""] },
            set: { store.drafts[thread.id] = $0 }
        )
        let first = thread.name.split(separator: " ").first.map(String.init) ?? thread.name
        return VStack(alignment: .leading, spacing: 8) {
            modePicker
            TextField(
                store.composerMode == .reply
                    ? "Reply to \(first) on \(thread.isMessenger ? "Messenger" : "WhatsApp")"
                    : "Internal note, only visible to staff",
                text: draft,
                axis: .vertical
            )
            .lineLimit(2...6)
            .textFieldStyle(.plain)
            .font(AppFont.body)
            .focused($composerFocused)
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.shift) { return .ignored }
                if press.modifiers.contains(.command) {
                    store.composerMode = .note
                    Task { await store.submit() }
                    return .handled
                }
                Task { await store.submit() }
                return .handled
            }
            HStack(spacing: 4) {
                Button {
                    store.notice = "Photos aren't available in this version yet."
                } label: {
                    Image(systemName: "paperclip")
                }
                .buttonStyle(IconButtonStyle())
                Button {
                    store.notice = "Emoji aren't available in this version yet."
                } label: {
                    Image(systemName: "face.smiling")
                }
                .buttonStyle(IconButtonStyle())
                Button { store.presentTemplates() } label: {
                    Image(systemName: "rectangle.on.rectangle")
                }
                .buttonStyle(IconButtonStyle())
                .help("Send a template")
                Text(store.composerMode == .reply ? "↩ send  ·  ⇧↩ new line" : "↩ save  ·  stays on this Mac")
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.inkFaint)
                    .padding(.leading, 4)
                Spacer()
                Button {
                    Task { await store.submit() }
                } label: {
                    Label(store.sending ? "Sending…" : "Send", systemImage: "paperplane.fill")
                }
                .buttonStyle(InkButtonStyle())
                .disabled(store.sending || store.busy
                          || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft.wrappedValue.count > 2_000)
            }
            if draft.wrappedValue.count > 2_000 {
                Text("Replies can contain up to 2,000 characters.")
                    .font(AppFont.meta)
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(12)
    }

    @FocusState private var composerFocused: Bool

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(ComposerMode.allCases) { mode in
                Button {
                    store.composerMode = mode
                } label: {
                    HStack(spacing: 5) {
                        if mode == .note { Image(systemName: "lock.fill").font(.system(size: 10)) }
                        Text(mode.rawValue)
                    }
                    .font(AppFont.meta)
                    .foregroundStyle(store.composerMode == mode ? Theme.ink : Theme.inkMuted)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(
                        store.composerMode == mode ? Theme.selection : Color.clear,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private var closedWindow: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.warnInk)
                .frame(width: 36, height: 36)
                .background(Theme.warnBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("The 24-hour reply window has closed")
                    .font(AppFont.controlStrong)
                    .foregroundStyle(Theme.ink)
                Text(thread.isMessenger
                     ? "Messenger only accepts a reply within 24 hours. After that, answer from the Facebook Page until they message again."
                     : "WhatsApp only allows approved templates until \(thread.name.split(separator: " ").first.map(String.init) ?? "they") replies.")
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.inkMuted)
            }
            Spacer()
            if !thread.isMessenger {
                Button {
                    store.presentTemplates()
                } label: {
                    Label("Send template", systemImage: "rectangle.on.rectangle")
                }
                .buttonStyle(InkButtonStyle())
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(12)
    }
}

struct WindowChip: View {
    let thread: Thread
    let now: Date

    var body: some View {
        if let text {
            HStack(spacing: 5) {
                Image(systemName: closed ? "lock.fill" : "clock")
                    .font(.system(size: 10, weight: .semibold))
                Text(text)
                    .font(AppFont.meta)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(background, in: Capsule())
            .pulseFlash(!closed && (remaining ?? .infinity) <= ReplyAlert.windowWarning)
        }
    }

    private var remaining: TimeInterval? {
        guard let lastInbound = thread.lastInbound else { return nil }
        let value = lastInbound.addingTimeInterval(24 * 60 * 60).timeIntervalSince(now)
        return value
    }

    private var closed: Bool {
        if let remaining { return remaining <= 0 }
        return thread.windowClosed
    }

    private var text: String? {
        guard thread.lastInbound != nil || thread.windowClosed else { return nil }
        guard let remaining, remaining > 0 else { return "Window closed" }
        if remaining < 2 * 60 * 60 {
            let minutes = max(1, Int(remaining / 60))
            return "Window open · \(minutes)m left"
        }
        return "Window open · \(Int((remaining / 3600).rounded()))h left"
    }

    private var background: Color {
        if closed { return Theme.subtle }
        if let remaining, remaining < 2 * 60 * 60 { return Theme.warnBackground }
        return Color(hex: 0xE5F8EC)
    }

    private var foreground: Color {
        if closed { return Theme.inkMuted }
        if let remaining, remaining < 2 * 60 * 60 { return Theme.warnInk }
        return Color(hex: 0x1C7A3A)
    }
}

struct DeliveryTicks: View {
    let delivery: Delivery

    var body: some View {
        HStack(spacing: -3) {
            Image(systemName: "checkmark")
            if delivery != .sent { Image(systemName: "checkmark") }
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(delivery == .read ? Theme.link : Theme.inkFaint)
    }
}

struct StripeFill: View {
    var body: some View {
        Canvas { context, size in
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .color(Color(hex: 0xF4F6FB))
            )
            var x = -size.height
            while x < size.width {
                var stripe = Path()
                stripe.move(to: CGPoint(x: x, y: size.height))
                stripe.addLine(to: CGPoint(x: x + 8, y: size.height))
                stripe.addLine(to: CGPoint(x: x + size.height + 8, y: 0))
                stripe.addLine(to: CGPoint(x: x + size.height, y: 0))
                stripe.closeSubpath()
                context.fill(stripe, with: .color(Color(hex: 0xE4E9F3)))
                x += 16
            }
        }
    }
}

struct InspectorPanel: View {
    @ObservedObject var store: InboxStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Customer")
                    .font(AppFont.headerName)
                    .foregroundStyle(Theme.ink)
                Spacer()
                Button { store.showInspector = false } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle())
            }
            if let thread = store.selectedThread {
                if let booking = store.latestBooking {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Upcoming")
                            .font(AppFont.group)
                            .tracking(0.66)
                            .textCase(.uppercase)
                            .foregroundStyle(.white.opacity(0.7))
                        Text(booking.service)
                            .font(AppFont.name)
                        Text(booking.when)
                            .font(AppFont.meta)
                        Text(booking.total)
                            .font(.system(size: 20, weight: .bold))
                        Text(booking.cleaner)
                            .font(AppFont.meta)
                    }
                    .foregroundStyle(.white)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Text("No upcoming booking")
                        .font(AppFont.control)
                        .foregroundStyle(Theme.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Details")
                        .font(AppFont.group)
                        .tracking(0.66)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.inkFaint)
                    detailRow(thread.isMessenger ? "Channel" : "Phone", thread.isMessenger ? "Messenger" : thread.phone)
                    detailRow("Address", store.latestBooking?.address ?? "Not on file")
                    detailRow("Access notes", "Not on file")
                }
                aiSettings
            }
            Spacer()
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AppFont.meta).foregroundStyle(Theme.inkFaint)
            Text(value).font(AppFont.control).foregroundStyle(Theme.ink).textSelection(.enabled)
        }
    }

    private var aiSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AI replies")
                .font(AppFont.group)
                .tracking(0.66)
                .textCase(.uppercase)
                .foregroundStyle(Theme.inkFaint)
            ForEach($store.aiLines) { $line in
                Toggle(aiLineLabel(line), isOn: $line.enabled)
                    .font(AppFont.control)
                    .toggleStyle(.switch)
            }
            Text("The AI collects job details and does not quote a price. If a cleaning request waits 30 minutes, it sends quotify.instacleanafrica.com.")
                .font(AppFont.meta)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Training notes")
                .font(AppFont.meta)
                .foregroundStyle(Theme.inkFaint)
            TextEditor(text: $store.aiTrainingNotes)
                .font(AppFont.control)
                .frame(minHeight: 90)
                .padding(6)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Button(store.savingAiSettings ? "Saving…" : "Save AI settings") {
                Task { await store.saveAiSettings() }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(store.savingAiSettings)
        }
    }

    private func aiLineLabel(_ line: InboxAPI.AiLineSetting) -> String {
        let name = line.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return line.phone }
        return "\(name)  ·  \(line.phone)"
    }
}
