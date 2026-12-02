import SwiftUI

struct FollowUpCard: View {
    @ObservedObject var store: InboxStore
    @State private var note = ""

    private var firstName: String {
        let name = store.selectedThread?.name ?? "there"
        return name.split(separator: " ").first.map(String.init) ?? "there"
    }

    private var windowClosed: Bool { store.selectedThread?.windowClosed == true }

    private var trimmed: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var preview: String {
        if windowClosed {
            let message = trimmed.isEmpty ? "…" : trimmed
            return "Hello \(firstName), Instaclean has a message for you. \(message) Reply to this message and we will continue here."
        }
        return trimmed.isEmpty ? "…" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(windowClosed ? "Send a follow-up to \(firstName)" : "Message \(firstName)")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Text(windowClosed
                         ? "Mithril sends the approved instaclean_session_follow_up template."
                         : "The 24-hour window is open, so Mithril sends this as a normal WhatsApp reply.")
                        .font(AppFont.meta)
                        .foregroundStyle(Theme.inkMuted)
                }
                Spacer()
                Button { store.showTemplates = false } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle())
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(preview)
                    .font(AppFont.body)
                    .foregroundStyle(Theme.ink)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.previewBubble, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text("Instaclean · now")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.inkFaint)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(14)
            .background(Theme.previewGround, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            TextField("Message", text: $note, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text(windowClosed
                     ? "Utility template · a reply from them opens a new 24-hour window."
                     : "Sent through Mithril on the Twilio WhatsApp line.")
                    .font(AppFont.meta)
                    .foregroundStyle(Theme.inkMuted)
                Spacer()
                Button("Cancel") { store.showTemplates = false }
                    .buttonStyle(SecondaryButtonStyle())
                Button {
                    Task { await send() }
                } label: {
                    Label(store.sending ? "Sending…" : "Send", systemImage: "paperplane.fill")
                }
                .buttonStyle(InkButtonStyle())
                .disabled(store.sending || trimmed.isEmpty || trimmed.count > limit)
            }
        }
        .padding(18)
        .frame(width: 640)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .shadow(color: Theme.ink.opacity(0.18), radius: 28, y: 14)
        .onExitCommand { store.showTemplates = false }
    }

    private var limit: Int { windowClosed ? 1_024 : 2_000 }

    private func send() async {
        let closed = windowClosed
        let sent = await store.deliverTemplate(trimmed)
        guard sent else { return }
        if closed {
            store.notice = "Mithril sent the approved follow-up template."
        }
        store.showTemplates = false
    }
}

struct BookingOfferCard: View {
    @ObservedObject var store: InboxStore
    @State private var serviceID: Int?
    @State private var amount = ""
    @State private var duration = 2.0
    @State private var address = ""
    @State private var loading = true

    private var service: MithrilService? {
        store.services.first { $0.id == serviceID } ?? store.services.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Booking offer for \(store.selectedThread?.name ?? "this customer")")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Text("Mithril sends the price on WhatsApp. They choose a time, then the nearest cleaner is assigned.")
                        .font(AppFont.meta)
                        .foregroundStyle(Theme.inkMuted)
                }
                Spacer()
                Button { store.showBooking = false } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle())
            }
            .padding(18)
            Divider().overlay(Theme.border)
            Group {
                if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let offer = store.bookingOffer, offer.isOpen {
                    openOffer(offer)
                } else if store.services.isEmpty {
                    Text("Mithril did not return any bookable services.")
                        .font(AppFont.body)
                        .foregroundStyle(Theme.inkMuted)
                        .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
                } else {
                    form
                }
            }
            .padding(18)
            Divider().overlay(Theme.border)
            HStack {
                if let service, store.bookingOffer?.isOpen != true, !store.services.isEmpty, !loading {
                    Text("\(service.name) · \(ghs(parsedAmount)) · \(durationLabel)")
                        .font(AppFont.meta)
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(1)
                }
                Spacer()
                Button("Cancel") { store.showBooking = false }
                    .buttonStyle(SecondaryButtonStyle())
                if store.bookingOffer?.isOpen != true {
                    Button {
                        Task { await send() }
                    } label: {
                        Label(store.sending ? "Sending…" : "Send offer", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(InkButtonStyle(fill: Theme.brandYellow, foreground: Theme.ink))
                    .disabled(store.sending || loading || service == nil
                              || address.trimmingCharacters(in: .whitespacesAndNewlines).count < 3
                              || parsedAmount < 1)
                }
            }
            .padding(14)
        }
        .frame(width: 720)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .shadow(color: Theme.ink.opacity(0.18), radius: 28, y: 14)
        .task {
            await store.prepareBookingOffer()
            if serviceID == nil { serviceID = store.services.first?.id }
            applyServiceDefaults()
            loading = false
        }
        .onExitCommand { store.showBooking = false }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Service")
                .font(AppFont.meta)
                .foregroundStyle(Theme.inkMuted)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.services) { item in
                        Button {
                            serviceID = item.id
                            amount = ghs(item.priceGhs)
                            duration = min(max(item.minimumDurationHours, 1), 24)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(AppFont.controlStrong)
                                        .foregroundStyle(Theme.ink)
                                    Text("From GHS \(ghs(item.priceGhs))")
                                        .font(AppFont.meta)
                                        .foregroundStyle(Theme.inkMuted)
                                }
                                Spacer()
                                if item.id == service?.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Theme.link)
                                }
                            }
                            .padding(10)
                            .background(
                                item.id == service?.id ? Theme.selection : Color.white,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(item.id == service?.id ? Theme.brandBlue : Theme.borderStrong, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 180)
            HStack(spacing: 12) {
                labeledField("Amount (GHS)") {
                    TextField("0.00", text: $amount)
                        .textFieldStyle(.roundedBorder)
                }
                labeledField("Hours") {
                    HStack(spacing: 8) {
                        Button {
                            stepDuration(-0.5)
                        } label: { Image(systemName: "minus") }
                        .buttonStyle(IconButtonStyle())
                        Text(durationLabel)
                            .font(AppFont.controlStrong)
                            .foregroundStyle(Theme.ink)
                            .frame(minWidth: 36)
                        Button {
                            stepDuration(0.5)
                        } label: { Image(systemName: "plus") }
                        .buttonStyle(IconButtonStyle())
                    }
                }
            }
            labeledField("Address") {
                TextField("Street, area, city", text: $address)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    private func openOffer(_ offer: BookingOffer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(offer.status.replacingOccurrences(of: "_", with: " ").capitalized)
                .font(AppFont.group)
                .tracking(0.66)
                .textCase(.uppercase)
                .foregroundStyle(Theme.inkFaint)
            Text(offer.serviceName ?? "Booking offer")
                .font(AppFont.headerName)
                .foregroundStyle(Theme.ink)
            Text(offer.priceLabel)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.ink)
            if let address = offer.address {
                Label(address, systemImage: "mappin.and.ellipse")
                    .font(AppFont.control)
                    .foregroundStyle(Theme.inkMuted)
            }
            if let cleaner = offer.cleanerName {
                Label(cleaner, systemImage: "person")
                    .font(AppFont.control)
                    .foregroundStyle(Theme.inkMuted)
            }
            if let when = [offer.scheduledDate, offer.scheduledTime].compactMap({ $0 }).joined(separator: " ").nilIfEmpty {
                Label(when, systemImage: "calendar")
                    .font(AppFont.control)
                    .foregroundStyle(Theme.inkMuted)
            }
            Text("This offer is still open. A new one can be sent after the customer answers or it expires.")
                .font(AppFont.meta)
                .foregroundStyle(Theme.inkMuted)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AppFont.meta).foregroundStyle(Theme.inkMuted)
            content()
        }
    }

    private var parsedAmount: Double { Double(amount.replacingOccurrences(of: ",", with: "")) ?? 0 }

    private var durationLabel: String {
        duration == duration.rounded() ? String(Int(duration)) : String(format: "%.1f", duration)
    }

    private func applyServiceDefaults() {
        guard let service, amount.isEmpty else { return }
        amount = ghs(service.priceGhs)
        duration = min(max(service.minimumDurationHours, 1), 24)
    }

    private func stepDuration(_ delta: Double) {
        let minimum = max(service?.minimumDurationHours ?? 1, 1)
        let maximum = min(service?.maximumDurationHours ?? 24, 24)
        duration = min(max(duration + delta, minimum), maximum)
    }

    private func ghs(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
    }

    private func send() async {
        guard let service else { return }
        let sent = await store.sendBookingOffer(
            service: service, amountMajor: parsedAmount, durationHours: duration,
            address: address
        )
        if sent { store.showBooking = false }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
