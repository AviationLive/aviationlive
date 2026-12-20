import SwiftUI
import MapKit
import AviationCore

struct ExploreView: View {
    @Environment(AppModel.self) private var model
    @State private var position: MapCameraPosition = .userLocation(fallback: .region(
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 50, longitude: 10),
                           span: MKCoordinateSpan(latitudeDelta: 4, longitudeDelta: 4))))
    @State private var region: MKCoordinateRegion?
    @State private var selection: String?
    @State private var sheet: AircraftSheetItem?
    @State private var satellite = false
    @State private var showAllTrails = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                map
                VStack(spacing: 8) {
                    if let notice { noticeView(notice) }
                    if model.explore == nil && !model.isDemoData && !model.isRefreshingExplore {
                        noticeView("Tap ↻ to load aircraft in this area (1 AirLabs call).", dismissible: false)
                    }
                    if let id = selection, let a = model.aircraft(id: id) { infoPanel(a) }
                }
                .padding()
            }
            .navigationTitle("Explore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if model.isDemoData { DemoDataBadge() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showAllTrails.toggle() } label: {
                        Image(systemName: showAllTrails ? "point.topleft.down.to.point.bottomright.curvepath.fill" : "point.topleft.down.to.point.bottomright.curvepath")
                    }
                    .accessibilityLabel(showAllTrails ? "Show trail for selected aircraft only" : "Show all trails")
                    Button { satellite.toggle() } label: {
                        Image(systemName: satellite ? "map" : "globe.europe.africa")
                    }
                    .accessibilityLabel(satellite ? "Standard map" : "Satellite map")
                    Button { Task { await refresh() } } label: {
                        if model.isRefreshingExplore { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(model.isRefreshingExplore || region == nil)
                    .accessibilityLabel("Refresh visible area")
                }
            }
            .sheet(item: $sheet) { item in
                NavigationStack { AircraftDetailView(aircraftID: item.id) }
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var aircraft: [Aircraft] { model.explore?.aircraft ?? [] }

    private var map: some View {
        Map(position: $position, selection: $selection) {
            UserAnnotation()
            ForEach(trailIDs, id: \.self) { id in
                if case let pts = model.trail(for: id), pts.count > 1 {
                    MapPolyline(coordinates: pts.map(\.clLocation))
                        .stroke(id == selection ? Color.accentColor : Color.secondary.opacity(0.6),
                                style: StrokeStyle(lineWidth: id == selection ? 3 : 1.5, lineCap: .round, lineJoin: .round))
                }
            }
            ForEach(aircraft) { a in
                Annotation(a.callsign, coordinate: a.coordinate.clLocation, anchor: .center) {
                    AircraftMarker(aircraft: a, isSelected: selection == a.id, isTracked: model.trackedAircraftID == a.id)
                }
                .annotationTitles(selection == a.id ? .visible : .hidden)
                .tag(a.id)
            }
        }
        .mapStyle(satellite
                  ? .hybrid(elevation: .flat, pointsOfInterest: .excludingAll)
                  : .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView(); MapPitchToggle() }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            let first = region == nil
            region = ctx.region
            if first { initialLoadIfReady() }
        }
        .onChange(of: model.location.coordinate == nil) { _, _ in initialLoadIfReady() }
    }

    @State private var didInitialLoad = false

    /// One automatic load per launch, centred on the user when their location is known.
    private func initialLoadIfReady() {
        guard !didInitialLoad, region != nil else { return }
        if let c = model.location.coordinate {
            didInitialLoad = true
            let r = MKCoordinateRegion(center: c.clLocation, latitudinalMeters: 250_000, longitudinalMeters: 250_000)
            position = .region(r)
            region = r
            if model.isDemoData { Task { await refresh() } }
        } else if !model.location.isAuthorized && model.location.authorization != .notDetermined {
            didInitialLoad = true
            if model.isDemoData { Task { await refresh() } }
        }
    }

    private var trailIDs: [String] {
        if showAllTrails { return aircraft.map(\.id) }
        return [selection].compactMap { $0 }
    }

    private func refresh() async {
        guard let r = region else { return }
        let outcome = await model.refreshExplore(
            center: Coordinate(latitude: r.center.latitude, longitude: r.center.longitude),
            latitudeDelta: r.span.latitudeDelta, longitudeDelta: r.span.longitudeDelta, kind: .manual)
        switch outcome {
        case .zoomInRequired: notice = "Zoom in to refresh — the visible area is too large."
        case .failed: notice = model.exploreError ?? "Refresh failed."
        case .refreshed: notice = nil
        }
    }

    private func noticeView(_ text: String, dismissible: Bool = true) -> some View {
        HStack {
            Image(systemName: "info.circle")
            Text(text).font(.footnote)
            Spacer()
            if dismissible {
                Button { notice = nil } label: { Image(systemName: "xmark") }.accessibilityLabel("Dismiss")
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func infoPanel(_ a: Aircraft) -> some View {
        let f = model.settings.formatter
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.callsign).font(.title2.bold().monospaced())
                    Text([a.aircraftICAO, a.airlineCode, a.registration].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "Details unavailable")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button { selection = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            RouteText(from: a.departureCode, to: a.arrivalCode).font(.headline)
            HStack(spacing: 16) {
                stat("ALT", f.altitude(meters: a.altitudeMeters))
                stat("GS", f.speed(kmh: a.groundSpeedKmh))
                stat("HDG", f.heading(a.headingDegrees))
                if let r = model.ranked(a) { stat("DIST", f.distance(meters: r.distanceMeters)) }
            }
            FreshnessLabel(date: a.updated, prefix: "Last signal")
            HStack {
                Button { sheet = AircraftSheetItem(id: a.id) } label: { Text("Details").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                if model.trackedAircraftID == a.id {
                    Button(role: .destructive) { model.stopTracking() } label: { Text("Stop tracking").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                } else {
                    Button { model.trackManually(a) } label: { Label("Track", systemImage: "scope").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    private func stat(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value ?? "—").font(.subheadline.weight(.medium).monospacedDigit())
        }
    }
}
