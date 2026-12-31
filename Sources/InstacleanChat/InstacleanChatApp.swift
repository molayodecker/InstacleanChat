import AppKit
#if DEBUG
import HotReloading
import Inject
#endif
import SwiftUI

@main
struct InstacleanChatApp: App {
    init() {
        SentryMonitor.start()
        NSApplication.shared.setActivationPolicy(.regular)
        let image = InstacleanMark.image
        if image.isValid, image.size.width > 1 {
            let icon = NSImage(size: NSSize(width: 256, height: 256))
            icon.lockFocus()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 256, height: 256), xRadius: 56, yRadius: 56).fill()
            image.draw(in: NSRect(x: 28, y: 28, width: 200, height: 200))
            icon.unlockFocus()
            NSApplication.shared.applicationIconImage = icon
        }
        NSApplication.shared.activate()
        #if DEBUG
        _ = HotReloading.stack
        #endif
        _ = GoogleSignIn.shared
    }

    var body: some Scene {
        Window("Instaclean Chat", id: "inbox") {
            InboxRoot()
                .frame(minWidth: 1100, minHeight: 700)
                .onOpenURL { GoogleSignIn.shared.handle($0) }
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

struct InboxRoot: View {
    #if DEBUG
    @ObserveInjection private var inject
    #endif
    @StateObject private var store = InboxStore()
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            Group {
                if store.connected {
                    inbox
                } else {
                    SignInScreen(store: store)
                }
            }
            .preferredColorScheme(.light)
            if store.showTemplates {
                ModalScrim { store.showTemplates = false }
                FollowUpCard(store: store)
            }
            if store.showBooking {
                ModalScrim { store.showBooking = false }
                BookingOfferCard(store: store)
            }
        }
        .background(Theme.canvas)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await store.prepareConnection() }
        .alert("Instaclean Chat", isPresented: Binding(
            get: { store.error != nil },
            set: { if !$0 { store.error = nil } }
        )) {
            Button("OK", role: .cancel) { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
        #if DEBUG
        .enableInjection()
        #endif
    }

    private var inbox: some View {
        let visible = visibleThreads
        return VStack(spacing: 0) {
            titleBar
            Divider().overlay(Theme.border)
            HStack(alignment: .top, spacing: 0) {
                Group {
                    if store.listCollapsed {
                        QueueStrip(threads: visible, store: store)
                    } else {
                        TriageList(threads: visible, search: search, store: store)
                    }
                }
                .frame(width: store.listCollapsed ? 76 : 340)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                Divider().overlay(Theme.border)
                detail(visible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if store.showInspector {
                    Divider().overlay(Theme.border)
                    InspectorPanel(store: store)
                        .frame(width: 290)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .animation(.snappy, value: store.listCollapsed)
        .animation(.snappy, value: store.showInspector)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            shortcut("k") { searchFocused = true }
            shortcut("n") { store.presentTemplates() }
            shortcut("b") { store.presentBooking() }
            shortcut("u") { Task { await store.summarizeSelected() } }
            shortcut("d") { Task { await store.draftReplySelected() } }
            shortcut("i") { store.showInspector.toggle() }
            Button("Toggle list") {
                withAnimation(.snappy) { store.listCollapsed.toggle() }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .opacity(0.01)
            .frame(width: 0, height: 0)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { await store.refresh() }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { store.syncAlerts() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openInboxThread)) { note in
            let threadID = note.object as? String
            if let line = note.userInfo?["line"] as? String {
                store.selectLine(line, opening: threadID)
            } else if let threadID {
                store.selection = threadID
            }
        }
        .onChange(of: store.selection) { _, phone in
            guard phone != nil else { return }
            Task { await store.showSelectedThread() }
        }
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                MarkTile(side: 26, corner: 6)
                Text("Instaclean")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
            .padding(.leading, 68)
            channelSwitcher
            if store.channel == .whatsapp {
                lineSwitcher
            }
            Spacer(minLength: 8)
            searchField
                .frame(minWidth: 160, maxWidth: 280)
            HStack(spacing: 8) {
                if store.busy { ProgressView().controlSize(.small) }
                Button { store.presentTemplates() } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(IconButtonStyle(side: 32))
                .help("New conversation (⌘N)")
                accountMenu
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(WindowDragArea())
        .background(Theme.canvas)
    }

    private var channelSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(InboxChannel.allCases) { channel in
                Button {
                    store.selectChannel(channel)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: channel.symbol)
                            .font(.system(size: 10, weight: .bold))
                        Text(channel.rawValue)
                        Text("\(store.threads.filter { $0.belongs(to: channel) }.count)")
                            .foregroundStyle(store.channel == channel ? Color.white.opacity(0.75) : Theme.inkFaint)
                    }
                }
                .buttonStyle(PillButtonStyle(selected: store.channel == channel))
                .help("Show \(channel.rawValue) chats")
            }
        }
    }

    private var lineSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(store.whatsAppLines) { line in
                let attention = store.attention(for: line.phone)
                let selected = store.businessLine == line.phone
                Button {
                    store.selectLine(line.phone)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(attention.needsReply > 0 ? Theme.overdue : Theme.online)
                            .frame(width: 7, height: 7)
                        Text(line.shortLabel)
                        if attention.needsReply > 0 {
                            Text("\(attention.needsReply)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Theme.overdue, in: Capsule())
                        }
                    }
                }
                .buttonStyle(PillButtonStyle(selected: selected))
                .help(lineHelp(line, attention: attention))
            }
            if store.phoneLineAvailable {
                Button {
                    Task { await store.syncCoexistence() }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(IconButtonStyle(side: 28))
                .help("Sync phone chats")
            }
        }
        .disabled(store.sending)
    }

    private func lineHelp(_ line: WhatsAppLine, attention: LineAttention) -> String {
        var parts = ["\(line.name) · \(line.phone)"]
        if attention.needsReply > 0 {
            parts.append("\(attention.needsReply) need a reply")
        }
        if attention.overdue > 0 {
            parts.append("\(attention.overdue) waiting too long")
        }
        return parts.joined(separator: " · ")
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.inkFaint)
            TextField("Search customers, phone, booking #", text: $search)
                .textFieldStyle(.plain)
                .font(AppFont.control)
                .focused($searchFocused)
            if search.isEmpty {
                Text("⌘K")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.inkFaint)
            } else {
                Button {
                    search = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.inkFaint)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var accountMenu: some View {
        Menu {
            Button(store.staffName) {}
                .disabled(true)
            Divider()
            Button("Sign out") {
                Task {
                    await store.signOut()
                    search = ""
                }
            }
        } label: {
            AvatarBubble(initials: store.staffInitials, avatar: 0, size: 30)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 36)
        .help(store.staffName)
    }

    @ViewBuilder
    private func detail(_ visible: [Thread]) -> some View {
        if let thread = store.threads.first(where: { $0.id == store.selection }) {
            ConversationPane(thread: thread, store: store)
        } else if let notice = store.notice {
            Text(notice)
                .font(AppFont.meta)
                .foregroundStyle(Theme.inkMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.threads.isEmpty {
            if store.busy {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                CaughtUp(store: store)
            }
        } else if visible.isEmpty {
            ContentUnavailableView(
                search.isEmpty
                    ? (store.channel == .messenger ? (store.messengerNote ?? "No Messenger chats yet.") : "No \(store.channel.rawValue) chats yet.")
                    : "No matching conversations",
                systemImage: search.isEmpty ? "tray" : "magnifyingglass"
            )
        } else {
            ContentUnavailableView("Select a conversation", systemImage: "bubble.left.and.bubble.right")
        }
    }

    private var visibleThreads: [Thread] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.threads.filter { thread in
            guard thread.belongs(to: store.channel) else { return false }
            guard matches(thread, filter: store.filter, staffName: store.staffName) else { return false }
            guard !query.isEmpty else { return true }
            return thread.name.localizedCaseInsensitiveContains(query)
                || thread.phone.contains(query)
                || thread.preview.localizedCaseInsensitiveContains(query)
                || thread.tags.contains { $0.title.localizedCaseInsensitiveContains(query) }
                || thread.effectiveGroup.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    private func shortcut(_ key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(action: action) { EmptyView() }
            .keyboardShortcut(key, modifiers: .command)
            .opacity(0.01)
            .frame(width: 0, height: 0)
    }
}

struct SignInScreen: View {
    @ObservedObject var store: InboxStore
    @State private var login = ""
    @State private var password = ""
    @State private var openingGoogle = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    MarkTile(side: 26, corner: 6)
                    Text("Instaclean")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                }
                .padding(.leading, 68)
                Spacer()
            }
            .frame(height: 52)
            .background(WindowDragArea())
            Spacer()
            VStack(alignment: .leading, spacing: 16) {
                MarkTile(side: 64, corner: 16)
                Text("Instaclean Chat")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text("Sign in with your Instaclean staff account.")
                    .font(AppFont.body)
                    .foregroundStyle(Theme.inkMuted)
                Text(store.serverURL.absoluteString)
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.inkFaint)
                TextField("Staff email or phone", text: $login)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .onSubmit(submit)
                HStack(spacing: 8) {
                    Button("Sign in", action: submit)
                        .buttonStyle(InkButtonStyle())
                        .disabled(login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || password.isEmpty || store.busy)
                    if store.busy { ProgressView().controlSize(.small) }
                }
                Button(action: continueWithGoogle) {
                    HStack(spacing: 8) {
                        if openingGoogle { ProgressView().controlSize(.small) }
                        Text(openingGoogle ? "Cancel" : "Continue with Google")
                    }
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.borderStrong, lineWidth: 1)
                )
                .disabled(store.busy)
                if openingGoogle {
                    Text("Google is open in your browser.")
                        .font(AppFont.meta)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .frame(width: 340)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }

    private func submit() {
        let username = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !password.isEmpty, !store.busy else { return }
        let secret = password
        password = ""
        Task { await store.signIn(login: username, password: secret) }
    }

    private func continueWithGoogle() {
        guard !store.busy else { return }
        if openingGoogle {
            GoogleSignIn.shared.cancel()
            return
        }
        openingGoogle = true
        Task {
            defer { openingGoogle = false }
            do {
                let token = try await GoogleSignIn.shared.idToken()
                await store.signInWithGoogle(idToken: token)
            } catch GoogleSignInError.cancelled {
                return
            } catch {
                store.error = error.localizedDescription
            }
        }
    }
}

struct ModalScrim: View {
    var dismiss: () -> Void

    var body: some View {
        Theme.ink.opacity(0.28)
            .ignoresSafeArea()
            .onTapGesture(perform: dismiss)
    }
}
