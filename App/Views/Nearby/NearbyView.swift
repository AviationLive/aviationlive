import SwiftUI
import MapKit
import AviationCore
import CoreLocation

struct NearbyView: View {
    @Environment(AppModel.self) private var model
    @State private var position: MapCameraPosition = .automatic
    @State private var mapSelection: String?
    @State private var sheet: AircraftSheetItem?
    @State private var showIneligible = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Nearby")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if model.isDemoData { DemoDataBadge() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { Task { await model.refreshNearby(.manual) } } label: {
                            if model.isRefreshingNearby { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        .disabled(model.isRefreshingNearby || model.location.coordinate == nil)
                        .accessibilityLabel("Refresh nearby aircraft")
                    }
                }
                .sheet(item: $sheet) { item in
                    NavigationStack { AircraftDetailView(aircraftID: item.id) }
                        .presentationDetents([.medium, .large])
                }
                .onChange(of: mapSelection) { _, id in
                    if let id { sheet = AircraftSheetItem(id: id) }
                }
                .onChange(of: sheet) { _, item in if item == nil { mapSelection = nil } }
        }
        // Fetch on first fix and when the user has moved materially (~1 km) or changed the radius — not on redraws.
        .task(id: refreshKey) {
            guard refreshKey != nil else { return }
            fitRadius()
            await model.refreshNearby(.automatic)
        }
    }

    /// Frames the search circle around the user.
    private func fitRadius() {
        guard let c = model.location.coordinate else { return }
        let span = model.settings.searchRadiusMeters * 2.3
        position = .region(MKCoordinateRegion(center: c.clLocation, latitudinalMeters: span, longitudinalMeters: span))
    }

    private var refreshKey: String? {
        guard let c = model.location.coordinate else { return nil }
        return String(format: "%.2f,%.2f,%.0f", c.latitude, c.longitude, model.settings.searchRadiusMeters)
    }

    @ViewBuilder private var content: some View {
        switch model.location.authorization {
        case .notDetermined:
            ContentUnavailableView {
                Label("Find aircraft near you", systemImage: "location.circle")
            } description: {
                Text("Aviation Live needs your location while you use the app to find nearby aircraft and measure their distance.")
            } actions: {
                Button("Allow Location Access") { model.location.requestPermission() }.buttonStyle(.borderedProminent)
            }
        case .denied, .restricted:
            ContentUnavailableView {
                Label("Location access is off", systemImage: "location.slash")
            } description: {
                Text("Nearby needs your location. You can still use Explore and Search.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        default:
            if model.location.coordinate == nil {
                ContentUnavailableView {
                    Label("Locating…", systemImage: "location")
                } description: {
                    Text(model.location.lastErrorMessage ?? "Waiting for your position.")
                }
            } else {
                VStack(spacing: 0) {
                    map.frame(height: 300).onAppear { fitRadius() }
                    statusBar
                    list
                }
            }
        }
    }

    private var map: some View {
        let ranked = model.rankedNearby
        return Map(position: $position, selection: $mapSelection) {
            UserAnnotation()
            if let c = model.location.coordinate {
                MapCircle(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                          radius: model.settings.searchRadiusMeters)
                    .foregroundStyle(Color.accentColor.opacity(0.06))
                    .stroke(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ForEach(ranked) { r in
                Annotation(r.aircraft.callsign, coordinate: r.aircraft.coordinate.clLocation, anchor: .center) {
                    AircraftMarker(aircraft: r.aircraft, isSelected: mapSelection == r.id,
                                   isTracked: model.trackedAircraftID == r.id, isDimmed: !r.isEligible)
                }
                .annotationTitles(.hidden)
                .tag(r.id)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass(); MapScaleView() }
        .overlay(alignment: .topTrailing) {
            Button { fitRadius() } label: {
                Image(systemName: "scope").padding(10).background(.regularMaterial, in: Circle())
            }
            .padding(8)
            .accessibilityLabel("Show search area")
        }
    }

    private var statusBar: some View {
        let f = model.settings.formatter
        let s = model.settings
        return HStack {
            FreshnessLabel(date: model.nearby?.fetchedAt, prefix: "Refreshed")
            Spacer()
            if !model.isDemoData, let q = model.quotaStatus {
                QuotaChip(status: q)
            }
            Text("\(f.distance(meters: s.searchRadiusMeters) ?? "") · \(f.altitude(meters: s.minAltitudeMeters) ?? "")–\(f.altitude(meters: s.maxAltitudeMeters) ?? "")")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }

    private var list: some View {
        let ranked = model.rankedNearby
        let eligible = ranked.filter(\.isEligible)
        let others = ranked.filter { !$0.isEligible }
        let f = model.settings.formatter
        return List {
            if let error = model.nearbyError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let tracked = model.trackedAircraft {
                Section("Tracking") {
                    Button { sheet = AircraftSheetItem(id: tracked.id) } label: {
                        if let r = model.ranked(tracked) { AircraftRow(ranked: r, formatter: f, isTracked: true) }
                    }
                    .buttonStyle(.plain)
                }
            }
            Section {
                if eligible.isEmpty {
                    Text(model.nearby == nil ? "Loading…" : "No aircraft match your filters right now.")
                        .foregroundStyle(.secondary)
                }
                ForEach(eligible) { r in
                    Button { sheet = AircraftSheetItem(id: r.id) } label: {
                        AircraftRow(ranked: r, formatter: f, isTracked: model.trackedAircraftID == r.id)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Within filters (\(eligible.count))")
            }
            if !others.isEmpty {
                Section(isExpanded: $showIneligible) {
                    ForEach(others) { r in
                        Button { sheet = AircraftSheetItem(id: r.id) } label: { AircraftRow(ranked: r, formatter: f) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    Text("Outside filters (\(others.count))")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await model.refreshNearby(.manual) }
    }
}

extension Coordinate {
    var clLocation: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
