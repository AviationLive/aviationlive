import SwiftUI
import AviationCore
#if canImport(ActivityKit)
import ActivityKit
#endif

// Compiled into both the app and the widget extension.

#if canImport(ActivityKit)
struct FlightActivityAttributes: ActivityAttributes {
    typealias ContentState = FlightActivityState
    /// Identity of the tracked aircraft. A different aircraft gets a new activity.
    var targetID: String
    var startedAt: Date
}
#endif

enum FlightActivityStyle {
    static let accent = Color(red: 0.29, green: 0.62, blue: 1.0)
    static let titleFont = Font.system(size: 17, weight: .semibold)
}

// MARK: - Lock Screen / banner

/// Left: type, operator, registration · altitude, speed · route and remaining time. Right: photo (about half the width).
struct FlightLockScreenView: View {
    let state: FlightActivityState
    var isStale = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.aircraftTitle ?? "Type unavailable")
                        .font(FlightActivityStyle.titleFont)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(state.operatorName ?? "Operator unavailable")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text(state.registration ?? "Reg. unavailable")
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                HStack(spacing: 14) {
                    FlightMetric(label: "ALT", value: state.formatter.altitude(meters: state.altitudeMeters))
                    FlightMetric(label: "GS", value: state.formatter.speed(kmh: state.speedKmh))
                }
                Spacer(minLength: 6)
                VStack(alignment: .leading, spacing: 1) {
                    FlightRoute(state: state).font(FlightActivityStyle.titleFont)
                    FlightRemaining(state: state, isStale: isStale).font(FlightActivityStyle.titleFont)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            FlightPhoto(state: state, isStale: isStale)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(14)
        // Lock Screen activities have a fixed maximum height; beyond this the content would be clipped.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - Dynamic Island pieces

struct FlightIslandGlyph: View {
    let state: FlightActivityState
    var body: some View {
        glyph.dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var glyph: some View {
        Image(systemName: state.endedText != nil ? "airplane.arrival" : "airplane")
            .rotationEffect(.degrees(state.endedText != nil ? 0 : (state.headingDegrees ?? 45) - 90))
            .foregroundStyle(state.signalLost ? Color.orange : FlightActivityStyle.accent)
            .accessibilityLabel("Tracking \(state.callsign)")
    }
}

/// Compact trailing: remaining time if a real arrival time exists, otherwise the callsign.
struct FlightIslandCompactTrailing: View {
    let state: FlightActivityState
    var body: some View {
        content.dynamicTypeSize(...DynamicTypeSize.large)
    }

    @ViewBuilder private var content: some View {
        if state.endedText == nil, let arrival = state.arrival, arrival > .now {
            Text(timerInterval: Date.now...arrival, countsDown: true, showsHours: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 58)
                .foregroundStyle(FlightActivityStyle.accent)
        } else {
            Text(state.callsign).font(.caption.weight(.semibold).monospaced()).lineLimit(1)
        }
    }
}

struct FlightIslandExpandedLeading: View {
    let state: FlightActivityState
    var body: some View {
        content.dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.aircraftTitle ?? "Type unavailable").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(state.operatorName ?? "Operator unavailable").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.leading, 4)
    }
}

struct FlightIslandExpandedTrailing: View {
    let state: FlightActivityState
    var body: some View {
        content.dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(state.formatter.altitude(meters: state.altitudeMeters) ?? "ALT —").font(.subheadline.weight(.semibold).monospacedDigit())
            Text(state.formatter.speed(kmh: state.speedKmh) ?? "GS —").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.trailing, 4)
    }
}

struct FlightIslandExpandedBottom: View {
    let state: FlightActivityState
    var isStale = false
    var body: some View {
        VStack(spacing: 6) {
            FlightRoute(state: state).font(.title3.weight(.bold))
            HStack {
                FlightRemaining(state: state, isStale: isStale).font(.subheadline.weight(.semibold))
                Spacer()
                FlightStatusLine(state: state, isStale: isStale).font(.caption)
            }
        }
        .padding(.horizontal, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - Building blocks

struct FlightMetric: View {
    let label: String
    let value: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value ?? "—").font(.subheadline.weight(.medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct FlightRoute: View {
    let state: FlightActivityState
    var body: some View {
        HStack(spacing: 6) {
            Text(state.departureCode ?? "—")
            Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(.secondary)
            Text(state.arrivalCode ?? "—")
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("From \(state.departureCode ?? "unknown") to \(state.arrivalCode ?? "unknown")")
    }
}

/// Remaining time from AirLabs' arrival time; rendered and ticked by the system, so it stays correct without updates.
struct FlightRemaining: View {
    let state: FlightActivityState
    var isStale = false
    var body: some View {
        if let ended = state.endedText {
            Text(ended)
        } else if let arrival = state.arrival {
            if arrival > .now {
                // System-rendered countdown ("1 hour, 42 minutes"), minute precision: keeps ticking with no app updates.
                // An exact "1h 42m" would need an update every minute, which stops while the app is closed.
                let countdown = Text(.currentDate, format: .timer(countingDownIn: Date.now..<arrival, showsHours: true,
                                                                  maxFieldCount: 2, maxPrecision: .seconds(60)))
                let suffix = state.arrivalIsEstimate ? "remaining" : "left (scheduled)"
                // The countdown keeps the full size; the suffix sits on its own line so it is never dropped.
                VStack(alignment: .leading, spacing: 0) {
                    countdown.lineLimit(1).minimumScaleFactor(0.75)
                    Text(suffix).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            } else {
                Text("Arrival time reached").foregroundStyle(.secondary)
            }
        } else {
            Text("Arrival time unavailable").foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct FlightStatusLine: View {
    let state: FlightActivityState
    var isStale = false
    /// Over a photo the neutral colour is white (grey is unreadable on a bright sky).
    var onPhoto = false
    var body: some View {
        HStack(spacing: 4) {
            if state.isDemo { Text("DEMO").fontWeight(.heavy) }
            if state.signalLost && state.endedText == nil {
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                Text("Signal lost")
            } else if let t = state.positionTime {
                if isStale { Image(systemName: "clock.badge.exclamationmark") }
                Text(t, style: .time)
            }
        }
        .foregroundStyle(state.signalLost || isStale ? Color.orange : (onPhoto ? Color.white : Color.secondary))
        .shadow(color: onPhoto ? .black.opacity(0.5) : .clear, radius: 2)
    }
}

/// Photo area. Phase 6 supplies real photos via `photoKey`; until then a clean illustration (no fake photo).
struct FlightPhoto: View {
    let state: FlightActivityState
    var isStale = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            FlightPhotoContent(photoKey: state.photoKey)
            if state.photoIsSimilarType == true {
                // Not this airframe: say so on the photo itself.
                Text("SIMILAR AIRCRAFT")
                    .font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityLabel("Photo of a similar aircraft, not this one")
            }
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 1) {
                FlightStatusLine(state: state, isStale: isStale, onPhoto: true)
                    .font(.caption2.weight(.semibold))
                if let license = state.photoLicense {
                    // Author and licence must accompany the photo (CC BY / BY-SA): the author may be shortened,
                    // the licence never.
                    HStack(spacing: 3) {
                        Text("© \(state.photoAuthor ?? "Unknown author")").lineLimit(1).truncationMode(.tail)
                        Text("· \(license)").lineLimit(1).fixedSize()
                    }
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .foregroundStyle(.white)
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct FlightPhotoContent: View {
    let photoKey: String?
    var body: some View {
        if let image = FlightPhotoStore.image(for: photoKey) {
            // Fill and crop: aspect ratio preserved, never stretched; the overflow is clipped, not laid out.
            Color.clear
                .overlay { image.resizable().scaledToFill() }
                .clipped()
                .accessibilityLabel("Aircraft photo")
        } else {
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.36, blue: 0.62), Color(red: 0.45, green: 0.70, blue: 0.93)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                Image(systemName: "airplane")
                    .font(.system(size: 44, weight: .regular))
                    .rotationEffect(.degrees(-30))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .accessibilityLabel("No aircraft photo available")
        }
    }
}

