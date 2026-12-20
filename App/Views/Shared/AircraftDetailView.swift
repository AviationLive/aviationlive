import SwiftUI
import AviationCore

/// Everything known about one aircraft. Missing values read "Unavailable" — nothing is inferred.
struct AircraftDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let aircraftID: String

    var body: some View {
        let f = model.settings.formatter
        Group {
            if let a = model.aircraft(id: aircraftID) {
                List {
                    Section { header(a) }
                    trackSection(a)
                    Section("Position") {
                        row("Altitude", f.altitude(meters: a.altitudeMeters))
                        row("Ground speed", f.speed(kmh: a.groundSpeedKmh))
                        row("Vertical speed", f.verticalSpeed(kmh: a.verticalSpeedKmh))
                        row("Heading", f.heading(a.headingDegrees))
                        if let r = model.ranked(a) {
                            row("Distance from you", f.distance(meters: r.distanceMeters))
                            row("Bearing from you", f.heading(r.bearingDegrees))
                            if let reason = r.ineligibility { row("Tracking filters", reason.title) }
                        } else {
                            row("Distance from you", nil, unavailable: "Location unavailable")
                        }
                        row("Coordinates", String(format: "%.4f, %.4f", a.coordinate.latitude, a.coordinate.longitude))
                    }
                    Section("Flight") {
                        row("Flight (IATA)", a.flightIATA)
                        row("Flight (ICAO)", a.flightICAO)
                        row("Airline", a.airlineCode)
                        row("Departure", a.departureCode)
                        row("Arrival", a.arrivalCode)
                        row("Status", a.status == nil ? nil : a.flightStatus.title)
                    }
                    Section {
                        row("Registration", a.registration)
                        row("Type (ICAO)", a.aircraftICAO)
                        row("ICAO 24-bit address", a.hex?.uppercased())
                        row("Squawk", a.squawk)
                    } header: { Text("Aircraft") } footer: {
                        Text("Full model name, airline name and scheduled times are loaded from the flight-details endpoint when you track a flight.")
                    }
                    Section { FreshnessLabel(date: a.updated, prefix: "Last signal") }
                }
                .navigationTitle(a.callsign)
            } else {
                ContentUnavailableView("Aircraft no longer in range", systemImage: "airplane.departure",
                                       description: Text("It is not in the latest data. Refresh or pick another aircraft."))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func header(_ a: Aircraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(a.callsign).font(.largeTitle.bold().monospaced())
                Spacer()
                if model.isDemoData { DemoDataBadge() }
            }
            Text([a.aircraftICAO, a.airlineCode, a.registration].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "Type, airline and registration unavailable")
                .font(.subheadline).foregroundStyle(.secondary)
            RouteText(from: a.departureCode, to: a.arrivalCode).font(.title2.weight(.semibold)).padding(.top, 4)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func trackSection(_ a: Aircraft) -> some View {
        Section {
            if model.trackedAircraftID == a.id {
                Button(role: .destructive) { model.stopTracking() } label: {
                    Label("Stop tracking", systemImage: "xmark.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
            } else {
                Button { model.trackManually(a) } label: {
                    Label("Track this flight", systemImage: "scope").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func row(_ title: String, _ value: String?, unavailable: String = "Unavailable") -> some View {
        LabeledContent(title) {
            Text(value ?? unavailable)
                .monospacedDigit()
                .foregroundStyle(value == nil ? .tertiary : .primary)
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
