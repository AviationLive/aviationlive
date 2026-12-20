import SwiftUI
import AviationCore

/// API key, data source and usage. The key is write-only from the UI: it is never displayed after saving.
struct AirLabsSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var keyInput = ""
    @State private var keyMessage: String?
    @State private var confirmDelete = false
    @State private var externalUsage = 0
    @State private var editingExternal = false

    var body: some View {
        @Bindable var model = model
        let s = model.settings

        Section {
            if model.hasAPIKey {
                LabeledContent("API key") {
                    Label("Saved in Keychain", systemImage: "lock.fill").foregroundStyle(.green)
                }
                Button("Remove API key", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Remove the AirLabs API key from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            Task {
                                do { try await model.deleteAPIKey(); keyMessage = "Key removed." }
                                catch { keyMessage = error.localizedDescription }
                            }
                        }
                    }
            }
            SecureField(model.hasAPIKey ? "Replace key" : "Paste API key", text: $keyInput)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(save)
            if !keyInput.isEmpty {
                Button("Save key", action: save)
            }
            if let keyMessage { Text(keyMessage).font(.footnote).foregroundStyle(.secondary) }
            Toggle("Use demo data", isOn: $model.settings.useMockData)
                .disabled(!model.hasAPIKey)
        } header: {
            Text("AirLabs")
        } footer: {
            Text(model.hasAPIKey
                 ? "The key is stored only in this iPhone's Keychain (not synced, not backed up to other devices) and sent only to airlabs.co over HTTPS."
                 : "Get your key from the AirLabs dashboard. It is stored only in this iPhone's Keychain.")
        }

        Section {
            if let q = model.quotaStatus {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(q.usedThisPeriod) of \(AppSettings.planMonthlyAllowance) used").font(.headline.monospacedDigit())
                        Spacer()
                        Text(q.fractionOfPlanUsed, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    ProgressView(value: min(1, q.fractionOfPlanUsed))
                        .tint(q.usedThisPeriod >= q.policy.monthlyLimit ? .red : (q.fractionOfPlanUsed > 0.8 ? .orange : .accentColor))
                    Text("\(q.remainingThisPeriod) left before your limit of \(q.policy.monthlyLimit) · resets \(q.nextReset.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                if let until = q.pausedUntil {
                    Label("\(q.pauseReason ?? "Paused.") Resumes \(until.formatted(date: .abbreviated, time: .shortened)).", systemImage: "pause.circle")
                        .foregroundStyle(.red).font(.footnote)
                }
                LabeledContent("Today", value: "\(q.usedToday) of \(q.policy.dailyLimit) (\(q.remainingToday) left)")
                LabeledContent("Automatic today", value: "\(q.automaticToday) of \(q.policy.automaticDailyLimit)")
                ForEach(AirLabsEndpoint.allCases, id: \.self) { e in
                    if let n = q.byEndpoint[e], n > 0 { LabeledContent("/\(e.rawValue) this period", value: "\(n)") }
                }
                LabeledContent("Failed calls (counted)", value: "\(q.failedThisPeriod)")
                if q.externalUsage > 0 { LabeledContent("Used outside this app", value: "\(q.externalUsage)") }
                Button("Correct for calls used elsewhere…") { externalUsage = q.externalUsage; editingExternal = true }
            }
            Stepper("Daily limit: \(s.dailyRequestLimit)", value: $model.settings.dailyRequestLimit, in: 0...min(100, s.monthlyRequestLimit))
            Stepper("Automatic share: \(s.autoTrackingDailyLimit)/day", value: $model.settings.autoTrackingDailyLimit, in: 0...s.dailyRequestLimit)
            Stepper("Monthly limit: \(s.monthlyRequestLimit)", value: $model.settings.monthlyRequestLimit, in: 0...AppSettings.planMonthlyAllowance, step: 10)
            Picker("Allowance resets on day", selection: $model.settings.quotaResetDay) {
                ForEach(1...28, id: \.self) { Text("\($0)").tag($0) }
            }
        } header: {
            Text("API usage")
        } footer: {
            Text("Every call is counted before it is sent, including failed ones. \(s.dailyRequestLimit - s.autoTrackingDailyLimit) calls per day are reserved for manual refreshes, searches and details. When a limit is reached, requests stop and the reason is shown. Set the reset day to match your AirLabs dashboard.")
        }
        .sheet(isPresented: $editingExternal) {
            NavigationStack {
                Form {
                    Section {
                        Stepper("\(externalUsage) calls", value: $externalUsage, in: 0...AppSettings.planMonthlyAllowance)
                    } footer: {
                        Text("If you used this API key elsewhere this period, enter those calls so the app's count matches your AirLabs dashboard.")
                    }
                }
                .navigationTitle("Calls used elsewhere")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingExternal = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { Task { await model.setExternalUsage(externalUsage); editingExternal = false } }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func save() {
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard KeychainStore.looksLikeAPIKey(key) else {
            keyMessage = "That doesn't look like an AirLabs key (letters, digits, - or _, 16–128 characters)."
            return
        }
        Task {
            do {
                try await model.saveAPIKey(key)
                keyInput = ""
                keyMessage = "Key saved. Turn off demo data to use it."
            } catch {
                keyMessage = "Could not save the key: \(error.localizedDescription)"
            }
        }
    }
}
