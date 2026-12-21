import SwiftUI
import AviationCore

/// Photo of this exact airframe with author, licence and source, or an honest reason why there is none.
struct AircraftPhotoSection: View {
    @Environment(AppModel.self) private var model
    let aircraft: Aircraft

    var body: some View {
        Group {
            if let reason = model.photoUnavailableReason(for: aircraft) {
                placeholder(reason)
            } else {
                switch model.photoState(for: aircraft) {
                case .found(let photo, let key)?:
                    found(photo, key: key)
                case PhotoState.none?:
                    placeholder("No freely licensed photo of \(model.registration(for: aircraft) ?? "this aircraft") found on Wikimedia Commons.")
                case .failed(let message)?:
                    VStack(alignment: .leading, spacing: 8) {
                        placeholder(message)
                        Button("Try again") { model.loadPhoto(for: aircraft, retry: true) }
                    }
                case .loading?, nil:
                    HStack { ProgressView(); Text("Looking for a photo…").foregroundStyle(.secondary) }
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
        }
        .onAppear { model.loadPhoto(for: aircraft) }
    }

    @ViewBuilder private func found(_ photo: AircraftPhoto, key: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = FlightPhotoStore.image(for: key) {
                Color.clear
                    .frame(height: 200)
                    .overlay { image.resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Photo of \(photo.registration)")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Photo: \(photo.author ?? "unknown author")").font(.footnote)
                HStack(spacing: 4) {
                    if let url = photo.licenseURL { Link(photo.licenseName, destination: url) } else { Text(photo.licenseName) }
                    Text("· \(photo.source)").foregroundStyle(.secondary)
                }
                .font(.caption)
                if let page = photo.pageURL {
                    Link("View original and full attribution", destination: page).font(.caption)
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
    }

    private func placeholder(_ text: String) -> some View {
        Label(text, systemImage: "photo").font(.footnote).foregroundStyle(.secondary)
    }
}

struct PhotoSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var cacheBytes: Int?

    var body: some View {
        @Bindable var model = model
        Section {
            Toggle("Aircraft photos", isOn: $model.settings.liveActivityShowsPhoto)
            LabeledContent("Source", value: "Wikimedia Commons")
            LabeledContent("Cache", value: cacheBytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "—")
            Button("Clear Photo Cache", role: .destructive) {
                Task { await model.clearPhotoCache(); cacheBytes = await model.photoService.cacheBytes() }
            }
        } header: { Text("Photos") } footer: {
            Text("A photo is shown only if its file name contains the aircraft's exact registration and its licence allows reuse (public domain, CC0, CC BY, CC BY-SA). The author and licence are always shown with it. Looking up a photo sends only the registration to Wikimedia; it does not use AirLabs calls. Results are cached on the device.")
        }
        .task { cacheBytes = await model.photoService.cacheBytes() }
    }
}
