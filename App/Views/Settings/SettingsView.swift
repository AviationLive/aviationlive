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
                    Text("Refreshes happen only while the app is open and tracking. A manually tracked flight always takes priority. (Active from Phase 3.)")
                }

                Section {
                    LabeledContent("API key", value: "Not configured")
                    LabeledContent("Used this month", value: "— (Phase 2)")
                    Stepper("Daily limit: \(s.dailyRequestLimit)", value: $model.settings.dailyRequestLimit, in: 0...min(100, s.monthlyRequestLimit))
                    Stepper("Automatic share: \(s.autoTrackingDailyLimit)/day", value: $model.settings.autoTrackingDailyLimit, in: 0...s.dailyRequestLimit)
                    Stepper("Monthly limit: \(s.monthlyRequestLimit)", value: $model.settings.monthlyRequestLimit, in: 0...AppSettings.planMonthlyAllowance, step: 10)
                    Picker("Allowance resets on day", selection: $model.settings.quotaResetDay) {
                        ForEach(1...28, id: \.self) { Text("\($0)").tag($0) }
                    }
                } header: { Text("AirLabs API usage") } footer: {
                    Text("Your plan allows \(AppSettings.planMonthlyAllowance) calls per month. \(s.dailyRequestLimit - s.autoTrackingDailyLimit) calls per day are reserved for manual searches and refreshes. When a limit is reached, requests stop until the next day or reset date.")
                }

                Section {
                    Toggle("Use demo data", isOn: .constant(true)).disabled(true)
                } footer: {
                    Text("Real AirLabs data becomes available in Phase 2, after you provide your API key.")
                }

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
                    Toggle("Show aircraft photo", isOn: $model.settings.liveActivityShowsPhoto)
                        .disabled(!s.liveActivityEnabled)
                } header: { Text("Live Activity") } footer: {
                    Text("Shown on the Lock Screen and in the Dynamic Island while a flight is tracked. (Active from Phase 5.)")
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    LabeledContent("Flight data", value: "AirLabs API v9")
                    Text("Private build. Not for distribution.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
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
            LabeledContent(title, value: model.settings.formatter.altitude(meters: value.wrappedValue) ?? "—")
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
