#if os(visionOS)
import SwiftUI

/// The focus card on Apple Vision Pro's command panel: the desktop zone-start card
/// (ui/web MeetingAlert ZoneDetail/ZoneActions) on visionOS glass. It sits above the
/// mail while a notify-zone runs and stays, as "Zone ended", until Done.
struct PanelZoneCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var chrome: ChromeModel
    @ObservedObject private var store = ZoneStore.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            if let zone = store.cardZone(at: ctx.date) { card(zone, ended: ctx.date >= zone.end) }
        }
    }

    private func card(_ zone: CloudZone, ended: Bool) -> some View {
        let tone = theme.palette.zone(store.category(zone.categoryId)?.color)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let when = "\(zone.start.formatted(date: .omitted, time: .shortened)) – \(zone.end.formatted(date: .omitted, time: .shortened))"
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s2) {
                Label((ended ? "Zone ended" : "You're in the zone").uppercased(), systemImage: "scope")
                    .font(AppFont.xs3(.bold))
                    .tracking(0.7)
                    .foregroundStyle(tone.inkOnTop)
                    .padding(.horizontal, Space.s2)
                    .padding(.vertical, Space.s1 / 2)
                    .background(tone, in: Capsule())
                Spacer(minLength: Space.s2)
                Text(store.category(zone.categoryId)?.name ?? "Zone")
                    .font(AppFont.xs2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s3)
            Divider()
            Text(zone.name)
                .font(AppFont.title3)
                .lineLimit(1)
                .padding(.horizontal, Space.s4)
                .padding(.top, Space.s3)
            HStack(alignment: .center, spacing: Space.s3) {
                if let art = BundledImage.named("zone-focus") {
                    Image(uiImage: art).resizable().frame(width: 52, height: 52)
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 3)
                }
                VStack(alignment: .leading, spacing: Space.s1) {
                    if let note = zone.note, !note.isEmpty {
                        Text(note).font(AppFont.xs).foregroundStyle(.secondary).lineLimit(2)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        Group {
                            if ended { Text("Zone ended") } else { Text(timerInterval: zone.start...zone.end, countsDown: true) }
                        }
                        .font(AppFont.xl)
                        .monospacedDigit()
                        Text(ended ? when : "left · \(when)").font(AppFont.xs2).foregroundStyle(.secondary)
                    }
                    Group {
                        if ended {
                            ProgressView(value: 1)
                        } else {
                            ProgressView(timerInterval: zone.start...zone.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        }
                    }
                    .tint(tone)
                }
            }
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s3)
            // Quiet links, not buttons: the card keeps you in the zone, it is not there to be clicked off.
            HStack(spacing: Space.s1) {
                Button { withAnimation(.easeOut(duration: 0.2)) { store.dismiss(zone) } } label: {
                    Label("Done", systemImage: "checkmark")
                }
                Button {
                    chrome.showCalendar = true
                    openWindow(id: "main")
                } label: {
                    Label("Open calendar", systemImage: "calendar")
                }
            }
            .buttonStyle(.borderless)
            .font(AppFont.xs(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.s2)
            .padding(.bottom, Space.s3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [tone, tone.mix(with: .white, by: 0.45)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 3)
                .shadow(color: tone.opacity(0.6), radius: 6)
        }
        .clipShape(shape)
        .glassBackgroundEffect(in: shape)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

extension Color {
    /// Text on a solid fill of this colour: black or white, whichever has the higher
    /// WCAG contrast against the fill.
    var inkOnTop: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        // Contrast with white (1.05 / (l + 0.05)) against black ((l + 0.05) / 0.05).
        return 1.05 / (l + 0.05) >= (l + 0.05) / 0.05 ? .white : .black
    }
}
#endif
