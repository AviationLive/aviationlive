import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .initial

    var body: some View {
        #if DEBUG
        if LiveActivityGallery.isRequested { LiveActivityGallery() } else { tabs }
        #else
        tabs
        #endif
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Nearby", systemImage: "location.viewfinder", value: .nearby) { NearbyView() }
            Tab("Explore", systemImage: "map", value: .explore) { ExploreView() }
            Tab("Search", systemImage: "magnifyingglass", value: .search) { SearchView() }
            Tab("Settings", systemImage: "gearshape", value: .settings) { SettingsView() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Location runs only while the app is in the foreground.
            if phase == .active { model.location.start() } else if phase == .background { model.location.stop() }
        }
        .sensoryFeedback(.selection, trigger: model.tracking.mode)   // track / stop / return to automatic
        // Timed tracking refreshes exist only while the app is in the foreground; cancelled automatically otherwise.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await model.runTrackingLoop()
        }
    }
}

/// Identifiable wrapper so an aircraft id can drive `.sheet(item:)`.
struct AircraftSheetItem: Identifiable, Hashable {
    let id: String
}

enum AppTab: String, Hashable {
    case nearby, explore, search, settings

    /// Debug builds accept `-initialTab <name>` (used for automated simulator screenshots).
    static var initial: AppTab {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-initialTab"), i + 1 < args.count, let t = AppTab(rawValue: args[i + 1]) { return t }
        #endif
        return .nearby
    }
}
