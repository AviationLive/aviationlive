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
                    placeholder("No freely licensed photo of this aircraft or its type found on Wikimedia Commons.")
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
                    .accessibilityLabel(photo.similarTypeName.map { "Photo of a similar \($0)" } ?? "Photo of \(photo.registration)")
            }
            VStack(alignment: .leading, spacing: 2) {
                if let type = photo.similarTypeName {
                    Label("Similar aircraft (\(type)), not \(model.registration(for: aircraft) ?? "this one")",
                          systemImage: "info.circle")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                }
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
            Text("A photo of the exact aircraft is used when its file name contains the registration; otherwise a photo of the same type, labelled \"Similar aircraft\". Only reusable licences are accepted (public domain, CC0, CC BY, CC BY-SA), and the author and licence are always shown. Lookups send only the registration or type to Wikimedia and use no AirLabs calls. Results are cached on the device.")
        }
        .task { cacheBytes = await model.photoService.cacheBytes() }
    }
}
