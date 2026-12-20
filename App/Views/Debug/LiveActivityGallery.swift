#if DEBUG
import SwiftUI
import AviationCore

/// Debug-only gallery rendering the real Live Activity views at their system sizes, for screenshots.
/// Launch with `-liveActivityGallery`.
struct LiveActivityGallery: View {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-liveActivityGallery") }

    let full = FlightActivityState(
        callsign: "AY5", aircraftTitle: "Airbus A350-900", aircraftTitleIsModelName: true, operatorName: "Finnair",
        registration: "OH-LWA", altitudeMeters: 11_278, speedKmh: 905, headingDegrees: 285, departureCode: "HEL",
        arrivalCode: "JFK", arrival: .now.addingTimeInterval(102 * 60 + 30), arrivalIsEstimate: true,
        positionTime: .now.addingTimeInterval(-40), isManual: true, isDemo: true)

    var sparse: FlightActivityState {
        FlightActivityState(callsign: "471F8C", altitudeMeters: 1_067, speedKmh: 259, headingDegrees: 95,
                            positionTime: .now.addingTimeInterval(-60), isDemo: true)
    }

    var lost: FlightActivityState { var s = full; s.signalLost = true; return s }
    var ended: FlightActivityState { var s = full; s.endedText = "Landed 14:32"; return s }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                label("Lock Screen · full data")
                lockScreen(full)
                label("Lock Screen · missing type, operator, route, arrival")
                lockScreen(sparse)
                label("Lock Screen · signal lost")
                lockScreen(lost)
                label("Dynamic Island · expanded")
                expanded(full)
                label("Dynamic Island · compact and minimal")
                HStack(spacing: 16) { compact(full); minimal(full) }
            }
            .padding()
        }
        .background(Color(white: 0.12))
        .environment(\.colorScheme, .dark)
    }

    private func label(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(.gray) }

    /// Lock Screen Live Activities are ~ (screen width − 2×14) wide and at most 160 pt tall.
    private func lockScreen(_ s: FlightActivityState) -> some View {
        FlightLockScreenView(state: s)
            .frame(width: 374, height: 160)
            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Expanded island: ~371 pt wide; leading/trailing on top, bottom region below.
    private func expanded(_ s: FlightActivityState) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                FlightIslandExpandedLeading(state: s)
                Spacer()
                FlightIslandExpandedTrailing(state: s)
            }
            FlightIslandExpandedBottom(state: s)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(width: 371)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }

    private func compact(_ s: FlightActivityState) -> some View {
        HStack {
            FlightIslandGlyph(state: s)
            Spacer(minLength: 120)   // camera cut-out area
            FlightIslandCompactTrailing(state: s).font(.subheadline)
        }
        .padding(.horizontal, 14)
        .frame(height: 37)
        .background(Color.black, in: Capsule())
    }

    private func minimal(_ s: FlightActivityState) -> some View {
        FlightIslandGlyph(state: s)
            .frame(width: 37, height: 37)
            .background(Color.black, in: Circle())
    }
}
#endif
