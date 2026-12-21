import SwiftUI
import AviationCore

/// Current tracking state: mode, target, freshness, what happened last, and when the next refresh is due.
struct TrackingCard: View {
    @Environment(AppModel.self) private var model
    var onOpen: (String) -> Void

    var body: some View {
        let engine = model.tracking
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveStack(spacing: 8) {
                modeBadge(engine.mode)
                AdaptiveSpacer()
                if engine.mode == .manual {
                    Button(model.settings.automaticTrackingEnabled ? "Return to automatic" : "Stop tracking") { model.stopTracking() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered).controlSize(.small)
                } else if engine.target != nil {
                    Button("Stop") { model.stopTracking() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }

            if let target = engine.target {
                Button { onOpen(target.aircraft.id) } label: { targetRow(target) }
                    .buttonStyle(.plain)
            } else if engine.mode == .automatic {
                Text("Looking for the nearest aircraft within your filters.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Automatic tracking is off. Pick a flight on the map or in Search and tap Track.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            if let event = engine.lastEvent, let at = engine.lastEventAt {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: icon(for: event)).foregroundStyle(.secondary)
                    Text(event.message) + Text("  ") + Text(at, style: .time).foregroundStyle(.tertiary)
                }
                .font(.footnote)
            }

            if let reason = model.pollingPausedReason {
                Label(reason, systemImage: "pause.circle").font(.footnote).foregroundStyle(.orange)
            } else if let next = model.nextPollAt, next > .now {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("Next refresh in ")
                    Text(timerInterval: Date.now...next, countsDown: true).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func targetRow(_ t: TrackedTarget) -> some View {
        let a = t.aircraft
        let f = model.settings.formatter
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(a.callsign).font(.title2.bold().monospaced())
                if let type = a.aircraftICAO { Text(type).font(.subheadline.monospaced()).foregroundStyle(.secondary) }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            RouteText(from: a.departureCode, to: a.arrivalCode).font(.headline)
            AdaptiveStack(spacing: 16) {
                stat("ALT", f.altitude(meters: a.altitudeMeters))
                stat("GS", f.speed(kmh: a.groundSpeedKmh))
                if let r = model.ranked(a) { stat("DIST", f.distance(meters: r.distanceMeters)) }
            }
            if let ended = t.ended {
                Label("Tracking ended: \(ended.text).", systemImage: ended.isLanding ? "airplane.arrival" : "questionmark.circle")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            } else if t.isSignalLost {
                Label {
                    Text("Signal lost · last seen ") + Text(t.lastSeenAt, style: .relative) + Text(" ago")
                } icon: { Image(systemName: "antenna.radiowaves.left.and.right.slash") }
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            } else {
                FreshnessLabel(date: a.updated, prefix: "Last signal")
            }
        }
        .contentShape(Rectangle())
    }

    private func modeBadge(_ mode: TrackingMode) -> some View {
        let (text, color): (String, Color) = switch mode {
        case .automatic: ("AUTO", .accentColor)
        case .manual: ("MANUAL", .orange)
        case .off: ("OFF", .secondary)
        }
        return Text(text)
            .font(.caption2.weight(.heavy)).tracking(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
            .accessibilityLabel("Tracking mode \(mode.rawValue)")
    }

    private func stat(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value ?? "—").font(.subheadline.weight(.medium).monospacedDigit())
        }
    }

    private func icon(for e: TrackingEvent) -> String {
        switch e {
        case .started: "scope"
        case .released: "xmark.circle"
        case .signalLost: "antenna.radiowaves.left.and.right.slash"
        case .reacquired: "checkmark.circle"
        case .noCandidate: "binoculars"
        case .ended: "flag.checkered"
        }
    }
}

extension ManualEndReason {
    var isLanding: Bool { if case .landed = self { true } else { false } }
}
