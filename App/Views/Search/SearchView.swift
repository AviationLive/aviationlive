import SwiftUI
import AviationCore

/// Searches aircraft already loaded on the maps (no API cost). Online lookups arrive with Phase 2.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    enum QueryKind: String {
        case flightIATA = "Flight IATA", flightICAO = "Flight ICAO", registration = "Registration", any = "Any"
    }

    var body: some View {
        NavigationStack {
            List {
                if trimmed.isEmpty {
                    Section {
                        Text("Search by flight number (e.g. BA117), ICAO flight ID (e.g. BAW117), registration (e.g. G-XWBA) or any aircraft currently on the map.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        if results.isEmpty {
                            Text("No loaded aircraft match “\(trimmed)”.").foregroundStyle(.secondary)
                        }
                        ForEach(results) { a in
                            NavigationLink(value: AircraftSheetItem(id: a.id)) { resultRow(a) }
                        }
                    } header: {
                        Text("On the map · \(Self.detectKind(trimmed).rawValue)")
                    }
                    Section {
                        Button {} label: {
                            Label("Search AirLabs for “\(trimmed.uppercased())”", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .disabled(true)
                    } footer: {
                        Text("Online search uses 1 AirLabs call and becomes available once the API key is set up (Phase 2).")
                    }
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Flight, ICAO ID or registration")
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .navigationDestination(for: AircraftSheetItem.self) { item in
                AircraftDetailView(aircraftID: item.id)
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) { if model.isDemoData { DemoDataBadge() } } }
        }
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [Aircraft] {
        let q = Self.normalize(trimmed)
        guard !q.isEmpty else { return [] }
        return model.allAircraft
            .filter { a in
                [a.flightIATA, a.flightICAO, a.flightNumber, a.registration, a.hex, a.aircraftICAO]
                    .compactMap { $0.map(Self.normalize) }
                    .contains { $0.contains(q) }
            }
            .sorted { $0.callsign < $1.callsign }
    }

    private func resultRow(_ a: Aircraft) -> some View {
        let f = model.settings.formatter
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.callsign).font(.headline.monospaced())
                Text([a.flightICAO, a.registration, a.aircraftICAO].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                RouteText(from: a.departureCode, to: a.arrivalCode).font(.subheadline)
                Text(f.altitude(meters: a.altitudeMeters) ?? "Alt —").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    /// Upper-cases and strips spaces/hyphens so "g-xwba", "GXWBA" and "G XWBA" all match.
    static func normalize(_ s: String) -> String {
        s.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Heuristic only — used to label results and, in Phase 2, to choose the API parameter.
    static func detectKind(_ raw: String) -> QueryKind {
        let s = raw.uppercased().replacingOccurrences(of: " ", with: "")
        if s.contains("-") { return .registration }
        if s.range(of: #"^[A-Z]{3}\d{1,4}[A-Z]?$"#, options: .regularExpression) != nil { return .flightICAO }
        if s.range(of: #"^([A-Z]\d|\d[A-Z]|[A-Z]{2})\d{1,4}[A-Z]?$"#, options: .regularExpression) != nil { return .flightIATA }
        if s.range(of: #"^N\d{1,5}[A-Z]{0,2}$"#, options: .regularExpression) != nil { return .registration }
        return .any
    }
}
