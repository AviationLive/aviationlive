#if DEBUG
import SwiftUI
import AviationCore

/// Debug-only gallery rendering the real Live Activity views at their system sizes, for screenshots.
/// Launch with `-liveActivityGallery`.
struct LiveActivityGallery: View {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-liveActivityGallery") }

    /// `-galleryPhotoRegistration OH-LWA` fetches a real photo through the normal service (Wikimedia, free).
    static var photoRegistration: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-galleryPhotoRegistration"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    /// `-galleryPhotoModel "Airbus A350-900"` fetches a similar-type photo instead.
    static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    static var islandFirst: Bool { ProcessInfo.processInfo.arguments.contains("-galleryIslandFirst") }
    @State private var photoKey: String?
    @State private var photo: AircraftPhoto?
    @State private var photoStatus = ""

    var baseFull: FlightActivityState { FlightActivityState(
        callsign: "AY5", aircraftTitle: "Airbus A350-900", aircraftTitleIsModelName: true, operatorName: "Finnair",
        registration: "OH-LWA", altitudeMeters: 11_278, speedKmh: 905, headingDegrees: 285, departureCode: "HEL",
        arrivalCode: "JFK", arrival: .now.addingTimeInterval(102 * 60 + 30), arrivalIsEstimate: true,
        positionTime: .now.addingTimeInterval(-40), isManual: true, isDemo: true) }

    var full: FlightActivityState {
        var s = baseFull; s.photoKey = photoKey; s.photoAuthor = photo?.author; s.photoLicense = photo?.licenseName;
        s.photoIsSimilarType = photo.map { $0.similarTypeName != nil }; s.isDemo = photoKey == nil; return s
    }

    var sparse: FlightActivityState {
        FlightActivityState(callsign: "471F8C", altitudeMeters: 1_067, speedKmh: 259, headingDegrees: 95,
                            positionTime: .now.addingTimeInterval(-60), isDemo: true)
    }

    var lost: FlightActivityState { var s = full; s.signalLost = true; return s }
    var ended: FlightActivityState { var s = full; s.endedText = "Landed 14:32"; return s }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if Self.islandFirst {
                    label("Dynamic Island · compact and minimal")
                    HStack(spacing: 16) { compact(full); minimal(full) }
                    label("Dynamic Island · compact, no arrival time")
                    compact(sparse)
                    label("Dynamic Island · expanded")
                    expanded(full)
                }
                if !photoStatus.isEmpty { label(photoStatus) }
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
        .task {
            let reg = Self.photoRegistration, model = Self.argument("-galleryPhotoModel")
            guard reg != nil || model != nil else { return }
            photoStatus = "Photo lookup…"
            switch await AircraftPhotoService().photo(registration: reg, model: model) {
            case .found(let p, let key): photoKey = key; photo = p; photoStatus = "Photo: \(p.title ?? "") · \(p.licenseName)"
            case .none: photoStatus = "No acceptable photo for \(reg)"
            case .failed(let m): photoStatus = m
            case .loading: break
            }
        }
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
