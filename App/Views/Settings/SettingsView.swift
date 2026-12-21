import SwiftUI
import AviationCore
import CoreLocation

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let s = model.settings
        let f = s.formatter

        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                Section {
                    altitudeStepper("Minimum altitude", value: $model.settings.minAltitudeMeters)
                    altitudeStepper("Maximum altitude", value: $model.settings.maxAltitudeMeters)
                    VStack(alignment: .leading) {
                        LabeledContent("Search radius", value: f.distance(meters: s.searchRadiusMeters) ?? "—")
                        Slider(value: radiusBinding, in: radiusRange, step: 1)
                            .accessibilityLabel("Search radius")
                            .accessibilityValue(f.distance(meters: s.searchRadiusMeters) ?? "")
                    }
                } header: { Text("Filters") } footer: {
                    Text("Aircraft outside these limits are still shown on the map but are never tracked automatically. Aircraft with unknown altitude are never tracked automatically.")
                }

                Section("Units") {
                    Picker("Altitude", selection: $model.settings.altitudeUnit) {
                        ForEach(AltitudeUnit.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Speed", selection: $model.settings.speedUnit) {
                        ForEach(SpeedUnit.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Distance", selection: $model.settings.distanceUnit) {
                        ForEach(DistanceUnit.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section {
                    Toggle("Automatic tracking", isOn: $model.settings.automaticTrackingEnabled)
                    Picker("Refresh every", selection: $model.settings.autoRefreshIntervalSeconds) {
                        ForEach(AppSettings.refreshIntervalChoices, id: \.self) { Text("\($0 / 60) min").tag($0) }
                    }
                    .disabled(!s.automaticTrackingEnabled)
                } header: { Text("Automatic tracking") } footer: {
                    Text("Refreshes happen only while the app is open. A manually tracked flight always takes priority.")
                }

                AirLabsSettingsSection().id("api")

                Section("Location") {
                    LabeledContent("Permission", value: locationStatus)
                    if model.location.isAuthorized && !model.location.isPreciseLocation {
                        Text("Precise location is off; distances may be approximate.").font(.footnote).foregroundStyle(.orange)
                    }
                    if model.location.authorization == .notDetermined {
                        Button("Allow Location Access") { model.location.requestPermission() }
                    } else {
                        Button("Open iOS Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }

                Section {
                    Toggle("Live Activity", isOn: $model.settings.liveActivityEnabled)
                    LabeledContent("iOS permission", value: model.liveActivities.areActivitiesEnabled ? "Allowed" : "Turned off")
                    if let error = model.liveActivityError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                } header: { Text("Live Activity") } footer: {
                    Text("Shown on the Lock Screen and in the Dynamic Island while a flight is tracked. It is updated while Aviation Live is open; when the app is closed the remaining time keeps counting down and the data is marked stale after two missed refreshes. Real-time updates while closed would need push notifications, which require the paid Apple Developer Program.")
                }

                PhotoSettingsSection().id("photos")

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                        .id("about")
                    LabeledContent("Flight data", value: "AirLabs API v9")
                    Text("Private build. Not for distribution.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            #if DEBUG
            .task {
                // Screenshots: `-settingsScrollTo photos|api|about`.
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-settingsScrollTo"), i + 1 < args.count {
                    try? await Task.sleep(for: .milliseconds(400))
                    proxy.scrollTo(args[i + 1], anchor: .top)
                }
            }
            #endif
            }
        }
    }

    // MARK: Helpers

    private var locationStatus: String {
        switch model.location.authorization {
        case .notDetermined: "Not requested"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .authorizedWhenInUse: "While using the app"
        case .authorizedAlways: "Always"
        @unknown default: "Unknown"
        }
    }

    /// Stepper in display units; stores metres.
    private func altitudeStepper(_ title: String, value: Binding<Double>) -> some View {
        let unit = model.settings.altitudeUnit
        let step: Double = unit == .feet ? 500 : 100
        let display = Binding<Double>(
            get: { (UnitConversion.altitude(meters: value.wrappedValue, to: unit) / step).rounded() * step },
            set: { value.wrappedValue = UnitConversion.altitudeMeters($0, from: unit) })
        let range = AppSettings.altitudeRangeMeters
        return Stepper(value: display,
                       in: UnitConversion.altitude(meters: range.lowerBound, to: unit)...UnitConversion.altitude(meters: range.upperBound, to: unit),
                       step: step) {
            // Label above value at accessibility sizes instead of breaking words across columns.
            AdaptiveStack(spacing: 2) {
                Text(title)
                AdaptiveSpacer()
                Text(model.settings.formatter.altitude(meters: value.wrappedValue) ?? "—").foregroundStyle(.secondary)
            }
        }
    }

    private var radiusRange: ClosedRange<Double> {
        let u = model.settings.distanceUnit, r = AppSettings.radiusRangeMeters
        return UnitConversion.distance(meters: r.lowerBound, to: u).rounded(.up)...UnitConversion.distance(meters: r.upperBound, to: u).rounded(.down)
    }

    private var radiusBinding: Binding<Double> {
        let u = model.settings.distanceUnit
        return Binding(
            get: { UnitConversion.distance(meters: model.settings.searchRadiusMeters, to: u).rounded() },
            set: { model.settings.searchRadiusMeters = UnitConversion.distanceMeters($0, from: u) })
    }
}
