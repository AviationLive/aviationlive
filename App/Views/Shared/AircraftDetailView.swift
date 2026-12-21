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
                    Section { AircraftPhotoSection(aircraft: a) }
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
                    detailSection(a)
                    Section("Aircraft") {
                        row("Registration", model.detail(for: a)?.registration ?? a.registration)
                        row("Type (ICAO)", a.aircraftICAO ?? model.detail(for: a)?.aircraftICAO)
                        if let d = model.detail(for: a) {
                            row("Model", d.model)
                            row("Manufacturer", d.manufacturer?.capitalized)
                            row("Built", d.builtYear.map(String.init))
                        }
                        row("ICAO 24-bit address", a.hex?.uppercased())
                        row("Squawk", a.squawk)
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

    @ViewBuilder private func detailSection(_ a: Aircraft) -> some View {
        if let (key, _) = AppModel.flightIdentifier(for: a) {
            Section {
                if let d = model.detail(for: a) {
                    timeRow("Departure (scheduled)", d.departure.scheduled)
                    timeRow("Departure (estimated)", d.departure.estimated)
                    timeRow("Arrival (scheduled)", d.arrival.scheduled)
                    timeRow("Arrival (estimated)", d.arrival.estimated)
                    if let c = d.arrivalForCountdown {
                        LabeledContent(c.isEstimate ? "Remaining (estimated)" : "Remaining (scheduled)") {
                            if c.date > .now {
                                Text(timerInterval: Date.now...c.date, countsDown: true).monospacedDigit()
                            } else {
                                Text("Arrival time passed").foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        row("Remaining", nil, unavailable: "Arrival time unavailable")
                    }
                    row("Duration", d.durationMinutes.map { "\($0 / 60)h \($0 % 60)m" })
                    row("Arrival delay", d.arrival.delayMinutes.map { "\($0) min" })
                    row("Flight status", d.status == nil ? nil : d.flightStatus.title)
                    if d.departure.gate != nil || d.arrival.gate != nil {
                        row("Gates", "\(d.departure.gate ?? "—") → \(d.arrival.gate ?? "—")")
                    }
                    FreshnessLabel(date: d.fetchedAt, prefix: "Details loaded", staleAfter: 1_800)
                } else if model.isDemoData {
                    Text("Flight details need real data (Settings → AirLabs).").foregroundStyle(.secondary)
                } else {
                    Button {
                        Task { await model.loadDetail(for: a) }
                    } label: {
                        HStack {
                            Label("Load flight details", systemImage: "info.circle")
                            Spacer()
                            if model.loadingDetails.contains(key) { ProgressView() } else { Text("1 call").foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(model.loadingDetails.contains(key))
                }
                if let error = model.detailErrors[key] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                }
            } header: {
                Text("Schedule")
            } footer: {
                Text("Times come from AirLabs. Remaining time is never estimated from speed and distance.")
            }
        }
    }

    private func timeRow(_ title: String, _ date: Date?) -> some View {
        row(title, date.map { $0.formatted(date: .omitted, time: .shortened) + " (" + $0.formatted(.dateTime.timeZone()) + ")" })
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
