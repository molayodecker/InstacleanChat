import AppKit
import AVKit
import SwiftUI

struct MediaBubble: View {
    let messageID: String
    let caption: String
    let outbound: Bool
    let at: Date
    let delivery: Delivery?
    @ObservedObject var store: InboxStore

    @State private var items: [ChatAttachment] = []
    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private enum Phase { case loading, ready, failed, missing }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if outbound { Spacer(minLength: 80) }
            VStack(alignment: .leading, spacing: 8) {
                content
                if !caption.isEmpty {
                    Text(caption)
                        .font(AppFont.body)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 4)
                }
                HStack(spacing: 4) {
                    Spacer(minLength: 16)
                    Text(bubbleClock(at))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.inkFaint)
                    if let delivery { DeliveryTicks(delivery: delivery) }
                }
                .padding(.horizontal, 4)
            }
            .padding(8)
            .background(
                outbound ? Theme.outgoing : Theme.surface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(outbound ? Theme.outgoingBorder : Theme.border, lineWidth: 1)
            )
            .frame(maxWidth: 320, alignment: outbound ? .trailing : .leading)
            if !outbound { Spacer(minLength: 80) }
        }
        .task(id: "\(messageID)-\(attempt)") { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(width: 180, height: 120)
        case .failed:
            status("Couldn't load this media", action: "Try again") { attempt += 1 }
        case .missing:
            status("Media is no longer available", action: nil, retry: {})
        case .ready:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    AttachmentView(attachment: item)
                }
            }
        }
    }

    private func status(_ title: String, action: String?, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "photo")
                .font(AppFont.control)
                .foregroundStyle(Theme.inkMuted)
            if let action {
                Button(action, action: retry)
                    .buttonStyle(.borderless)
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.link)
            }
        }
        .padding(8)
        .frame(minWidth: 180, alignment: .leading)
    }

    private func load() async {
        phase = .loading
        do {
            let loaded = try await store.attachments(for: messageID)
            guard !Task.isCancelled else { return }
            items = loaded
            phase = loaded.isEmpty ? .missing : .ready
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            SentryMonitor.capture(error, operation: "media.load")
            phase = .failed
        }
    }
}

private struct AttachmentView: View {
    let attachment: ChatAttachment
    @State private var image: NSImage?
    @State private var imageFailed = false
    @State private var player: AVPlayer?
    @State private var playing = false

    var body: some View {
        switch attachment.kind {
        case .image:
            imageBody
        case .video:
            videoBody
        case .audio:
            audioBody
        case .file:
            fileBody
        }
    }

    @ViewBuilder
    private var imageBody: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 280, maxHeight: 360)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture { NSWorkspace.shared.open(attachment.fileURL()) }
                .help("Open photo")
                .accessibilityLabel("Photo")
        } else if imageFailed {
            fileBody
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(width: 180, height: 120)
                .onAppear {
                    if let loaded = NSImage(data: attachment.data), loaded.isValid {
                        image = loaded
                    } else {
                        imageFailed = true
                    }
                }
        }
    }

    @ViewBuilder
    private var videoBody: some View {
        if let player {
            ChatVideoPlayer(player: player)
                .frame(width: 280, height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel("Video")
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(width: 280, height: 160)
                .onAppear { player = AVPlayer(url: attachment.fileURL()) }
        }
    }

    private var audioBody: some View {
        Button {
            if player == nil { player = AVPlayer(url: attachment.fileURL()) }
            if playing {
                player?.pause()
                playing = false
            } else {
                player?.seek(to: .zero)
                player?.play()
                playing = true
            }
        } label: {
            Label(playing ? "Pause" : attachment.title, systemImage: playing ? "pause.fill" : "play.fill")
                .font(AppFont.control)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.title)
    }

    private var fileBody: some View {
        Button {
            NSWorkspace.shared.open(attachment.fileURL())
        } label: {
            Label(attachment.title, systemImage: attachment.title == "PDF" ? "doc.richtext" : "doc")
                .font(AppFont.control)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.title)
    }
}

/// AppKit player. SwiftUI `VideoPlayer` aborts on this Mac because `_AVKit_SwiftUI`
/// cannot resolve `AVPlayerView` unless AVKit is loaded through a real class reference.
private struct ChatVideoPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}
