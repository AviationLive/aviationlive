import SwiftUI
import UIKit
import AviationCore

/// Where downscaled aircraft photos live. The widget extension cannot use the network, so the app saves photos
/// into the App Group container and the Live Activity reads them from there.
enum PhotoStorage {
    /// From Info.plist (set from the build setting APP_GROUP_IDENTIFIER), so a personal bundle prefix also works.
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "AviationLiveAppGroup") as? String
        ?? "group.app.aviationlive.private"

    /// Shared directory, or nil when the App Group is unavailable (e.g. signing without the capability).
    static var sharedDirectory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Library/Caches/AircraftPhotos", isDirectory: true)
    }

    static var fileStore: PhotoFileStore? { sharedDirectory.map { PhotoFileStore(directory: $0) } }
}

/// Reads a stored photo. Used by the widget and the app.
enum FlightPhotoStore {
    static func uiImage(for key: String?) -> UIImage? {
        guard let key, let store = PhotoStorage.fileStore, store.hasImage(for: key) else { return nil }
        return UIImage(contentsOfFile: store.fileURL(for: key).path)
    }

    static func image(for key: String?) -> Image? { uiImage(for: key).map(Image.init(uiImage:)) }
}
