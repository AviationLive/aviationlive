import SwiftUI
import AviationCore

/// Aircraft glyph for the map: rotated to its heading; a dot when heading is unknown.
struct AircraftMarker: View {
    let aircraft: Aircraft
    var isSelected = false
    var isTracked = false
    var isDimmed = false

    private var freshness: DataFreshness { DataFreshness.of(aircraft.updated) }

    private var tint: Color {
        if isTracked { return .orange }
        if isSelected { return .accentColor }
        if freshness != .current || isDimmed { return .secondary }
        return .primary
    }

    var body: some View {
        ZStack {
            if isSelected || isTracked {
                Circle().fill(tint.opacity(0.18)).frame(width: 40, height: 40)
            }
            if let heading = aircraft.headingDegrees {
                // SF Symbol "airplane" points east (090°).
                Image(systemName: "airplane")
                    .font(.system(size: isSelected || isTracked ? 22 : 17, weight: .semibold))
                    .rotationEffect(.degrees(heading - 90))
                    .foregroundStyle(tint)
                    .shadow(color: Color(.systemBackground).opacity(0.9), radius: 1.5)
            } else {
                Circle().fill(tint).frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
            }
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel(Text("Aircraft \(aircraft.callsign)"))
        .accessibilityValue(Text([isTracked ? "tracked" : nil, isDimmed ? "outside filters" : nil,
                                  freshness == .stale ? "stale position" : nil].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(.isButton)
    }
}

/// "Updated 2 min ago" with a coloured dot; shows stale data clearly.
struct FreshnessLabel: View {
    let date: Date?
    var prefix = "Updated"
    var staleAfter: TimeInterval = 180

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let f = DataFreshness.of(date, now: context.date, staleAfter: staleAfter)
            HStack(spacing: 5) {
                Circle().fill(color(f)).frame(width: 7, height: 7)
                if let date {
                    Text("\(prefix) \(date, format: .relative(presentation: .named))")
                    if f == .stale { Text("· stale").fontWeight(.semibold) }
                } else {
                    Text("No data yet")
                }
            }
            .font(.caption)
            .foregroundStyle(f == .stale ? .orange : .secondary)
        }
    }

    private func color(_ f: DataFreshness) -> Color {
        switch f { case .current: .green; case .stale: .orange; case .unknown: .gray }
    }
}

/// Banner making it impossible to mistake demo traffic for real data.
struct DemoDataBadge: View {
    var body: some View {
        Label("Demo data", systemImage: "testtube.2")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.yellow.opacity(0.25), in: Capsule())
            .foregroundStyle(.primary)
            .accessibilityLabel("Showing demo data, not real aircraft")
    }
}

/// Route like "HEL → JFK"; unknown ends are shown as an em dash, never guessed.
struct RouteText: View {
    let from: String?
    let to: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(from ?? "—")
            Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Text(to ?? "—")
        }
        .monospaced()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("From \(from ?? "unknown") to \(to ?? "unknown")"))
    }
}

struct AircraftRow: View {
    let ranked: RankedAircraft
    let formatter: AviationFormatter
    var isTracked = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let a = ranked.aircraft
        AdaptiveStack(spacing: typeSize.isAccessibilitySize ? 4 : 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "airplane")
                    .rotationEffect(.degrees((a.headingDegrees ?? 90) - 90))
                    .foregroundStyle(isTracked ? .orange : (ranked.isEligible ? Color.accentColor : .secondary))
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(a.callsign).font(.headline.monospaced())
                    if let type = a.aircraftICAO {
                        Text(type).font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    }
                    if isTracked { Image(systemName: "scope").foregroundStyle(.orange).font(.caption) }
                }
                RouteText(from: a.departureCode, to: a.arrivalCode).font(.subheadline).foregroundStyle(.secondary)
                if let reason = ranked.ineligibility {
                    Text(reason.title).font(.caption2).foregroundStyle(.secondary)
                }
            }
            AdaptiveSpacer()
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                Text(formatter.distance(meters: ranked.distanceMeters) ?? "—").font(.subheadline.weight(.semibold).monospacedDigit())
                Text(formatter.altitude(meters: a.altitudeMeters) ?? "Alt —").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if DataFreshness.of(a.updated) == .stale {
                    Text("Stale").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
        .contentShape(Rectangle())
        // One VoiceOver element: "DM33, A320, HEL to OUL, 5.6 NM, 6,500 ft, tracked".
        .accessibilityElement(children: .combine)
        
    }
}

/// Compact "API calls left today" indicator.
struct QuotaChip: View {
    let status: QuotaStatus

    var body: some View {
        let left = status.remainingToday
        Label("\(left) left today", systemImage: "antenna.radiowaves.left.and.right")
            .font(.caption.monospacedDigit())
            .foregroundStyle(status.pausedUntil != nil || left == 0 ? .red : (left <= 5 ? .orange : .secondary))
            .accessibilityLabel("\(left) AirLabs calls left today")
    }
}

/// Horizontal at normal text sizes, vertical (leading-aligned) at accessibility sizes, so rows wrap instead of
/// breaking words.
struct AdaptiveStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing, content: content)
        } else {
            HStack(spacing: spacing, content: content)
        }
    }
}

/// A `Spacer` only when `AdaptiveStack` is horizontal.
struct AdaptiveSpacer: View {
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        if !size.isAccessibilitySize { Spacer(minLength: 8) }
    }
}
