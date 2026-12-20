import SwiftUI
import AviationCore

/// Searches aircraft already loaded (free) and, on request, AirLabs (1 call per search).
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
                    onlineSection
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

    @ViewBuilder private var onlineSection: some View {
        let query = Self.flightQuery(for: trimmed)
        Section {
            if model.isDemoData {
                Label("Online search needs real data", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .foregroundStyle(.secondary)
            } else if let query {
                Button {
                    Task { await model.searchOnline(query) }
                } label: {
                    HStack {
                        Label("Search AirLabs: \(Self.describe(query))", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if model.isSearching { ProgressView() }
                    }
                }
                .disabled(model.isSearching)
                if model.lastSearch == query {
                    if let error = model.searchError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if model.searchResults.isEmpty && !model.isSearching {
                        Text("No live aircraft found. AirLabs only lists flights that are currently transmitting a position.")
                            .foregroundStyle(.secondary)
                        scheduleLookup(query)
                    }
                    ForEach(model.searchResults) { a in
                        HStack {
                            NavigationLink(value: AircraftSheetItem(id: a.id)) { resultRow(a) }
                            if model.trackedAircraftID == a.id {
                                Image(systemName: "scope").foregroundStyle(.orange).accessibilityLabel("Tracking")
                            } else {
                                Button("Track") { model.trackManually(a) }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                            }
                        }
                    }
                }
            } else {
                Text("Enter a flight number, ICAO flight ID, registration or 6-character hex code to search AirLabs.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("AirLabs")
        } footer: {
            if !model.isDemoData {
                Text("Each search uses 1 AirLabs call\(model.quotaStatus.map { " · \($0.remainingToday) left today" } ?? "").")
            } else {
                Text("Add your API key and turn off demo data in Settings.")
            }
        }
    }

    /// For a flight number with no live aircraft: one `/flight` call shows whether it is scheduled or has landed.
    @ViewBuilder private func scheduleLookup(_ query: FlightQuery) -> some View {
        let id: FlightIdentifier? = switch query {
        case .flightIATA(let v): .iata(v)
        case .flightICAO(let v): .icao(v)
        default: nil
        }
        if let id {
            let probe = Aircraft(flightIATA: { if case .iata(let v) = id { v } else { nil } }(),
                                 flightICAO: { if case .icao(let v) = id { v } else { nil } }(),
                                 coordinate: Coordinate(latitude: 0, longitude: 0))
            let key = AppModel.flightIdentifier(for: probe)?.key ?? ""
            if let d = model.flightDetails[key] {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(d.flightIATA ?? d.flightICAO ?? "Flight").font(.headline.monospaced())
                        Spacer()
                        Text(d.status == nil ? "Status unknown" : d.flightStatus.title).foregroundStyle(.secondary)
                    }
                    RouteText(from: d.departure.code, to: d.arrival.code)
                    if let dep = d.departure.estimated ?? d.departure.scheduled {
                        Text("Departure \(dep.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                    }
                    if let arr = d.arrival.estimated ?? d.arrival.scheduled {
                        Text("Arrival \(arr.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                    }
                    Text("It can be tracked once it is airborne and transmitting a position.").font(.caption).foregroundStyle(.secondary)
                }
            } else if let error = model.detailErrors[key] {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
            } else {
                Button {
                    Task { await model.loadDetail(for: probe) }
                } label: {
                    HStack {
                        Label("Check schedule", systemImage: "calendar")
                        Spacer()
                        if model.loadingDetails.contains(key) { ProgressView() } else { Text("1 call").foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    /// Chooses the AirLabs parameter for the typed text. `nil` if it does not look like any identifier.
    static func flightQuery(for raw: String) -> FlightQuery? {
        let s = raw.uppercased().replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }
        switch detectKind(s) {
        case .flightIATA: return .flightIATA(s)
        case .flightICAO: return .flightICAO(s)
        case .registration: return .registration(s)
        case .any:
            if s.range(of: #"^[0-9A-F]{6}$"#, options: .regularExpression) != nil { return .hex(s) }
            if s.range(of: #"^[A-Z0-9]{3,8}$"#, options: .regularExpression) != nil { return .registration(s) }
            return nil
        }
    }

    static func describe(_ q: FlightQuery) -> String {
        switch q {
        case .flightIATA(let v): "flight \(v)"
        case .flightICAO(let v): "ICAO flight \(v)"
        case .registration(let v): "registration \(v)"
        case .hex(let v): "hex \(v)"
        case .flightNumber(let v): "flight number \(v)"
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
